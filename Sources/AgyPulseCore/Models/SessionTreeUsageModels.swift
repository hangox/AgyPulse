import Foundation

/// 单个衍生子会话（Swarm 队友或 Subagent）的累计 Token 消耗明细
public struct DerivedChildSessionUsage: Codable, Equatable, Sendable, Identifiable {
    public var id: String { conversationId }
    public let conversationId: String
    public let displayName: String
    public let isSwarmMember: Bool
    public let depth: Int
    public let isRunning: Bool
    public let stepCount: Int
    public let inputTokens: Int
    public let cachedTokens: Int
    public let outputTokens: Int
    public let thinkingTokens: Int
    public let candidateTokens: Int
    public let totalDurationSec: Double

    public var totalTokens: Int {
        max(0, inputTokens) + max(0, cachedTokens) + max(0, outputTokens)
    }

    public var netTokens: Int {
        max(0, inputTokens) + max(0, outputTokens)
    }

    public init(
        conversationId: String,
        displayName: String,
        isSwarmMember: Bool = false,
        depth: Int = 1,
        isRunning: Bool = false,
        stepCount: Int = 0,
        inputTokens: Int = 0,
        cachedTokens: Int = 0,
        outputTokens: Int = 0,
        thinkingTokens: Int = 0,
        candidateTokens: Int = 0,
        totalDurationSec: Double = 0
    ) {
        self.conversationId = conversationId
        self.displayName = displayName
        self.isSwarmMember = isSwarmMember
        self.depth = max(1, depth)
        self.isRunning = isRunning
        self.stepCount = max(0, stepCount)
        self.inputTokens = max(0, inputTokens)
        self.cachedTokens = max(0, cachedTokens)
        self.outputTokens = max(0, outputTokens)
        self.thinkingTokens = max(0, thinkingTokens)
        self.candidateTokens = max(0, candidateTokens)
        self.totalDurationSec = max(0, totalDurationSec)
    }
}

/// 当前根会话名下全部衍生子会话的聚合消耗快照
public struct SessionTreeUsageSnapshot: Codable, Equatable, Sendable {
    public static let empty = SessionTreeUsageSnapshot(children: [])

    public let children: [DerivedChildSessionUsage]

    public var childCount: Int { children.count }
    public var hasDerivedUsage: Bool { !children.isEmpty }
    public var derivedStepCount: Int { children.reduce(0) { $0 + $1.stepCount } }
    public var derivedInputTokens: Int { children.reduce(0) { $0 + $1.inputTokens } }
    public var derivedCachedTokens: Int { children.reduce(0) { $0 + $1.cachedTokens } }
    public var derivedOutputTokens: Int { children.reduce(0) { $0 + $1.outputTokens } }
    public var derivedThinkingTokens: Int { children.reduce(0) { $0 + $1.thinkingTokens } }
    public var derivedCandidateTokens: Int { children.reduce(0) { $0 + $1.candidateTokens } }
    public var derivedTotalDurationSec: Double {
        ProtobufWireDecoder.roundTo1(children.reduce(0.0) { $0 + $1.totalDurationSec })
    }
    public var derivedTotalTokens: Int { derivedInputTokens + derivedCachedTokens + derivedOutputTokens }
    public var derivedNetTokens: Int { derivedInputTokens + derivedOutputTokens }

    public init(children: [DerivedChildSessionUsage] = []) {
        self.children = children
    }
}

/// 主会话 + 衍生子树合并后的统一会话口径真源（供状态条、Tooltip 与抽屉共用）
public struct SessionEffectiveUsage: Equatable, Sendable {
    public let mainInputTokens: Int
    public let mainCachedTokens: Int
    public let mainOutputTokens: Int
    public let mainThinkingTokens: Int
    public let mainCandidateTokens: Int
    public let mainStepCount: Int
    public let mainDurationSec: Double
    public let derivedChildren: [DerivedChildSessionUsage]
    public let derivedInputTokens: Int
    public let derivedCachedTokens: Int
    public let derivedOutputTokens: Int
    public let derivedThinkingTokens: Int
    public let derivedCandidateTokens: Int
    public let derivedStepCount: Int
    public let derivedDurationSec: Double

    public var mainTotalTokens: Int { mainInputTokens + mainCachedTokens + mainOutputTokens }
    public var derivedTotalTokens: Int { derivedInputTokens + derivedCachedTokens + derivedOutputTokens }
    public var derivedChildCount: Int { derivedChildren.count }
    public var hasDerivedChildren: Bool { !derivedChildren.isEmpty }
    public var totalInputTokens: Int { mainInputTokens + derivedInputTokens }
    public var totalCachedTokens: Int { mainCachedTokens + derivedCachedTokens }
    public var totalOutputTokens: Int { mainOutputTokens + derivedOutputTokens }
    public var totalThinkingTokens: Int { mainThinkingTokens + derivedThinkingTokens }
    public var totalCandidateTokens: Int { mainCandidateTokens + derivedCandidateTokens }
    public var totalTokens: Int { totalInputTokens + totalCachedTokens + totalOutputTokens }
    public var totalNetTokens: Int { totalInputTokens + totalOutputTokens }
    public var totalStepCount: Int { mainStepCount + derivedStepCount }
    public var totalDurationSec: Double { ProtobufWireDecoder.roundTo1(mainDurationSec + derivedDurationSec) }

    public var effectiveCacheHitRate: Double {
        let promptTotal = totalInputTokens + totalCachedTokens
        guard promptTotal > 0 else { return 0 }
        return ProtobufWireDecoder.roundTo1((Double(totalCachedTokens) / Double(promptTotal)) * 100.0)
    }

    /// 构造包含衍生子树消费的合并 Summary，供配额消耗率校准模型估算周额度占比
    public func mergedSummaryForBurnRate(base: ConversationSummaryMetrics) -> ConversationSummaryMetrics {
        guard hasDerivedChildren else { return base }
        return ConversationSummaryMetrics(
            stepCount: totalStepCount,
            latestStreamTps: base.latestStreamTps,
            latestE2eTps: base.latestE2eTps,
            latestTtftSec: base.latestTtftSec,
            latestContextTokens: base.latestContextTokens,
            latestOutputTokens: base.latestOutputTokens,
            avgStreamTps: base.avgStreamTps,
            avgE2eTps: base.avgE2eTps,
            peakStreamTps: base.peakStreamTps,
            sumInput: totalInputTokens,
            sumCached: totalCachedTokens,
            sumOutput: totalOutputTokens,
            sumThink: totalThinkingTokens,
            sumCandidate: totalCandidateTokens,
            cacheHitRate: effectiveCacheHitRate,
            totalDurationSec: totalDurationSec,
            compactCount: base.compactCount,
            lastCompactDurationSec: base.lastCompactDurationSec,
            cacheBreakdown: base.cacheBreakdown,
            latestStepEndedAtSec: base.latestStepEndedAtSec,
            latestStepModelId: base.latestStepModelId
        )
    }
}

public extension TelemetrySnapshot {
    /// 获取当前快照的统一会话消耗口径（自动包含名下 Swarm 与 Subagent 衍生子会话）
    var effectiveSessionUsage: SessionEffectiveUsage {
        SessionEffectiveUsage.combine(stats: stats, treeUsage: sessionTreeUsage)
    }
}

public extension SessionEffectiveUsage {
    /// 从单会话统计与可选衍生子树构造统一用量口径
    static func combine(
        stats: ConversationStatsSnapshot,
        treeUsage: SessionTreeUsageSnapshot = .empty
    ) -> SessionEffectiveUsage {
        let summary = stats.summary
        let hasMainSteps = stats.totalSteps > 0
        let mainStepCount = hasMainSteps ? max(stats.totalSteps, summary.stepCount) : 0
        return SessionEffectiveUsage(
            mainInputTokens: hasMainSteps ? max(0, summary.sumInput) : 0,
            mainCachedTokens: hasMainSteps ? max(0, summary.sumCached) : 0,
            mainOutputTokens: hasMainSteps ? max(0, summary.sumOutput) : 0,
            mainThinkingTokens: hasMainSteps ? max(0, summary.sumThink) : 0,
            mainCandidateTokens: hasMainSteps ? max(0, summary.sumCandidate) : 0,
            mainStepCount: mainStepCount,
            mainDurationSec: hasMainSteps ? max(0, summary.totalDurationSec) : 0,
            derivedChildren: treeUsage.children,
            derivedInputTokens: treeUsage.derivedInputTokens,
            derivedCachedTokens: treeUsage.derivedCachedTokens,
            derivedOutputTokens: treeUsage.derivedOutputTokens,
            derivedThinkingTokens: treeUsage.derivedThinkingTokens,
            derivedCandidateTokens: treeUsage.derivedCandidateTokens,
            derivedStepCount: treeUsage.derivedStepCount,
            derivedDurationSec: treeUsage.derivedTotalDurationSec
        )
    }
}
