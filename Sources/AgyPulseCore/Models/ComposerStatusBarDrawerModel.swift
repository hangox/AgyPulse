import CoreGraphics
import Foundation

/// 一体式状态条抽屉的收起触发原因
public enum ComposerStatusBarDrawerDismissReason: String, Equatable, Sendable {
    case toggleBarClick
    case outsideMouseDown
    case escapeKey
    case hostDeactivated
    case hostMovedOrResized
    case hostPopupObscured
    case externalWindowOccluded
    case featureDisabled
    case detailsPanelOpened
}

/// 抽屉顶行实时会话摘要
public struct ComposerStatusBarDrawerHeader: Equatable, Sendable {
    public let activityState: LiveActivityState
    public let conversationTitle: String
    public let modelLabel: String
    public let liveActivityTitle: String

    public init(
        activityState: LiveActivityState,
        conversationTitle: String,
        modelLabel: String,
        liveActivityTitle: String
    ) {
        self.activityState = activityState
        self.conversationTitle = conversationTitle
        self.modelLabel = modelLabel
        self.liveActivityTitle = liveActivityTitle
    }
}

/// 抽屉主视觉上下文带宽模型（100% 源自本地 SQLite 真实读取的 cachedTokens 与 inputTokens）
public struct ComposerStatusBarDrawerContext: Equatable, Sendable {
    public let hasSteps: Bool
    public let usagePercent: Int
    public let severity: ContextRingSeverity
    public let usedTokens: Int
    public let capTokens: Int
    public let autoCompactLineTokens: Int
    public let remainingToCompactTokens: Int
    public let exceededCompactTokens: Int
    public let cachedTokens: Int
    public let inputTokens: Int
    public let remainingTokens: Int
    public let cachedRatio: Double
    public let inputRatio: Double
    public let compactCount: Int
    public let lastCompactDurationSec: Double?
    public let compositionSegments: [ComposerStatusBarDrawerContextSegment]

    public var hasComposition: Bool {
        !compositionSegments.isEmpty
    }

    /// 真实自动压缩线在当前进度条分母（capTokens）中的归一化位置（0.0 ... 1.0）
    public var autoCompactLineRatio: Double {
        min(1.0, max(0.0, Double(autoCompactLineTokens) / Double(max(1, capTokens))))
    }

    /// 自动压缩线极简刻度文案（如 "500k" / "200k"）
    public var autoCompactLineShortLabel: String {
        TelemetryCopyFormatter.formatCompactThresholdTokens(autoCompactLineTokens)
    }

    public init(
        hasSteps: Bool,
        usagePercent: Int,
        severity: ContextRingSeverity,
        usedTokens: Int,
        capTokens: Int,
        autoCompactLineTokens: Int,
        remainingToCompactTokens: Int,
        exceededCompactTokens: Int,
        cachedTokens: Int,
        inputTokens: Int,
        remainingTokens: Int,
        cachedRatio: Double,
        inputRatio: Double,
        compactCount: Int,
        lastCompactDurationSec: Double?,
        compositionSegments: [ComposerStatusBarDrawerContextSegment] = []
    ) {
        self.hasSteps = hasSteps
        self.usagePercent = usagePercent
        self.severity = severity
        self.usedTokens = usedTokens
        self.capTokens = capTokens
        self.autoCompactLineTokens = autoCompactLineTokens
        self.remainingToCompactTokens = remainingToCompactTokens
        self.exceededCompactTokens = exceededCompactTokens
        self.cachedTokens = cachedTokens
        self.inputTokens = inputTokens
        self.remainingTokens = remainingTokens
        self.cachedRatio = cachedRatio
        self.inputRatio = inputRatio
        self.compactCount = compactCount
        self.lastCompactDurationSec = lastCompactDurationSec
        self.compositionSegments = compositionSegments
    }
}

/// 抽屉 3/4 列摘要流中的单个配额列模型（5h 额度 / 周用量）
public struct ComposerStatusBarDrawerQuotaColumn: Equatable, Sendable {
    public let title: String
    public let hasData: Bool
    public let remainingPct: Double
    public let percentText: String
    public let resetCountdownText: String
    public let tone: ComposerStatusBarTone
    public let dailyDropText: String?

    public init(
        title: String,
        hasData: Bool,
        remainingPct: Double,
        percentText: String,
        resetCountdownText: String,
        tone: ComposerStatusBarTone,
        dailyDropText: String? = nil
    ) {
        self.title = title
        self.hasData = hasData
        self.remainingPct = remainingPct
        self.percentText = percentText
        self.resetCountdownText = resetCountdownText
        self.tone = tone
        self.dailyDropText = dailyDropText
    }
}

/// 抽屉摘要流第 4 列：今日消耗模型（主数字总 Token + 时段迷你柱 + 悬停明细载荷）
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

    public init(
        hasData: Bool, totalTokens: Int, inputTokens: Int, cachedTokens: Int,
        outputTokens: Int, thinkingTokens: Int, candidateTokens: Int,
        stepCount: Int, conversationCount: Int, totalTokensText: String,
        metaBadgeText: String, subtitleText: String, cacheHitText: String,
        sessionSharePct: Double?, hourlySparkValues: [Double],
        modelBreakdowns: [DailyUsageModelBreakdown],
        deviceBreakdowns: [DailyUsageDeviceBreakdown] = [],
        quotaDailyDropWeeklyText: String?,
        weeklyResetDetailText: String? = nil,
        estimatedSessionWeeklyPctText: String? = nil,
        calibrationSampleCount: Int = 0
    ) {
        self.hasData = hasData; self.totalTokens = totalTokens; self.inputTokens = inputTokens
        self.cachedTokens = cachedTokens; self.outputTokens = outputTokens; self.thinkingTokens = thinkingTokens
        self.candidateTokens = candidateTokens; self.stepCount = stepCount; self.conversationCount = conversationCount
        self.totalTokensText = totalTokensText; self.metaBadgeText = metaBadgeText; self.subtitleText = subtitleText
        self.cacheHitText = cacheHitText; self.sessionSharePct = sessionSharePct; self.hourlySparkValues = hourlySparkValues
        self.modelBreakdowns = modelBreakdowns; self.deviceBreakdowns = deviceBreakdowns
        self.quotaDailyDropWeeklyText = quotaDailyDropWeeklyText
        self.weeklyResetDetailText = weeklyResetDetailText
        self.estimatedSessionWeeklyPctText = estimatedSessionWeeklyPctText
        self.calibrationSampleCount = calibrationSampleCount
    }
}

/// 抽屉 3 列摘要流中的生成速率与缓存列模型
public struct ComposerStatusBarDrawerSpeedColumn: Equatable, Sendable {
    public let hasSteps: Bool
    public let primaryTps: Double
    public let avgTps: Double
    public let primaryTpsText: String
    public let recentSparkValues: [Double]
    public let cacheHitText: String
    public let cacheHitTone: ComposerStatusBarTone
    public let ttftText: String

    public init(
        hasSteps: Bool,
        primaryTps: Double,
        avgTps: Double,
        primaryTpsText: String,
        recentSparkValues: [Double],
        cacheHitText: String,
        cacheHitTone: ComposerStatusBarTone,
        ttftText: String
    ) {
        self.hasSteps = hasSteps
        self.primaryTps = primaryTps
        self.avgTps = avgTps
        self.primaryTpsText = primaryTpsText
        self.recentSparkValues = recentSparkValues
        self.cacheHitText = cacheHitText
        self.cacheHitTone = cacheHitTone
        self.ttftText = ttftText
    }
}

/// 上下文爬坡轨迹中的单步坐标点
public struct ComposerStatusBarDrawerTrajectoryPoint: Equatable, Sendable, Identifiable {
    public var id: Int { stepIdx }
    public let stepIdx: Int
    public let contextTokens: Int
    public let ratioToScaleMax: Double
    public let isCompactionDrop: Bool
    public let dropTokens: Int

    public init(
        stepIdx: Int,
        contextTokens: Int,
        ratioToScaleMax: Double,
        isCompactionDrop: Bool,
        dropTokens: Int
    ) {
        self.stepIdx = stepIdx
        self.contextTokens = contextTokens
        self.ratioToScaleMax = ratioToScaleMax
        self.isCompactionDrop = isCompactionDrop
        self.dropTokens = dropTokens
    }
}

/// 单步净增 Top 4 排名条目
public struct ComposerStatusBarDrawerStepDelta: Equatable, Sendable, Identifiable {
    public var id: Int { stepIdx }
    public let stepIdx: Int
    public let actionKind: ToolActionKind
    public let actionBadge: String
    public let actionText: String
    public let deltaTokens: Int
    public let ratioToMaxDelta: Double
    public let formattedDelta: String

    public init(
        stepIdx: Int,
        actionKind: ToolActionKind,
        actionBadge: String,
        actionText: String,
        deltaTokens: Int,
        ratioToMaxDelta: Double,
        formattedDelta: String
    ) {
        self.stepIdx = stepIdx
        self.actionKind = actionKind
        self.actionBadge = actionBadge
        self.actionText = actionText
        self.deltaTokens = deltaTokens
        self.ratioToMaxDelta = ratioToMaxDelta
        self.formattedDelta = formattedDelta
    }
}

/// 轨迹图自动压缩线标签的智能避让槽位
public enum TrajectoryThresholdLabelPlacement: String, Equatable, Sendable {
    case topTrailing
    case bottomTrailing
    case topLeading
    case bottomLeading
}

/// 轨迹图自动压缩线标签计算结果（保证在 54pt 画布内零压线、零遮挡）
public struct TrajectoryThresholdLabelLayout: Equatable, Sendable {
    public let placement: TrajectoryThresholdLabelPlacement
    public let topOffsetPt: CGFloat
    public let needsBackdropShield: Bool

    public var isLeading: Bool {
        placement == .topLeading || placement == .bottomLeading
    }

    public init(
        placement: TrajectoryThresholdLabelPlacement,
        topOffsetPt: CGFloat,
        needsBackdropShield: Bool
    ) {
        self.placement = placement
        self.topOffsetPt = topOffsetPt
        self.needsBackdropShield = needsBackdropShield
    }
}

/// 抽屉开放式上下文深度双栏模型（仅当有效 contextTokens 趋势步 >= 2 时生成）
public struct ComposerStatusBarDrawerDiagnostics: Equatable, Sendable {
    /// 判定相邻步发生上下文压缩回落的阈值（<= -15,000 tokens）
    public static let compactionDropThreshold: Int = -15_000

    public let points: [ComposerStatusBarDrawerTrajectoryPoint]
    public let scaleMaxTokens: Int
    public let autoCompactLineTokens: Int
    public let autoCompactLineYRatio: Double
    public let startStepIdx: Int
    public let endStepIdx: Int
    public let startTokens: Int
    public let endTokens: Int
    public let latestCompactionDrop: ComposerStatusBarDrawerTrajectoryPoint?
    public let topDeltas: [ComposerStatusBarDrawerStepDelta]
    public let thresholdLabelLayout: TrajectoryThresholdLabelLayout

    /// 轨迹图自动压缩虚线的极简刻度标签（如 "500k" / "200k"）
    public var autoCompactLineShortLabel: String {
        TelemetryCopyFormatter.formatCompactThresholdTokens(autoCompactLineTokens)
    }

    public init(
        points: [ComposerStatusBarDrawerTrajectoryPoint],
        scaleMaxTokens: Int,
        autoCompactLineTokens: Int = MiniDotRingEvaluator.practicalCapTokens,
        autoCompactLineYRatio: Double,
        startStepIdx: Int,
        endStepIdx: Int,
        startTokens: Int,
        endTokens: Int,
        latestCompactionDrop: ComposerStatusBarDrawerTrajectoryPoint?,
        topDeltas: [ComposerStatusBarDrawerStepDelta],
        thresholdLabelLayout: TrajectoryThresholdLabelLayout? = nil
    ) {
        self.points = points
        self.scaleMaxTokens = scaleMaxTokens
        self.autoCompactLineTokens = autoCompactLineTokens
        self.autoCompactLineYRatio = autoCompactLineYRatio
        self.startStepIdx = startStepIdx
        self.endStepIdx = endStepIdx
        self.startTokens = startTokens
        self.endTokens = endTokens
        self.latestCompactionDrop = latestCompactionDrop
        self.topDeltas = topDeltas
        self.thresholdLabelLayout = thresholdLabelLayout
            ?? ComposerStatusBarDrawerLayoutPlanner.resolveThresholdLabelLayout(
                points: points,
                autoCompactLineYRatio: autoCompactLineYRatio
            )
    }
}

/// 一体式无 Tab 液态玻璃抽屉完整纯逻辑展示模型
public struct ComposerStatusBarDrawerModel: Equatable, Sendable {
    public let header: ComposerStatusBarDrawerHeader
    public let context: ComposerStatusBarDrawerContext
    public let quota5h: ComposerStatusBarDrawerQuotaColumn
    public let quotaWeekly: ComposerStatusBarDrawerQuotaColumn
    public let speed: ComposerStatusBarDrawerSpeedColumn
    public let today: ComposerStatusBarDrawerTodayColumn
    public let contextDiagnostics: ComposerStatusBarDrawerDiagnostics?

    public var hasDiagnostics: Bool {
        contextDiagnostics != nil
    }

    public init(
        header: ComposerStatusBarDrawerHeader,
        context: ComposerStatusBarDrawerContext,
        quota5h: ComposerStatusBarDrawerQuotaColumn,
        quotaWeekly: ComposerStatusBarDrawerQuotaColumn,
        speed: ComposerStatusBarDrawerSpeedColumn,
        today: ComposerStatusBarDrawerTodayColumn = .empty,
        contextDiagnostics: ComposerStatusBarDrawerDiagnostics?
    ) {
        self.header = header
        self.context = context
        self.quota5h = quota5h
        self.quotaWeekly = quotaWeekly
        self.speed = speed
        self.today = today
        self.contextDiagnostics = contextDiagnostics
    }
}
