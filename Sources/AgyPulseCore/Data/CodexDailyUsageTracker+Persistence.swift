import Foundation

/// CodexDailyUsageTracker 的磁盘持久化缓存与跨日快照投影扩展
extension CodexDailyUsageTracker {
    struct CodexDailyUsageDiskEnvelope: Codable {
        let version: Int
        let dateKey: String
        let lastRefreshAtSec: Double
        let cachedByPath: [String: CachedRolloutUsage]
        let quotaDropByGroup: [String: DailyQuotaDropRecord]
        let latestSnapshot: DailyUsageSnapshot
        let latestCacheTTLProfile: CacheTTLProfileSnapshot
    }

    static let diskCacheSchemaVersion = 1

    /// 仅当指向真实 `~/.codex` 目录时返回默认磁盘缓存路径，避免单测临时目录污染本机应用数据
    static func defaultCacheFileURL(for codexDir: URL) -> URL? {
        let defaultCodexDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex")
            .resolvingSymlinksInPath()
            .standardizedFileURL
        let targetDir = codexDir.resolvingSymlinksInPath().standardizedFileURL
        guard targetDir == defaultCodexDir else {
            return nil
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("AgyPulse/codex-daily-usage-cache.json")
    }

    /// 启动时从磁盘恢复最近 7 日增量扫描偏移量与快照（跨自然日自动清空昨日「今日消耗」并保留历史）
    static func loadInitialState(from url: URL?, now: Date = Date()) -> TrackerState {
        let todayKey = DailyUsageSnapshot.dayKey(for: now)
        guard let url,
              let data = try? Data(contentsOf: url),
              let envelope = try? JSONDecoder().decode(CodexDailyUsageDiskEnvelope.self, from: data),
              envelope.version == diskCacheSchemaVersion else {
            return TrackerState()
        }

        if envelope.dateKey == todayKey {
            return TrackerState(
                cachedByPath: envelope.cachedByPath,
                latestSnapshot: envelope.latestSnapshot,
                latestCacheTTLProfile: envelope.latestCacheTTLProfile,
                lastRefreshAtSec: envelope.lastRefreshAtSec,
                lastObservedDateKey: envelope.dateKey,
                quotaDropByGroup: envelope.quotaDropByGroup
            )
        }

        let projected = projectSnapshotForNewDay(envelope.latestSnapshot, newDateKey: todayKey)
        return TrackerState(
            cachedByPath: envelope.cachedByPath,
            latestSnapshot: projected,
            latestCacheTTLProfile: envelope.latestCacheTTLProfile,
            lastRefreshAtSec: 0,
            lastObservedDateKey: todayKey,
            quotaDropByGroup: [:]
        )
    }

    /// 将昨日快照平滑投影到新自然日（零重扫前先清零今日统计，保留近 7 日历史与周配额曲线）
    static func projectSnapshotForNewDay(_ previous: DailyUsageSnapshot, newDateKey: String) -> DailyUsageSnapshot {
        guard !previous.dateKey.isEmpty else { return .empty }
        if previous.dateKey == newDateKey { return previous }
        return DailyUsageSnapshot(
            dateKey: newDateKey,
            totalTokens: 0,
            inputTokens: 0,
            cachedTokens: 0,
            outputTokens: 0,
            thinkingTokens: 0,
            candidateTokens: 0,
            stepCount: 0,
            conversationCount: 0,
            modelBreakdowns: [],
            hourlyBuckets: [],
            quotaDropByGroup: [:],
            deviceBreakdowns: [],
            burnRateProfile: .empty,
            recentDays: previous.recentDays,
            recentEpochHours: previous.recentEpochHours,
            quotaHistoryByGroup: previous.quotaHistoryByGroup,
            updatedAtSec: previous.updatedAtSec
        )
    }

    // swiftlint:disable:next function_parameter_count
    func commitAndPersistSnapshot(
        updatedCache: [String: CachedRolloutUsage],
        prevCount: Int,
        didMutate: Bool,
        quotaDrops: [String: DailyQuotaDropRecord],
        snapshot: DailyUsageSnapshot,
        cacheTTLProfile: CacheTTLProfileSnapshot,
        todayKey: String,
        nowSec: Double
    ) {
        let prevSnapshot = lock.withLock { $0.latestSnapshot }
        let shouldPersistDisk = didMutate
            || prevCount != updatedCache.count
            || prevSnapshot.dateKey != snapshot.dateKey
            || (cacheFileURL.map { !FileManager.default.fileExists(atPath: $0.path) } ?? false)
        lock.withLock { state in
            state.cachedByPath = updatedCache
            state.latestSnapshot = snapshot
            state.latestCacheTTLProfile = cacheTTLProfile
            state.lastRefreshAtSec = nowSec
        }
        guard shouldPersistDisk else { return }
        Self.writeDiskEnvelope(
            CodexDailyUsageDiskEnvelope(
                version: Self.diskCacheSchemaVersion,
                dateKey: todayKey,
                lastRefreshAtSec: nowSec,
                cachedByPath: updatedCache,
                quotaDropByGroup: quotaDrops,
                latestSnapshot: snapshot,
                latestCacheTTLProfile: cacheTTLProfile
            ),
            to: cacheFileURL
        )
    }

    static func writeDiskEnvelope(_ envelope: CodexDailyUsageDiskEnvelope, to url: URL?) {
        guard let url else { return }
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(envelope) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
