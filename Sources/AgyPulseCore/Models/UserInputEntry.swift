import Foundation

/// 步骤时间轴中展示的用户输入条目（对应 SQLite `steps` 表 `step_type = 14`，独立旁路承载不污染模型步指标）
public struct UserInputEntry: Codable, Equatable, Sendable, Identifiable {
    public var id: Int { idx }
    /// 数据库步骤序号
    public var idx: Int
    /// 发送时间戳（Unix 秒，缺失或无效时为 0）
    public var timestampSec: Double
    /// 单行展示摘要（折叠空白并保留 `#`/`_`/`` ` `` 原字符；纯附件无文字时为空串）
    public var previewText: String
    /// 限长 2048 字符的用户输入原文（供点击展开与一键复制）
    public var fullText: String
    /// 附件或图片数量（来自 `f19.f9`）
    public var attachmentCount: Int
    /// 是否为手动 `/compact` 指令
    public var isManualCompact: Bool

    public init(
        idx: Int,
        timestampSec: Double = 0,
        previewText: String,
        fullText: String,
        attachmentCount: Int = 0,
        isManualCompact: Bool = false
    ) {
        self.idx = idx
        self.timestampSec = timestampSec
        self.previewText = previewText
        self.fullText = fullText
        self.attachmentCount = attachmentCount
        self.isManualCompact = isManualCompact
    }
}

/// 为 `ConversationStatsSnapshot` 提供包含 `userInputs` 缺省兜底的向后兼容 Codable 实现
extension ConversationStatsSnapshot: Codable {
    enum CodingKeys: String, CodingKey {
        case conversationId
        case exists
        case activeModel
        case modelsUsed
        case liveActivity
        case steps
        case trendSteps
        case totalSteps
        case hasMoreSteps
        case cappedByMaxLimit
        case appliedLimit
        case maxStepLimit
        case stepsFingerprint
        case summary
        case orchestrator
        case userInputs
        case compactSteps
        case contextComposition
        case contextWindowTokens
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            conversationId: try container.decode(String.self, forKey: .conversationId),
            exists: try container.decode(Bool.self, forKey: .exists),
            activeModel: try container.decode(String.self, forKey: .activeModel),
            modelsUsed: try container.decode([String].self, forKey: .modelsUsed),
            liveActivity: try container.decode(LiveActivity.self, forKey: .liveActivity),
            steps: try container.decode([StepMetrics].self, forKey: .steps),
            trendSteps: try container.decode([StepMetrics].self, forKey: .trendSteps),
            totalSteps: try container.decode(Int.self, forKey: .totalSteps),
            hasMoreSteps: try container.decode(Bool.self, forKey: .hasMoreSteps),
            cappedByMaxLimit: try container.decode(Bool.self, forKey: .cappedByMaxLimit),
            appliedLimit: try container.decode(Int.self, forKey: .appliedLimit),
            maxStepLimit: try container.decode(Int.self, forKey: .maxStepLimit),
            stepsFingerprint: try container.decode(String.self, forKey: .stepsFingerprint),
            summary: try container.decode(ConversationSummaryMetrics.self, forKey: .summary),
            orchestrator: try container.decodeIfPresent(OrchestratorSessionInfo.self, forKey: .orchestrator),
            userInputs: try container.decodeIfPresent([UserInputEntry].self, forKey: .userInputs) ?? [],
            compactSteps: try container.decodeIfPresent([CompactStepEntry].self, forKey: .compactSteps) ?? [],
            contextComposition: try container.decodeIfPresent(ContextCompositionSnapshot.self, forKey: .contextComposition),
            contextWindowTokens: try container.decodeIfPresent(Int.self, forKey: .contextWindowTokens)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(conversationId, forKey: .conversationId)
        try container.encode(exists, forKey: .exists)
        try container.encode(activeModel, forKey: .activeModel)
        try container.encode(modelsUsed, forKey: .modelsUsed)
        try container.encode(liveActivity, forKey: .liveActivity)
        try container.encode(steps, forKey: .steps)
        try container.encode(trendSteps, forKey: .trendSteps)
        try container.encode(totalSteps, forKey: .totalSteps)
        try container.encode(hasMoreSteps, forKey: .hasMoreSteps)
        try container.encode(cappedByMaxLimit, forKey: .cappedByMaxLimit)
        try container.encode(appliedLimit, forKey: .appliedLimit)
        try container.encode(maxStepLimit, forKey: .maxStepLimit)
        try container.encode(stepsFingerprint, forKey: .stepsFingerprint)
        try container.encode(summary, forKey: .summary)
        try container.encodeIfPresent(orchestrator, forKey: .orchestrator)
        try container.encode(userInputs, forKey: .userInputs)
        try container.encode(compactSteps, forKey: .compactSteps)
        try container.encodeIfPresent(contextComposition, forKey: .contextComposition)
        try container.encodeIfPresent(contextWindowTokens, forKey: .contextWindowTokens)
    }
}
