import CoreGraphics
import Foundation

/// 声明式 JSON 配置渲染引擎：支持多行布局、已用/剩余配额口径、512k/模型窗口上限与模板变量替换
public enum ComposerStatusBarDeclarativeRenderer {
    struct RenderContext {
        let snapshot: TelemetrySnapshot
        let activeModel: String
        let miniDisplay: MiniDotRingDisplay
        let matchedQuotas: ComposerStatusBarEvaluator.MatchedQuotaPair
        let options: ComposerStatusBarOptionsConfig
        let availableWidth: CGFloat
        let showQuotaDecimals: Bool
        let cacheFreshness: CacheFreshnessStatus?
        let now: Date
    }

    public static func render(
        config: ComposerStatusBarConfig,
        snapshot: TelemetrySnapshot,
        preferences: DropletDisplayPreferences,
        availableWidth: CGFloat,
        metricsPolicy: any HostMetricsPolicy = AntigravityMetricsPolicy.shared,
        now: Date = Date()
    ) -> ComposerStatusBarDisplayModel {
        let uiScale = CGFloat(DropletDisplayPreferences.clampStatusBarScale(preferences.statusBarScale))
        let style = (config.style?.resolvedStyleSpec() ?? .defaultStyle).scaled(by: uiScale)
        let effectiveWidth = availableWidth / uiScale
        let options = config.options ?? ComposerStatusBarOptionsConfig()
        let context = buildContext(
            snapshot: snapshot,
            preferences: preferences,
            options: options,
            availableWidth: effectiveWidth,
            metricsPolicy: metricsPolicy,
            now: now
        )

        let builtRows = buildRows(from: config.rows, context: context)
        let tooltip = buildCustomTooltip(context: context, source: .declarativeJSON)

        if builtRows.isEmpty {
            let input = ComposerStatusBarEvaluator.AssemblyInput(
                stats: snapshot.stats,
                dailyUsage: snapshot.dailyUsage,
                effectiveSessionUsage: snapshot.effectiveSessionUsage,
                miniDisplay: context.miniDisplay,
                matchedQuotas: context.matchedQuotas,
                availableWidth: availableWidth,
                style: style,
                showQuotaDecimals: context.showQuotaDecimals,
                isSessionLoading: snapshot.loadingState.isSessionLoading,
                cacheFreshness: context.cacheFreshness,
                now: now
            )
            let fallbackSegments = ComposerStatusBarEvaluator.assembleSegments(input)
            return ComposerStatusBarDisplayModel(
                segments: fallbackSegments,
                tooltipText: tooltip,
                activityState: snapshot.stats.liveActivity.state,
                style: style,
                source: .declarativeJSON
            )
        }

        return ComposerStatusBarDisplayModel(
            rows: builtRows,
            style: style,
            tooltipText: tooltip,
            activityState: snapshot.stats.liveActivity.state,
            source: .declarativeJSON
        )
    }

    static func resolveContextCapTokens(
        overrideMode: ComposerStatusBarContextCapOverride?,
        preferences: DropletDisplayPreferences,
        modelName: String,
        reportedContextWindowTokens: Int? = nil,
        metricsPolicy: any HostMetricsPolicy = AntigravityMetricsPolicy.shared
    ) -> Int {
        var dummyStats = ConversationStatsSnapshot.empty()
        dummyStats.contextWindowTokens = reportedContextWindowTokens
        return metricsPolicy.contextCapTokens(
            for: dummyStats,
            modelName: modelName,
            mode: preferences.contextCapMode,
            overrideMode: overrideMode
        )
    }
}

extension ComposerStatusBarDeclarativeRenderer {
    static func buildContext(
        snapshot: TelemetrySnapshot,
        preferences: DropletDisplayPreferences,
        options: ComposerStatusBarOptionsConfig,
        availableWidth: CGFloat,
        metricsPolicy: any HostMetricsPolicy = AntigravityMetricsPolicy.shared,
        now: Date
    ) -> RenderContext {
        let stats = snapshot.stats
        let activeModel = resolveModelName(snapshot: snapshot, priority: options.quotaModelPriority)
        let capTokens = metricsPolicy.contextCapTokens(
            for: stats,
            modelName: activeModel,
            mode: preferences.contextCapMode,
            overrideMode: options.contextCapMode
        )
        let rawRatio = (stats.totalSteps > 0 && capTokens > 0)
            ? Double(stats.summary.latestContextTokens) / Double(capTokens)
            : 0.0
        let ratio = min(max(rawRatio, 0.0), 1.0)
        let severity: ContextRingSeverity = ratio >= 0.85 ? .critical : (ratio >= 0.70 ? .elevated : .normal)
        let baseDisplay = MiniDotRingEvaluator.evaluate(
            stats: stats,
            preferences: preferences,
            metricsPolicy: metricsPolicy
        )
        let adjustedDisplay = MiniDotRingDisplay(
            contextRatio: ratio,
            contextCapTokens: capTokens,
            severity: severity,
            primaryText: baseDisplay.primaryText,
            unitText: baseDisplay.unitText,
            activityState: baseDisplay.activityState,
            isAnimatedPulse: baseDisplay.isAnimatedPulse
        )
        let matched = metricsPolicy.matchQuotaPair(forModelName: activeModel, quotas: snapshot.quotas)
        let cacheFreshness = metricsPolicy.evaluateCacheFreshness(
            stats: stats,
            profile: snapshot.cacheTTLProfile,
            now: now
        )
        return RenderContext(
            snapshot: snapshot,
            activeModel: activeModel,
            miniDisplay: adjustedDisplay,
            matchedQuotas: matched,
            options: options,
            availableWidth: availableWidth,
            showQuotaDecimals: preferences.showQuotaDecimals,
            cacheFreshness: cacheFreshness,
            now: now
        )
    }

    static func resolveModelName(
        snapshot: TelemetrySnapshot,
        priority: ComposerStatusBarModelPriority?
    ) -> String {
        if priority == .preselectedFirst,
           let preselected = snapshot.preselectedModelLabel?.trimmingCharacters(in: .whitespacesAndNewlines),
           !preselected.isEmpty,
           preselected != "-" {
            return preselected
        }
        return TelemetryCopyFormatter.resolvedDisplayModel(
            stats: snapshot.stats,
            fallbackModelLabel: snapshot.preselectedModelLabel,
            emptyPlaceholder: "-"
        )
    }

    static func buildRows(
        from rowConfigs: [ComposerStatusBarRowConfig]?,
        context: RenderContext
    ) -> [ComposerStatusBarRow] {
        guard let rowConfigs, !rowConfigs.isEmpty else { return [] }
        var rows: [ComposerStatusBarRow] = []
        for (rowIdx, rowCfg) in rowConfigs.prefix(3).enumerated() {
            var leading: [ComposerStatusBarSegment] = []
            var trailing: [ComposerStatusBarSegment] = []
            for (itemIdx, item) in rowCfg.items.enumerated() {
                if let minW = item.minWidth, context.availableWidth < minW {
                    continue
                }
                guard let seg = renderItem(item, index: itemIdx, rowIndex: rowIdx, context: context) else {
                    continue
                }
                let align = item.align ?? (item.type == .speed ? .right : .left)
                if align == .right { trailing.append(seg) } else { leading.append(seg) }
            }
            if !leading.isEmpty || !trailing.isEmpty {
                rows.append(ComposerStatusBarRow(id: "row-\(rowIdx)", leading: leading, trailing: trailing))
            }
        }
        return rows
    }

    static func renderItem(
        _ item: ComposerStatusBarItemConfig,
        index: Int,
        rowIndex: Int,
        context: RenderContext
    ) -> ComposerStatusBarSegment? {
        let base = buildBaseSegment(item: item, index: index, rowIndex: rowIndex, context: context)
        guard let base else { return nil }
        return ComposerStatusBarSegment(
            id: base.id,
            label: item.label ?? base.label,
            value: base.value,
            detail: item.detail ?? ((item.showDetail ?? true) ? base.detail : nil),
            tone: item.tone?.tone ?? base.tone,
            labelColorHex: item.labelColor,
            valueColorHex: item.color,
            detailColorHex: item.detailColor
        )
    }

    struct QuotaTargetDescriptor {
        let id: String
        let label: String
        let is5h: Bool
        let bucket: QuotaBucket?
    }

    static func buildBaseSegment(
        item: ComposerStatusBarItemConfig,
        index: Int,
        rowIndex: Int,
        context: RenderContext
    ) -> ComposerStatusBarSegment? {
        if let quota = resolveQuotaTarget(for: item.type, context: context) {
            return buildMatchedQuota(descriptor: quota, item: item, context: context)
        }
        return buildNonQuotaSegment(item: item, index: index, rowIndex: rowIndex, context: context)
    }

    static func resolveQuotaTarget(
        for type: ComposerStatusBarItemType,
        context: RenderContext
    ) -> QuotaTargetDescriptor? {
        switch type {
        case .quota5h:
            return QuotaTargetDescriptor(
                id: "quota_5h", label: "\(context.matchedQuotas.groupPrefix) 5h",
                is5h: true, bucket: context.matchedQuotas.bucket5h
            )
        case .quotaWeekly:
            return QuotaTargetDescriptor(
                id: "quota_weekly", label: L10n.tr("周", en: "Wk"),
                is5h: false, bucket: context.matchedQuotas.bucketWeekly
            )
        case .quotaGemini5h:
            let pair = ComposerStatusBarEvaluator.matchQuotaPair(forModelName: "Gemini", quotas: context.snapshot.quotas)
            return QuotaTargetDescriptor(id: "quota_gemini_5h", label: "Gemini 5h", is5h: true, bucket: pair.bucket5h)
        case .quotaGeminiWeekly:
            let pair = ComposerStatusBarEvaluator.matchQuotaPair(forModelName: "Gemini", quotas: context.snapshot.quotas)
            return QuotaTargetDescriptor(id: "quota_gemini_weekly", label: L10n.tr("周", en: "Wk"), is5h: false, bucket: pair.bucketWeekly)
        case .quotaClaude5h:
            let pair = ComposerStatusBarEvaluator.matchQuotaPair(forModelName: "Claude", quotas: context.snapshot.quotas)
            return QuotaTargetDescriptor(id: "quota_claude_5h", label: "Claude 5h", is5h: true, bucket: pair.bucket5h)
        case .quotaClaudeWeekly:
            let pair = ComposerStatusBarEvaluator.matchQuotaPair(forModelName: "Claude", quotas: context.snapshot.quotas)
            return QuotaTargetDescriptor(id: "quota_claude_weekly", label: L10n.tr("周", en: "Wk"), is5h: false, bucket: pair.bucketWeekly)
        default:
            return nil
        }
    }

    static func buildNonQuotaSegment(
        item: ComposerStatusBarItemConfig,
        index: Int,
        rowIndex: Int,
        context: RenderContext
    ) -> ComposerStatusBarSegment? {
        let stats = context.snapshot.stats
        switch item.type {
        case .context:
            return ComposerStatusBarEvaluator.buildContextSegment(
                stats: stats,
                miniDisplay: context.miniDisplay,
                includeDetail: item.showDetail ?? true,
                isSessionLoading: context.snapshot.loadingState.isSessionLoading
            )
        case .cache:
            return ComposerStatusBarEvaluator.buildCacheSegment(
                stats: stats,
                cacheFreshness: context.cacheFreshness,
                includeDetail: item.showDetail ?? true
            )
        case .compact:
            return buildCompactItem(item: item, stats: stats)
        case .session:
            return ComposerStatusBarEvaluator.buildSessionSegment(
                effectiveUsage: context.snapshot.effectiveSessionUsage
            )
        case .today:
            return ComposerStatusBarEvaluator.buildTodaySegment(dailyUsage: context.snapshot.dailyUsage)
        case .duration:
            let dur = stats.totalSteps > 0
                ? TelemetryCopyFormatter.formatCompactDuration(seconds: stats.summary.totalDurationSec)
                : ""
            return ComposerStatusBarSegment(
                id: "duration", label: L10n.tr("时长", en: "Dur"), value: dur.isEmpty ? "-" : dur, tone: .neutral
            )
        case .model:
            return ComposerStatusBarSegment(id: "model", label: "", value: context.activeModel, tone: .neutral)
        case .speed:
            return ComposerStatusBarEvaluator.buildSpeedSegment(stats: stats, miniDisplay: context.miniDisplay)
        case .text:
            return buildTextTemplateItem(item: item, index: index, rowIndex: rowIndex, context: context)
        default:
            return nil
        }
    }

    static func buildCompactItem(
        item: ComposerStatusBarItemConfig,
        stats: ConversationStatsSnapshot
    ) -> ComposerStatusBarSegment? {
        if (item.hideWhenZero ?? true) && stats.summary.compactCount <= 0 {
            return nil
        }
        return ComposerStatusBarEvaluator.buildCompactSegment(stats: stats)
            ?? ComposerStatusBarSegment(id: "compact", label: L10n.tr("压缩", en: "Cmp"), value: "0", tone: .neutral)
    }

    static func buildTextTemplateItem(
        item: ComposerStatusBarItemConfig,
        index: Int,
        rowIndex: Int,
        context: RenderContext
    ) -> ComposerStatusBarSegment? {
        let expanded = expandTemplate(item.text ?? "", context: context)
        guard !expanded.isEmpty else { return nil }
        return ComposerStatusBarSegment(id: "text-\(rowIndex)-\(index)", label: "", value: expanded, tone: .neutral)
    }

    static func buildMatchedQuota(
        descriptor: QuotaTargetDescriptor,
        item: ComposerStatusBarItemConfig,
        context: RenderContext
    ) -> ComposerStatusBarSegment? {
        guard let bucket = descriptor.bucket else { return nil }
        let useUsedMode = context.options.quotaDisplay == .used
        let showDecimals = context.showQuotaDecimals
        let remainingText = TelemetryCopyFormatter.formatQuotaPercent(bucket.remainingPct, showDecimals: showDecimals)
        let usedPct = max(0.0, min(100.0, 100.0 - bucket.remainingPct))
        let usedText = TelemetryCopyFormatter.formatQuotaPercent(usedPct, showDecimals: showDecimals)
        let valueText = useUsedMode
            ? L10n.tr("用\(usedText)", en: "Used \(usedText)")
            : L10n.tr("剩\(remainingText)", en: "\(remainingText)")
        let tone: ComposerStatusBarTone
        if useUsedMode {
            tone = usedPct >= 90.0 ? .critical : (usedPct >= 75.0 ? .warning : .healthy)
        } else {
            tone = ComposerStatusBarEvaluator.quotaTone(for: bucket.remainingPct)
        }
        let detailText: String?
        if item.showDetail ?? true {
            let formatted = context.options.quotaResetFormat == .clock
                ? TelemetryCopyFormatter.formatClockQuotaReset(
                    is5hWindow: descriptor.is5h,
                    resetTimeISO: bucket.resetTime,
                    now: context.now
                )
                : TelemetryCopyFormatter.formatCompactQuotaCountdown(resetTimeISO: bucket.resetTime, now: context.now)
            detailText = formatted.isEmpty ? nil : formatted
        } else {
            detailText = nil
        }
        return ComposerStatusBarSegment(
            id: descriptor.id,
            label: descriptor.label,
            value: valueText,
            detail: detailText,
            tone: tone
        )
    }
}
