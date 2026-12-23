import Foundation

/// CodexTelemetryService 的后台实时配额、Rollout 多线程兜底与异步每日用量调度扩展
extension CodexTelemetryService {
    /// 聚合账号级最新配额：优先合并当前 rollout 与前 8 条非压缩活跃线程的 `rate_limits`，避免切看历史旧对话或并发漏扫导致过期配额
    func resolveLatestGlobalQuotas(
        currentRollout: CodexRolloutSnapshot?,
        recentThreads: [CodexThreadRecord],
        nowSec: Double
    ) -> [QuotaBucket] {
        if let current = currentRollout, !current.quotas.isEmpty {
            if current.latestQuotaTimestampSec >= cachedGlobalQuotaTimestampSec || cachedGlobalQuotas.isEmpty {
                cachedGlobalQuotas = current.quotas
                cachedGlobalQuotaTimestampSec = current.latestQuotaTimestampSec
            }
        }

        let candidates = recentThreads
            .filter { !$0.rolloutPath.isEmpty && !$0.rolloutPath.lowercased().hasSuffix(".zst") }
            .prefix(8)
        var currentStamps: [String: FileStamp] = [:]
        for candidate in candidates {
            if let stamp = SQLiteDatabaseHelper.fileStamp(atPath: candidate.rolloutPath) {
                currentStamps[candidate.rolloutPath] = stamp
            }
        }
        let stampChanged = currentStamps != cachedGlobalQuotaSourceStamps
        let throttleDue = lastGlobalQuotaScanAtSec == 0 || (nowSec - lastGlobalQuotaScanAtSec) >= 5.0
        if !candidates.isEmpty, cachedGlobalQuotas.isEmpty || (stampChanged && throttleDue) {
            lastGlobalQuotaScanAtSec = nowSec
            cachedGlobalQuotaSourceStamps = currentStamps
            if let best = selectNewestRateLimits(from: candidates),
               best.timestampSec >= cachedGlobalQuotaTimestampSec || cachedGlobalQuotas.isEmpty {
                cachedGlobalQuotas = best.quotas
                cachedGlobalQuotaTimestampSec = best.timestampSec
            }
        }
        return cachedGlobalQuotas
    }

    private func selectNewestRateLimits(
        from candidates: ArraySlice<CodexThreadRecord>
    ) -> (quotas: [QuotaBucket], timestampSec: Double)? {
        var bestCandidate: (quotas: [QuotaBucket], timestampSec: Double)?
        for candidate in candidates {
            guard let tailResult = CodexRolloutParser.readLatestRateLimitsFromTail(rolloutPath: candidate.rolloutPath),
                  !tailResult.quotas.isEmpty else {
                continue
            }
            if bestCandidate == nil || tailResult.timestampSec >= bestCandidate!.timestampSec {
                bestCandidate = tailResult
            }
        }
        return bestCandidate
    }

    func applyLiveQuotaResult(_ result: CodexLiveRateLimitsResult) {
        guard !result.quotas.isEmpty else { return }
        // 仅当实时采集时间不早于现有快照时更新，防止并发下旧结果回退
        if result.fetchedAtSec >= cachedGlobalQuotaTimestampSec || cachedGlobalQuotas.isEmpty {
            cachedGlobalQuotas = result.quotas
            cachedGlobalQuotaTimestampSec = max(cachedGlobalQuotaTimestampSec, result.fetchedAtSec)
            dailyUsageTracker.recordQuotaObservation(
                result.quotas,
                now: Date(timeIntervalSince1970: result.fetchedAtSec)
            )
        }
        let callback = liveQuotaLock.withLock { state -> (@Sendable ([QuotaBucket]) -> Void)? in
            state.lastSuccessAtSec = max(state.lastSuccessAtSec, result.fetchedAtSec)
            return state.onRefreshed
        }
        callback?(cachedGlobalQuotas)
    }

    nonisolated func triggerBackgroundLiveQuotaRefreshIfNeeded(force: Bool, nowSec: Double) {
        let shouldStart = liveQuotaLock.withLock { state -> Bool in
            let minInterval = force ? Self.liveQuotaForceThrottleSec : Self.liveQuotaRefreshIntervalSec
            if state.isRunning {
                if force { state.pendingForce = true }
                return false
            }
            if state.lastAttemptAtSec > 0 && (nowSec - state.lastAttemptAtSec) < minInterval {
                return false
            }
            state.isRunning = true
            state.pendingForce = false
            state.lastAttemptAtSec = nowSec
            return true
        }
        guard shouldStart else { return }

        let client = liveQuotaClient
        let lock = liveQuotaLock
        Task.detached(priority: .utility) { [weak self] in
            var isRepeat = false
            while true {
                if isRepeat {
                    lock.withLock { $0.lastAttemptAtSec = Date().timeIntervalSince1970 }
                }
                if let result = await client.fetchRateLimits(timeoutSec: 2.5), !result.quotas.isEmpty {
                    await self?.applyLiveQuotaResult(result)
                }
                let keepGoing = lock.withLock { state -> Bool in
                    if state.pendingForce {
                        state.pendingForce = false
                        return true
                    }
                    state.isRunning = false
                    return false
                }
                if !keepGoing { break }
                isRepeat = true
            }
        }
    }

    nonisolated func triggerBackgroundDailyUsageRefreshIfNeeded(force: Bool, now: Date) {
        guard dailyUsageTracker.needsRefresh(force: force, now: now) else { return }
        let canStart = dailySyncLock.withLock { state -> Bool in
            if state.isRunning {
                if force { state.pendingForce = true }
                return false
            }
            state.isRunning = true
            state.pendingForce = force
            return true
        }
        guard canStart else { return }

        let tracker = dailyUsageTracker
        let lock = dailySyncLock
        Task.detached(priority: .utility) {
            var currentNow = now
            while true {
                let shouldForce = lock.withLock { state -> Bool in
                    let nextForce = state.pendingForce
                    state.pendingForce = false
                    return nextForce
                }
                let nextDaily = tracker.refreshIfNeeded(force: shouldForce, now: currentNow)
                let nextProfile = tracker.currentCacheTTLProfile()
                let callback = lock.withLock { $0.onRefreshed }
                callback?(nextDaily, nextProfile)

                let keepGoing = lock.withLock { state -> Bool in
                    if state.pendingForce {
                        return true
                    }
                    state.isRunning = false
                    return false
                }
                if !keepGoing { break }
                currentNow = Date()
            }
        }
    }
}
