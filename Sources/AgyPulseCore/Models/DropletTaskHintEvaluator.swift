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
            let text = formatHintText(rawTarget: preview, kind: .think, emptyFallback: "思考与规划")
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
        parts.append("输出 \(step.outputTokens)")
        parts.append("上下文 \(TelemetryCopyFormatter.formatCompactTokens(step.contextTokens))")
        parts.append(String(format: "耗时 %.1fs", step.totalSec))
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
    static let badgeKindMap: [(badge: String, kind: ToolActionKind)] = [
        ("终端", .cmd),
        ("后台任务", .cmd),
        ("读取", .read),
        ("编辑", .edit),
        ("写入", .write),
        ("网页搜索", .web),
        ("插件市场", .plugin),
        ("子代理", .agent),
        ("消息", .agent),
        ("MCP", .mcp),
        ("提问", .reply),
        ("回复", .reply),
        ("思考", .think),
    ]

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
        let fallback = isCompact
            ? "正在压缩历史上下文并生成摘要…"
            : (isThinking ? "模型深度思考与规划中…" : "模型正在流式生成回复…")
        let text = rawDetail.isEmpty ? fallback : truncateByVisualUnits(rawDetail, limit: maxVisualUnits)
        let stepNum = activity.stepIdx.flatMap { $0 > 0 ? $0 : nil }
        let verb = isCompact ? "压缩" : (isThinking ? "思考" : "生成")
        let trailing = activity.elapsedSec > 0
            ? String(format: "%@ %.1fs", verb, activity.elapsedSec)
            : (isCompact ? "压缩中" : "\(verb)中")
        let meta = isCompact
            ? (stepNum.map { "步骤 #\($0) · 上下文瘦身中" } ?? "正在压缩上下文摘要…")
            : (stepNum.map { isThinking ? "步骤 #\($0) · 实时推理中" : "步骤 #\($0) · 实时流式输出中" }
                ?? (isThinking ? "正在生成思路链…" : "正在实时流式输出…"))
        let symbol = isCompact ? "arrow.down.right.and.arrow.up.left" : DropletTaskHint.symbolName(for: kind)
        let keyKind = isCompact ? "compacting" : (isThinking ? "thinking" : "streaming")

        return DropletTaskHint(
            symbolName: symbol,
            stepLabel: stepNum.map { "#\($0)" },
            actionKind: kind,
            badge: isCompact ? "压缩" : (isThinking ? "思考" : "输出"),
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
        let trailingMetric = activity.elapsedSec > 0 ? String(format: "运行 %.1fs", activity.elapsedSec) : "运行中"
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
        let cleaned = cleanTargetLine(detail, kind: kind)
        guard !cleaned.isEmpty, cleaned != primaryText else {
            return "正在执行工具…"
        }
        let truncated = truncateByVisualUnits(cleaned, limit: maxMetaVisualUnits)
        return truncated.isEmpty ? "正在执行工具…" : truncated
    }

    static func formatHintText(
        rawTarget: String,
        kind: ToolActionKind?,
        emptyFallback: String
    ) -> String {
        let strippedLineSuffix = kind == .read ? stripReadLineRangeSuffix(rawTarget) : rawTarget
        let normalizedPath = simplifyPathIfNeeded(strippedLineSuffix, kind: kind)
        let cleaned = cleanTargetLine(normalizedPath, kind: kind)
        guard !cleaned.isEmpty else {
            return emptyFallback
        }
        let truncated = truncateByVisualUnits(cleaned, limit: maxVisualUnits)
        return truncated.isEmpty ? emptyFallback : truncated
    }

    static func resolveRawTarget(from action: ToolAction) -> String {
        if action.kind == .cmd, action.text == "执行终端命令", !action.detail.isEmpty {
            return action.detail
        }
        if !action.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return action.text
        }
        return action.detail
    }

    static func fallbackText(for kind: ToolActionKind?) -> String {
        switch kind {
        case .cmd:
            return "执行命令…"
        case .think:
            return "思考中…"
        case .reply:
            return "已回复"
        default:
            return "执行工具…"
        }
    }

    static func cleanTargetLine(_ input: String, kind: ToolActionKind?) -> String {
        switch kind {
        case .web, .reply, .think:
            return ToolActionFormatter.cleanOneLine(input, maxLen: 120)
        default:
            // 保留文件名、终端命令与 MCP 工具名中的下划线、符号（仅折叠连续空白与换行）
            return input
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
        }
    }

    static func inferKindFromTitle(_ title: String) -> ToolActionKind? {
        for pair in badgeKindMap where title.contains("[\(pair.badge)]") {
            return pair.kind
        }
        return nil
    }

    static func extractBadgeFromTitle(_ title: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"^正在执行 \[([^\]]+)\]:"#),
              let match = regex.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
              let range = Range(match.range(at: 1), in: title) else {
            return nil
        }
        let badge = String(title[range]).trimmingCharacters(in: .whitespacesAndNewlines)
        return badge.isEmpty ? nil : badge
    }

    static func resolveRawTarget(from activity: LiveActivity) -> String {
        if let explicit = activity.actionTarget?.trimmingCharacters(in: .whitespacesAndNewlines),
           !explicit.isEmpty {
            return explicit
        }
        let fromTitle = stripExecutingPrefix(from: activity.title)
        if !fromTitle.isEmpty {
            return fromTitle
        }
        return activity.detail.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func stripExecutingPrefix(from title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("正在执行工具调用") else {
            return ""
        }
        if let range = trimmed.range(of: #"^正在执行 \[[^\]]+\]:\s*"#, options: .regularExpression) {
            return String(trimmed[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    static func stripReadLineRangeSuffix(_ input: String) -> String {
        input.replacingOccurrences(
            of: #"\s*\(L\d+-(?:\d+|end)\)$"#,
            with: "",
            options: .regularExpression
        )
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func simplifyPathIfNeeded(_ input: String, kind: ToolActionKind?) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("/"),
              kind != .mcp,
              !trimmed.hasPrefix(" ") else {
            return trimmed
        }

        let isLikelyPath = kind == .read
            || kind == .edit
            || kind == .write
            || trimmed.hasPrefix("/")
            || trimmed.hasPrefix("~/")
            || trimmed.hasPrefix("./")
            || !trimmed.contains(" ")

        guard isLikelyPath else {
            return trimmed
        }

        let cleanTrailing = trimmed.replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
        guard let slashIndex = cleanTrailing.lastIndex(of: "/") else {
            return trimmed
        }
        let basename = String(cleanTrailing[cleanTrailing.index(after: slashIndex)...])
        return basename.isEmpty ? trimmed : basename
    }

    static func truncateByVisualUnits(_ text: String, limit: Double) -> String {
        guard !text.isEmpty else { return "" }
        let total = visualWidth(of: text)
        guard total > limit else {
            return text
        }

        // 预留 1.0 单位给尾部省略号 "…"
        let budget = max(1.0, limit - 1.0)
        var used = 0.0
        var prefix = ""
        for ch in text {
            let weight = visualUnitWeight(of: ch)
            if used + weight > budget {
                break
            }
            prefix.append(ch)
            used += weight
        }
        let trimmedPrefix = prefix.trimmingCharacters(in: .whitespaces)
        return trimmedPrefix.isEmpty ? "…" : "\(trimmedPrefix)…"
    }

    static func visualWidth(of text: String) -> Double {
        text.reduce(0.0) { $0 + visualUnitWeight(of: $1) }
    }

    static func visualUnitWeight(of character: Character) -> Double {
        guard let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1 else {
            return 1.5
        }
        return scalar.isASCII ? 1.0 : 1.5
    }
}
