import Foundation

/// 配额汇率校准锚点：记录某配额组上一次有效观测时的累计等效 Token 基准
struct QuotaCalibrationAnchor: Codable, Equatable {
    var dateKey: String
    var lastWeeklyPct: Double?
    var lastResetWeekly: String?
    var totalEquivalentTokens: Int
    var byModelEquivalentTokens: [Int: Int]
}

struct DailyUsageSyncExchangeResult {
    let remoteShards: [DailyUsageDeviceShard]
    let allRemoteShards: [DailyUsageDeviceShard]
    let recentDays: [DailyUsageDayBrief]
    let didWrite: Bool
}

struct BurnRateSampleContext {
    let groupKey: String
    let deltaWeeklyPct: Double
    let didResetCycle: Bool
    let record: DailyQuotaDropRecord
    let nowSec: Double
}

extension DailyUsageTracker {
    /// 更新多机同步配置；关闭同步时清空内存远端分片，开启时保留以便立即合并
    public func updateSyncPreferences(_ preferences: DailyUsageSyncPreferences) {
        stateLock.withLock { state in
            state.syncPreferences = preferences
            if !preferences.isEnabled {
                state.remoteShards = []
            }
        }
    }

    /// 立即执行一次本地增量扫描 +（若开启）iCloud Drive 单文件写入与远端设备聚合
    @discardableResult
    public func syncNow() -> DailyUsageSnapshot {
        refreshFullScan(force: true)
    }

    /// 锁外执行设备分片写盘与远端设备分片读取（每个设备固定只写 1 个 `<deviceId>.json`）
    func performSyncExchangeIfEnabled(
        working: DailyUsageMemoryState,
        dateKey: String,
        nowSec: Double,
        forceWrite: Bool
    ) -> DailyUsageSyncExchangeResult {
        let prefs = working.syncPreferences
        guard prefs.isEnabled else {
            return DailyUsageSyncExchangeResult(
                remoteShards: [],
                allRemoteShards: [],
                recentDays: working.recentDays,
                didWrite: false
            )
        }

        let dirURL = prefs.resolvedSyncDirectoryURL()
        let localConvs = localActiveConversationMap(from: working.fileRecords)
        let localTotalTokens = Self.sumLocalTokens(localConvs)
        let todayBrief = Self.makeTodayBrief(dateKey: dateKey, totalTokens: localTotalTokens, conversations: localConvs)
        let updatedRecentDays = buildLocalRecentSevenDaysForShard(
            working: working,
            localToday: todayBrief,
            now: Date(timeIntervalSince1970: nowSec)
        )
        let shouldWrite = Self.shouldWriteShard(
            forceWrite: forceWrite,
            working: working,
            localTotalTokens: localTotalTokens,
            nowSec: nowSec
        )

        if shouldWrite {
            Self.writeLocalShard(
                working: working,
                dateKey: dateKey,
                nowSec: nowSec,
                conversations: localConvs,
                recentDays: updatedRecentDays
            )
        }

        let allRemote = DailyUsageSyncEngine.loadAllRemoteShards(
            in: dirURL,
            excludingDeviceId: prefs.deviceId
        )
        return DailyUsageSyncExchangeResult(
            remoteShards: allRemote.filter { $0.dateKey == dateKey },
            allRemoteShards: allRemote,
            recentDays: updatedRecentDays,
            didWrite: shouldWrite
        )
    }

    private static func sumLocalTokens(_ conversations: [String: DailyUsageSessionAccumulator]) -> Int {
        conversations.values.reduce(0) { $0 + $1.inputTokens + $1.cachedTokens + $1.outputTokens }
    }

    private static func writeLocalShard(
        working: DailyUsageMemoryState,
        dateKey: String,
        nowSec: Double,
        conversations: [String: DailyUsageSessionAccumulator],
        recentDays: [DailyUsageDayBrief]
    ) {
        let prefs = working.syncPreferences
        let localQuotaHistory = DailyUsageMemoryState.archivedQuotaHistory(
            merging: working.quotaDropByGroup,
            dateKey: dateKey,
            into: working.quotaHistoryByGroup,
            updatedAtSec: nowSec
        )
        let shard = DailyUsageDeviceShard(
            deviceId: prefs.deviceId,
            deviceName: prefs.effectiveDeviceDisplayName,
            dateKey: dateKey,
            updatedAtSec: nowSec,
            conversations: conversations,
            recentDays: recentDays,
            quotaHistoryByGroup: localQuotaHistory
        )
        DailyUsageSyncEngine.writeShardAtomically(shard, to: prefs.resolvedSyncDirectoryURL())
    }

    private static func makeTodayBrief(
        dateKey: String,
        totalTokens: Int,
        conversations: [String: DailyUsageSessionAccumulator]
    ) -> DailyUsageDayBrief {
        let totals = conversations.values.reduce(into: DailyUsageSessionAccumulator()) { $0.merge($1) }
        return DailyUsageDayBrief(
            dateKey: dateKey,
            totalTokens: totalTokens,
            inputTokens: totals.inputTokens,
            cachedTokens: totals.cachedTokens,
            outputTokens: totals.outputTokens,
            thinkingTokens: totals.thinkingTokens,
            candidateTokens: totals.candidateTokens,
            stepCount: totals.stepCount,
            conversationCount: conversations.count
        )
    }

    private static func shouldWriteShard(
        forceWrite: Bool,
        working: DailyUsageMemoryState,
        localTotalTokens: Int,
        nowSec: Double
    ) -> Bool {
        let elapsed = nowSec - working.lastShardWriteAtSec
        let tokenDelta = abs(localTotalTokens - working.lastWrittenLocalTokens)
        return forceWrite
            || working.lastShardWriteAtSec <= 0
            || elapsed >= Self.shardWriteIntervalSec
            || tokenDelta >= Self.shardWriteTokenThreshold
    }

    func localActiveConversationMap(
        from fileRecords: [String: DailyUsageTrackedFileRecord]
    ) -> [String: DailyUsageSessionAccumulator] {
        var map: [String: DailyUsageSessionAccumulator] = [:]
        for (convId, record) in fileRecords {
            var sum = record.committed
            sum.merge(record.transient)
            if sum.stepCount > 0 {
                map[convId] = sum
            }
        }
        return map
    }
}

// MARK: - 周重置精准拆解与动态配额汇率校准

extension DailyUsageTracker {
    func updateWeeklyWindowDrop(
        currPct: Double,
        currReset: String?,
        record: inout DailyQuotaDropRecord,
        nowSec: Double
    ) -> (deltaWeeklyPct: Double, didResetCycle: Bool) {
        guard let prevPct = record.lastRemainingWeeklyPct else {
            record.lastRemainingWeeklyPct = currPct
            record.lastResetWeekly = currReset
            return (0, false)
        }

        if isConfirmedWeeklyCycleReset(
            prevPct: prevPct,
            currPct: currPct,
            prevReset: record.lastResetWeekly,
            currReset: currReset,
            nowSec: nowSec
        ) {
            let prevActive = record.weeklyResetCountToday > 0
                ? record.droppedWeeklyAfterResetPct
                : record.droppedWeeklyPct
            record.droppedWeeklyBeforeResetPct = ProtobufWireDecoder.roundTo2(
                record.droppedWeeklyBeforeResetPct + prevActive
            )
            let postResetDrop = max(0.0, 100.0 - currPct)
            record.droppedWeeklyAfterResetPct = ProtobufWireDecoder.roundTo2(postResetDrop)
            record.droppedWeeklyPct = ProtobufWireDecoder.roundTo2(
                record.droppedWeeklyBeforeResetPct + record.droppedWeeklyAfterResetPct
            )
            record.weeklyResetCountToday += 1
            record.lastRemainingWeeklyPct = currPct
            record.lastResetWeekly = currReset
            return (0, true)
        }

        if currPct > prevPct + Self.resetJumpThresholdPct {
            record.lastRemainingWeeklyPct = currPct
            record.lastResetWeekly = currReset
            return (0, false)
        }

        let delta = prevPct - currPct
        if delta >= Self.minDeltaPct {
            record.droppedWeeklyPct = ProtobufWireDecoder.roundTo2(record.droppedWeeklyPct + delta)
            record.droppedWeeklyAfterResetPct = ProtobufWireDecoder.roundTo2(
                record.droppedWeeklyAfterResetPct + delta
            )
            record.lastRemainingWeeklyPct = currPct
            record.lastResetWeekly = currReset
            return (delta, false)
        }
        if record.lastResetWeekly != currReset {
            record.lastResetWeekly = currReset
        }
        return (0, false)
    }

    private func isConfirmedWeeklyCycleReset(
        prevPct: Double,
        currPct: Double,
        prevReset: String?,
        currReset: String?,
        nowSec: Double
    ) -> Bool {
        if let prevDate = parsedResetDate(prevReset) {
            if let nextDate = parsedResetDate(currReset) {
                if nextDate.timeIntervalSince(prevDate) > 3600.0 {
                    return true
                }
            }
            if nowSec > prevDate.timeIntervalSince1970 + 60.0 && currPct >= prevPct {
                return true
            }
            return false
        }
        return currPct > prevPct + Self.resetJumpThresholdPct && currPct >= 90.0
    }

    private func parsedResetDate(_ raw: String?) -> Date? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return TelemetryCopyFormatter.parseISO8601Date(trimmed)
    }

    /// 结合同时间窗全设备等效 Token 变化，在线学习并刷新动态配额汇率画像
    func recordBurnRateSampleIfNeeded(
        context: BurnRateSampleContext,
        state: inout DailyUsageMemoryState
    ) {
        let merged = mergeAllActiveConversations(state: state)
        let curEqTotal = QuotaBurnRateEstimator.equivalentTokens(
            input: merged.inputTokens,
            cached: merged.cachedTokens,
            output: merged.outputTokens
        )
        let curByModel = merged.byModel.mapValues {
            QuotaBurnRateEstimator.equivalentTokens(input: $0.inputTokens, cached: $0.cachedTokens, output: $0.outputTokens)
        }

        defer {
            state.calibrationAnchors[context.groupKey] = QuotaCalibrationAnchor(
                dateKey: state.dateKey,
                lastWeeklyPct: context.record.lastRemainingWeeklyPct,
                lastResetWeekly: context.record.lastResetWeekly,
                totalEquivalentTokens: curEqTotal,
                byModelEquivalentTokens: curByModel
            )
        }

        guard !context.didResetCycle, context.deltaWeeklyPct >= 0.10,
              let prevAnchor = state.calibrationAnchors[context.groupKey],
              prevAnchor.dateKey == state.dateKey else {
            return
        }

        let deltaEq = curEqTotal - prevAnchor.totalEquivalentTokens
        guard deltaEq >= Self.minCalibrationDeltaEqTokens else { return }

        let activeModels = curByModel.compactMap { modelId, curVal -> Int? in
            (curVal - (prevAnchor.byModelEquivalentTokens[modelId] ?? 0)) > 0 ? modelId : nil
        }
        let obs = QuotaBurnRateObservation(
            observedAtSec: context.nowSec,
            groupKey: context.groupKey,
            modelId: activeModels.count == 1 ? activeModels.first : nil,
            deltaWeeklyPct: context.deltaWeeklyPct,
            deltaEquivalentTokens: deltaEq
        )
        let rate = obs.pctPerMillionEqTokens
        guard rate >= QuotaBurnRateEstimator.minValidRatePctPerM,
              rate <= QuotaBurnRateEstimator.maxValidRatePctPerM else {
            return
        }

        state.burnRateObservations.append(obs)
        if state.burnRateObservations.count > QuotaBurnRateEstimator.maxStoredObservations {
            state.burnRateObservations.removeFirst(
                state.burnRateObservations.count - QuotaBurnRateEstimator.maxStoredObservations
            )
        }
        state.burnRateProfile = QuotaBurnRateEstimator.buildProfile(
            observations: state.burnRateObservations,
            nowSec: context.nowSec
        )
    }

    private func mergeAllActiveConversations(state: DailyUsageMemoryState) -> DailyUsageSessionAccumulator {
        let localConvs = localActiveConversationMap(from: state.fileRecords)
        return DailyUsageSyncEngine.mergeConversations(
            local: localConvs,
            remoteShards: state.syncPreferences.isEnabled ? state.remoteShards : [],
            localDeviceId: state.syncPreferences.deviceId,
            localDeviceName: state.syncPreferences.effectiveDeviceDisplayName
        ).merged
    }
}
