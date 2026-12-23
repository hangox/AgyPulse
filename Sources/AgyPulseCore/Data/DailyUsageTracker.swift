import Foundation
import os

/// 全本机 Antigravity 会话今日消耗与配额掉额增量追踪器（只读 SQLite + 磁盘缓存，跨零点自动重置）
public final class DailyUsageTracker: Sendable {
    public static let fullScanIntervalSec: TimeInterval = 60.0
    public static let maxScannedFiles: Int = 80
    public static let maxTrackedFiles: Int = 120
    public static let shardWriteIntervalSec: TimeInterval = 30.0
    public static let shardWriteTokenThreshold: Int = 5_000
    public static let minCalibrationDeltaEqTokens: Int = 5_000
    static let resetJumpThresholdPct: Double = 0.5
    static let minDeltaPct: Double = 0.01

    public let antigravityDir: URL
    public let modelCatalog: ModelCatalog
    public let cacheFileURL: URL
    let nowProvider: @Sendable () -> Date
    let calendar: Calendar
    let stateLock: OSAllocatedUnfairLock<DailyUsageMemoryState>

    public init(
        antigravityDir: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity"),
        modelCatalog: ModelCatalog = .shared,
        cacheFileURL: URL = DailyUsageTracker.defaultCacheFileURL(),
        syncPreferences: DailyUsageSyncPreferences? = nil,
        calendar: Calendar = .current,
        nowProvider: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.antigravityDir = antigravityDir
        self.modelCatalog = modelCatalog
        self.cacheFileURL = cacheFileURL
        self.calendar = calendar
        self.nowProvider = nowProvider
        let initialToday = DailyUsageSnapshot.dayKey(for: nowProvider(), calendar: calendar)
        var loaded = Self.loadInitialState(from: cacheFileURL, expectedDateKey: initialToday)
        if let syncPreferences {
            loaded.syncPreferences = syncPreferences
        }
        self.stateLock = OSAllocatedUnfairLock(initialState: loaded)
    }

    /// 默认缓存路径：`~/Library/Application Support/AgyPulse/daily-usage-cache.json`
    public static func defaultCacheFileURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("AgyPulse/daily-usage-cache.json")
    }

    /// 零 I/O 读取当前内存中的今日消耗快照（跨自然日自动返回空快照）
    public func currentSnapshot() -> DailyUsageSnapshot {
        let todayKey = DailyUsageSnapshot.dayKey(for: nowProvider(), calendar: calendar)
        return stateLock.withLock { state in
            state.dateKey == todayKey ? state.snapshot : .empty
        }
    }

    /// 判断是否跨自然日或达到 60s 全量增量扫描间隔
    public func isFullScanStale() -> Bool {
        let now = nowProvider()
        let todayKey = DailyUsageSnapshot.dayKey(for: now, calendar: calendar)
        let nowSec = now.timeIntervalSince1970
        return stateLock.withLock { state in
            state.dateKey != todayKey
                || state.lastFullScanAtSec <= 0
                || (nowSec - state.lastFullScanAtSec) >= Self.fullScanIntervalSec
        }
    }

    /// 增量扫描今日有改动的会话数据库并刷新快照
    @discardableResult
    public func refreshFullScan(force: Bool = false) -> DailyUsageSnapshot {
        let now = nowProvider()
        let todayKey = DailyUsageSnapshot.dayKey(for: now, calendar: calendar)
        let nowSec = now.timeIntervalSince1970

        let shouldScan = stateLock.withLock { state in
            force
                || state.dateKey != todayKey
                || state.lastFullScanAtSec <= 0
                || (nowSec - state.lastFullScanAtSec) >= Self.fullScanIntervalSec
        }
        guard shouldScan else {
            return currentSnapshot()
        }

        let bounds = dayBounds(for: now)
        let candidates = listTodayCandidateDatabases(startOfDaySec: bounds.startSec)
        var working = stateLock.withLock { state -> DailyUsageMemoryState in
            if state.dateKey == todayKey { return state }
            return state.rolledOverForNewDay(todayKey)
        }

        scanLocalPastSixDaysIfNeeded(now: now, todayKey: todayKey, working: &working)

        for item in candidates {
            if let updated = scanSingleDatabaseIfChanged(
                dbPath: item.dbPath,
                existingRecord: working.fileRecords[item.conversationId],
                dayBounds: bounds,
                nowSec: nowSec
            ) {
                working.fileRecords[item.conversationId] = updated
            }
        }

        pruneTrackedFiles(in: &working)
        let syncResult = performSyncExchangeIfEnabled(
            working: working,
            dateKey: todayKey,
            nowSec: nowSec,
            forceWrite: force
        )
        working.remoteShards = syncResult.remoteShards
        working.allRemoteShards = syncResult.allRemoteShards
        working.recentDays = syncResult.recentDays
        if syncResult.didWrite {
            working.lastShardWriteAtSec = nowSec
            working.lastWrittenLocalTokens = syncResult.recentDays.first(where: { $0.dateKey == todayKey })?.totalTokens ?? 0
        }
        working.dateKey = todayKey
        working.lastFullScanAtSec = nowSec
        working.snapshot = buildSnapshot(from: working, dateKey: todayKey, updatedAtSec: nowSec)

        let finalState = working
        stateLock.withLock { $0 = finalState }
        Self.writeEnvelope(from: finalState, to: cacheFileURL)
        return finalState.snapshot
    }

    /// 针对单个活跃会话增量更新今日消耗；若跨日或无变化则按需回退全扫或返回 nil
    @discardableResult
    public func refreshSingleConversation(conversationId: String) -> DailyUsageSnapshot? {
        guard ConversationSQLiteReader.isValidConversationId(conversationId) else { return nil }
        let now = nowProvider()
        let todayKey = DailyUsageSnapshot.dayKey(for: now, calendar: calendar)
        let stateDateKey = stateLock.withLock { $0.dateKey }
        if stateDateKey != todayKey {
            return refreshFullScan(force: true)
        }

        let dbPath = antigravityDir
            .appendingPathComponent("conversations/\(conversationId).db", isDirectory: false)
            .path

        let nowSec = now.timeIntervalSince1970
        let existing = stateLock.withLock { $0.fileRecords[conversationId] }
        let bounds = dayBounds(for: now)
        guard let updatedRecord = scanSingleDatabaseIfChanged(
            dbPath: dbPath,
            existingRecord: existing,
            dayBounds: bounds,
            nowSec: nowSec
        ) else {
            return nil
        }

        let nextState = stateLock.withLock { state -> DailyUsageMemoryState? in
            guard state.dateKey == todayKey else { return nil }
            state.fileRecords[conversationId] = updatedRecord
            pruneTrackedFiles(in: &state)
            state.snapshot = buildSnapshot(from: state, dateKey: todayKey, updatedAtSec: nowSec)
            return state
        }
        guard let nextState else { return nil }
        Self.writeEnvelope(from: nextState, to: cacheFileURL)
        return syncSingleConversationResultIfNeeded(nextState: nextState, todayKey: todayKey, nowSec: nowSec)
    }

    private func syncSingleConversationResultIfNeeded(
        nextState: DailyUsageMemoryState,
        todayKey: String,
        nowSec: Double
    ) -> DailyUsageSnapshot {
        guard nextState.syncPreferences.isEnabled else { return nextState.snapshot }
        let syncOut = performSyncExchangeIfEnabled(working: nextState, dateKey: todayKey, nowSec: nowSec, forceWrite: false)
        let syncedState = stateLock.withLock { state -> DailyUsageMemoryState in
            state.remoteShards = syncOut.remoteShards
            state.allRemoteShards = syncOut.allRemoteShards
            state.recentDays = syncOut.recentDays
            if syncOut.didWrite {
                state.lastShardWriteAtSec = nowSec
                state.lastWrittenLocalTokens = syncOut.recentDays.first(where: { $0.dateKey == todayKey })?.totalTokens ?? 0
            }
            state.snapshot = buildSnapshot(from: state, dateKey: todayKey, updatedAtSec: nowSec)
            return state
        }
        Self.writeEnvelope(from: syncedState, to: cacheFileURL)
        return syncedState.snapshot
    }

    /// 记录当前配额读数以累计今日各组 5h / 周额度真实掉额、识别周重置并在线校准汇率
    @discardableResult
    public func recordQuotas(_ quotas: [QuotaBucket]) -> DailyUsageSnapshot? {
        guard !quotas.isEmpty else { return nil }
        let now = nowProvider()
        let todayKey = DailyUsageSnapshot.dayKey(for: now, calendar: calendar)
        let nowSec = now.timeIntervalSince1970

        let updatedState = stateLock.withLock { state -> DailyUsageMemoryState? in
            if state.dateKey != todayKey {
                state = state.rolledOverForNewDay(todayKey)
            }
            guard state.sampledQuotas != quotas || nowSec >= state.quotaRecheckSec else { return nil }
            state.sampledQuotas = quotas
            state.quotaRecheckSec = quotas.compactMap { bucket in
                bucket.resetTime.flatMap { TelemetryCopyFormatter.parseISO8601Date($0) }
                    .map { $0.timeIntervalSince1970 + 60 }
            }.filter { $0 > nowSec }.min() ?? .infinity
            let changed = applyQuotaSamples(quotas, state: &state, nowSec: nowSec)
            guard changed else { return nil }
            state.snapshot = buildSnapshot(from: state, dateKey: todayKey, updatedAtSec: nowSec)
            return state
        }
        guard let updatedState else { return nil }
        Self.writeEnvelope(from: updatedState, to: cacheFileURL)
        return updatedState.snapshot
    }
}

private extension DailyUsageTracker {
    static func loadInitialState(from url: URL, expectedDateKey: String) -> DailyUsageMemoryState {
        guard let data = try? Data(contentsOf: url),
              let envelope = try? JSONDecoder().decode(DailyUsageDiskEnvelope.self, from: data) else {
            return DailyUsageMemoryState(dateKey: expectedDateKey)
        }
        let rebuiltProfile = envelope.burnRateObservations.isEmpty
            ? envelope.burnRateProfile
            : QuotaBurnRateEstimator.buildProfile(
                observations: envelope.burnRateObservations,
                nowSec: envelope.burnRateProfile.updatedAtSec > 0 ? envelope.burnRateProfile.updatedAtSec : Date().timeIntervalSince1970
            )
        if envelope.dateKey == expectedDateKey {
            return DailyUsageMemoryState(
                dateKey: envelope.dateKey,
                lastFullScanAtSec: envelope.lastFullScanAtSec,
                historyScannedDateKey: envelope.historyScannedDateKey,
                fileRecords: envelope.fileRecords,
                localPastDaysByDate: envelope.localPastDaysByDate,
                localPastEpochHours: envelope.localPastEpochHours,
                quotaDropByGroup: envelope.quotaDropByGroup,
                quotaHistoryByGroup: envelope.quotaHistoryByGroup,
                burnRateObservations: envelope.burnRateObservations,
                burnRateProfile: rebuiltProfile,
                calibrationAnchors: envelope.calibrationAnchors,
                recentDays: envelope.recentDays,
                snapshot: envelope.snapshot
            )
        }
        let archivedHistory = DailyUsageMemoryState.archivedQuotaHistory(
            merging: envelope.quotaDropByGroup,
            dateKey: envelope.dateKey,
            into: envelope.quotaHistoryByGroup,
            updatedAtSec: max(envelope.lastFullScanAtSec, envelope.snapshot.updatedAtSec)
        )
        return DailyUsageMemoryState(
            dateKey: expectedDateKey,
            quotaHistoryByGroup: archivedHistory,
            burnRateObservations: envelope.burnRateObservations,
            burnRateProfile: rebuiltProfile,
            recentDays: envelope.recentDays
        )
    }

    static func writeEnvelope(from state: DailyUsageMemoryState, to url: URL) {
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let envelope = DailyUsageDiskEnvelope(
            version: 4,
            dateKey: state.dateKey,
            lastFullScanAtSec: state.lastFullScanAtSec,
            historyScannedDateKey: state.historyScannedDateKey,
            fileRecords: state.fileRecords,
            localPastDaysByDate: state.localPastDaysByDate,
            localPastEpochHours: state.localPastEpochHours,
            quotaDropByGroup: state.quotaDropByGroup,
            quotaHistoryByGroup: state.quotaHistoryByGroup,
            burnRateObservations: state.burnRateObservations,
            burnRateProfile: state.burnRateProfile,
            calibrationAnchors: state.calibrationAnchors,
            recentDays: state.recentDays,
            snapshot: state.snapshot
        )
        guard let data = try? JSONEncoder().encode(envelope) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
