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
        let now: Date
    }

    public static func render(
        config: ComposerStatusBarConfig,
        snapshot: TelemetrySnapshot,
        preferences: DropletDisplayPreferences,
        availableWidth: CGFloat,
        now: Date = Date()
    ) -> ComposerStatusBarDisplayModel {
        let style = (config.style?.resolvedStyleSpec() ?? .defaultStyle).clamped()
        let options = config.options ?? ComposerStatusBarOptionsConfig()
        let context = buildContext(
            snapshot: snapshot,
            preferences: preferences,
            options: options,
            availableWidth: availableWidth,
            now: now
        )

        let builtRows = buildRows(from: config.rows, context: context)
        let tooltip = buildCustomTooltip(context: context, source: .declarativeJSON)

        if builtRows.isEmpty {
            let fallbackSegments = ComposerStatusBarEvaluator.assembleSegments(
                stats: snapshot.stats,
                miniDisplay: context.miniDisplay,
                matchedQuotas: context.matchedQuotas,
                availableWidth: availableWidth,
                now: now
            )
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
        modelName: String
    ) -> Int {
        switch overrideMode ?? .inherit {
        case .inherit:
            return MiniDotRingEvaluator.contextCapTokens(for: modelName, mode: preferences.contextCapMode)
        case .practical500k:
            return MiniDotRingEvaluator.practicalCapTokens
        case .modelWindow:
            return MiniDotRingEvaluator.contextCapTokens(for: modelName, mode: .modelWindow)
        case .practical512k:
            let lower = modelName.lowercased()
            if lower.contains("flash-lite") || lower.contains("flash") {
                return 262_144
            }
            if lower.contains("gemini") || lower.contains("orchestrator") {
                return 524_288
            }
            return MiniDotRingEvaluator.standardWindowCapTokens
        }
    }
}

private extension ComposerStatusBarDeclarativeRenderer {
    static func buildContext(
        snapshot: TelemetrySnapshot,
        preferences: DropletDisplayPreferences,
        options: ComposerStatusBarOptionsConfig,
        availableWidth: CGFloat,
        now: Date
    ) -> RenderContext {
        let stats = snapshot.stats
        let activeModel = resolveModelName(snapshot: snapshot, priority: options.quotaModelPriority)
        let capTokens = resolveContextCapTokens(
            overrideMode: options.contextCapMode,
            preferences: preferences,
            modelName: activeModel
        )
        let rawRatio = (stats.totalSteps > 0 && capTokens > 0)
            ? Double(stats.summary.latestContextTokens) / Double(capTokens)
            : 0.0
        let ratio = min(max(rawRatio, 0.0), 1.0)
        let severity: ContextRingSeverity = ratio >= 0.85 ? .critical : (ratio >= 0.70 ? .elevated : .normal)
        let baseDisplay = MiniDotRingEvaluator.evaluate(stats: stats, preferences: preferences)
        let adjustedDisplay = MiniDotRingDisplay(
            contextRatio: ratio,
            contextCapTokens: capTokens,
            severity: severity,
            primaryText: baseDisplay.primaryText,
            unitText: baseDisplay.unitText,
            activityState: baseDisplay.activityState,
            isAnimatedPulse: baseDisplay.isAnimatedPulse
        )
        let matched = ComposerStatusBarEvaluator.matchQuotaPair(forModelName: activeModel, quotas: snapshot.quotas)
        return RenderContext(
            snapshot: snapshot,
            activeModel: activeModel,
            miniDisplay: adjustedDisplay,
            matchedQuotas: matched,
            options: options,
            availableWidth: availableWidth,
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
                id: "quota_weekly", label: "周",
                is5h: false, bucket: context.matchedQuotas.bucketWeekly
            )
        case .quotaGemini5h:
            let pair = ComposerStatusBarEvaluator.matchQuotaPair(forModelName: "Gemini", quotas: context.snapshot.quotas)
            return QuotaTargetDescriptor(id: "quota_gemini_5h", label: "Gemini 5h", is5h: true, bucket: pair.bucket5h)
        case .quotaGeminiWeekly:
            let pair = ComposerStatusBarEvaluator.matchQuotaPair(forModelName: "Gemini", quotas: context.snapshot.quotas)
            return QuotaTargetDescriptor(id: "quota_gemini_weekly", label: "周", is5h: false, bucket: pair.bucketWeekly)
        case .quotaClaude5h:
            let pair = ComposerStatusBarEvaluator.matchQuotaPair(forModelName: "Claude", quotas: context.snapshot.quotas)
            return QuotaTargetDescriptor(id: "quota_claude_5h", label: "Claude 5h", is5h: true, bucket: pair.bucket5h)
        case .quotaClaudeWeekly:
            let pair = ComposerStatusBarEvaluator.matchQuotaPair(forModelName: "Claude", quotas: context.snapshot.quotas)
            return QuotaTargetDescriptor(id: "quota_claude_weekly", label: "周", is5h: false, bucket: pair.bucketWeekly)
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
                stats: stats, miniDisplay: context.miniDisplay, includeDetail: item.showDetail ?? true
            )
        case .cache:
            return ComposerStatusBarEvaluator.buildCacheSegment(stats: stats)
        case .compact:
            return buildCompactItem(item: item, stats: stats)
        case .session:
            return ComposerStatusBarEvaluator.buildSessionSegment(stats: stats)
        case .duration:
            let dur = stats.totalSteps > 0
                ? TelemetryCopyFormatter.formatCompactDuration(seconds: stats.summary.totalDurationSec)
                : ""
            return ComposerStatusBarSegment(id: "duration", label: "时长", value: dur.isEmpty ? "-" : dur, tone: .neutral)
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
            ?? ComposerStatusBarSegment(id: "compact", label: "压缩", value: "0", tone: .neutral)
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
        let remaining = Int(bucket.remainingPct.rounded())
        let used = Int(max(0, min(100, (100.0 - bucket.remainingPct).rounded())))
        let valueText = useUsedMode ? "用\(used)%" : "剩\(remaining)%"
        let tone: ComposerStatusBarTone
        if useUsedMode {
            tone = used >= 90 ? .critical : (used >= 75 ? .warning : .healthy)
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

    static func expandTemplate(_ raw: String, context: RenderContext) -> String {
        let stats = context.snapshot.stats
        let summary = stats.summary
        let totalTok = summary.sumInput + summary.sumCached + summary.sumOutput
        let replacements: [String: String] = [
            "{{model}}": context.activeModel,
            "{{preselected_model}}": context.snapshot.preselectedModelLabel ?? "-",
            "{{context_pct}}": stats.totalSteps > 0 ? "\(Int((context.miniDisplay.contextRatio * 100.0).rounded()))%" : "-",
            "{{context_tokens}}": stats.totalSteps > 0 ? TelemetryCopyFormatter.formatCompactTokens(summary.latestContextTokens) : "-",
            "{{context_cap}}": TelemetryCopyFormatter.formatCompactTokens(context.miniDisplay.contextCapTokens),
            "{{compact_count}}": "\(summary.compactCount)",
            "{{compact_duration}}": summary.lastCompactDurationSec.map { TelemetryCopyFormatter.formatCompactDuration(seconds: $0) } ?? "",
            "{{cache_pct}}": "\(Int(summary.cacheHitRate.rounded()))%",
            "{{session_tokens}}": stats.totalSteps > 0 ? TelemetryCopyFormatter.formatCompactTokens(totalTok) : "-",
            "{{duration}}": TelemetryCopyFormatter.formatCompactDuration(seconds: summary.totalDurationSec),
            "{{speed}}": stats.totalSteps > 0 ? "\(context.miniDisplay.primaryText) t/s" : "- t/s",
            "{{quota_5h_remaining}}": context.matchedQuotas.bucket5h.map { "\(Int($0.remainingPct.rounded()))%" } ?? "-",
            "{{quota_5h_used}}": context.matchedQuotas.bucket5h.map { "\(Int((100 - $0.remainingPct).rounded()))%" } ?? "-",
            "{{quota_weekly_remaining}}": context.matchedQuotas.bucketWeekly.map { "\(Int($0.remainingPct.rounded()))%" } ?? "-",
            "{{quota_weekly_used}}": context.matchedQuotas.bucketWeekly.map { "\(Int((100 - $0.remainingPct).rounded()))%" } ?? "-",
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
            now: context.now
        )
        if case .declarativeJSON = source {
            text += "\n自定义样式：声明式 JSON（~/.config/agypulse/statusline.json）"
        }
        return text
    }
}
