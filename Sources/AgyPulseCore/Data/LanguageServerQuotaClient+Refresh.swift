import Foundation

/// LanguageServerQuotaClient 重置边界加速冷却、单调防回退、daemon 漂移感知与 GetUserStatus 交叉回补扩展
extension LanguageServerQuotaClient {
    /// 当缓存配额中存在已到期的 resetTime 时，缩短 TTL 以快速捕捉重置后的新额度
    public static let resetBoundaryRetryTTL: TimeInterval = 3.0

    /// 检查配额列表中是否存在重置时刻已到达或已过期（`resetTime <= now`）的桶
    public static func hasExpiredResetBucket(in buckets: [QuotaBucket], now: Date) -> Bool {
        buckets.contains { bucket in
            guard let raw = bucket.resetTime?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty,
                  let resetDate = TelemetryCopyFormatter.parseISO8601Date(raw) else {
                return false
            }
            return resetDate <= now
        }
    }

    /// 当 RetrieveUserQuotaSummary 中的 5h 桶已过期时，用同组 GetUserStatus 的更新配额交叉回补
    public static func reconcileExpiredQuotasWithUserStatus(
        summaryBuckets: [QuotaBucket],
        userStatusJSON: Data,
        now: Date
    ) -> [QuotaBucket] {
        guard !summaryBuckets.isEmpty,
              let decoded = try? JSONDecoder().decode(QuotaUserStatusEnvelope.self, from: userStatusJSON) else {
            return summaryBuckets
        }
        let candidates = extractNewestPoolCandidates(
            from: decoded.userStatus?.cascadeModelConfigData?.clientModelConfigs ?? [],
            now: now
        )
        guard candidates.gemini != nil || candidates.thirdParty != nil else {
            return summaryBuckets
        }
        return summaryBuckets.map { bucket in
            reconcileSingleBucket(bucket, candidates: candidates, now: now)
        }
    }

    /// 当 RetrieveUserQuotaSummary 的 5h 桶出现 resetTime 倒退时，若 GetUserStatus 已有对应新周期数据则先修补 5h 余量
    public static func patchRegressedQuotasWithUserStatus(
        previous: [QuotaBucket],
        incoming: [QuotaBucket],
        userStatusJSON: Data,
        now: Date
    ) -> [QuotaBucket] {
        guard !previous.isEmpty, !incoming.isEmpty,
              let decoded = try? JSONDecoder().decode(QuotaUserStatusEnvelope.self, from: userStatusJSON) else {
            return incoming
        }
        let candidates = extractNewestPoolCandidates(
            from: decoded.userStatus?.cascadeModelConfigData?.clientModelConfigs ?? [],
            now: now
        )
        guard candidates.gemini != nil || candidates.thirdParty != nil else {
            return incoming
        }
        let previousById = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        return incoming.map { bucket in
            patchSingleRegressed5hBucket(
                bucket,
                previousById: previousById,
                candidates: candidates,
                now: now
            )
        }
    }

    func effectiveQuotaTTL(now: Date) -> TimeInterval {
        Self.hasExpiredResetBucket(in: cachedQuotas, now: now)
            ? Self.resetBoundaryRetryTTL
            : Self.quotaCacheTTL
    }

    func invalidateCachedEndpointIfDaemonChanged() {
        guard let current = cachedEndpoint, let daemonDirectory else { return }
        let entries = LanguageServerDiscoveryParser.loadDaemonDiscoveries(
            in: daemonDirectory,
            isProcessAlive: isProcessAlive
        )
        guard let latest = entries.first else { return }
        let latestBaseURL = "http://127.0.0.1:\(latest.httpPort)"
        if current.baseURL != latestBaseURL || current.csrfToken != latest.csrfToken {
            cachedEndpoint = nil
            regressionGuard.reset()
            lastObservedAccountKey = nil
        }
    }

    /// 合并模型目录与内存级账号身份，返回是否检测到同端点下的真实切号
    @discardableResult
    func applyUserStatusIdentityAndCatalog(from data: Data) -> (mergedCount: Int, accountChanged: Bool) {
        let mergedCount = modelCatalog.mergeUserStatusJSON(data)
        lastModelSyncTime = nowProvider().timeIntervalSince1970
        guard let nextKey = QuotaResetRegressionGuard.extractAccountIdentityKey(from: data) else {
            return (mergedCount, false)
        }
        let changed = lastObservedAccountKey != nil && lastObservedAccountKey != nextKey
        lastObservedAccountKey = nextKey
        if changed {
            regressionGuard.reset()
        }
        return (mergedCount, changed)
    }

    /// 统一完成过期回补、切号感知、单调防回退修补与版本号递增写入
    func finalizeAndStoreQuotaBuckets(
        _ rawBuckets: [QuotaBucket],
        now: Date,
        bypassRegressionCheck: Bool = false
    ) async -> [QuotaBucket] {
        var workingBuckets = rawBuckets
        var userStatusData: Data?
        var accountChanged = false

        if Self.hasExpiredResetBucket(in: rawBuckets, now: now),
           let data = await performRPCCallWithRediscovery(path: Self.userStatusRPCPath, skipInitialQuotaStore: true) {
            userStatusData = data
            accountChanged = applyUserStatusIdentityAndCatalog(from: data).accountChanged
            workingBuckets = Self.reconcileExpiredQuotasWithUserStatus(
                summaryBuckets: rawBuckets,
                userStatusJSON: data,
                now: now
            )
        }

        let finalBuckets: [QuotaBucket]
        if bypassRegressionCheck {
            regressionGuard.reset()
            finalBuckets = workingBuckets
        } else {
            finalBuckets = await resolveRegressionSafeBuckets(
                workingBuckets: workingBuckets,
                userStatusData: userStatusData,
                accountChanged: accountChanged,
                now: now
            )
        }
        cachedQuotas = finalBuckets
        lastQuotaSyncTime = nowProvider().timeIntervalSince1970
        quotaRevision &+= 1
        return finalBuckets
    }
}

private extension LanguageServerQuotaClient {
    struct UserStatusQuotaCandidate {
        let fraction: Double
        let resetTime: String
        let resetDate: Date
    }

    struct PoolQuotaCandidates {
        var gemini: UserStatusQuotaCandidate?
        var thirdParty: UserStatusQuotaCandidate?
    }

    func resolveRegressionSafeBuckets(
        workingBuckets: [QuotaBucket],
        userStatusData: Data?,
        accountChanged: Bool,
        now: Date
    ) async -> [QuotaBucket] {
        guard QuotaResetRegressionGuard.hasResetTimeRegression(
            previous: cachedQuotas,
            incoming: workingBuckets,
            now: now
        ) else {
            return regressionGuard.reconcile(previous: cachedQuotas, incoming: workingBuckets, now: now)
        }

        var latestUserStatus = userStatusData
        var detectedAccountChange = accountChanged
        if latestUserStatus == nil,
           let fetched = await performRPCCallWithRediscovery(
               path: Self.userStatusRPCPath,
               skipInitialQuotaStore: true
           ) {
            latestUserStatus = fetched
            detectedAccountChange = applyUserStatusIdentityAndCatalog(from: fetched).accountChanged || detectedAccountChange
        }

        if detectedAccountChange {
            return workingBuckets
        }
        // 先用未经篡改的原始响应推进 6 分钟兜底计时器，杜绝 GetUserStatus 修补反过来清零计时器造成永久锁死
        let guarded = regressionGuard.reconcile(previous: cachedQuotas, incoming: workingBuckets, now: now)
        let heldBucketIDs = Set(regressionGuard.activeHeldBucketIDs)
        guard !heldBucketIDs.isEmpty, let latestUserStatus else {
            return guarded
        }
        return Self.patchHeldRegressed5hBucketsWithUserStatus(
            previous: cachedQuotas,
            guarded: guarded,
            heldBucketIDs: heldBucketIDs,
            userStatusJSON: latestUserStatus,
            now: now
        )
    }

    static func patchHeldRegressed5hBucketsWithUserStatus(
        previous: [QuotaBucket],
        guarded: [QuotaBucket],
        heldBucketIDs: Set<String>,
        userStatusJSON: Data,
        now: Date
    ) -> [QuotaBucket] {
        guard !previous.isEmpty, !guarded.isEmpty, !heldBucketIDs.isEmpty,
              let decoded = try? JSONDecoder().decode(QuotaUserStatusEnvelope.self, from: userStatusJSON) else {
            return guarded
        }
        let candidates = extractNewestPoolCandidates(
            from: decoded.userStatus?.cascadeModelConfigData?.clientModelConfigs ?? [],
            now: now
        )
        guard candidates.gemini != nil || candidates.thirdParty != nil else {
            return guarded
        }
        let tolerance = QuotaResetRegressionGuard.resetRegressionToleranceSec
        let previousById = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        return guarded.map { bucket in
            guard heldBucketIDs.contains(bucket.id),
                  bucket.window.lowercased() == "5h",
                  let prevBucket = previousById[bucket.id],
                  let prevReset = prevBucket.resetTime.flatMap({ TelemetryCopyFormatter.parseISO8601Date($0) }),
                  prevReset > now,
                  prevReset.timeIntervalSince(now) <= QuotaResetRegressionGuard.maxReasonable5hHorizonSec,
                  let candidate = matchedPoolCandidate(for: bucket, candidates: candidates),
                  candidate.resetDate.timeIntervalSince1970 >= (prevReset.timeIntervalSince1970 - tolerance) else {
                return bucket
            }
            return makeUpdatedBucket(bucket, from: candidate)
        }
    }

    static func extractNewestPoolCandidates(
        from configs: [QuotaClientModelConfigItem],
        now: Date
    ) -> PoolQuotaCandidates {
        var result = PoolQuotaCandidates()
        for item in configs {
            guard let label = item.label?.lowercased(),
                  let quotaInfo = item.quotaInfo,
                  let fraction = quotaInfo.remainingFraction,
                  let rawReset = quotaInfo.resetTime?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawReset.isEmpty,
                  let resetDate = TelemetryCopyFormatter.parseISO8601Date(rawReset) else {
                continue
            }
            let horizonSec = resetDate.timeIntervalSince(now)
            guard horizonSec > 0,
                  horizonSec <= QuotaResetRegressionGuard.maxReasonable5hHorizonSec else {
                continue
            }
            let candidate = UserStatusQuotaCandidate(
                fraction: fraction,
                resetTime: rawReset,
                resetDate: resetDate
            )
            if label.contains("gemini") {
                if result.gemini.map({ candidate.resetDate > $0.resetDate }) ?? true {
                    result.gemini = candidate
                }
            } else if label.contains("claude") || label.contains("gpt")
                        || label.contains("opus") || label.contains("sonnet") {
                if result.thirdParty.map({ candidate.resetDate > $0.resetDate }) ?? true {
                    result.thirdParty = candidate
                }
            }
        }
        return result
    }

    static func reconcileSingleBucket(
        _ bucket: QuotaBucket,
        candidates: PoolQuotaCandidates,
        now: Date
    ) -> QuotaBucket {
        guard bucket.window.lowercased() == "5h" else { return bucket }
        let oldResetDate = bucket.resetTime.flatMap { TelemetryCopyFormatter.parseISO8601Date($0) }
        if let oldResetDate, oldResetDate > now {
            return bucket
        }

        let matchedCandidate = matchedPoolCandidate(for: bucket, candidates: candidates)
        guard let matchedCandidate, matchedCandidate.resetDate > now else {
            return bucket
        }
        if let oldResetDate, matchedCandidate.resetDate <= oldResetDate {
            return bucket
        }
        return makeUpdatedBucket(bucket, from: matchedCandidate)
    }

    static func patchSingleRegressed5hBucket(
        _ bucket: QuotaBucket,
        previousById: [String: QuotaBucket],
        candidates: PoolQuotaCandidates,
        now: Date
    ) -> QuotaBucket {
        let tolerance = QuotaResetRegressionGuard.resetRegressionToleranceSec
        guard bucket.window.lowercased() == "5h",
              let prevBucket = previousById[bucket.id],
              let prevResetDate = prevBucket.resetTime.flatMap({ TelemetryCopyFormatter.parseISO8601Date($0) }),
              prevResetDate > now,
              prevResetDate.timeIntervalSince(now) <= QuotaResetRegressionGuard.maxReasonable5hHorizonSec,
              let incomingResetDate = bucket.resetTime.flatMap({ TelemetryCopyFormatter.parseISO8601Date($0) }),
              incomingResetDate.timeIntervalSince1970 < (prevResetDate.timeIntervalSince1970 - tolerance),
              let candidate = matchedPoolCandidate(for: bucket, candidates: candidates),
              candidate.resetDate.timeIntervalSince1970 >= (prevResetDate.timeIntervalSince1970 - tolerance) else {
            return bucket
        }
        return makeUpdatedBucket(bucket, from: candidate)
    }

    static func makeUpdatedBucket(_ bucket: QuotaBucket, from candidate: UserStatusQuotaCandidate) -> QuotaBucket {
        let pct = ProtobufWireDecoder.roundTo1(candidate.fraction * 100.0)
        let exactPct = ProtobufWireDecoder.roundTo2(candidate.fraction * 100.0)
        return QuotaBucket(
            id: bucket.id,
            group: bucket.group,
            window: bucket.window,
            remainingPct: pct,
            exactRemainingPct: exactPct,
            resetTime: candidate.resetTime
        )
    }

    static func matchedPoolCandidate(
        for bucket: QuotaBucket,
        candidates: PoolQuotaCandidates
    ) -> UserStatusQuotaCandidate? {
        let groupLower = bucket.group.lowercased()
        let idLower = bucket.id.lowercased()
        if groupLower.contains("gemini") || idLower.contains("gemini") {
            return candidates.gemini
        }
        if groupLower.contains("claude") || groupLower.contains("gpt") || idLower.contains("3p") {
            return candidates.thirdParty
        }
        return nil
    }
}

private struct QuotaUserStatusEnvelope: Decodable {
    let userStatus: QuotaUserStatusBody?
}

private struct QuotaUserStatusBody: Decodable {
    let cascadeModelConfigData: QuotaCascadeModelConfigData?
}

private struct QuotaCascadeModelConfigData: Decodable {
    let clientModelConfigs: [QuotaClientModelConfigItem]?
}

private struct QuotaClientModelConfigItem: Decodable {
    let label: String?
    let quotaInfo: QuotaModelInfoItem?
}

private struct QuotaModelInfoItem: Decodable {
    let remainingFraction: Double?
    let resetTime: String?
}
