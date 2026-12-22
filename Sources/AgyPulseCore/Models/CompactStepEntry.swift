import Foundation

/// 步骤时间轴中展示的上下文压缩步骤条目（对应 SQLite `steps` 表 `step_type = 23`，独立旁路承载不污染模型步指标）
public struct CompactStepEntry: Codable, Equatable, Sendable, Identifiable {
    /// 允许保留的完整压缩摘要最大字符数，防止超大 BLOB 文本常驻内存
    public static let maxSummaryCopyLength = 16_384
    /// 展开预览卡片展示的摘要最大字符数
    public static let maxSummaryPreviewLength = 600

    public var id: Int { idx }
    /// 数据库步骤序号
    public var idx: Int
    /// 压缩所用模型的数值枚举 ID（缺失时为 0）
    public var modelId: Int
    /// 压缩所用模型的可读名称（缺失时为空串）
    public var modelLabel: String
    /// 是否由用户手动 `/compact` 指令触发
    public var isManual: Bool
    /// 压缩总耗时（秒，超过 600s 或无效时为 nil）
    public var durationSec: Double?
    /// 压缩开始时间（Unix 秒，缺失或无效时为 0）
    public var startedAtSec: Double
    /// 未命中缓存的输入 Token 数
    public var inputTokens: Int
    /// 命中缓存的输入 Token 数
    public var cachedTokens: Int
    /// 本次压缩总输出 Token 数
    public var outputTokens: Int
    /// 思考链消耗 Token 数
    public var thinkingTokens: Int
    /// 正文候选输出 Token 数
    public var candidateTokens: Int
    /// 会话内 1-based 压缩序号（无法确定时为 0）
    public var compactSequence: Int
    /// 上一次压缩步骤序号（首次或缺失时为 nil）
    public var previousCompactIdx: Int?
    /// 清洗后摘要原文字符数
    public var summaryCharCount: Int
    /// 折叠空行并截断至 `maxSummaryPreviewLength` 的摘要预览
    public var summaryPreview: String
    /// 截断至 `maxSummaryCopyLength` 的可复制摘要正文
    public var summaryCopyText: String
    /// 结转保留的历史用户消息数
    public var retainedUserMessageCount: Int
    /// 结转保留的产物/文件引用数
    public var retainedArtifactCount: Int
    /// 结转保留的子代理引用数
    public var retainedSubagentCount: Int
    /// 压缩前最近一次模型步的上下文 Token 数
    public var beforeContextTokens: Int?
    /// 压缩后首次模型步的上下文 Token 数
    public var afterContextTokens: Int?

    /// 压缩调用读取的总上下文 Token 数
    public var contextTokens: Int {
        max(0, inputTokens) + max(0, cachedTokens)
    }

    public init(
        idx: Int,
        modelId: Int = 0,
        modelLabel: String = "",
        isManual: Bool = false,
        durationSec: Double? = nil,
        startedAtSec: Double = 0,
        inputTokens: Int = 0,
        cachedTokens: Int = 0,
        outputTokens: Int = 0,
        thinkingTokens: Int = 0,
        candidateTokens: Int = 0,
        compactSequence: Int = 0,
        previousCompactIdx: Int? = nil,
        summaryCharCount: Int = 0,
        summaryPreview: String = "",
        summaryCopyText: String = "",
        retainedUserMessageCount: Int = 0,
        retainedArtifactCount: Int = 0,
        retainedSubagentCount: Int = 0,
        beforeContextTokens: Int? = nil,
        afterContextTokens: Int? = nil
    ) {
        self.idx = idx
        self.modelId = modelId
        self.modelLabel = modelLabel
        self.isManual = isManual
        self.durationSec = durationSec
        self.startedAtSec = startedAtSec
        self.inputTokens = inputTokens
        self.cachedTokens = cachedTokens
        self.outputTokens = outputTokens
        self.thinkingTokens = thinkingTokens
        self.candidateTokens = candidateTokens
        self.compactSequence = compactSequence
        self.previousCompactIdx = previousCompactIdx
        self.summaryCharCount = summaryCharCount
        self.summaryPreview = summaryPreview
        self.summaryCopyText = summaryCopyText
        self.retainedUserMessageCount = retainedUserMessageCount
        self.retainedArtifactCount = retainedArtifactCount
        self.retainedSubagentCount = retainedSubagentCount
        self.beforeContextTokens = beforeContextTokens
        self.afterContextTokens = afterContextTokens
    }
}
