import Foundation

extension DailyUsageSnapshot {
    /// 返回截至当前小时的最近 `limit` 个小时窗口（用于第 4 列 6 根迷你消耗柱）
    public func recentSparkBuckets(limit: Int = 6, currentHour: Int) -> [DailyUsageHourlyBucket] {
        guard limit > 0, !hourlyBuckets.isEmpty else { return [] }
        let clampedHour = min(23, max(0, currentHour))
        let byHour = Dictionary(uniqueKeysWithValues: hourlyBuckets.map { ($0.hour, $0) })
        let startHour = max(0, clampedHour - limit + 1)
        let windowRange = startHour...clampedHour
        let windowBuckets = windowRange.map { hour in
            byHour[hour] ?? DailyUsageHourlyBucket(hour: hour, totalTokens: 0, netTokens: 0, stepCount: 0)
        }
        if windowBuckets.contains(where: { $0.totalTokens > 0 }) {
            return windowBuckets
        }
        let activeSorted = hourlyBuckets
            .filter { $0.totalTokens > 0 }
            .sorted { $0.hour < $1.hour }
        return Array(activeSorted.suffix(limit))
    }

    /// 计算当前 7 天周配额周期起点至今的累计总 Token（优先按小时桶精确裁剪，缺小时桶时回退按天汇总）
    public func cycleTotalTokens(
        weeklyResetISO: String?,
        now: Date,
        calendar: Calendar = .current
    ) -> Int? {
        guard let raw = weeklyResetISO?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let resetDate = TelemetryCopyFormatter.parseISO8601Date(raw) else {
            return nil
        }
        let cycleStartSec = resetDate.timeIntervalSince1970 - 7.0 * 86400.0
        guard cycleStartSec < now.timeIntervalSince1970 else { return nil }

        if !recentEpochHours.isEmpty {
            let startEpochHour = Int(floor(cycleStartSec / 3600.0))
            let sum = recentEpochHours
                .filter { $0.epochHour >= startEpochHour }
                .reduce(0) { $0 + max(0, $1.totalTokens) }
            return sum
        }
        if !recentDays.isEmpty {
            let startDayKey = Self.dayKey(for: Date(timeIntervalSince1970: cycleStartSec), calendar: calendar)
            return recentDays
                .filter { $0.dateKey >= startDayKey }
                .reduce(0) { $0 + max(0, $1.totalTokens) }
        }
        return nil
    }
}
