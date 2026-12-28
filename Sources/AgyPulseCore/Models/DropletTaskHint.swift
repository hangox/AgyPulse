import Foundation

/// 静态会话回顾卡片专用载荷（承载版式 A AI 叙事回顾与版式 C 本地问/答兜底双形态）
public struct DropletRecapPayload: Equatable, Sendable {
    public let title: String
    public let rightMeta: String
    public let isLoading: Bool
    /// 版式 A · AI 总结的 1～2 句进展与下一步（nil 时退回版式 C 问/答兜底）
    public let narrativeText: String?
    /// 版式 C · 最近一次有效用户提问
    public let askText: String?
    /// 版式 C · 最近一步动作徽章（如「回复」「编辑」「终端」）
    public let answerBadge: String?
    /// 版式 C · 最近一步动作或回复摘要
    public let answerText: String?
    /// 底栏左段指标（如 `2.5 Pro · 双相 · 38步`）
    public let footerPrefix: String
    /// 底栏右段上下文占用文本（如 `上下文 182k (36%)`）
    public let contextText: String
    /// 上下文警戒等级（控制底部上下文高亮着色）
    public let contextSeverity: ContextRingSeverity

    public init(
        title: String,
        rightMeta: String,
        isLoading: Bool = false,
        narrativeText: String? = nil,
        askText: String? = nil,
        answerBadge: String? = nil,
        answerText: String? = nil,
        footerPrefix: String,
        contextText: String,
        contextSeverity: ContextRingSeverity = .normal
    ) {
        self.title = title
        self.rightMeta = rightMeta
        self.isLoading = isLoading
        self.narrativeText = narrativeText
        self.askText = askText
        self.answerBadge = answerBadge
        self.answerText = answerText
        self.footerPrefix = footerPrefix
        self.contextText = contextText
        self.contextSeverity = contextSeverity
    }
}

/// 水滴头顶双行液态时间轴卡片（兼容旧 3 参数预览初始化器）的展示数据模型
public struct DropletTaskHint: Equatable, Sendable {
    /// 工作态和增量步骤共用时间轴排版。复盘卡即使有元信息也走独立交互路径。
    public var isTimelineCard: Bool { recapPayload == nil && metaLine != nil }

    /// SF Symbol 极细单色微图标名称（保留以兼容轻量预览场景）
    public let symbolName: String
    /// 步骤编号标签（如 `#733`，运行中工具或旧预览可为 nil）
    public let stepLabel: String?
    /// 工具或回复动作的语义分类（决定胶囊徽章色板）
    public let actionKind: ToolActionKind
    /// 胶囊短徽章文案（如「回复」「读取」「编辑」「终端」）
    public let badge: String
    /// 第 1 行主摘要文本
    public let text: String
    /// 批量动作折叠角标（如 `×3`），单条动作时为 nil
    public let countBadge: String?
    /// 右侧速率或实时耗时文案（如 `210.2 tok/s` 或 `运行 4.1s`）
    public let trailingMetric: String?
    /// 是否使用流式生成速率强调样式（蓝色粗体）
    public let isStreamingSpeed: Bool
    /// 是否为运行中工具实时状态（暖琥珀色实时秒表）
    public let isRunningTool: Bool
    /// 是否为上下文压缩进行中状态（青碧色胶囊徽章与右侧计时）
    public let isCompacting: Bool
    /// 是否为切换会话微胶囊提示（晴海蓝胶囊徽章）
    public let isSessionSwitch: Bool
    /// 第 2 行附属元信息（如 `2.5 Flash · 输出 1198 · 上下文 447.1k · 耗时 25.8s`）
    public let metaLine: String?
    /// 用于去重与触发垂直滚动切换动画的语义稳定键（禁止包含易变秒表数值）
    public let semanticKey: String
    /// 可选静态会话切换回顾载荷（非 nil 时使用专属静态回顾卡渲染）
    public let recapPayload: DropletRecapPayload?

    /// 完整双行时间轴卡片初始化器
    public init(
        symbolName: String,
        stepLabel: String?,
        actionKind: ToolActionKind,
        badge: String,
        text: String,
        countBadge: String? = nil,
        trailingMetric: String? = nil,
        isStreamingSpeed: Bool = false,
        isRunningTool: Bool = false,
        isCompacting: Bool = false,
        isSessionSwitch: Bool = false,
        metaLine: String? = nil,
        semanticKey: String,
        recapPayload: DropletRecapPayload? = nil
    ) {
        self.symbolName = symbolName
        self.stepLabel = stepLabel
        self.actionKind = actionKind
        self.badge = badge
        self.text = text
        self.countBadge = countBadge
        self.trailingMetric = trailingMetric
        self.isStreamingSpeed = isStreamingSpeed
        self.isRunningTool = isRunningTool
        self.isCompacting = isCompacting
        self.isSessionSwitch = isSessionSwitch
        self.metaLine = metaLine
        self.semanticKey = semanticKey
        self.recapPayload = recapPayload
    }

    /// 向后兼容 3 参数便捷构造器（供设置预览等轻量场景无缝复用）
    public init(symbolName: String, text: String, semanticKey: String) {
        let inferredKind = Self.kind(forSymbolName: symbolName)
        self.init(
            symbolName: symbolName,
            stepLabel: nil,
            actionKind: inferredKind,
            badge: Self.defaultBadge(for: inferredKind),
            text: text,
            countBadge: nil,
            trailingMetric: nil,
            isStreamingSpeed: false,
            isRunningTool: false,
            isCompacting: false,
            isSessionSwitch: false,
            metaLine: nil,
            semanticKey: semanticKey
        )
    }
}

public extension DropletTaskHint {
    private static let kindSymbolMap: [ToolActionKind: String] = [
        .cmd: "terminal",
        .read: "doc.text",
        .edit: "pencil",
        .write: "square.and.pencil",
        .web: "magnifyingglass",
        .plugin: "puzzlepiece",
        .agent: "person.2",
        .mcp: "powerplug",
        .reply: "bubble.left",
        .think: "sparkles",
        .tool: "wrench",
    ]

    /// 根据动作语义分类获取对应 SF Symbol 微图标
    static func symbolName(for kind: ToolActionKind?) -> String {
        guard let kind else { return "wrench" }
        return kindSymbolMap[kind] ?? "wrench"
    }

    /// 根据动作语义分类获取默认本地化短徽章
    static func defaultBadge(for kind: ToolActionKind?) -> String {
        guard let kind else { return L10n.tr("工具", en: "Tool") }
        let zhBadges: [ToolActionKind: String] = [
            .cmd: "终端", .read: "读取", .edit: "编辑", .write: "写入", .web: "搜索",
            .plugin: "插件", .agent: "子代理", .mcp: "MCP", .reply: "回复", .think: "推理", .tool: "工具",
        ]
        let enBadges: [ToolActionKind: String] = [
            .cmd: "Cmd", .read: "Read", .edit: "Edit", .write: "Write", .web: "Web",
            .plugin: "Plugin", .agent: "Agent", .mcp: "MCP", .reply: "Reply", .think: "Think", .tool: "Tool",
        ]
        return L10n.isEnglish ? (enBadges[kind] ?? "Tool") : (zhBadges[kind] ?? "工具")
    }

    /// 根据微图标名称反向推断动作语义分类（供便捷预览构造器使用）
    static func kind(forSymbolName symbolName: String) -> ToolActionKind {
        kindSymbolMap.first { $0.value == symbolName }?.key ?? .tool
    }
}
