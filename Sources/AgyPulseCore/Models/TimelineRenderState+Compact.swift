import Foundation

/// 时间轴上下文压缩步骤预计算展示模型
public struct TimelineCompactDisplay: Equatable, Sendable {
    /// 触发类型短徽章（如 `自动压缩` / `手动压缩`）
    public let badgeText: String
    /// 第一行主摘要文案（如 `528.3k → 49.6k (-91%)`）
    public let headlineText: String
    /// 第一行右侧耗时文案（如 `65.2s`）
    public let durationText: String
    /// 压缩模型短标签（有有效模型名时始终展示）
    public let modelTag: String?
    /// 模型胶囊悬停提示
    public let modelTooltip: String
    /// 第二行消耗明细文案（如 `出 7119 · 读 530.4k · 思 1157`）
    public let metricsText: String
    /// 第二行右侧缓存命中率微标签
    public let cacheDisplay: TimelineStepCacheDisplay?
    /// 整行完整悬停诊断说明
    public let detailTooltip: String
    /// 展开盒顶部的结转清单与序号元数据
    public let retentionMetaText: String
    /// 展开盒展示的摘要正文预览
    public let summaryPreview: String
    /// 是否存在可点击展开的详情内容
    public let hasExpandableDetail: Bool

    /// 是否需要展示第二行副信息（压缩模型标签、消耗明细或缓存命中微标签）
    public var showsSubMetadataRow: Bool {
        modelTag != nil || !metricsText.isEmpty || cacheDisplay != nil
    }

    public init(
        badgeText: String,
        headlineText: String,
        durationText: String,
        modelTag: String?,
        modelTooltip: String,
        metricsText: String,
        cacheDisplay: TimelineStepCacheDisplay?,
        detailTooltip: String,
        retentionMetaText: String,
        summaryPreview: String,
        hasExpandableDetail: Bool
    ) {
        self.badgeText = badgeText
        self.headlineText = headlineText
        self.durationText = durationText
        self.modelTag = modelTag
        self.modelTooltip = modelTooltip
        self.metricsText = metricsText
        self.cacheDisplay = cacheDisplay
        self.detailTooltip = detailTooltip
        self.retentionMetaText = retentionMetaText
        self.summaryPreview = summaryPreview
        self.hasExpandableDetail = hasExpandableDetail
    }
}

/// 时间轴渲染模型的上下文压缩步骤构造扩展
extension TimelineRenderItem {
    /// 根据已补全的压缩步骤条目构建单条时间轴渲染模型
    public static func build(
        compactStep: CompactStepEntry,
        allModelsUsed: [String]
    ) -> TimelineRenderItem {
        let display = buildCompactDisplay(for: compactStep, allModelsUsed: allModelsUsed)
        let copyPayload = compactStep.summaryCopyText.isEmpty ? nil : compactStep.summaryCopyText
        let copyButtonLabel = copyPayload == nil ? nil : L10n.tr("复制摘要", en: "Copy Summary")
        return TimelineRenderItem(
            stepIdx: compactStep.idx, kind: .compactStep, primaryKind: .think,
            primaryBadge: display.badgeText, primaryText: display.headlineText, extraActionCount: 0,
            copyPayload: copyPayload, copyButtonLabel: copyButtonLabel,
            rateText: display.durationText, isStreamRate: false, outputTokens: compactStep.outputTokens,
            contextText: TelemetryCopyFormatter.formatCompactTokens(compactStep.contextTokens),
            compactTimeText: display.durationText, fullTimeText: display.durationText,
            shortDurationText: display.durationText, stepCache: display.cacheDisplay,
            subMetadataTooltip: display.detailTooltip,
            timestampText: TelemetryCopyFormatter.formatStepClockTime(timestampSec: compactStep.startedAtSec),
            attachmentCount: 0, isManualCompact: compactStep.isManual, orchestratorPhase: nil,
            modelBadgeText: display.modelTag, modelTooltip: display.modelTooltip,
            transitionAfter: nil, isPrefetchTrigger: false, compactDisplay: display
        )
    }
}

// MARK: - 压缩步骤文案格式化辅助

private extension TimelineRenderItem {
    struct CompactTooltipContext {
        let step: CompactStepEntry
        let badgeText: String
        let durationText: String
        let validModel: String?
        let cacheDisplay: TimelineStepCacheDisplay?
        let retentionMetaText: String
    }

    static func buildCompactDisplay(
        for compactStep: CompactStepEntry,
        allModelsUsed: [String]
    ) -> TimelineCompactDisplay {
        let badgeText = compactStep.isManual
            ? L10n.tr("手动压缩", en: "Manual Compact")
            : L10n.tr("自动压缩", en: "Auto Compact")
        let headlineText = buildCompactHeadline(for: compactStep)
        let durationText = compactStep.durationSec.map { String(format: "%.1fs", $0) } ?? ""
        let validModel = TelemetryCopyFormatter.validModelLabel(compactStep.modelLabel)
        let modelTag: String? = validModel.map { model in
            let combined = allModelsUsed.contains(model) ? allModelsUsed : allModelsUsed + [model]
            return TelemetryCopyFormatter.stepModelTag(model, in: combined)
        }
        let modelTooltip = validModel.map {
            L10n.tr("压缩模型：\($0)", en: "Compaction model: \($0)")
        } ?? ""
        let metricsText = buildCompactMetricsText(for: compactStep)
        let cacheDisplay = TimelineStepCacheDisplay.build(
            inputTokens: compactStep.inputTokens,
            cachedTokens: compactStep.cachedTokens
        )
        let retentionMetaText = buildCompactRetentionMetaText(for: compactStep)
        let tooltipContext = CompactTooltipContext(
            step: compactStep, badgeText: badgeText, durationText: durationText,
            validModel: validModel, cacheDisplay: cacheDisplay, retentionMetaText: retentionMetaText
        )
        let detailTooltip = buildCompactDetailTooltip(context: tooltipContext)
        let hasExpandableDetail = !retentionMetaText.isEmpty || !compactStep.summaryPreview.isEmpty
        return TimelineCompactDisplay(
            badgeText: badgeText, headlineText: headlineText, durationText: durationText,
            modelTag: modelTag, modelTooltip: modelTooltip, metricsText: metricsText,
            cacheDisplay: cacheDisplay, detailTooltip: detailTooltip,
            retentionMetaText: retentionMetaText, summaryPreview: compactStep.summaryPreview,
            hasExpandableDetail: hasExpandableDetail
        )
    }
    static func buildCompactHeadline(for step: CompactStepEntry) -> String {
        if let before = step.beforeContextTokens, before > 0 {
            let beforeStr = TelemetryCopyFormatter.formatCompactTokens(before)
            if let after = step.afterContextTokens, after > 0 {
                let afterStr = TelemetryCopyFormatter.formatCompactTokens(after)
                if after < before {
                    let savedPct = Int((Double(before - after) / Double(before) * 100.0).rounded())
                    return "\(beforeStr) → \(afterStr) (-\(savedPct)%)"
                }
                return "\(beforeStr) → \(afterStr)"
            }
            return L10n.tr("\(beforeStr) → 已摘要", en: "\(beforeStr) → Summarized")
        }
        if step.contextTokens > 0 {
            let ctxStr = TelemetryCopyFormatter.formatCompactTokens(step.contextTokens)
            return L10n.tr("读取 \(ctxStr) 生成摘要", en: "Summarized \(ctxStr)")
        }
        return L10n.tr("上下文已压缩", en: "Context compacted")
    }

    static func buildCompactMetricsText(for step: CompactStepEntry) -> String {
        var parts: [String] = []
        if step.outputTokens > 0 {
            parts.append(L10n.tr("出 \(step.outputTokens)", en: "Out \(step.outputTokens)"))
        }
        if step.contextTokens > 0 {
            let ctxStr = TelemetryCopyFormatter.formatCompactTokens(step.contextTokens)
            parts.append(L10n.tr("读 \(ctxStr)", en: "In \(ctxStr)"))
        }
        if step.thinkingTokens > 0 {
            parts.append(L10n.tr("思 \(step.thinkingTokens)", en: "Thk \(step.thinkingTokens)"))
        }
        if !parts.isEmpty {
            return parts.joined(separator: " · ")
        }
        if step.summaryCharCount > 0 {
            let charStr = formatSummaryCharCount(step.summaryCharCount)
            return L10n.tr("摘要 \(charStr) 字", en: "Summary \(charStr) chars")
        }
        return ""
    }

    static func buildCompactRetentionMetaText(for step: CompactStepEntry) -> String {
        var parts: [String] = []
        if step.compactSequence > 0 {
            parts.append(L10n.tr("第 \(step.compactSequence) 次压缩", en: "Compaction #\(step.compactSequence)"))
        }
        if step.summaryCharCount > 0 {
            let charStr = formatSummaryCharCount(step.summaryCharCount)
            parts.append(L10n.tr("摘要 \(charStr) 字", en: "Summary \(charStr) chars"))
        }
        var retained: [String] = []
        if step.retainedUserMessageCount > 0 {
            retained.append(L10n.tr("\(step.retainedUserMessageCount) 消息", en: "\(step.retainedUserMessageCount) msgs"))
        }
        if step.retainedArtifactCount > 0 {
            retained.append(L10n.tr("\(step.retainedArtifactCount) 产物", en: "\(step.retainedArtifactCount) artifacts"))
        }
        if step.retainedSubagentCount > 0 {
            retained.append(L10n.tr("\(step.retainedSubagentCount) 子代理", en: "\(step.retainedSubagentCount) subagents"))
        }
        if !retained.isEmpty {
            let joined = retained.joined(separator: " / ")
            parts.append(L10n.tr("结转 \(joined)", en: "Retained \(joined)"))
        }
        return parts.joined(separator: " · ")
    }

    static func buildCompactDetailTooltip(context: CompactTooltipContext) -> String {
        let step = context.step
        var lines: [String] = []
        var headerParts = [context.badgeText, "#\(step.idx)"]
        if !context.durationText.isEmpty {
            headerParts.append(L10n.tr("耗时 \(context.durationText)", en: "Duration \(context.durationText)"))
        }
        lines.append(headerParts.joined(separator: " · "))

        if let validModel = context.validModel {
            lines.append(L10n.tr("压缩模型：\(validModel)", en: "Model: \(validModel)"))
        }

        let tokenParts = buildTooltipTokenParts(for: step)
        if !tokenParts.isEmpty {
            lines.append(tokenParts.joined(separator: " · "))
        }
        if let cacheDisplay = context.cacheDisplay {
            lines.append(cacheDisplay.tooltip)
        }
        if let before = step.beforeContextTokens, before > 0,
           let after = step.afterContextTokens, after > 0 {
            let beforeStr = TelemetryCopyFormatter.formatCompactTokens(before)
            let afterStr = TelemetryCopyFormatter.formatCompactTokens(after)
            lines.append(L10n.tr("上下文变化：\(beforeStr) → \(afterStr)", en: "Context: \(beforeStr) → \(afterStr)"))
        }
        if !context.retentionMetaText.isEmpty {
            lines.append(context.retentionMetaText)
        }
        return lines.joined(separator: "\n")
    }

    static func buildTooltipTokenParts(for step: CompactStepEntry) -> [String] {
        var parts: [String] = []
        if step.contextTokens > 0 {
            let ctxStr = TelemetryCopyFormatter.formatCompactTokens(step.contextTokens)
            parts.append(L10n.tr("读取 \(ctxStr)", en: "Read \(ctxStr)"))
        }
        if step.outputTokens > 0 {
            parts.append(L10n.tr("输出 \(step.outputTokens)", en: "Out \(step.outputTokens)"))
        }
        if step.thinkingTokens > 0 {
            parts.append(L10n.tr("思考 \(step.thinkingTokens)", en: "Think \(step.thinkingTokens)"))
        }
        if step.candidateTokens > 0 {
            parts.append(L10n.tr("正文 \(step.candidateTokens)", en: "Body \(step.candidateTokens)"))
        }
        return parts
    }

    static func formatSummaryCharCount(_ count: Int) -> String {
        if count >= 1_000 {
            return String(format: "%.1fk", Double(count) / 1_000.0)
        }
        return "\(count)"
    }
}
