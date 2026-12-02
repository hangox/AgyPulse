import Foundation

/// 单个模型在当前会话内的 Prompt Cache 统计明细
public struct ModelCacheMetrics: Codable, Equatable, Sendable {
    /// 模型完整展示名称
    public let modelLabel: String
    /// 仅当该模型在本会话中只出现于单一编排阶段时为该阶段，否则为 nil
    public let dominantPhase: OrchestratorPhase?
    /// 该模型在本会话中执行的总步骤数
    public let stepCount: Int
    /// 该模型累计未命中输入 Token 数
    public let sumInput: Int
    /// 该模型累计命中缓存 Token 数
    public let sumCached: Int
    /// 该模型综合缓存命中率（0.0 ~ 100.0）
    public let cacheHitRate: Double
    /// 剔除首步冷启动与切换 0 缓存后的稳态加权命中率；无非冷启动样本时为 nil
    public let steadyCacheHitRate: Double?
    /// 跨模型/阶段切换首步 0 缓存次数
    public let transitionColdStartCount: Int
    /// 被剔除的冷启动 0 缓存总次数（含首步冷启动与切换冷启动）
    public let excludedColdStartCount: Int

    public init(
        modelLabel: String,
        dominantPhase: OrchestratorPhase? = nil,
        stepCount: Int,
        sumInput: Int,
        sumCached: Int,
        cacheHitRate: Double,
        steadyCacheHitRate: Double?,
        transitionColdStartCount: Int = 0,
        excludedColdStartCount: Int = 0
    ) {
        self.modelLabel = modelLabel
        self.dominantPhase = dominantPhase
        self.stepCount = stepCount
        self.sumInput = sumInput
        self.sumCached = sumCached
        self.cacheHitRate = cacheHitRate
        self.steadyCacheHitRate = steadyCacheHitRate
        self.transitionColdStartCount = transitionColdStartCount
        self.excludedColdStartCount = excludedColdStartCount
    }
}

/// 会话级去切换稳态缓存与分模型拆解统计（基于全量步骤聚合，不受分页截断影响）
public struct SessionCacheBreakdown: Codable, Equatable, Sendable {
    /// 剔除会话第 1 步冷启动及跨模型/阶段切换首步 0 缓存后的稳态加权命中率；无稳态样本时为 nil
    public let steadyCacheHitRate: Double?
    /// 稳态样本累计命中缓存 Token 数
    public let steadyCachedTokens: Int
    /// 稳态样本累计总上下文 Token 数
    public let steadyTotalTokens: Int
    /// 相邻步骤间发生编排阶段交接或模型/档位切换的总次数
    public let transitionCount: Int
    /// 切换首步发生 0 缓存冷启动的次数
    public let transitionColdStartCount: Int
    /// 是否剔除了全会话第 1 步冷启动 0 缓存
    public let excludedInitialColdStart: Bool
    /// 分模型缓存统计明细（编排模式下按规划 -> 执行 -> 未归类排序）
    public let perModel: [ModelCacheMetrics]

    public static let empty = SessionCacheBreakdown(
        steadyCacheHitRate: nil,
        steadyCachedTokens: 0,
        steadyTotalTokens: 0,
        transitionCount: 0,
        transitionColdStartCount: 0,
        excludedInitialColdStart: false,
        perModel: []
    )

    public init(
        steadyCacheHitRate: Double?,
        steadyCachedTokens: Int,
        steadyTotalTokens: Int,
        transitionCount: Int,
        transitionColdStartCount: Int,
        excludedInitialColdStart: Bool,
        perModel: [ModelCacheMetrics]
    ) {
        self.steadyCacheHitRate = steadyCacheHitRate
        self.steadyCachedTokens = steadyCachedTokens
        self.steadyTotalTokens = steadyTotalTokens
        self.transitionCount = transitionCount
        self.transitionColdStartCount = transitionColdStartCount
        self.excludedInitialColdStart = excludedInitialColdStart
        self.perModel = perModel
    }
}
