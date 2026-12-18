import Foundation

extension ComposerStatusBarDrawerEvaluator {
    private struct CycleWindowBounds {
        let resetDate: Date?
        let cycleStart: Date
        let effectiveEnd: Date
        let remainingSec: TimeInterval
        let elapsedSec: TimeInterval
    }

    private struct CycleDayQueryContext {
        let groupPrefix: String
        let dailyUsage: DailyUsageSnapshot
        let metricsPolicy: any HostMetricsPolicy
        let calendar: Calendar
    }

    static func attachWeeklyCycle(
        to column: ComposerStatusBarDrawerQuotaColumn,
        bucket: QuotaBucket?,
        groupPrefix: String,
        dailyUsage: DailyUsageSnapshot,
        metricsPolicy: any HostMetricsPolicy = AntigravityMetricsPolicy.shared,
        now: Date
    ) -> ComposerStatusBarDrawerQuotaColumn {
        let cycle = buildWeeklyCycleBreakdown(
            bucket: bucket,
            groupPrefix: groupPrefix,
            dailyUsage: dailyUsage,
            resetCountdownText: column.resetCountdownText,
            metricsPolicy: metricsPolicy,
            now: now
        )
        return ComposerStatusBarDrawerQuotaColumn(
            title: column.title,
            hasData: column.hasData,
            isLoading: column.isLoading,
            remainingPct: column.remainingPct,
            percentText: column.percentText,
            resetCountdownText: column.resetCountdownText,
            tone: column.tone,
            dailyDropText: column.dailyDropText,
            trailingNoteText: column.trailingNoteText,
            weeklyCycle: cycle
        )
    }

    /// 评估当前 7 天周配额周期每日实测掉额与日均消耗节奏（纯真实口径，不靠 Token 估算补全）
    static func buildWeeklyCycleBreakdown(
        bucket: QuotaBucket?,
        groupPrefix: String,
        dailyUsage: DailyUsageSnapshot,
        resetCountdownText: String,
        metricsPolicy: any HostMetricsPolicy = AntigravityMetricsPolicy.shared,
        now: Date
    ) -> WeeklyQuotaCycleBreakdown? {
        guard let bucket else { return nil }
        let calendar = Calendar.current
        let clampedRemaining = max(0.0, min(100.0, bucket.remainingPct))
        let usedPct = ProtobufWireDecoder.roundTo1(max(0.0, 100.0 - clampedRemaining))
        let bounds = resolveCycleWindow(resetTimeISO: bucket.resetTime, now: now, calendar: calendar)
        let query = CycleDayQueryContext(
            groupPrefix: groupPrefix,
            dailyUsage: dailyUsage,
            metricsPolicy: metricsPolicy,
            calendar: calendar
        )
        let days = buildCycleDayItems(bounds: bounds, query: query, now: now)

        let recordedSum = days.compactMap(\.droppedPct).reduce(0.0, +)
        let diff = usedPct - recordedSum
        let untrackedPct: Double? = diff >= 0.5 ? ProtobufWireDecoder.roundTo1(diff) : nil
        let elapsedDays = max(1.0, bounds.elapsedSec / 86400.0)
        let remainingDaysRaw = max(0.0, bounds.remainingSec / 86400.0)
        let remainingDailyBudget: Double? = remainingDaysRaw >= 0.25
            ? ProtobufWireDecoder.roundTo1(clampedRemaining / remainingDaysRaw)
            : nil
        let groupDisplayName = metricsPolicy.quotaGroupDisplayName(forGroupPrefix: groupPrefix, bucket: bucket)

        return WeeklyQuotaCycleBreakdown(
            groupDisplayName: groupDisplayName,
            usedPct: usedPct,
            remainingPct: ProtobufWireDecoder.roundTo1(clampedRemaining),
            resetCountdownText: resetCountdownText,
            days: days,
            dailyAverageUsedPct: ProtobufWireDecoder.roundTo1(usedPct / elapsedDays),
            remainingDays: ProtobufWireDecoder.roundTo1(remainingDaysRaw),
            remainingDailyBudgetPct: remainingDailyBudget,
            untrackedPct: untrackedPct,
            isMultiDeviceSynced: dailyUsage.deviceBreakdowns.count > 1
        )
    }

    private static func resolveCycleWindow(
        resetTimeISO: String?,
        now: Date,
        calendar: Calendar
    ) -> CycleWindowBounds {
        let trimmed = resetTimeISO?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty,
           let resetDate = TelemetryCopyFormatter.parseISO8601Date(trimmed),
           resetDate.timeIntervalSince(now) > -3600.0 {
            let cycleStart = resetDate.addingTimeInterval(-7.0 * 86400.0)
            // 减 1 秒防止恰好整点 00:00 重置时在自然日列表中多出无关第 8 天
            let effectiveEnd = resetDate.addingTimeInterval(-1.0)
            let remainingSec = max(0.0, resetDate.timeIntervalSince(now))
            let elapsedSec = max(3600.0, now.timeIntervalSince(cycleStart))
            return CycleWindowBounds(
                resetDate: resetDate,
                cycleStart: cycleStart,
                effectiveEnd: max(cycleStart, effectiveEnd),
                remainingSec: remainingSec,
                elapsedSec: elapsedSec
            )
        }

        let fallbackStart = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now))
            ?? now.addingTimeInterval(-6.0 * 86400.0)
        return CycleWindowBounds(
            resetDate: nil,
            cycleStart: fallbackStart,
            effectiveEnd: now,
            remainingSec: 0,
            elapsedSec: 7.0 * 86400.0
        )
    }

    private static func buildCycleDayItems(
        bounds: CycleWindowBounds,
        query: CycleDayQueryContext,
        now: Date
    ) -> [WeeklyQuotaCycleDayItem] {
        let calendar = query.calendar
        let startDay = calendar.startOfDay(for: bounds.cycleStart)
        let endDay = calendar.startOfDay(for: bounds.effectiveEnd)
        let todayStart = calendar.startOfDay(for: now)
        let todayKey = DailyUsageSnapshot.dayKey(for: now, calendar: calendar)
        let resolver = query.metricsPolicy.normalizedQuotaGroupKey(from:)
        let historyList = query.dailyUsage.quotaHistory(forGroupPrefix: query.groupPrefix, groupKeyResolver: resolver)
        let historyByDate = Dictionary(uniqueKeysWithValues: historyList.map { ($0.dateKey, $0) })
        let todayLiveDrop = query.dailyUsage.quotaDrop(forGroupPrefix: query.groupPrefix, groupKeyResolver: resolver)

        var items: [WeeklyQuotaCycleDayItem] = []
        for offset in 0..<8 {
            guard let dayDate = calendar.date(byAdding: .day, value: offset, to: startDay),
                  dayDate <= endDay else {
                break
            }
            let key = DailyUsageSnapshot.dayKey(for: dayDate, calendar: calendar)
            let kind: WeeklyQuotaCycleDayKind = key == todayKey
                ? .today
                : (dayDate > todayStart ? .future : .past)
            let sample = resolveDaySample(
                kind: kind,
                historyEntry: historyByDate[key],
                todayLiveDrop: kind == .today ? todayLiveDrop : nil,
                cycleResetDate: bounds.resetDate
            )
            items.append(WeeklyQuotaCycleDayItem(
                dateKey: key,
                shortDateLabel: shortDateLabel(dateKey: key, isToday: kind == .today),
                kind: kind,
                droppedPct: sample.droppedPct,
                didReset: sample.didReset
            ))
        }
        return items
    }

    private static func resolveDaySample(
        kind: WeeklyQuotaCycleDayKind,
        historyEntry: DailyQuotaHistoryEntry?,
        todayLiveDrop: DailyQuotaDropRecord?,
        cycleResetDate: Date?
    ) -> (droppedPct: Double?, didReset: Bool) {
        guard kind != .future else { return (nil, false) }
        if let entry = historyEntry {
            if !entry.didReset,
               let cycleResetDate,
               let entryResetRaw = entry.cycleResetISO,
               let entryResetDate = TelemetryCopyFormatter.parseISO8601Date(entryResetRaw),
               cycleResetDate.timeIntervalSince(entryResetDate) > 3600.0 {
                return (nil, false)
            }
            let rawPct = entry.didReset ? entry.droppedAfterResetPct : entry.droppedWeeklyPct
            return (ProtobufWireDecoder.roundTo1(max(0.0, rawPct)), entry.didReset)
        }
        if let live = todayLiveDrop,
           live.lastRemainingWeeklyPct != nil || live.droppedWeeklyPct > 0 || live.weeklyResetCountToday > 0 {
            let didReset = live.weeklyResetCountToday > 0
            let rawPct = didReset ? live.droppedWeeklyAfterResetPct : live.droppedWeeklyPct
            return (ProtobufWireDecoder.roundTo1(max(0.0, rawPct)), didReset)
        }
        return (nil, false)
    }

    private static func shortDateLabel(dateKey: String, isToday: Bool) -> String {
        if isToday {
            return L10n.tr("今", en: "Now")
        }
        let parts = dateKey.split(separator: "-")
        guard parts.count == 3 else { return dateKey }
        return "\(parts[1])/\(parts[2])"
    }
}
