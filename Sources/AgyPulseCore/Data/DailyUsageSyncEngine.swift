import Foundation
import os

/// 按设备固定的 iCloud Drive 单文件同步分片（零日期目录，10 年也只保留 N 台设备的 N 个文件）
struct DailyUsageDeviceShard: Codable, Equatable, Sendable {
    static let maxRecentDaysCount = 7

    var version: Int = 1
    var deviceId: String
    var deviceName: String
    var dateKey: String
    var updatedAtSec: Double
    var conversations: [String: DailyUsageSessionAccumulator]
    var recentDays: [DailyUsageDayBrief]
    var quotaHistoryByGroup: [String: [DailyQuotaHistoryEntry]] = [:]

    init(
        version: Int = 1,
        deviceId: String,
        deviceName: String,
        dateKey: String,
        updatedAtSec: Double,
        conversations: [String: DailyUsageSessionAccumulator],
        recentDays: [DailyUsageDayBrief],
        quotaHistoryByGroup: [String: [DailyQuotaHistoryEntry]] = [:]
    ) {
        self.version = version
        self.deviceId = deviceId
        self.deviceName = deviceName
        self.dateKey = dateKey
        self.updatedAtSec = updatedAtSec
        self.conversations = conversations
        self.recentDays = recentDays
        self.quotaHistoryByGroup = quotaHistoryByGroup
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        self.deviceId = try c.decode(String.self, forKey: .deviceId)
        self.deviceName = try c.decode(String.self, forKey: .deviceName)
        self.dateKey = try c.decode(String.self, forKey: .dateKey)
        self.updatedAtSec = try c.decode(Double.self, forKey: .updatedAtSec)
        self.conversations = try c.decodeIfPresent([String: DailyUsageSessionAccumulator].self, forKey: .conversations) ?? [:]
        self.recentDays = try c.decodeIfPresent([DailyUsageDayBrief].self, forKey: .recentDays) ?? []
        self.quotaHistoryByGroup = try c.decodeIfPresent(
            [String: [DailyQuotaHistoryEntry]].self,
            forKey: .quotaHistoryByGroup
        ) ?? [:]
    }
}

struct DailyUsageMergeOutcome {
    let merged: DailyUsageSessionAccumulator
    let activeConversationCount: Int
    let deviceBreakdowns: [DailyUsageDeviceBreakdown]
}

/// iCloud Drive 按设备单文件同步引擎与多机去重聚合器
enum DailyUsageSyncEngine {
    private struct CachedRemoteShard {
        let metadata: FastFileMetadata
        let shard: DailyUsageDeviceShard?
    }

    private struct RemoteShardCacheState {
        var entries: [String: CachedRemoteShard] = [:]
        var lruOrder: [String] = []
    }

    private static let maxCachedShardEntries = 32
    private static let remoteShardCache = OSAllocatedUnfairLock(initialState: RemoteShardCacheState())

    static func shardFileURL(in directoryURL: URL, deviceId: String) -> URL {
        let safeId = sanitizedFileToken(deviceId)
        return directoryURL.appendingPathComponent("\(safeId).json", isDirectory: false)
    }

    static func sanitizedFileToken(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let joined = String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return joined.isEmpty ? "mac-device" : String(joined.prefix(64))
    }

    static func writeShardAtomically(_ shard: DailyUsageDeviceShard, to directoryURL: URL) {
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let targetURL = shardFileURL(in: directoryURL, deviceId: shard.deviceId)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(shard) else { return }
        try? data.write(to: targetURL, options: .atomic)
    }

    static func loadAllRemoteShards(
        in directoryURL: URL,
        excludingDeviceId: String
    ) -> [DailyUsageDeviceShard] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: directoryURL.path) else {
            return []
        }

        let localFileName = shardFileURL(in: directoryURL, deviceId: excludingDeviceId).lastPathComponent
        var result: [DailyUsageDeviceShard] = []
        let decoder = JSONDecoder()

        for name in names {
            if name.hasSuffix(".icloud") {
                let placeholderURL = directoryURL.appendingPathComponent(name, isDirectory: false)
                try? fm.startDownloadingUbiquitousItem(at: placeholderURL)
                continue
            }
            guard name.hasSuffix(".json"), name != localFileName else { continue }
            let fileURL = directoryURL.appendingPathComponent(name, isDirectory: false)
            guard let shard = loadCachedRemoteShard(at: fileURL, decoder: decoder),
                  shard.deviceId != excludingDeviceId else {
                continue
            }
            result.append(shard)
        }
        return result
    }

    private static func loadCachedRemoteShard(
        at fileURL: URL,
        decoder: JSONDecoder
    ) -> DailyUsageDeviceShard? {
        let path = fileURL.path
        guard let metadata = FastFileStat.read(path: path) else {
            remoteShardCache.withLock { state in
                state.entries.removeValue(forKey: path)
                state.lruOrder.removeAll { $0 == path }
            }
            return nil
        }
        if let hit = remoteShardCache.withLock({ state -> DailyUsageDeviceShard?? in
            guard let cached = state.entries[path], cached.metadata == metadata else {
                return nil
            }
            return .some(cached.shard)
        }) {
            return hit
        }
        let decoded = (try? Data(contentsOf: fileURL)).flatMap {
            try? decoder.decode(DailyUsageDeviceShard.self, from: $0)
        }
        remoteShardCache.withLock { state in
            state.entries[path] = CachedRemoteShard(metadata: metadata, shard: decoded)
            state.lruOrder.removeAll { $0 == path }
            state.lruOrder.append(path)
            while state.lruOrder.count > maxCachedShardEntries {
                let evicted = state.lruOrder.removeFirst()
                state.entries.removeValue(forKey: evicted)
            }
        }
        return decoded
    }

    static func loadRemoteShards(
        in directoryURL: URL,
        excludingDeviceId: String,
        expectedDateKey: String
    ) -> [DailyUsageDeviceShard] {
        loadAllRemoteShards(in: directoryURL, excludingDeviceId: excludingDeviceId)
            .filter { $0.dateKey == expectedDateKey }
    }

    static func mergeRecentDays(
        existing: [DailyUsageDayBrief],
        todayBrief: DailyUsageDayBrief
    ) -> [DailyUsageDayBrief] {
        var byDate = Dictionary(uniqueKeysWithValues: existing.map { ($0.dateKey, $0) })
        if todayBrief.stepCount > 0 {
            byDate[todayBrief.dateKey] = todayBrief
        }
        let sorted = byDate.values.sorted { $0.dateKey > $1.dateKey }
        return Array(sorted.prefix(DailyUsageDeviceShard.maxRecentDaysCount))
    }

    static func mergeConversations(
        local: [String: DailyUsageSessionAccumulator],
        remoteShards: [DailyUsageDeviceShard],
        localDeviceId: String,
        localDeviceName: String
    ) -> DailyUsageMergeOutcome {
        var dedupedByConv: [String: DailyUsageSessionAccumulator] = [:]
        var breakdowns: [DailyUsageDeviceBreakdown] = []

        let localSummary = summarizeDevice(
            conversations: local,
            deviceId: localDeviceId,
            deviceName: localDeviceName,
            isCurrentDevice: true,
            dedupedByConv: &dedupedByConv
        )
        if localSummary.stepCount > 0 || !remoteShards.isEmpty {
            breakdowns.append(localSummary)
        }

        for shard in remoteShards {
            let remoteSummary = summarizeDevice(
                conversations: shard.conversations,
                deviceId: shard.deviceId,
                deviceName: shard.deviceName,
                isCurrentDevice: false,
                dedupedByConv: &dedupedByConv
            )
            if remoteSummary.stepCount > 0 {
                breakdowns.append(remoteSummary)
            }
        }

        var merged = DailyUsageSessionAccumulator()
        var activeCount = 0
        for acc in dedupedByConv.values where acc.stepCount > 0 {
            activeCount += 1
            merged.merge(acc)
        }

        breakdowns.sort { lhs, rhs in
            if lhs.totalTokens != rhs.totalTokens { return lhs.totalTokens > rhs.totalTokens }
            return lhs.isCurrentDevice && !rhs.isCurrentDevice
        }
        return DailyUsageMergeOutcome(
            merged: merged,
            activeConversationCount: activeCount,
            deviceBreakdowns: breakdowns
        )
    }

    private static func summarizeDevice(
        conversations: [String: DailyUsageSessionAccumulator],
        deviceId: String,
        deviceName: String,
        isCurrentDevice: Bool,
        dedupedByConv: inout [String: DailyUsageSessionAccumulator]
    ) -> DailyUsageDeviceBreakdown {
        var devTotals = DailyUsageSessionAccumulator()
        var convCount = 0
        for (convId, acc) in conversations where acc.stepCount > 0 {
            convCount += 1
            devTotals.merge(acc)
            if let existing = dedupedByConv[convId] {
                if acc.stepCount > existing.stepCount
                    || (acc.stepCount == existing.stepCount && accTotal(acc) > accTotal(existing)) {
                    dedupedByConv[convId] = acc
                }
            } else {
                dedupedByConv[convId] = acc
            }
        }
        let cleanName = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        return DailyUsageDeviceBreakdown(
            deviceId: deviceId,
            deviceName: cleanName.isEmpty ? deviceId : cleanName,
            isCurrentDevice: isCurrentDevice,
            totalTokens: accTotal(devTotals),
            inputTokens: devTotals.inputTokens,
            cachedTokens: devTotals.cachedTokens,
            outputTokens: devTotals.outputTokens,
            stepCount: devTotals.stepCount,
            conversationCount: convCount
        )
    }

    private static func accTotal(_ acc: DailyUsageSessionAccumulator) -> Int {
        acc.inputTokens + acc.cachedTokens + acc.outputTokens
    }
}
