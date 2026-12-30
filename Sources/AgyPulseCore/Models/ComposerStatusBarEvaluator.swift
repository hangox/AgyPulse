import CoreGraphics
import Foundation

/// 聚合会话统计与实时配额为输入框状态条渲染模型
public enum ComposerStatusBarEvaluator {
    typealias MatchedQuotaPair = ComposerStatusBarMatchedQuotaPair

    /// 将 TelemetrySnapshot 结合当前可用宽度裁剪为紧凑分段与详尽悬停提示
    public static func evaluate(
        snapshot: TelemetrySnapshot,
        preferences: DropletDisplayPreferences,
        availableWidth: CGFloat,
        metricsPolicy: any HostMetricsPolicy = AntigravityMetricsPolicy.shared,
        now: Date = Date()
    ) -> ComposerStatusBarDisplayModel {
        let stats = snapshot.stats
        let miniDisplay = MiniDotRingEvaluator.evaluate(
            stats: stats,
            preferences: preferences,
            metricsPolicy: metricsPolicy
        )
        let activeModel = TelemetryCopyFormatter.resolvedDisplayModel(
            stats: stats,
            fallbackModelLabel: snapshot.preselectedModelLabel,
            emptyPlaceholder: "-"
        )
        let matchedQuotas = metricsPolicy.matchQuotaPair(forModelName: activeModel, quotas: snapshot.quotas)
        let uiScale = CGFloat(DropletDisplayPreferences.clampStatusBarScale(preferences.statusBarScale))
        let scaledStyle = ComposerStatusBarStyleSpec.defaultStyle.scaled(by: uiScale)
        let cacheFreshness = metricsPolicy.evaluateCacheFreshness(
            stats: stats,
            profile: snapshot.cacheTTLProfile,
            now: now
        )
        let step = preferences.unifiedStatusBarEnabled && metricsPolicy is AntigravityMetricsPolicy && availableWidth > 330
            ? stats.liveActivity.stepIdx ?? stats.steps.last?.idx : nil
        let input = AssemblyInput(
            stats: stats, dailyUsage: snapshot.dailyUsage,
            effectiveSessionUsage: snapshot.effectiveSessionUsage,
            miniDisplay: miniDisplay, matchedQuotas: matchedQuotas,
            availableWidth: availableWidth - (step == nil ? 0 : 64 * uiScale), style: scaledStyle,
            showQuotaDecimals: preferences.showQuotaDecimals,
            isSessionLoading: snapshot.loadingState.isSessionLoading,
            cacheFreshness: cacheFreshness, now: now
        )
        var segments = assembleSegments(input)
        if let step, let i = segments.firstIndex(where: { $0.id == "speed" }) {
            let item = segments[i]
            segments[i] = .init(id: item.id, label: item.label, value: item.value, detail: "#\(step)", tone: item.tone)
        }
        let tooltip = buildTooltipText(
            snapshot: snapshot,
            activeModel: activeModel,
            miniDisplay: miniDisplay,
            showQuotaDecimals: preferences.showQuotaDecimals,
            cacheFreshness: cacheFreshness,
            metricsPolicy: metricsPolicy,
            now: now
        )
        return ComposerStatusBarDisplayModel(
            segments: segments,
            tooltipText: tooltip,
            activityState: stats.liveActivity.state,
            style: scaledStyle
        )
    }
}

extension ComposerStatusBarEvaluator {
    private struct NarrowFitTier {
        let includeToday: Bool
        let includeSession: Bool
        let includeCompact: Bool
        let includeContextDetail: Bool
        let includeCacheDetail: Bool
        let includeQuotaDetail: Bool
        let includeCache: Bool
        let includeGroupPrefix: Bool
        let includeWeeklyQuota: Bool

        init(
            _ today: Bool,
            _ sess: Bool,
            _ cmp: Bool,
            _ ctxD: Bool,
            _ cacheD: Bool,
            _ quotaD: Bool,
            _ cache: Bool,
            _ prefix: Bool,
            _ weekly: Bool
        ) {
            includeToday = today
            includeSession = sess
            includeCompact = cmp
            includeContextDetail = ctxD
            includeCacheDetail = cacheD
            includeQuotaDetail = quotaD
            includeCache = cache
            includeGroupPrefix = prefix
            includeWeeklyQuota = weekly
        }
    }

    private static let fitTiers: [NarrowFitTier] = [
        NarrowFitTier(true, true, true, true, true, true, true, true, true),
        NarrowFitTier(false, true, true, true, true, true, true, true, true),
        NarrowFitTier(false, false, true, true, true, true, true, true, true),
        NarrowFitTier(false, false, false, true, true, true, true, true, true),
        NarrowFitTier(false, false, false, false, true, true, true, true, true),
        NarrowFitTier(false, false, false, false, false, true, true, true, true),
        NarrowFitTier(false, false, false, false, false, false, true, true, true),
        NarrowFitTier(false, false, false, false, false, false, false, true, true),
        NarrowFitTier(false, false, false, false, false, false, false, false, true),
        NarrowFitTier(false, false, false, false, false, false, false, false, false),
    ]

    struct AssemblyInput {
        let stats: ConversationStatsSnapshot
        let dailyUsage: DailyUsageSnapshot
        let effectiveSessionUsage: SessionEffectiveUsage
        let miniDisplay: MiniDotRingDisplay
        let matchedQuotas: MatchedQuotaPair
        let availableWidth: CGFloat
        let style: ComposerStatusBarStyleSpec
        let showQuotaDecimals: Bool
        let isSessionLoading: Bool
        let cacheFreshness: CacheFreshnessStatus?
        let now: Date
    }
    static func assembleSegments(_ input: AssemblyInput) -> [ComposerStatusBarSegment] {
        let budget = max(0, input.availableWidth)
        for tier in fitTiers {
            let candidate = buildCandidateSegments(input: input, tier: tier)
            if estimateSingleRowRequiredWidth(segments: candidate, style: input.style) <= budget {
                return candidate
            }
        }
        return buildCandidateSegments(input: input, tier: fitTiers[fitTiers.count - 1])
    }
    static func estimateSingleRowRequiredWidth(
        segments: [ComposerStatusBarSegment],
        style: ComposerStatusBarStyleSpec
    ) -> CGFloat {
        guard !segments.isEmpty else { return 0 }
        let s = style.uiScale
        var total = style.horizontalPadding * 2
        if style.showActivityDot {
            total += 6.0 * s + style.itemSpacing
        }
        let leadingCount = max(0, segments.count - 1)
        if leadingCount > 1 {
            let dividerGap = style.showDividers ? (style.itemSpacing * 2 + 0.5) : style.itemSpacing
            total += CGFloat(leadingCount - 1) * dividerGap
        }
        if leadingCount > 0 {
            total += style.itemSpacing * 2 + 6.0
        }
        for seg in segments {
            total += ComposerStatusBarSplitPlanner.estimateSegmentWidth(seg, style: style)
        }
        // 结合 estimateSegmentWidth 固有富余量再预留 6pt*scale，确保真实字体总宽绝不撑破左右圆角
        return total + 6.0 * s
    }

    private static func buildCandidateSegments(
        input: AssemblyInput,
        tier: NarrowFitTier
    ) -> [ComposerStatusBarSegment] {
        var segments: [ComposerStatusBarSegment] = [
            buildContextSegment(
                stats: input.stats, miniDisplay: input.miniDisplay,
                includeDetail: tier.includeContextDetail, isSessionLoading: input.isSessionLoading
            ),
        ]
        if let bucket5h = input.matchedQuotas.bucket5h {
            let label = tier.includeGroupPrefix ? "\(input.matchedQuotas.groupPrefix) 5h" : "5h"
            segments.append(
                buildQuotaSegment(
                    id: "quota_5h", label: label,
                    bucket: bucket5h, includeDetail: tier.includeQuotaDetail,
                    showDecimals: input.showQuotaDecimals, now: input.now
                )
            )
        }
        if tier.includeWeeklyQuota, let bucketWeekly = input.matchedQuotas.bucketWeekly {
            segments.append(
                buildQuotaSegment(
                    id: "quota_weekly", label: L10n.tr("周", en: "Wk"),
                    bucket: bucketWeekly, includeDetail: tier.includeQuotaDetail,
                    showDecimals: input.showQuotaDecimals, now: input.now
                )
            )
        }
        if tier.includeCache {
            segments.append(
                buildCacheSegment(
                    stats: input.stats,
                    cacheFreshness: input.cacheFreshness,
                    includeDetail: tier.includeCacheDetail
                )
            )
        }
        if tier.includeCompact, input.stats.summary.compactCount > 0,
           let compactSegment = buildCompactSegment(stats: input.stats) {
            segments.append(compactSegment)
        }
        if tier.includeSession {
            segments.append(buildSessionSegment(effectiveUsage: input.effectiveSessionUsage))
        }
        if tier.includeToday, input.dailyUsage.hasData {
            segments.append(buildTodaySegment(dailyUsage: input.dailyUsage))
        }
        segments.append(buildSpeedSegment(stats: input.stats, miniDisplay: input.miniDisplay))
        return segments
    }

    static func buildContextSegment(
        stats: ConversationStatsSnapshot,
        miniDisplay: MiniDotRingDisplay,
        includeDetail: Bool,
        isSessionLoading: Bool = false
    ) -> ComposerStatusBarSegment {
        if stats.liveActivity.state == .compacting {
            let elapsed = max(0, Int(stats.liveActivity.elapsedSec.rounded()))
            return ComposerStatusBarSegment(
                id: "context", label: L10n.tr("压缩中", en: "Compacting"),
                value: "\(elapsed)s", detail: nil, tone: .compacting
            )
        }
        let pct = Int((miniDisplay.contextRatio * 100.0).rounded())
        let hasSteps = stats.totalSteps > 0
        let curStr = hasSteps ? TelemetryCopyFormatter.formatCompactTokens(stats.summary.latestContextTokens) : "-"
        let capStr = TelemetryCopyFormatter.formatCompactTokens(miniDisplay.contextCapTokens)
        let tone: ComposerStatusBarTone
        switch miniDisplay.severity {
        case .normal: tone = .healthy
        case .elevated: tone = .warning
        case .critical: tone = .critical
        }
        let emptyValue = isSessionLoading ? "…" : "0%"
        return ComposerStatusBarSegment(
            id: "context", label: L10n.tr("上下文", en: "Ctx"),
            value: hasSteps ? "\(pct)%" : emptyValue,
            detail: (hasSteps && includeDetail) ? "\(curStr)/\(capStr)" : nil,
            tone: hasSteps ? tone : .muted
        )
    }
    static func buildQuotaSegment(
        id: String,
        label: String,
        bucket: QuotaBucket,
        includeDetail: Bool,
        showDecimals: Bool = true,
        now: Date
    ) -> ComposerStatusBarSegment {
        let pctText = TelemetryCopyFormatter.formatQuotaPercent(bucket.remainingPct, showDecimals: showDecimals)
        let countdown = includeDetail
            ? TelemetryCopyFormatter.formatCompactQuotaCountdown(resetTimeISO: bucket.resetTime, now: now)
            : ""
        return ComposerStatusBarSegment(
            id: id,
            label: label,
            value: L10n.tr("剩\(pctText)", en: pctText),
            detail: countdown.isEmpty ? nil : countdown,
            tone: quotaTone(for: bucket.remainingPct)
        )
    }

    static func buildCacheSegment(
        stats: ConversationStatsSnapshot,
        cacheFreshness: CacheFreshnessStatus? = nil,
        includeDetail: Bool = true
    ) -> ComposerStatusBarSegment {
        let evaluated = CacheHitEvaluator.evaluate(stats: stats)
        let value: String
        if evaluated.showsPercentSymbol, let rate = evaluated.primaryRate {
            value = "\(Int(rate.rounded()))%"
        } else if evaluated.isWarmup {
            value = L10n.tr("预热", en: "Warm")
        } else {
            value = evaluated.primaryText
        }
        var tone: ComposerStatusBarTone
        switch evaluated.tone {
        case .neutral:
            tone = .neutral
        case .healthy:
            tone = .healthy
        case .warning:
            tone = .warning
        case .critical:
            tone = .critical
        }
        let isLikelyExpired = cacheFreshness?.isLikelyExpired == true
        let detail: String? = (isLikelyExpired && includeDetail)
            ? L10n.tr("可能过期", en: "Stale")
            : nil
        if isLikelyExpired && (tone == .healthy || tone == .neutral) {
            tone = .warning
        }
        return ComposerStatusBarSegment(
            id: "cache",
            label: L10n.tr("缓存", en: "Cache"),
            value: value,
            detail: detail,
            tone: tone
        )
    }

    static func buildCompactSegment(stats: ConversationStatsSnapshot) -> ComposerStatusBarSegment? {
        let count = stats.summary.compactCount
        guard count > 0 else { return nil }
        let countUnit = L10n.tr("\(count)次", en: "\(count)x")
        let valueText: String
        if let dur = stats.summary.lastCompactDurationSec, dur >= 0.5 {
            let durText = TelemetryCopyFormatter.formatCompactDuration(seconds: dur)
            valueText = durText.isEmpty ? countUnit : "\(count)(\(durText))"
        } else {
            valueText = countUnit
        }
        return ComposerStatusBarSegment(
            id: "compact",
            label: L10n.tr("压缩", en: "Cmp"),
            value: valueText,
            detail: nil,
            tone: .compacting
        )
    }

    static func buildSessionSegment(stats: ConversationStatsSnapshot) -> ComposerStatusBarSegment {
        buildSessionSegment(effectiveUsage: .combine(stats: stats))
    }

    static func buildSessionSegment(effectiveUsage: SessionEffectiveUsage) -> ComposerStatusBarSegment {
        let sessionLabel = L10n.tr("会话", en: "Sess")
        guard effectiveUsage.totalStepCount > 0 else {
            return ComposerStatusBarSegment(
                id: "session",
                label: sessionLabel,
                value: "-",
                detail: nil,
                tone: .neutral
            )
        }
        let value = TelemetryCopyFormatter.formatCompactVolumeTokens(effectiveUsage.totalTokens)
        return ComposerStatusBarSegment(
            id: "session",
            label: sessionLabel,
            value: value,
            detail: nil,
            tone: .neutral
        )
    }
    static func buildTodaySegment(dailyUsage: DailyUsageSnapshot) -> ComposerStatusBarSegment {
        let todayLabel = L10n.tr("今日", en: "Today")
        guard dailyUsage.hasData else {
            return ComposerStatusBarSegment(
                id: "today",
                label: todayLabel,
                value: "-",
                detail: nil,
                tone: .neutral
            )
        }
        let value = TelemetryCopyFormatter.formatCompactVolumeTokens(dailyUsage.totalTokens)
        return ComposerStatusBarSegment(
            id: "today",
            label: todayLabel,
            value: value,
            detail: nil,
            tone: .neutral
        )
    }
    static func buildSpeedSegment(
        stats: ConversationStatsSnapshot,
        miniDisplay: MiniDotRingDisplay
    ) -> ComposerStatusBarSegment {
        guard stats.totalSteps > 0, miniDisplay.primaryText != "–" else {
            return ComposerStatusBarSegment(
                id: "speed",
                label: "",
                value: "– t/s",
                detail: nil,
                tone: .neutral
            )
        }
        let valueText = stats.liveActivity.state == .compacting
            ? "\(miniDisplay.primaryText)"
            : "\(miniDisplay.primaryText) t/s"
        return ComposerStatusBarSegment(
            id: "speed",
            label: "",
            value: valueText,
            detail: nil,
            tone: .accent
        )
    }
}
