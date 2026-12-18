import Foundation
import os

/// Codex 本地今日与近 7 日增量消耗统计器（按 rollout 文件偏移量增量续读，支持跨午夜会话）
public final class CodexDailyUsageTracker: @unchecked Sendable {
    static let readChunkSize = CodexJSONLLineScanner.defaultChunkSize
    static let maxEventLineBytes = 65_536
    static let refreshThrottleSec: TimeInterval = 20.0
    static let maxCachedFiles = 120
    static let tokenUsageMarker = Data("\"token_usage_record\"".utf8)
    static let rateLimitsMarker = Data("\"rate_limits\"".utf8)

    struct DayAccumulator: Codable, Sendable {
        var inputTokens: Int = 0
        var cachedTokens: Int = 0
        var outputTokens: Int = 0
        var thinkingTokens: Int = 0
        var candidateTokens: Int = 0
        var stepCount: Int = 0
    }

    struct HourlyAccumulator: Codable, Sendable {
        var totalTokens: Int = 0
        var netTokens: Int = 0
        var stepCount: Int = 0
    }

    struct ModelAccumulator: Codable, Sendable {
        var label: String
        var inputTokens: Int = 0
        var cachedTokens: Int = 0
        var outputTokens: Int = 0
        var stepCount: Int = 0
    }

    struct WeeklyQuotaDayState: Sendable {
        var didReset: Bool = false
        var droppedBeforeResetPct: Double = 0
        var droppedAfterResetPct: Double = 0
        var droppedTotalPct: Double = 0
        var cycleResetISO: String?
        var lastRemainingPct: Double?
    }

    struct QuotaSample: Codable, Sendable {
        let timestampSec: Double
        let dayKey: String
        let remainingPct: Double
        let resetISO: String?
    }

    struct CachedRolloutUsage: Codable, Sendable {
        let rolloutPath: String
        var inode: UInt64
        var nextByteOffset: UInt64
        var lastStepSec: Double?
        var lastStepContextTokens: Int = 0
        var byDay: [String: DayAccumulator] = [:]
        var byEpochHour: [Int: HourlyAccumulator] = [:]
        var todayKeyForDetails: String = ""
        var todayByHour: [Int: HourlyAccumulator] = [:]
        var todayByModel: [String: ModelAccumulator] = [:]
        var cacheTTLObservationsByModel: [Int: [CacheTTLObservation]] = [:]
        var weeklyQuotaSamples: [QuotaSample] = []

        mutating func rollOverToNewDay(window: ScanWindowContext) {
            todayKeyForDetails = window.todayKey
            todayByHour.removeAll()
            todayByModel.removeAll()
            byDay = byDay.filter { window.validDaySet.contains($0.key) }
            byEpochHour = byEpochHour.filter { $0.key >= window.cutoffEpochHour }
            weeklyQuotaSamples = weeklyQuotaSamples.filter { window.validDaySet.contains($0.dayKey) }
            let cutoffSec = Double(window.cutoffEpochHour) * 3600.0
            var trimmedTTL: [Int: [CacheTTLObservation]] = [:]
            for (modelId, list) in cacheTTLObservationsByModel {
                let kept = list.filter { $0.observedAtSec >= cutoffSec }
                if !kept.isEmpty {
                    trimmedTTL[modelId] = kept
                }
            }
            cacheTTLObservationsByModel = trimmedTTL
        }
    }

    struct ScanWindowContext {
        let todayKey: String
        let todayStartSec: Double
        let recentDayKeys: [String]
        let validDaySet: Set<String>
        let cutoffEpochHour: Int
        let calendar: Calendar
    }

    struct TrackerState {
        var cachedByPath: [String: CachedRolloutUsage] = [:]
        var latestSnapshot: DailyUsageSnapshot = .empty
        var latestCacheTTLProfile: CacheTTLProfileSnapshot = .empty
        var lastRefreshAtSec: Double = 0
        var lastObservedDateKey: String = ""
        var quotaDropByGroup: [String: DailyQuotaDropRecord] = [:]
    }

    let stateReader: CodexStateSQLiteReader
    let modelCatalog: CodexModelsCatalogReader
    public let cacheFileURL: URL?
    let lock: OSAllocatedUnfairLock<TrackerState>

    public init(
        stateReader: CodexStateSQLiteReader,
        modelCatalog: CodexModelsCatalogReader,
        cacheFileURL: URL? = nil
    ) {
        self.stateReader = stateReader
        self.modelCatalog = modelCatalog
        let resolvedCacheURL = cacheFileURL ?? Self.defaultCacheFileURL(for: stateReader.codexDir)
        self.cacheFileURL = resolvedCacheURL
        self.lock = OSAllocatedUnfairLock(initialState: Self.loadInitialState(from: resolvedCacheURL))
    }

    /// 返回当前已缓存的今日消耗快照（零磁盘 I/O，跨自然日自动清零今日统计并保留历史）
    public func currentSnapshot(now: Date = Date()) -> DailyUsageSnapshot {
        let todayKey = DailyUsageSnapshot.dayKey(for: now)
        return lock.withLock { state in
            Self.projectSnapshotForNewDay(state.latestSnapshot, newDateKey: todayKey)
        }
    }

    /// 零磁盘 I/O 判断是否需要执行后台增量扫描
    public func needsRefresh(force: Bool = false, now: Date = Date()) -> Bool {
        if force { return true }
        let nowSec = now.timeIntervalSince1970
        let todayKey = DailyUsageSnapshot.dayKey(for: now)
        return readValidCachedSnapshot(todayKey: todayKey, nowSec: nowSec) == nil
    }

    /// 返回当前拟合的 Codex 专属动态缓存过期阈值画像（零磁盘 I/O）
    public func currentCacheTTLProfile() -> CacheTTLProfileSnapshot {
        lock.withLock { $0.latestCacheTTLProfile }
    }

    /// 观测最新配额余量，更新今日实测掉额账本（按自然日自动重置）
    public func recordQuotaObservation(_ quotas: [QuotaBucket], now: Date = Date()) {
        guard !quotas.isEmpty else { return }
        let todayKey = DailyUsageSnapshot.dayKey(for: now)
        lock.withLock { state in
            if state.lastObservedDateKey != todayKey {
                state.lastObservedDateKey = todayKey
                state.quotaDropByGroup.removeAll()
            }
            for bucket in quotas {
                applyQuotaBucketObservation(bucket, into: &state.quotaDropByGroup)
            }
            if state.latestSnapshot.dateKey == todayKey {
                state.latestSnapshot.quotaDropByGroup = state.quotaDropByGroup
            }
        }
    }

    /// 按节流或强制执行增量扫描，刷新今日与近 7 日消耗汇总
    @discardableResult
    public func refreshIfNeeded(force: Bool = false, now: Date = Date()) -> DailyUsageSnapshot {
        let nowSec = now.timeIntervalSince1970
        let todayKey = DailyUsageSnapshot.dayKey(for: now)
        if !force, let cached = readValidCachedSnapshot(todayKey: todayKey, nowSec: nowSec) {
            return cached
        }

        let scanWindow = makeScanWindowContext(now: now, todayKey: todayKey)
        let sevenDaysStartSec = Double(scanWindow.cutoffEpochHour) * 3600.0
        let threads = stateReader.fetchThreadsUpdatedSince(epochSec: sevenDaysStartSec - 3600)

        var localCache = snapshotAndRollDateCache(todayKey: todayKey)
        let prevCount = localCache.count
        let scanResult = updateCacheEntries(
            for: threads,
            window: scanWindow,
            cache: &localCache
        )
        let activePaths = scanResult.activePaths
        if localCache.count > Self.maxCachedFiles {
            localCache = localCache.filter { activePaths.contains($0.key) }
        }

        let quotaDrops = lock.withLock { $0.quotaDropByGroup }
        let entries = activePaths.compactMap { localCache[$0] }
        let (snapshot, cacheTTLProfile) = assembleSnapshotAndCacheProfile(
            entries: entries,
            window: scanWindow,
            quotaDropByGroup: quotaDrops,
            nowSec: nowSec
        )
        commitAndPersistSnapshot(
            updatedCache: localCache,
            prevCount: prevCount,
            didMutate: scanResult.didMutate,
            quotaDrops: quotaDrops,
            snapshot: snapshot,
            cacheTTLProfile: cacheTTLProfile,
            todayKey: todayKey,
            nowSec: nowSec
        )
        return snapshot
    }
}

extension CodexDailyUsageTracker {
    func readValidCachedSnapshot(todayKey: String, nowSec: Double) -> DailyUsageSnapshot? {
        lock.withLock { state in
            guard state.latestSnapshot.dateKey == todayKey,
                  state.lastRefreshAtSec > 0,
                  (nowSec - state.lastRefreshAtSec) < Self.refreshThrottleSec else {
                return nil
            }
            return state.latestSnapshot
        }
    }

    func snapshotAndRollDateCache(todayKey: String) -> [String: CachedRolloutUsage] {
        lock.withLock { state in
            if state.lastObservedDateKey != todayKey {
                state.lastObservedDateKey = todayKey
                state.quotaDropByGroup.removeAll()
            }
            return state.cachedByPath
        }
    }

    func makeScanWindowContext(now: Date, todayKey: String) -> ScanWindowContext {
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: now)
        let sevenDaysStart = calendar.date(byAdding: .day, value: -6, to: todayStart)
            ?? todayStart.addingTimeInterval(-6 * 86_400)
        let recentDayKeys = (0 ..< 7).compactMap { offset -> String? in
            calendar.date(byAdding: .day, value: offset, to: sevenDaysStart).map {
                DailyUsageSnapshot.dayKey(for: $0, calendar: calendar)
            }
        }
        return ScanWindowContext(
            todayKey: todayKey,
            todayStartSec: todayStart.timeIntervalSince1970,
            recentDayKeys: recentDayKeys,
            validDaySet: Set(recentDayKeys),
            cutoffEpochHour: Int(floor(sevenDaysStart.timeIntervalSince1970 / 3600.0)),
            calendar: calendar
        )
    }

    func updateCacheEntries(
        for threads: [CodexThreadRecord],
        window: ScanWindowContext,
        cache: inout [String: CachedRolloutUsage]
    ) -> (activePaths: Set<String>, didMutate: Bool) {
        var activePaths: Set<String> = []
        var didMutate = false
        for thread in threads {
            let path = thread.rolloutPath
            guard !path.isEmpty, activePaths.insert(path).inserted,
                  let stamp = SQLiteDatabaseHelper.fileStamp(atPath: path),
                  stamp.size > 0 else {
                continue
            }
            let fileSize = UInt64(stamp.size)
            var (entry, entryMutated) = resolveEntryForThread(
                path: path,
                stamp: stamp,
                fileSize: fileSize,
                window: window,
                existing: cache[path]
            )
            if entryMutated { didMutate = true }
            if fileSize > entry.nextByteOffset {
                let prevOffset = entry.nextByteOffset
                scanRolloutIncremental(path: path, fileSize: fileSize, window: window, into: &entry)
                if entry.nextByteOffset != prevOffset {
                    didMutate = true
                }
            }
            cache[path] = entry
        }
        return (activePaths, didMutate)
    }

    func resolveEntryForThread(
        path: String,
        stamp: FileStamp,
        fileSize: UInt64,
        window: ScanWindowContext,
        existing: CachedRolloutUsage?
    ) -> (entry: CachedRolloutUsage, didMutate: Bool) {
        guard var entry = existing,
              entry.inode == stamp.inode,
              fileSize >= entry.nextByteOffset else {
            let fresh = CachedRolloutUsage(
                rolloutPath: path,
                inode: stamp.inode,
                nextByteOffset: 0,
                todayKeyForDetails: window.todayKey
            )
            return (fresh, true)
        }
        if entry.todayKeyForDetails != window.todayKey {
            if (entry.lastStepSec ?? 0) < window.todayStartSec {
                entry.rollOverToNewDay(window: window)
                return (entry, true)
            }
            let fresh = CachedRolloutUsage(
                rolloutPath: path,
                inode: stamp.inode,
                nextByteOffset: 0,
                todayKeyForDetails: window.todayKey
            )
            return (fresh, true)
        }
        return (entry, false)
    }

    func applyQuotaBucketObservation(
        _ bucket: QuotaBucket,
        into quotaDropByGroup: inout [String: DailyQuotaDropRecord]
    ) {
        let groupKey = CodexMetricsPolicy.shared.normalizedQuotaGroupKey(from: bucket.group)
        var record = quotaDropByGroup[groupKey] ?? DailyQuotaDropRecord(groupKey: groupKey)
        let windowLower = bucket.window.lowercased()
        let pct = max(0.0, min(100.0, bucket.exactRemainingPct))
        if windowLower == "5h" {
            applyDropUpdate(
                currentPct: pct, currentReset: bucket.resetTime,
                lastPct: &record.lastRemaining5hPct, lastReset: &record.lastReset5h,
                dropped: &record.dropped5hPct
            )
        } else if windowLower == "weekly" || windowLower == "week" {
            applyWeeklyDropUpdate(currentPct: pct, currentReset: bucket.resetTime, into: &record)
        }
        quotaDropByGroup[groupKey] = record
    }

    func applyWeeklyDropUpdate(
        currentPct: Double,
        currentReset: String?,
        into record: inout DailyQuotaDropRecord
    ) {
        if isNewResetWindow(previous: record.lastResetWeekly, current: currentReset),
           record.lastRemainingWeeklyPct != nil {
            record.weeklyResetCountToday += 1
            record.droppedWeeklyBeforeResetPct = record.droppedWeeklyPct
            record.droppedWeeklyAfterResetPct = 0
            record.lastRemainingWeeklyPct = currentPct
            record.lastResetWeekly = currentReset
            return
        }
        if let prev = record.lastRemainingWeeklyPct, currentPct < prev - 0.001 {
            let delta = prev - currentPct
            record.droppedWeeklyPct = ProtobufWireDecoder.roundTo2(record.droppedWeeklyPct + delta)
            if record.weeklyResetCountToday > 0 {
                record.droppedWeeklyAfterResetPct = ProtobufWireDecoder.roundTo2(
                    record.droppedWeeklyAfterResetPct + delta
                )
            }
        }
        record.lastRemainingWeeklyPct = currentPct
        if let reset = currentReset {
            record.lastResetWeekly = reset
        }
    }

    func applyDropUpdate(
        currentPct: Double,
        currentReset: String?,
        lastPct: inout Double?,
        lastReset: inout String?,
        dropped: inout Double
    ) {
        if isNewResetWindow(previous: lastReset, current: currentReset) {
            lastPct = currentPct
            lastReset = currentReset
            return
        }
        if let prev = lastPct, currentPct < prev - 0.001 {
            dropped = ProtobufWireDecoder.roundTo2(dropped + (prev - currentPct))
        }
        lastPct = currentPct
        if let currentReset { lastReset = currentReset }
    }

    func isNewResetWindow(previous: String?, current: String?) -> Bool {
        guard let previous, let current, previous != current,
              let prevDate = TelemetryCopyFormatter.parseISO8601Date(previous),
              let curDate = TelemetryCopyFormatter.parseISO8601Date(current) else {
            return false
        }
        return curDate.timeIntervalSince(prevDate) > 600.0
    }
}
