import Foundation

extension ComposerStatusBarDeclarativeRenderer {
    static func expandTemplate(_ raw: String, context: RenderContext) -> String {
        let stats = context.snapshot.stats
        let summary = stats.summary
        let effectiveUsage = context.snapshot.effectiveSessionUsage
        let sessionTokensText = effectiveUsage.totalStepCount > 0
            ? TelemetryCopyFormatter.formatCompactVolumeTokens(effectiveUsage.totalTokens)
            : "-"
        let staleLabel = context.cacheFreshness?.isLikelyExpired == true
            ? L10n.tr("可能过期", en: "Stale")
            : ""
        let ttlMinutes = max(
            1,
            Int(((context.cacheFreshness?.estimate.thresholdSec ?? CacheTTLEstimator.defaultThresholdSec) / 60.0).rounded())
        )
        let replacements: [String: String] = [
            "{{model}}": context.activeModel,
            "{{preselected_model}}": context.snapshot.preselectedModelLabel ?? "-",
            "{{context_pct}}": stats.totalSteps > 0
                ? "\(Int((context.miniDisplay.contextRatio * 100.0).rounded()))%"
                : (context.snapshot.loadingState.isSessionLoading ? "…" : "0%"),
            "{{context_tokens}}": stats.totalSteps > 0 ? TelemetryCopyFormatter.formatCompactTokens(summary.latestContextTokens) : "-",
            "{{context_cap}}": TelemetryCopyFormatter.formatCompactTokens(context.miniDisplay.contextCapTokens),
            "{{compact_count}}": "\(summary.compactCount)",
            "{{compact_duration}}": summary.lastCompactDurationSec.map { TelemetryCopyFormatter.formatCompactDuration(seconds: $0) } ?? "",
            "{{cache_pct}}": "\(Int(summary.cacheHitRate.rounded()))%",
            "{{cache_stale}}": staleLabel,
            "{{cache_ttl_min}}": "\(ttlMinutes)m",
            "{{session_tokens}}": sessionTokensText,
            "{{duration}}": TelemetryCopyFormatter.formatCompactDuration(seconds: summary.totalDurationSec),
            "{{speed}}": stats.totalSteps > 0 ? "\(context.miniDisplay.primaryText) t/s" : "- t/s",
            "{{quota_5h_remaining}}": context.matchedQuotas.bucket5h.map {
                TelemetryCopyFormatter.formatQuotaPercent($0.remainingPct, showDecimals: context.showQuotaDecimals)
            } ?? "-",
            "{{quota_5h_used}}": context.matchedQuotas.bucket5h.map {
                TelemetryCopyFormatter.formatQuotaPercent(100.0 - $0.remainingPct, showDecimals: context.showQuotaDecimals)
            } ?? "-",
            "{{quota_weekly_remaining}}": context.matchedQuotas.bucketWeekly.map {
                TelemetryCopyFormatter.formatQuotaPercent($0.remainingPct, showDecimals: context.showQuotaDecimals)
            } ?? "-",
            "{{quota_weekly_used}}": context.matchedQuotas.bucketWeekly.map {
                TelemetryCopyFormatter.formatQuotaPercent(100.0 - $0.remainingPct, showDecimals: context.showQuotaDecimals)
            } ?? "-",
        ]
        var result = raw
        for (token, value) in replacements where result.contains(token) {
            result = result.replacingOccurrences(of: token, with: value)
        }
        return result
    }

    static func buildCustomTooltip(
        context: RenderContext,
        source: ComposerStatusBarRenderSource
    ) -> String {
        var text = ComposerStatusBarEvaluator.buildTooltipText(
            snapshot: context.snapshot,
            activeModel: context.activeModel,
            miniDisplay: context.miniDisplay,
            showQuotaDecimals: context.showQuotaDecimals,
            cacheFreshness: context.cacheFreshness,
            now: context.now
        )
        if case .declarativeJSON = source {
            let suffix = L10n.tr(
                "自定义样式：声明式 JSON（~/.config/agypulse/statusline.json）",
                en: "Custom style: Declarative JSON (~/.config/agypulse/statusline.json)"
            )
            text += "\n\(suffix)"
        }
        return text
    }
}
