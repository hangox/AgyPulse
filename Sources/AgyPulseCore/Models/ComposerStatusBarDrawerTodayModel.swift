import Foundation

/// 抽屉摘要流第 4 列：今日（或昨日回退）消耗展示模型 + 悬停 7 日趋势与周期累计载荷
public struct ComposerStatusBarDrawerTodayColumn: Equatable, Sendable {
    public static let empty = ComposerStatusBarDrawerTodayColumn(
        hasData: false, totalTokens: 0, inputTokens: 0, cachedTokens: 0, outputTokens: 0,
        thinkingTokens: 0, candidateTokens: 0, stepCount: 0, conversationCount: 0,
        totalTokensText: "-", metaBadgeText: "-",
        subtitleText: L10n.tr("等待今日记录", en: "No usage yet"), cacheHitText: "-",
        sessionSharePct: nil, hourlySparkValues: [], modelBreakdowns: [],
        quotaDailyDropWeeklyText: nil
    )

    public let hasData: Bool
    public let columnTitle: String
    public let isShowingYesterdayFallback: Bool
    public let totalTokens: Int
    public let inputTokens: Int
    public let cachedTokens: Int
    public let outputTokens: Int
    public let thinkingTokens: Int
    public let candidateTokens: Int
    public let stepCount: Int
    public let conversationCount: Int
    public let totalTokensText: String
    public let metaBadgeText: String
    public let subtitleText: String
    public let cacheHitText: String
    public let sessionSharePct: Double?
    public let hourlySparkValues: [Double]
    public let modelBreakdowns: [DailyUsageModelBreakdown]
    public let deviceBreakdowns: [DailyUsageDeviceBreakdown]
    public let quotaDailyDropWeeklyText: String?
    public let weeklyResetDetailText: String?
    public let estimatedSessionWeeklyPctText: String?
    public let calibrationSampleCount: Int
    public let recentDays: [DailyUsageDayBrief]
    public let recentSevenDaysTotalTokens: Int
    public let currentCycleTokensText: String?

    public var hasAnyDisplayData: Bool {
        hasData || isShowingYesterdayFallback || recentSevenDaysTotalTokens > 0
    }

    public init(
        hasData: Bool,
        columnTitle: String = L10n.tr("今日消耗", en: "Today"),
        isShowingYesterdayFallback: Bool = false,
        totalTokens: Int, inputTokens: Int, cachedTokens: Int,
        outputTokens: Int, thinkingTokens: Int, candidateTokens: Int,
        stepCount: Int, conversationCount: Int, totalTokensText: String,
        metaBadgeText: String, subtitleText: String, cacheHitText: String,
        sessionSharePct: Double?, hourlySparkValues: [Double],
        modelBreakdowns: [DailyUsageModelBreakdown],
        deviceBreakdowns: [DailyUsageDeviceBreakdown] = [],
        quotaDailyDropWeeklyText: String?,
        weeklyResetDetailText: String? = nil,
        estimatedSessionWeeklyPctText: String? = nil,
        calibrationSampleCount: Int = 0,
        recentDays: [DailyUsageDayBrief] = [],
        recentSevenDaysTotalTokens: Int = 0,
        currentCycleTokensText: String? = nil
    ) {
        self.hasData = hasData
        self.columnTitle = columnTitle
        self.isShowingYesterdayFallback = isShowingYesterdayFallback
        self.totalTokens = totalTokens; self.inputTokens = inputTokens
        self.cachedTokens = cachedTokens; self.outputTokens = outputTokens; self.thinkingTokens = thinkingTokens
        self.candidateTokens = candidateTokens; self.stepCount = stepCount; self.conversationCount = conversationCount
        self.totalTokensText = totalTokensText; self.metaBadgeText = metaBadgeText; self.subtitleText = subtitleText
        self.cacheHitText = cacheHitText; self.sessionSharePct = sessionSharePct; self.hourlySparkValues = hourlySparkValues
        self.modelBreakdowns = modelBreakdowns; self.deviceBreakdowns = deviceBreakdowns
        self.quotaDailyDropWeeklyText = quotaDailyDropWeeklyText
        self.weeklyResetDetailText = weeklyResetDetailText
        self.estimatedSessionWeeklyPctText = estimatedSessionWeeklyPctText
        self.calibrationSampleCount = calibrationSampleCount
        self.recentDays = recentDays
        self.recentSevenDaysTotalTokens = recentSevenDaysTotalTokens
        self.currentCycleTokensText = currentCycleTokensText
    }
}
