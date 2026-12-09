import Foundation

/// 上下文组成桶分类（严格对应状态条抽屉 4 段克制色阶）
public enum ContextCompositionCategory: String, Codable, Equatable, Sendable, CaseIterable {
    case systemAndTools
    case toolOutput
    case conversation
    case images
}

/// 从 `gen_metadata` 最新一行流式统计出的上下文组成原始估算快照（零 BLOB 驻留）
public struct ContextCompositionSnapshot: Codable, Equatable, Sendable {
    public var genMetadataIdx: Int
    public var systemPromptEstTokens: Int
    public var toolDefinitionsEstTokens: Int
    public var toolDefinitionCount: Int
    public var toolOutputTerminalEstTokens: Int
    public var toolOutputFileReadEstTokens: Int
    public var toolOutputSearchMcpEstTokens: Int
    public var toolOutputOtherEstTokens: Int
    public var userAndSystemMsgEstTokens: Int
    public var modelAndThinkingEstTokens: Int
    public var imageCount: Int
    public var imageEstTokens: Int

    public init(
        genMetadataIdx: Int = -1,
        systemPromptEstTokens: Int = 0,
        toolDefinitionsEstTokens: Int = 0,
        toolDefinitionCount: Int = 0,
        toolOutputTerminalEstTokens: Int = 0,
        toolOutputFileReadEstTokens: Int = 0,
        toolOutputSearchMcpEstTokens: Int = 0,
        toolOutputOtherEstTokens: Int = 0,
        userAndSystemMsgEstTokens: Int = 0,
        modelAndThinkingEstTokens: Int = 0,
        imageCount: Int = 0,
        imageEstTokens: Int = 0
    ) {
        self.genMetadataIdx = genMetadataIdx
        self.systemPromptEstTokens = systemPromptEstTokens
        self.toolDefinitionsEstTokens = toolDefinitionsEstTokens
        self.toolDefinitionCount = toolDefinitionCount
        self.toolOutputTerminalEstTokens = toolOutputTerminalEstTokens
        self.toolOutputFileReadEstTokens = toolOutputFileReadEstTokens
        self.toolOutputSearchMcpEstTokens = toolOutputSearchMcpEstTokens
        self.toolOutputOtherEstTokens = toolOutputOtherEstTokens
        self.userAndSystemMsgEstTokens = userAndSystemMsgEstTokens
        self.modelAndThinkingEstTokens = modelAndThinkingEstTokens
        self.imageCount = imageCount
        self.imageEstTokens = imageEstTokens
    }

    /// 固定底座估算 Token（系统指令 + 工具定义）
    public var systemAndToolsEstTokens: Int {
        max(0, systemPromptEstTokens) + max(0, toolDefinitionsEstTokens)
    }

    /// 工具返回输出估算 Token（终端 + 读取文件 + 检索/MCP + 其他工具）
    public var toolOutputEstTokens: Int {
        max(0, toolOutputTerminalEstTokens)
            + max(0, toolOutputFileReadEstTokens)
            + max(0, toolOutputSearchMcpEstTokens)
            + max(0, toolOutputOtherEstTokens)
    }

    /// 对话与思考估算 Token（用户/系统消息 + 模型回复/思考/工具入参）
    public var conversationEstTokens: Int {
        max(0, userAndSystemMsgEstTokens) + max(0, modelAndThinkingEstTokens)
    }

    /// 全部组成估算 Token 总和
    public var totalEstTokens: Int {
        systemAndToolsEstTokens + toolOutputEstTokens + conversationEstTokens + max(0, imageEstTokens)
    }

    /// 是否存在有效的上下文组成数据
    public var hasValidData: Bool {
        totalEstTokens > 0
    }
}

/// 抽屉主视觉上下文进度条上的单个已校准分段模型
public struct ComposerStatusBarDrawerContextSegment: Equatable, Sendable, Identifiable {
    public var id: String { category.rawValue }
    public let category: ContextCompositionCategory
    public let title: String
    public let tokens: Int
    public let ratioOfCap: Double
    public let shareOfUsedPct: Double
    public let detailSubtitle: String

    public init(
        category: ContextCompositionCategory,
        title: String,
        tokens: Int,
        ratioOfCap: Double,
        shareOfUsedPct: Double,
        detailSubtitle: String
    ) {
        self.category = category
        self.title = title
        self.tokens = tokens
        self.ratioOfCap = ratioOfCap
        self.shareOfUsedPct = shareOfUsedPct
        self.detailSubtitle = detailSubtitle
    }
}
