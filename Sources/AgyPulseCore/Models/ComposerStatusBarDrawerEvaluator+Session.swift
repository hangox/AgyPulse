import Foundation

extension ComposerStatusBarDrawerEvaluator {
    /// 计算本会话在今日全机消耗中的占比（跨天老会话若累计超过今日总量则隐藏占比避免误导）
    static func computeSessionSharePct(snapshot: TelemetrySnapshot) -> Double? {
        let daily = snapshot.dailyUsage
        let summary = snapshot.stats.summary
        let sessionTotal = max(0, summary.sumInput) + max(0, summary.sumCached) + max(0, summary.sumOutput)
        guard snapshot.stats.totalSteps > 0,
              daily.totalTokens > 0,
              sessionTotal > 0,
              sessionTotal <= daily.totalTokens else {
            return nil
        }
        return min(100.0, Double(sessionTotal) * 100.0 / Double(daily.totalTokens))
    }

    /// 估算本会话对应的周额度消耗百分比与校准样本数（供 Session 与 Today 共享）
    static func estimateSessionWeeklyCalibration(
        snapshot: TelemetrySnapshot,
        groupPrefix: String,
        metricsPolicy: any HostMetricsPolicy
    ) -> (estText: String?, sampleCount: Int) {
        let groupKey = metricsPolicy.normalizedQuotaGroupKey(from: groupPrefix)
        let sessionEst = snapshot.dailyUsage.burnRateProfile.estimateWeeklyPct(
            summary: snapshot.stats.summary,
            modelId: snapshot.stats.summary.latestStepModelId,
            groupKey: groupKey
        )
        let estText: String? = (sessionEst != nil && (sessionEst?.pct ?? 0) >= 0.05)
            ? String(format: "~%.1f%%", sessionEst?.pct ?? 0)
            : nil
        return (estText, sessionEst?.estimate.sampleCount ?? 0)
    }

    static func buildSessionColumn(
        snapshot: TelemetrySnapshot,
        groupPrefix: String,
        metricsPolicy: any HostMetricsPolicy = AntigravityMetricsPolicy.shared
    ) -> ComposerStatusBarDrawerSessionColumn {
        let stats = snapshot.stats
        let summary = stats.summary
        let inputTokens = max(0, summary.sumInput)
        let cachedTokens = max(0, summary.sumCached)
        let outputTokens = max(0, summary.sumOutput)
        let totalTokens = inputTokens + cachedTokens + outputTokens

        guard stats.totalSteps > 0, totalTokens > 0 else {
            return makeEmptySessionColumn()
        }

        let netTokens = inputTokens + outputTokens
        let inText = TelemetryCopyFormatter.formatCompactVolumeTokens(inputTokens)
        let outText = TelemetryCopyFormatter.formatCompactVolumeTokens(outputTokens)
        let stepCount = max(stats.totalSteps, summary.stepCount)
        let sparkValues = stats.trendSteps.suffix(6).map { step in
            Double(max(0, step.inputTokens) + max(0, step.cachedTokens) + max(0, step.outputTokens))
        }
        let calibration = Self.estimateSessionWeeklyCalibration(
            snapshot: snapshot,
            groupPrefix: groupPrefix,
            metricsPolicy: metricsPolicy
        )

        return ComposerStatusBarDrawerSessionColumn(
            hasData: true,
            columnTitle: L10n.tr("本会话", en: "Session"),
            totalTokens: totalTokens,
            inputTokens: inputTokens,
            cachedTokens: cachedTokens,
            outputTokens: outputTokens,
            thinkingTokens: max(0, summary.sumThink),
            candidateTokens: max(0, summary.sumCandidate),
            netTokens: netTokens,
            stepCount: stepCount,
            totalDurationSec: max(0, summary.totalDurationSec),
            totalTokensText: TelemetryCopyFormatter.formatCompactVolumeTokens(totalTokens),
            metaBadgeText: L10n.tr("\(stepCount)步", en: "\(stepCount) stp"),
            subtitleText: L10n.tr("净入 \(inText) · 输出 \(outText)", en: "In \(inText) · Out \(outText)"),
            netTokensText: TelemetryCopyFormatter.formatCompactVolumeTokens(netTokens),
            cacheHitText: String(format: "%.1f%%", summary.cacheHitRate),
            sessionSharePct: Self.computeSessionSharePct(snapshot: snapshot),
            recentStepSparkValues: sparkValues,
            estimatedSessionWeeklyPctText: calibration.estText,
            calibrationSampleCount: calibration.sampleCount
        )
    }

    private static func makeEmptySessionColumn() -> ComposerStatusBarDrawerSessionColumn {
        ComposerStatusBarDrawerSessionColumn(
            hasData: false,
            columnTitle: L10n.tr("本会话", en: "Session"),
            totalTokens: 0,
            inputTokens: 0,
            cachedTokens: 0,
            outputTokens: 0,
            thinkingTokens: 0,
            candidateTokens: 0,
            netTokens: 0,
            stepCount: 0,
            totalDurationSec: 0,
            totalTokensText: "-",
            metaBadgeText: "-",
            subtitleText: L10n.tr("等待会话记录", en: "No usage yet"),
            netTokensText: "0",
            cacheHitText: "0.0%",
            sessionSharePct: nil,
            recentStepSparkValues: []
        )
    }
}
