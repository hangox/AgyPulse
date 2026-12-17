import Foundation

extension ComposerStatusBarDrawerEvaluator {
    struct WeeklyDailyDropCopy {
        let columnText: String?
        let detailText: String?
    }

    static func formatWeeklyDailyDropCopy(record: DailyQuotaDropRecord?) -> WeeklyDailyDropCopy {
        guard let record else { return WeeklyDailyDropCopy(columnText: nil, detailText: nil) }
        if record.weeklyResetCountToday <= 0 {
            guard record.droppedWeeklyPct >= 0.05 else {
                return WeeklyDailyDropCopy(columnText: nil, detailText: nil)
            }
            let fmt = String(format: "%.1f", record.droppedWeeklyPct)
            return WeeklyDailyDropCopy(
                columnText: L10n.tr("今日 -\(fmt)%", en: "Today -\(fmt)%"),
                detailText: nil
            )
        }

        let before = record.droppedWeeklyBeforeResetPct
        let after = record.droppedWeeklyAfterResetPct
        let beforeStr = String(format: "%.1f", before)
        let afterStr = String(format: "%.1f", after)
        let totalStr = String(format: "%.1f", record.droppedWeeklyPct)

        if before >= 0.05, after >= 0.05 {
            return WeeklyDailyDropCopy(
                columnText: L10n.tr(
                    "今 -\(totalStr)% (前\(beforeStr)·现\(afterStr))",
                    en: "-\(totalStr)% (pre \(beforeStr)·now \(afterStr))"
                ),
                detailText: L10n.tr(
                    "重置前 -\(beforeStr)% · 本期 -\(afterStr)%",
                    en: "Pre-reset -\(beforeStr)% · Current -\(afterStr)%"
                )
            )
        }
        if before >= 0.05 {
            return WeeklyDailyDropCopy(
                columnText: L10n.tr("重置前 -\(beforeStr)% · 现0%", en: "Pre-reset -\(beforeStr)% · now 0%"),
                detailText: L10n.tr("重置前 -\(beforeStr)% · 本期 0.0%", en: "Pre-reset -\(beforeStr)% · Current 0.0%")
            )
        }
        if after >= 0.05 {
            return WeeklyDailyDropCopy(
                columnText: L10n.tr("重置后 -\(afterStr)%", en: "Post-reset -\(afterStr)%"),
                detailText: L10n.tr("重置前 0.0% · 本期 -\(afterStr)%", en: "Pre-reset 0.0% · Current -\(afterStr)%")
            )
        }
        return WeeklyDailyDropCopy(columnText: nil, detailText: nil)
    }

    private struct TodaySharedMetrics {
        let weeklyDropCopy: WeeklyDailyDropCopy
        let estText: String?
        let sampleCount: Int
        let recentDays: [DailyUsageDayBrief]
        let sevenDaysTotal: Int
        let cycleTokensText: String?
    }

    static func buildTodayColumn(
        snapshot: TelemetrySnapshot,
        groupPrefix: String,
        weeklyResetISO: String?,
        weeklyDropCopy: WeeklyDailyDropCopy,
        metricsPolicy: any HostMetricsPolicy = AntigravityMetricsPolicy.shared,
        now: Date
    ) -> ComposerStatusBarDrawerTodayColumn {
        let daily = snapshot.dailyUsage
        let groupKey = metricsPolicy.normalizedQuotaGroupKey(from: groupPrefix)
        let sessionEst = daily.burnRateProfile.estimateWeeklyPct(
            summary: snapshot.stats.summary,
            modelId: snapshot.stats.summary.latestStepModelId,
            groupKey: groupKey
        )
        let estText: String? = (sessionEst != nil && (sessionEst?.pct ?? 0) >= 0.05)
            ? String(format: "~%.1f%%", sessionEst?.pct ?? 0)
            : nil
        let sampleCount = sessionEst?.estimate.sampleCount ?? 0
        let recentDays = daily.recentDays
        let sevenDaysTotal = recentDays.reduce(0) { $0 + max(0, $1.totalTokens) }
        let cycleTotal = daily.cycleTotalTokens(weeklyResetISO: weeklyResetISO, now: now)
        let shared = TodaySharedMetrics(
            weeklyDropCopy: weeklyDropCopy,
            estText: estText,
            sampleCount: sampleCount,
            recentDays: recentDays,
            sevenDaysTotal: sevenDaysTotal,
            cycleTokensText: cycleTotal.map { TelemetryCopyFormatter.formatCompactTokens($0) }
        )

        if daily.hasData {
            return makePopulatedTodayColumn(snapshot: snapshot, shared: shared, now: now)
        }
        if let yesterday = daily.yesterdayBrief {
            return makeYesterdayFallbackColumn(yesterday: yesterday, daily: daily, shared: shared)
        }
        return makeEmptyTodayColumn(shared: shared, devices: daily.deviceBreakdowns)
    }

    private static func makePopulatedTodayColumn(
        snapshot: TelemetrySnapshot,
        shared: TodaySharedMetrics,
        now: Date
    ) -> ComposerStatusBarDrawerTodayColumn {
        let daily = snapshot.dailyUsage
        let inText = TelemetryCopyFormatter.formatCompactTokens(daily.inputTokens)
        let outText = TelemetryCopyFormatter.formatCompactTokens(daily.outputTokens)
        let sessionTotal = snapshot.stats.summary.sumInput
            + snapshot.stats.summary.sumCached
            + snapshot.stats.summary.sumOutput
        let sharePct: Double? = (snapshot.stats.totalSteps > 0 && daily.totalTokens > 0 && sessionTotal > 0)
            ? min(100.0, Double(sessionTotal) * 100.0 / Double(daily.totalTokens))
            : nil
        let currentHour = Calendar.current.component(.hour, from: now)
        let metaBadge: String = daily.deviceBreakdowns.count > 1
            ? L10n.tr(
                "\(daily.deviceBreakdowns.count)台 · \(daily.conversationCount)会话",
                en: "\(daily.deviceBreakdowns.count)d · \(daily.conversationCount) sess"
            )
            : L10n.tr(
                "\(daily.conversationCount)会话 · \(daily.stepCount)步",
                en: "\(daily.conversationCount)s · \(daily.stepCount) stp"
            )
        let sparkValues = daily.recentSparkBuckets(limit: 6, currentHour: currentHour)
            .map { Double(max(0, $0.totalTokens)) }

        return ComposerStatusBarDrawerTodayColumn(
            hasData: true,
            columnTitle: L10n.tr("今日消耗", en: "Today"),
            isShowingYesterdayFallback: false,
            totalTokens: daily.totalTokens, inputTokens: daily.inputTokens,
            cachedTokens: daily.cachedTokens, outputTokens: daily.outputTokens,
            thinkingTokens: daily.thinkingTokens, candidateTokens: daily.candidateTokens,
            stepCount: daily.stepCount, conversationCount: daily.conversationCount,
            totalTokensText: TelemetryCopyFormatter.formatCompactTokens(daily.totalTokens),
            metaBadgeText: metaBadge,
            subtitleText: L10n.tr("净入 \(inText) · 输出 \(outText)", en: "In \(inText) · Out \(outText)"),
            cacheHitText: String(format: "%.1f%%", daily.cacheHitRate),
            sessionSharePct: sharePct,
            hourlySparkValues: sparkValues,
            modelBreakdowns: Array(daily.modelBreakdowns.prefix(3)),
            deviceBreakdowns: daily.deviceBreakdowns,
            quotaDailyDropWeeklyText: shared.weeklyDropCopy.columnText,
            weeklyResetDetailText: shared.weeklyDropCopy.detailText,
            estimatedSessionWeeklyPctText: shared.estText,
            calibrationSampleCount: shared.sampleCount,
            recentDays: shared.recentDays,
            recentSevenDaysTotalTokens: shared.sevenDaysTotal,
            currentCycleTokensText: shared.cycleTokensText
        )
    }

    private static func makeYesterdayFallbackColumn(
        yesterday: DailyUsageDayBrief,
        daily: DailyUsageSnapshot,
        shared: TodaySharedMetrics
    ) -> ComposerStatusBarDrawerTodayColumn {
        let inText = TelemetryCopyFormatter.formatCompactTokens(yesterday.inputTokens)
        let outText = TelemetryCopyFormatter.formatCompactTokens(yesterday.outputTokens)
        let cacheDenom = yesterday.inputTokens + yesterday.cachedTokens
        let cacheHit = cacheDenom > 0 ? (Double(yesterday.cachedTokens) * 100.0 / Double(cacheDenom)) : 0
        let sparkValues = shared.recentDays.suffix(6).map { Double(max(0, $0.totalTokens)) }

        return ComposerStatusBarDrawerTodayColumn(
            hasData: false,
            columnTitle: L10n.tr("昨日消耗", en: "Yesterday"),
            isShowingYesterdayFallback: true,
            totalTokens: yesterday.totalTokens, inputTokens: yesterday.inputTokens,
            cachedTokens: yesterday.cachedTokens, outputTokens: yesterday.outputTokens,
            thinkingTokens: yesterday.thinkingTokens, candidateTokens: yesterday.candidateTokens,
            stepCount: yesterday.stepCount, conversationCount: yesterday.conversationCount,
            totalTokensText: TelemetryCopyFormatter.formatCompactTokens(yesterday.totalTokens),
            metaBadgeText: L10n.tr("今日暂无", en: "0 today"),
            subtitleText: L10n.tr("净入 \(inText) · 输出 \(outText)", en: "In \(inText) · Out \(outText)"),
            cacheHitText: String(format: "%.1f%%", cacheHit),
            sessionSharePct: nil,
            hourlySparkValues: sparkValues,
            modelBreakdowns: [],
            deviceBreakdowns: daily.deviceBreakdowns,
            quotaDailyDropWeeklyText: shared.weeklyDropCopy.columnText,
            weeklyResetDetailText: shared.weeklyDropCopy.detailText,
            estimatedSessionWeeklyPctText: shared.estText,
            calibrationSampleCount: shared.sampleCount,
            recentDays: shared.recentDays,
            recentSevenDaysTotalTokens: shared.sevenDaysTotal,
            currentCycleTokensText: shared.cycleTokensText
        )
    }

    private static func makeEmptyTodayColumn(
        shared: TodaySharedMetrics,
        devices: [DailyUsageDeviceBreakdown]
    ) -> ComposerStatusBarDrawerTodayColumn {
        ComposerStatusBarDrawerTodayColumn(
            hasData: false,
            columnTitle: L10n.tr("今日消耗", en: "Today"),
            isShowingYesterdayFallback: false,
            totalTokens: 0, inputTokens: 0, cachedTokens: 0, outputTokens: 0,
            thinkingTokens: 0, candidateTokens: 0, stepCount: 0, conversationCount: 0,
            totalTokensText: "-", metaBadgeText: "-",
            subtitleText: L10n.tr("等待今日记录", en: "No usage yet"), cacheHitText: "-",
            sessionSharePct: nil, hourlySparkValues: [], modelBreakdowns: [],
            deviceBreakdowns: devices,
            quotaDailyDropWeeklyText: shared.weeklyDropCopy.columnText,
            weeklyResetDetailText: shared.weeklyDropCopy.detailText,
            estimatedSessionWeeklyPctText: shared.estText,
            calibrationSampleCount: shared.sampleCount,
            recentDays: shared.recentDays,
            recentSevenDaysTotalTokens: shared.sevenDaysTotal,
            currentCycleTokensText: shared.cycleTokensText
        )
    }
}
