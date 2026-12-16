import Foundation

/// 单个自然日在特定配额组上的周额度掉额历史快照（按账号全局共享口径归档，最多保留 14 天）
public struct DailyQuotaHistoryEntry: Codable, Equatable, Sendable, Identifiable {
    public static let maxRetainedDays: Int = 14

    public var id: String { "\(groupKey)-\(dateKey)" }
    public var dateKey: String
    public var groupKey: String
    public var droppedWeeklyPct: Double
    public var droppedBeforeResetPct: Double
    public var droppedAfterResetPct: Double
    public var didReset: Bool
    public var cycleResetISO: String?
    public var endRemainingPct: Double?
    public var updatedAtSec: Double

    public init(
        dateKey: String,
        groupKey: String,
        droppedWeeklyPct: Double,
        droppedBeforeResetPct: Double = 0,
        droppedAfterResetPct: Double = 0,
        didReset: Bool = false,
        cycleResetISO: String? = nil,
        endRemainingPct: Double? = nil,
        updatedAtSec: Double = 0
    ) {
        self.dateKey = dateKey
        self.groupKey = groupKey
        self.droppedWeeklyPct = droppedWeeklyPct
        self.droppedBeforeResetPct = droppedBeforeResetPct
        self.droppedAfterResetPct = droppedAfterResetPct
        self.didReset = didReset
        self.cycleResetISO = cycleResetISO
        self.endRemainingPct = endRemainingPct
        self.updatedAtSec = updatedAtSec
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.dateKey = try c.decode(String.self, forKey: .dateKey)
        self.groupKey = try c.decode(String.self, forKey: .groupKey)
        self.droppedWeeklyPct = try c.decodeIfPresent(Double.self, forKey: .droppedWeeklyPct) ?? 0
        self.droppedBeforeResetPct = try c.decodeIfPresent(Double.self, forKey: .droppedBeforeResetPct) ?? 0
        self.droppedAfterResetPct = try c.decodeIfPresent(Double.self, forKey: .droppedAfterResetPct) ?? 0
        self.didReset = try c.decodeIfPresent(Bool.self, forKey: .didReset) ?? false
        self.cycleResetISO = try c.decodeIfPresent(String.self, forKey: .cycleResetISO)
        self.endRemainingPct = try c.decodeIfPresent(Double.self, forKey: .endRemainingPct)
        self.updatedAtSec = try c.decodeIfPresent(Double.self, forKey: .updatedAtSec) ?? 0
    }

    /// 从当日实时掉额账本提取可归档记录（若当天从未采集到周配额读数则返回 nil）
    public static func from(
        record: DailyQuotaDropRecord,
        dateKey: String,
        updatedAtSec: Double
    ) -> DailyQuotaHistoryEntry? {
        guard !dateKey.isEmpty else { return nil }
        let hasSignal = record.lastRemainingWeeklyPct != nil
            || record.droppedWeeklyPct > 0
            || record.weeklyResetCountToday > 0
        guard hasSignal else { return nil }
        let didReset = record.weeklyResetCountToday > 0
        return DailyQuotaHistoryEntry(
            dateKey: dateKey,
            groupKey: record.groupKey,
            droppedWeeklyPct: max(0, record.droppedWeeklyPct),
            droppedBeforeResetPct: max(0, record.droppedWeeklyBeforeResetPct),
            droppedAfterResetPct: didReset ? max(0, record.droppedWeeklyAfterResetPct) : max(0, record.droppedWeeklyPct),
            didReset: didReset,
            cycleResetISO: record.lastResetWeekly,
            endRemainingPct: record.lastRemainingWeeklyPct,
            updatedAtSec: updatedAtSec
        )
    }
}

/// 跨天归档与多端 iCloud 分片的账号级周额度历史合并器（同日同组按 `max` 去重并自动裁剪 14 天窗口）
public enum DailyQuotaHistoryMerger {
    public static func merge(
        local: [String: [DailyQuotaHistoryEntry]],
        incoming: [String: [DailyQuotaHistoryEntry]],
        maxDays: Int = DailyQuotaHistoryEntry.maxRetainedDays
    ) -> [String: [DailyQuotaHistoryEntry]] {
        var result: [String: [String: DailyQuotaHistoryEntry]] = [:]
        ingest(local, into: &result)
        ingest(incoming, into: &result)

        let cap = max(1, maxDays)
        return result.mapValues { byDate in
            let trimmed = byDate.values
                .sorted { $0.dateKey > $1.dateKey }
                .prefix(cap)
            return Array(trimmed).sorted { $0.dateKey < $1.dateKey }
        }
    }

    private static func ingest(
        _ source: [String: [DailyQuotaHistoryEntry]],
        into map: inout [String: [String: DailyQuotaHistoryEntry]]
    ) {
        for (rawGroup, entries) in source {
            let group = rawGroup.isEmpty ? "gemini" : rawGroup
            var groupMap = map[group] ?? [:]
            for entry in entries where !entry.dateKey.isEmpty {
                let normalized = DailyQuotaHistoryEntry(
                    dateKey: entry.dateKey,
                    groupKey: group,
                    droppedWeeklyPct: entry.droppedWeeklyPct,
                    droppedBeforeResetPct: entry.droppedBeforeResetPct,
                    droppedAfterResetPct: entry.droppedAfterResetPct,
                    didReset: entry.didReset,
                    cycleResetISO: entry.cycleResetISO,
                    endRemainingPct: entry.endRemainingPct,
                    updatedAtSec: entry.updatedAtSec
                )
                if let existing = groupMap[entry.dateKey] {
                    groupMap[entry.dateKey] = combinePair(existing, normalized)
                } else {
                    groupMap[entry.dateKey] = normalized
                }
            }
            if !groupMap.isEmpty {
                map[group] = groupMap
            }
        }
    }

    private static func combinePair(
        _ lhs: DailyQuotaHistoryEntry,
        _ rhs: DailyQuotaHistoryEntry
    ) -> DailyQuotaHistoryEntry {
        let rhsIsNewer = rhs.updatedAtSec >= lhs.updatedAtSec
        let resolvedRemaining = rhsIsNewer
            ? (rhs.endRemainingPct ?? lhs.endRemainingPct)
            : (lhs.endRemainingPct ?? rhs.endRemainingPct)
        let resolvedResetISO = resolveLatestResetISO(lhs: lhs, rhs: rhs, rhsIsNewer: rhsIsNewer)
        return DailyQuotaHistoryEntry(
            dateKey: lhs.dateKey,
            groupKey: lhs.groupKey,
            droppedWeeklyPct: max(lhs.droppedWeeklyPct, rhs.droppedWeeklyPct),
            droppedBeforeResetPct: max(lhs.droppedBeforeResetPct, rhs.droppedBeforeResetPct),
            droppedAfterResetPct: max(lhs.droppedAfterResetPct, rhs.droppedAfterResetPct),
            didReset: lhs.didReset || rhs.didReset,
            cycleResetISO: resolvedResetISO,
            endRemainingPct: resolvedRemaining,
            updatedAtSec: max(lhs.updatedAtSec, rhs.updatedAtSec)
        )
    }

    private static func resolveLatestResetISO(
        lhs: DailyQuotaHistoryEntry,
        rhs: DailyQuotaHistoryEntry,
        rhsIsNewer: Bool
    ) -> String? {
        let lhsDate = lhs.cycleResetISO.flatMap { TelemetryCopyFormatter.parseISO8601Date($0) }
        let rhsDate = rhs.cycleResetISO.flatMap { TelemetryCopyFormatter.parseISO8601Date($0) }
        if let lhsDate, let rhsDate, abs(lhsDate.timeIntervalSince(rhsDate)) > 60.0 {
            return rhsDate > lhsDate ? rhs.cycleResetISO : lhs.cycleResetISO
        }
        return rhsIsNewer ? (rhs.cycleResetISO ?? lhs.cycleResetISO) : (lhs.cycleResetISO ?? rhs.cycleResetISO)
    }
}
