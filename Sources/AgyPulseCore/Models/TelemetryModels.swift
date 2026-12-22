import Foundation

/// 工具或回复动作的语义分类（对齐 Sidecar 前端徽章样式与交互）
public enum ToolActionKind: String, Codable, Equatable, Sendable, CaseIterable {
    case cmd
    case read
    case edit
    case write
    case web
    case plugin
    case agent
    case mcp
    case reply
    case think
    case tool
}

/// 单步内聚合后的工具调用或文本响应摘要
public struct ToolAction: Codable, Equatable, Sendable {
    /// 单条动作允许保留的最大复制载荷字符数，防止大命令或长参数常驻内存
    public static let maxCopyPayloadLength = 2048

    /// 动作分类枚举
    public var kind: ToolActionKind
    /// 中文短徽章文案（如「终端」「读取」「编辑」）
    public var badge: String
    /// 主标题单行摘要
    public var text: String
    /// 悬停详情单行摘要
    public var detail: String
    /// 连续相同动作的合并计数
    public var count: Int
    /// 供时间轴步骤行悬停一键复制的完整终端命令或文件路径（限长 2048 字符）
    public var copyPayload: String?

    public init(
        kind: ToolActionKind,
        badge: String,
        text: String,
        detail: String,
        count: Int = 1,
        copyPayload: String? = nil
    ) {
        self.kind = kind
        self.badge = badge
        self.text = text
        self.detail = detail
        self.count = count
        self.copyPayload = Self.clampCopyPayload(copyPayload)
    }

    /// 截断并清洗复制载荷，空白返回 nil，超过 2048 字符截断以保护常驻内存
    public static func clampCopyPayload(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.count <= maxCopyPayloadLength {
            return trimmed
        }
        return String(trimmed.prefix(maxCopyPayloadLength))
    }
}

/// 单个 PLANNER_RESPONSE (step_type = 15) 步骤的速率与 Token 统计
public struct StepMetrics: Codable, Equatable, Sendable, Identifiable {
    public var id: Int { idx }
    /// 数据库步骤序号
    public var idx: Int
    /// 模型数值枚举 ID
    public var modelId: Int
    /// 可读模型显示名称
    public var modelLabel: String
    /// 首字延迟（秒，保留两位小数）
    public var ttftSec: Double
    /// 流式生成耗时（秒，保留两位小数）
    public var streamSec: Double
    /// 端到端总耗时（秒，保留两位小数）
    public var totalSec: Double
    /// 未命中缓存的新增输入 Token 数
    public var inputTokens: Int
    /// 命中缓存的输入 Token 数
    public var cachedTokens: Int
    /// 当前轮次上下文总量（inputTokens + cachedTokens）
    public var contextTokens: Int
    /// 思考链消耗 Token 数
    public var thinkingTokens: Int
    /// 正文候选输出 Token 数
    public var candidateTokens: Int
    /// 本步总输出 Token 数
    public var outputTokens: Int
    /// 纯流式生成速率（streamSec >= 0.5 时有效，否则为 nil）
    public var streamTps: Double?
    /// 含 TTFT 的端到端速率（tok/s）
    public var e2eTps: Double
    /// 图表与列表主展示速率（优先 streamTps，回退 e2eTps）
    public var displayTps: Double
    /// 是否为短耗时单包返回（streamSec < 0.5）
    public var isOneShot: Bool
    /// 聚合后的动作列表
    public var actions: [ToolAction]
    /// 思考内容单行预览
    public var thinkingPreview: String
    /// 综合编排模式下本步所属阶段（规划 / 执行；普通单模型会话或非编排轮次为 nil）
    public var orchestratorPhase: OrchestratorPhase?
    /// 步骤开始时间（Unix 秒，缺少时为 nil）
    public var startedAtSec: Double?
    /// 步骤完成时间（Unix 秒，缺少时为 nil）
    public var endedAtSec: Double?

    public init(
        idx: Int,
        modelId: Int,
        modelLabel: String,
        ttftSec: Double,
        streamSec: Double,
        totalSec: Double,
        inputTokens: Int,
        cachedTokens: Int,
        contextTokens: Int,
        thinkingTokens: Int,
        candidateTokens: Int,
        outputTokens: Int,
        streamTps: Double?,
        e2eTps: Double,
        displayTps: Double,
        isOneShot: Bool,
        actions: [ToolAction],
        thinkingPreview: String,
        orchestratorPhase: OrchestratorPhase? = nil,
        startedAtSec: Double? = nil,
        endedAtSec: Double? = nil
    ) {
        self.idx = idx
        self.modelId = modelId
        self.modelLabel = modelLabel
        self.ttftSec = ttftSec
        self.streamSec = streamSec
        self.totalSec = totalSec
        self.inputTokens = inputTokens
        self.cachedTokens = cachedTokens
        self.contextTokens = contextTokens
        self.thinkingTokens = thinkingTokens
        self.candidateTokens = candidateTokens
        self.outputTokens = outputTokens
        self.streamTps = streamTps
        self.e2eTps = e2eTps
        self.displayTps = displayTps
        self.isOneShot = isOneShot
        self.actions = actions
        self.thinkingPreview = thinkingPreview
        self.orchestratorPhase = orchestratorPhase
        self.startedAtSec = startedAtSec
        self.endedAtSec = endedAtSec
    }
}

/// 会话全量汇总统计指标（不受分页截断影响）
public struct ConversationSummaryMetrics: Codable, Equatable, Sendable {
    public var stepCount: Int
    public var latestStreamTps: Double
    public var latestE2eTps: Double
    public var latestTtftSec: Double
    public var latestContextTokens: Int
    public var latestOutputTokens: Int
    public var avgStreamTps: Double
    public var avgE2eTps: Double
    public var peakStreamTps: Double
    public var sumInput: Int
    public var sumCached: Int
    public var sumOutput: Int
    public var sumThink: Int
    public var sumCandidate: Int
    public var cacheHitRate: Double
    public var totalDurationSec: Double
    public var compactCount: Int
    public var lastCompactDurationSec: Double?
    public var cacheBreakdown: SessionCacheBreakdown
    public var latestStepEndedAtSec: Double?
    public var latestStepModelId: Int?

    public static let empty = ConversationSummaryMetrics(
        stepCount: 0,
        latestStreamTps: 0,
        latestE2eTps: 0,
        latestTtftSec: 0,
        latestContextTokens: 0,
        latestOutputTokens: 0,
        avgStreamTps: 0,
        avgE2eTps: 0,
        peakStreamTps: 0,
        sumInput: 0,
        sumCached: 0,
        sumOutput: 0,
        sumThink: 0,
        sumCandidate: 0,
        cacheHitRate: 0,
        totalDurationSec: 0,
        compactCount: 0,
        lastCompactDurationSec: nil,
        cacheBreakdown: .empty,
        latestStepEndedAtSec: nil,
        latestStepModelId: nil
    )

    public init(
        stepCount: Int,
        latestStreamTps: Double,
        latestE2eTps: Double,
        latestTtftSec: Double,
        latestContextTokens: Int,
        latestOutputTokens: Int,
        avgStreamTps: Double,
        avgE2eTps: Double,
        peakStreamTps: Double,
        sumInput: Int,
        sumCached: Int,
        sumOutput: Int,
        sumThink: Int,
        sumCandidate: Int,
        cacheHitRate: Double,
        totalDurationSec: Double = 0,
        compactCount: Int = 0,
        lastCompactDurationSec: Double? = nil,
        cacheBreakdown: SessionCacheBreakdown = .empty,
        latestStepEndedAtSec: Double? = nil,
        latestStepModelId: Int? = nil
    ) {
        self.stepCount = stepCount
        self.latestStreamTps = latestStreamTps
        self.latestE2eTps = latestE2eTps
        self.latestTtftSec = latestTtftSec
        self.latestContextTokens = latestContextTokens
        self.latestOutputTokens = latestOutputTokens
        self.avgStreamTps = avgStreamTps
        self.avgE2eTps = avgE2eTps
        self.peakStreamTps = peakStreamTps
        self.sumInput = sumInput
        self.sumCached = sumCached
        self.sumOutput = sumOutput
        self.sumThink = sumThink
        self.sumCandidate = sumCandidate
        self.cacheHitRate = cacheHitRate
        self.totalDurationSec = totalDurationSec
        self.compactCount = compactCount
        self.lastCompactDurationSec = lastCompactDurationSec
        self.cacheBreakdown = cacheBreakdown
        self.latestStepEndedAtSec = latestStepEndedAtSec
        self.latestStepModelId = latestStepModelId
    }

    /// 向后兼容解码：历史 JSON 缺少耗时或压缩次数时安全回退为 nil / 0
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.stepCount = try container.decode(Int.self, forKey: .stepCount)
        self.latestStreamTps = try container.decode(Double.self, forKey: .latestStreamTps)
        self.latestE2eTps = try container.decode(Double.self, forKey: .latestE2eTps)
        self.latestTtftSec = try container.decode(Double.self, forKey: .latestTtftSec)
        self.latestContextTokens = try container.decode(Int.self, forKey: .latestContextTokens)
        self.latestOutputTokens = try container.decode(Int.self, forKey: .latestOutputTokens)
        self.avgStreamTps = try container.decode(Double.self, forKey: .avgStreamTps)
        self.avgE2eTps = try container.decode(Double.self, forKey: .avgE2eTps)
        self.peakStreamTps = try container.decode(Double.self, forKey: .peakStreamTps)
        self.sumInput = try container.decode(Int.self, forKey: .sumInput)
        self.sumCached = try container.decode(Int.self, forKey: .sumCached)
        self.sumOutput = try container.decode(Int.self, forKey: .sumOutput)
        self.sumThink = try container.decode(Int.self, forKey: .sumThink)
        self.sumCandidate = try container.decode(Int.self, forKey: .sumCandidate)
        self.cacheHitRate = try container.decode(Double.self, forKey: .cacheHitRate)
        self.totalDurationSec = try container.decodeIfPresent(Double.self, forKey: .totalDurationSec) ?? 0
        self.compactCount = try container.decodeIfPresent(Int.self, forKey: .compactCount) ?? 0
        self.lastCompactDurationSec = try container.decodeIfPresent(Double.self, forKey: .lastCompactDurationSec)
        self.cacheBreakdown = try container.decodeIfPresent(
            SessionCacheBreakdown.self,
            forKey: .cacheBreakdown
        ) ?? .empty
        self.latestStepEndedAtSec = try container.decodeIfPresent(Double.self, forKey: .latestStepEndedAtSec)
        self.latestStepModelId = try container.decodeIfPresent(Int.self, forKey: .latestStepModelId)
    }
}

/// 单个会话解析后的完整快照（含分页步骤、24 步趋势、全量汇总与窗口用户输入；Codable 实现见 UserInputEntry.swift）
public struct ConversationStatsSnapshot: Equatable, Sendable {
    public var conversationId: String
    public var exists: Bool
    public var activeModel: String
    public var modelsUsed: [String]
    public var liveActivity: LiveActivity
    public var steps: [StepMetrics]
    public var trendSteps: [StepMetrics]
    public var totalSteps: Int
    public var hasMoreSteps: Bool
    public var cappedByMaxLimit: Bool
    public var appliedLimit: Int
    public var maxStepLimit: Int
    public var stepsFingerprint: String
    public var summary: ConversationSummaryMetrics
    public var orchestrator: OrchestratorSessionInfo?
    public var userInputs: [UserInputEntry]
    public var compactSteps: [CompactStepEntry]
    public var contextComposition: ContextCompositionSnapshot?
    /// 宿主真实上报的模型上下文窗口上限（非 nil 时优先于静态估算上限，供 Codex 等多宿主精准对齐）
    public var contextWindowTokens: Int?

    public init(
        conversationId: String,
        exists: Bool,
        activeModel: String,
        modelsUsed: [String],
        liveActivity: LiveActivity,
        steps: [StepMetrics],
        trendSteps: [StepMetrics],
        totalSteps: Int,
        hasMoreSteps: Bool,
        cappedByMaxLimit: Bool,
        appliedLimit: Int,
        maxStepLimit: Int,
        stepsFingerprint: String,
        summary: ConversationSummaryMetrics,
        orchestrator: OrchestratorSessionInfo? = nil,
        userInputs: [UserInputEntry] = [],
        compactSteps: [CompactStepEntry] = [],
        contextComposition: ContextCompositionSnapshot? = nil,
        contextWindowTokens: Int? = nil
    ) {
        self.conversationId = conversationId
        self.exists = exists
        self.activeModel = activeModel
        self.modelsUsed = modelsUsed
        self.liveActivity = liveActivity
        self.steps = steps
        self.trendSteps = trendSteps
        self.totalSteps = totalSteps
        self.hasMoreSteps = hasMoreSteps
        self.cappedByMaxLimit = cappedByMaxLimit
        self.appliedLimit = appliedLimit
        self.maxStepLimit = maxStepLimit
        self.stepsFingerprint = stepsFingerprint
        self.summary = summary
        self.orchestrator = orchestrator
        self.userInputs = userInputs
        self.compactSteps = compactSteps
        self.contextComposition = contextComposition
        self.contextWindowTokens = contextWindowTokens
    }

    public static func empty(
        conversationId: String = "",
        appliedLimit: Int = 40,
        maxStepLimit: Int = 2000
    ) -> ConversationStatsSnapshot {
        let fpPrefix = conversationId.isEmpty ? "empty" : conversationId
        return ConversationStatsSnapshot(
            conversationId: conversationId,
            exists: false,
            activeModel: "-",
            modelsUsed: [],
            liveActivity: .waitingForData,
            steps: [],
            trendSteps: [],
            totalSteps: 0,
            hasMoreSteps: false,
            cappedByMaxLimit: false,
            appliedLimit: appliedLimit,
            maxStepLimit: maxStepLimit,
            stepsFingerprint: "\(fpPrefix):0:-1:0:0",
            summary: .empty,
            orchestrator: nil,
            userInputs: [],
            compactSteps: []
        )
    }
}
