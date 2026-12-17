import Foundation

/// 抽屉摘要流第 4 列：当前会话消耗展示模型（自动含 Swarm 与 Subagent 衍生子会话）
public struct ComposerStatusBarDrawerSessionColumn: Equatable, Sendable {
    public static let empty = ComposerStatusBarDrawerSessionColumn(
        hasData: false,
        totalTokens: 0,
        inputTokens: 0,
        cachedTokens: 0,
        outputTokens: 0,
        thinkingTokens: 0,
        candidateTokens: 0,
        netTokens: 0,
        stepCount: 0,
        totalDurationSec: 0,
        totalTokensText: "-",
        metaBadgeText: "-",
        subtitleText: L10n.tr("等待会话记录", en: "No usage yet"),
        netTokensText: "0",
        cacheHitText: "0.0%",
        sessionSharePct: nil,
        recentStepSparkValues: [],
        estimatedSessionWeeklyPctText: nil,
        calibrationSampleCount: 0,
        mainTotalTokens: 0,
        mainStepCount: 0,
        derivedTotalTokens: 0,
        derivedStepCount: 0,
        derivedChildren: []
    )

    public let hasData: Bool
    public let columnTitle: String
    public let totalTokens: Int
    public let inputTokens: Int
    public let cachedTokens: Int
    public let outputTokens: Int
    public let thinkingTokens: Int
    public let candidateTokens: Int
    public let netTokens: Int
    public let stepCount: Int
    public let totalDurationSec: Double
    public let totalTokensText: String
    public let metaBadgeText: String
    public let subtitleText: String
    public let netTokensText: String
    public let cacheHitText: String
    public let sessionSharePct: Double?
    public let recentStepSparkValues: [Double]
    public let estimatedSessionWeeklyPctText: String?
    public let calibrationSampleCount: Int
    public let mainTotalTokens: Int
    public let mainStepCount: Int
    public let derivedTotalTokens: Int
    public let derivedStepCount: Int
    public let derivedChildren: [DerivedChildSessionUsage]

    public var hasDerivedChildren: Bool { !derivedChildren.isEmpty }
    public var derivedChildCount: Int { derivedChildren.count }

    public init(
        hasData: Bool,
        columnTitle: String = L10n.tr("本会话", en: "Session"),
        totalTokens: Int,
        inputTokens: Int,
        cachedTokens: Int,
        outputTokens: Int,
        thinkingTokens: Int,
        candidateTokens: Int,
        netTokens: Int,
        stepCount: Int,
        totalDurationSec: Double = 0,
        totalTokensText: String,
        metaBadgeText: String,
        subtitleText: String,
        netTokensText: String,
        cacheHitText: String,
        sessionSharePct: Double?,
        recentStepSparkValues: [Double],
        estimatedSessionWeeklyPctText: String? = nil,
        calibrationSampleCount: Int = 0,
        mainTotalTokens: Int = 0,
        mainStepCount: Int = 0,
        derivedTotalTokens: Int = 0,
        derivedStepCount: Int = 0,
        derivedChildren: [DerivedChildSessionUsage] = []
    ) {
        self.hasData = hasData
        self.columnTitle = columnTitle
        self.totalTokens = totalTokens
        self.inputTokens = inputTokens
        self.cachedTokens = cachedTokens
        self.outputTokens = outputTokens
        self.thinkingTokens = thinkingTokens
        self.candidateTokens = candidateTokens
        self.netTokens = netTokens
        self.stepCount = stepCount
        self.totalDurationSec = totalDurationSec
        self.totalTokensText = totalTokensText
        self.metaBadgeText = metaBadgeText
        self.subtitleText = subtitleText
        self.netTokensText = netTokensText
        self.cacheHitText = cacheHitText
        self.sessionSharePct = sessionSharePct
        self.recentStepSparkValues = recentStepSparkValues
        self.estimatedSessionWeeklyPctText = estimatedSessionWeeklyPctText
        self.calibrationSampleCount = calibrationSampleCount
        self.mainTotalTokens = mainTotalTokens
        self.mainStepCount = mainStepCount
        self.derivedTotalTokens = derivedTotalTokens
        self.derivedStepCount = derivedStepCount
        self.derivedChildren = derivedChildren
    }
}
