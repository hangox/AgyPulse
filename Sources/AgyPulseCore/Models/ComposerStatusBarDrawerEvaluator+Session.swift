import Foundation

extension ComposerStatusBarDrawerEvaluator {
    /// 计算本会话（含衍生子会话）在今日全机消耗中的占比（跨天老会话若累计超过今日总量则隐藏占比避免误导）
    static func computeSessionSharePct(snapshot: TelemetrySnapshot) -> Double? {
        let daily = snapshot.dailyUsage
        let effective = snapshot.effectiveSessionUsage
        guard effective.totalStepCount > 0,
              daily.totalTokens > 0,
              effective.totalTokens > 0,
              effective.totalTokens <= daily.totalTokens else {
            return nil
        }
        return min(100.0, Double(effective.totalTokens) * 100.0 / Double(daily.totalTokens))
    }

    /// 估算本会话对应的周额度消耗百分比与校准样本数（供 Session 与 Today 共享）
    static func estimateSessionWeeklyCalibration(
        snapshot: TelemetrySnapshot,
        groupPrefix: String,
        metricsPolicy: any HostMetricsPolicy
    ) -> (estText: String?, sampleCount: Int) {
        let groupKey = metricsPolicy.normalizedQuotaGroupKey(from: groupPrefix)
        let mergedSummary = snapshot.effectiveSessionUsage.mergedSummaryForBurnRate(base: snapshot.stats.summary)
        let sessionEst = snapshot.dailyUsage.burnRateProfile.estimateWeeklyPct(
            summary: mergedSummary,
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
        let effective = snapshot.effectiveSessionUsage
        let totalTokens = effective.totalTokens
        guard effective.totalStepCount > 0, totalTokens > 0 else {
            return makeEmptySessionColumn(isSessionLoading: snapshot.loadingState.isSessionLoading)
        }

        let netTokens = effective.totalNetTokens
        let stepCount = effective.totalStepCount
        let sparkValues = stats.trendSteps.suffix(6).map { step in
            Double(max(0, step.inputTokens) + max(0, step.cachedTokens) + max(0, step.outputTokens))
        }
        let calibration = Self.estimateSessionWeeklyCalibration(
            snapshot: snapshot,
            groupPrefix: groupPrefix,
            metricsPolicy: metricsPolicy
        )
        var copy = sessionBadgeAndSubtitle(for: effective, stepCount: stepCount)
        if snapshot.loadingState.isSessionTreeLoading {
            copy.subtitle += L10n.tr(" · 汇总子会话…", en: " · Syncing sub…")
        }

        return ComposerStatusBarDrawerSessionColumn(
            hasData: true,
            columnTitle: L10n.tr("本会话", en: "Session"),
            totalTokens: totalTokens,
            inputTokens: effective.totalInputTokens,
            cachedTokens: effective.totalCachedTokens,
            outputTokens: effective.totalOutputTokens,
            thinkingTokens: effective.totalThinkingTokens,
            candidateTokens: effective.totalCandidateTokens,
            netTokens: netTokens,
            stepCount: stepCount,
            totalDurationSec: effective.totalDurationSec,
            totalTokensText: TelemetryCopyFormatter.formatCompactVolumeTokens(totalTokens),
            metaBadgeText: copy.badge,
            subtitleText: copy.subtitle,
            netTokensText: TelemetryCopyFormatter.formatCompactVolumeTokens(netTokens),
            cacheHitText: String(format: "%.1f%%", effective.effectiveCacheHitRate),
            sessionSharePct: Self.computeSessionSharePct(snapshot: snapshot),
            recentStepSparkValues: sparkValues,
            estimatedSessionWeeklyPctText: calibration.estText,
            calibrationSampleCount: calibration.sampleCount,
            mainTotalTokens: effective.mainTotalTokens,
            mainStepCount: effective.mainStepCount,
            derivedTotalTokens: effective.derivedTotalTokens,
            derivedStepCount: effective.derivedStepCount,
            derivedChildren: effective.derivedChildren
        )
    }

    private static func sessionBadgeAndSubtitle(
        for effective: SessionEffectiveUsage,
        stepCount: Int
    ) -> (badge: String, subtitle: String) {
        if effective.hasDerivedChildren {
            let mainText = TelemetryCopyFormatter.formatCompactVolumeTokens(effective.mainTotalTokens)
            let derivedText = TelemetryCopyFormatter.formatCompactVolumeTokens(effective.derivedTotalTokens)
            return (
                L10n.tr("主+\(effective.derivedChildCount)子", en: "1+\(effective.derivedChildCount) sub"),
                L10n.tr("主 \(mainText) · 衍生 \(derivedText)", en: "Main \(mainText) · Sub \(derivedText)")
            )
        }
        let inText = TelemetryCopyFormatter.formatCompactVolumeTokens(effective.totalInputTokens)
        let outText = TelemetryCopyFormatter.formatCompactVolumeTokens(effective.totalOutputTokens)
        return (
            L10n.tr("\(stepCount)步", en: "\(stepCount) stp"),
            L10n.tr("净入 \(inText) · 输出 \(outText)", en: "In \(inText) · Out \(outText)")
        )
    }

    private static func makeEmptySessionColumn(isSessionLoading: Bool) -> ComposerStatusBarDrawerSessionColumn {
        let subtitle = isSessionLoading
            ? L10n.tr("正在读取会话…", en: "Loading session…")
            : L10n.tr("等待会话记录", en: "No usage yet")
        return ComposerStatusBarDrawerSessionColumn(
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
            subtitleText: subtitle,
            netTokensText: "0",
            cacheHitText: "0.0%",
            sessionSharePct: nil,
            recentStepSparkValues: []
        )
    }
}
