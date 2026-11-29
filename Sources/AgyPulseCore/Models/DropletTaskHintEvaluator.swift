import Foundation

/// 策略 α：将实时活动或步骤时间轴增量压缩为水滴头顶双行迷你时间轴卡片的纯函数评估器
public enum DropletTaskHintEvaluator {
    /// 第 1～2 行主摘要文本视觉宽度上限（ASCII 计 1.0，宽字符如中文计 1.5）
    public static let maxVisualUnits: Double = 84.0
    /// 底部附属元信息视觉宽度上限
    public static let maxMetaVisualUnits: Double = 56.0

    /// 评估当前实时状态：工作态全程展示（工具、思考、流式输出、压缩），空闲/关闭/展开/拖拽时隐藏
    public static func evaluate(
        activity: LiveActivity,
        isEnabled: Bool,
        isExpanded: Bool,
        isDragging: Bool
    ) -> DropletTaskHint? {
        guard isEnabled, !isExpanded, !isDragging, activity.state != .idle else {
            return nil
        }
        if activity.state == .tool {
            return evaluateToolHint(from: activity)
        }
        return evaluateLiveWorkHint(from: activity)
    }

    /// 从已解析的步骤时间轴提取动作提示列表（1:1 贴近大面板 `TimelineRowView` 双行格式）
    public static func hints(
        from step: StepMetrics,
        startingActionIndex: Int = 0
    ) -> [DropletTaskHint] {
        let stepLabel = "#\(step.idx)"
        let speed = formatStepSpeed(for: step)
        let metaLine = formatStepMetaLine(for: step)

        guard !step.actions.isEmpty else {
            guard startingActionIndex == 0 else { return [] }
            let preview = step.thinkingPreview.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !preview.isEmpty else { return [] }
            let text = formatHintText(
                rawTarget: preview,
                kind: .think,
                emptyFallback: L10n.tr("思考与规划", en: "Thinking & Planning")
            )
            return [
                DropletTaskHint(
                    symbolName: DropletTaskHint.symbolName(for: .think),
                    stepLabel: stepLabel,
                    actionKind: .think,
                    badge: DropletTaskHint.defaultBadge(for: .think),
                    text: text,
                    countBadge: nil,
                    trailingMetric: speed.metric,
                    isStreamingSpeed: speed.isStreaming,
                    isRunningTool: false,
                    metaLine: metaLine,
                    semanticKey: "step:\(step.idx):think"
                ),
            ]
        }

        let safeStart = max(0, startingActionIndex)
        guard safeStart < step.actions.count else { return [] }
        let context = StepHintContext(
            stepIdx: step.idx,
            stepLabel: stepLabel,
            speed: speed,
            metaLine: metaLine
        )

        return step.actions[safeStart...].enumerated().map { sliceOffset, action in
            buildActionHint(
                action: action,
                actionIndex: safeStart + sliceOffset,
                context: context
            )
        }
    }

    /// 构造第 2 行附属元信息：`Model · 输出 N · 上下文 Xk · 耗时 Ys`
    public static func formatStepMetaLine(for step: StepMetrics) -> String {
        var parts: [String] = []
        let shortModel = TelemetryCopyFormatter.shortModelTag(step.modelLabel)
        if !shortModel.isEmpty, shortModel != "-", shortModel != "Unknown" {
            parts.append(shortModel)
        }
        parts.append(L10n.tr("输出 \(step.outputTokens)", en: "Out \(step.outputTokens)"))
        let ctxTokens = TelemetryCopyFormatter.formatCompactTokens(step.contextTokens)
        parts.append(L10n.tr("上下文 \(ctxTokens)", en: "Ctx \(ctxTokens)"))
        parts.append(
            L10n.tr(
                String(format: "耗时 %.1fs", step.totalSec),
                en: String(format: "%.1fs", step.totalSec)
            )
        )
        return parts.joined(separator: " · ")
    }

    /// 构造右侧速率指标及流式强调标记（优先 `streamTps`，回退 `e2eTps`）
    public static func formatStepSpeed(for step: StepMetrics) -> (metric: String?, isStreaming: Bool) {
        if let streamTps = step.streamTps {
            return (String(format: "%.1f tok/s", streamTps), true)
        }
        if step.e2eTps > 0 {
            return (String(format: "%.1f tok/s", step.e2eTps), false)
        }
        return (nil, false)
    }
}

// MARK: - 工具微图标、目标清洗、时间轴对齐格式化与视觉宽度截断

private extension DropletTaskHintEvaluator {
    struct StepHintContext {
        let stepIdx: Int
        let stepLabel: String
        let speed: (metric: String?, isStreaming: Bool)
        let metaLine: String
    }

    static func buildActionHint(
        action: ToolAction,
        actionIndex: Int,
        context: StepHintContext
    ) -> DropletTaskHint {
        let rawTarget = resolveRawTarget(from: action)
        let fallback = fallbackText(for: action.kind)
        let finalText = formatHintText(rawTarget: rawTarget, kind: action.kind, emptyFallback: fallback)
        let countBadge = action.count > 1 ? "×\(action.count)" : nil
        let trimmedBadge = action.badge.trimmingCharacters(in: .whitespacesAndNewlines)
        let badge = trimmedBadge.isEmpty ? DropletTaskHint.defaultBadge(for: action.kind) : trimmedBadge

        return DropletTaskHint(
            symbolName: DropletTaskHint.symbolName(for: action.kind),
            stepLabel: context.stepLabel,
            actionKind: action.kind,
            badge: badge,
            text: finalText,
            countBadge: countBadge,
            trailingMetric: context.speed.metric,
            isStreamingSpeed: context.speed.isStreaming,
            isRunningTool: false,
            metaLine: context.metaLine,
            semanticKey: "step:\(context.stepIdx):\(actionIndex):\(action.kind.rawValue):\(finalText)"
        )
    }

    static func evaluateLiveWorkHint(from activity: LiveActivity) -> DropletTaskHint {
        let isCompact = activity.state == .compacting
        let isThinking = activity.state == .thinking
        let kind: ToolActionKind = (isCompact || isThinking) ? .think : .reply
        let rawDetail = cleanTargetLine(activity.detail, kind: kind)
        let fallback = liveWorkFallback(isCompact: isCompact, isThinking: isThinking)
        let text = rawDetail.isEmpty ? fallback : truncateByVisualUnits(rawDetail, limit: maxVisualUnits)
        let stepNum = activity.stepIdx.flatMap { $0 > 0 ? $0 : nil }
        let trailing = liveWorkTrailing(activity: activity, isCompact: isCompact, isThinking: isThinking)
        let meta = liveWorkMeta(stepNum: stepNum, isCompact: isCompact, isThinking: isThinking)
        let badge = isCompact
            ? L10n.tr("压缩", en: "Cmp")
            : (isThinking ? L10n.tr("思考", en: "Think") : L10n.tr("输出", en: "Reply"))
        let symbol = isCompact ? "arrow.down.right.and.arrow.up.left" : DropletTaskHint.symbolName(for: kind)
        let keyKind = isCompact ? "compacting" : (isThinking ? "thinking" : "streaming")

        return DropletTaskHint(
            symbolName: symbol,
            stepLabel: stepNum.map { "#\($0)" },
            actionKind: kind,
            badge: badge,
            text: text,
            countBadge: nil,
            trailingMetric: trailing,
            isStreamingSpeed: !isCompact,
            isRunningTool: false,
            isCompacting: isCompact,
            metaLine: meta,
            semanticKey: "live:\(keyKind):\(activity.stepIdx ?? -1)"
        )
    }

    static func liveWorkFallback(isCompact: Bool, isThinking: Bool) -> String {
        if isCompact {
            return L10n.tr("正在压缩历史上下文并生成摘要…", en: "Compacting history & summarizing…")
        }
        if isThinking {
            return L10n.tr("模型深度思考与规划中…", en: "Deep thinking & planning…")
        }
        return L10n.tr("模型正在流式生成回复…", en: "Streaming response…")
    }

    static func liveWorkTrailing(activity: LiveActivity, isCompact: Bool, isThinking: Bool) -> String {
        if activity.elapsedSec > 0 {
            let verb = isCompact
                ? L10n.tr("压缩", en: "Compact")
                : (isThinking ? L10n.tr("思考", en: "Think") : L10n.tr("生成", en: "Stream"))
            return String(format: "%@ %.1fs", verb, activity.elapsedSec)
        }
        if isCompact {
            return L10n.tr("压缩中", en: "Compacting")
        }
        if isThinking {
            return L10n.tr("思考中", en: "Thinking")
        }
        return L10n.tr("生成中", en: "Streaming")
    }

    static func liveWorkMeta(stepNum: Int?, isCompact: Bool, isThinking: Bool) -> String {
        if isCompact {
            return stepNum.map {
                L10n.tr("步骤 #\($0) · 上下文瘦身中", en: "Step #\($0) · Compacting context")
            } ?? L10n.tr("正在压缩上下文摘要…", en: "Compacting context summary…")
        }
        if isThinking {
            return stepNum.map {
                L10n.tr("步骤 #\($0) · 实时推理中", en: "Step #\($0) · Reasoning live")
            } ?? L10n.tr("正在生成思路链…", en: "Generating thought chain…")
        }
        return stepNum.map {
            L10n.tr("步骤 #\($0) · 实时流式输出中", en: "Step #\($0) · Streaming live")
        } ?? L10n.tr("正在实时流式输出…", en: "Streaming output live…")
    }

    static func evaluateToolHint(from activity: LiveActivity) -> DropletTaskHint {
        let resolvedKind = activity.actionKind ?? inferKindFromTitle(activity.title)
        let effectiveKind = resolvedKind ?? .tool
        let rawTarget = resolveRawTarget(from: activity)
        let finalText = formatHintText(
            rawTarget: rawTarget,
            kind: resolvedKind,
            emptyFallback: fallbackText(for: resolvedKind)
        )
        let stepLabel = activity.stepIdx.flatMap { $0 > 0 ? "#\($0)" : nil }
        let badge = extractBadgeFromTitle(activity.title) ?? DropletTaskHint.defaultBadge(for: effectiveKind)
        let trailingMetric = activity.elapsedSec > 0
            ? L10n.tr(
                String(format: "运行 %.1fs", activity.elapsedSec),
                en: String(format: "Running %.1fs", activity.elapsedSec)
            )
            : L10n.tr("运行中", en: "Running")
        let metaLine = buildRunningToolMetaLine(detail: activity.detail, kind: resolvedKind, primaryText: finalText)
        let stepKey = activity.stepIdx.map(String.init) ?? "none"
        let kindKey = resolvedKind?.rawValue ?? "tool"

        return DropletTaskHint(
            symbolName: DropletTaskHint.symbolName(for: effectiveKind),
            stepLabel: stepLabel,
            actionKind: effectiveKind,
            badge: badge,
            text: finalText,
            countBadge: nil,
            trailingMetric: trailingMetric,
            isStreamingSpeed: false,
            isRunningTool: true,
            metaLine: metaLine,
            // 绝不包含 elapsedSec，防止 0.7s 轮询刷新秒数时重复触发垂直滚动切换动画
            semanticKey: "tool:\(stepKey):\(kindKey):\(finalText)"
        )
    }

    static func buildRunningToolMetaLine(detail: String, kind: ToolActionKind?, primaryText: String) -> String {
        let fallback = L10n.tr("正在执行工具…", en: "Executing tool…")
        let cleaned = cleanTargetLine(detail, kind: kind)
        guard !cleaned.isEmpty, cleaned != primaryText else {
            return fallback
        }
        let truncated = truncateByVisualUnits(cleaned, limit: maxMetaVisualUnits)
        return truncated.isEmpty ? fallback : truncated
    }
}
