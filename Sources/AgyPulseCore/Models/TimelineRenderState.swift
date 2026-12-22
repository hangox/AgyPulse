import Foundation

/// 时间轴渲染条目类型（模型响应步骤、上下文压缩步骤或用户输入轮次锚点）
public enum TimelineItemKind: Equatable, Sendable {
    case modelStep
    case compactStep
    case userInput
}

/// 时间轴单步明细的预计算渲染条目（将字符串格式化、模型短标签防碰撞与交接分割线前移至数据层一次性计算）
public struct TimelineRenderItem: Equatable, Sendable, Identifiable {
    public var id: Int { stepIdx }

    public let stepIdx: Int
    public let kind: TimelineItemKind
    public let primaryKind: ToolActionKind
    public let primaryBadge: String
    public let primaryText: String
    public let extraActionCount: Int
    public let copyPayload: String?
    public let copyButtonLabel: String?
    public let rateText: String
    public let isStreamRate: Bool
    public let outputTokens: Int
    public let contextText: String
    public let compactTimeText: String
    public let fullTimeText: String
    public let shortDurationText: String
    public let stepCache: TimelineStepCacheDisplay?
    public let subMetadataTooltip: String?
    public let timestampText: String?
    public let attachmentCount: Int
    public let isManualCompact: Bool
    public let orchestratorPhase: OrchestratorPhase?
    public let modelBadgeText: String?
    public let modelTooltip: String
    public let transitionAfter: TimelineTransitionDisplay?
    public let isPrefetchTrigger: Bool
    public let compactDisplay: TimelineCompactDisplay?

    public init(
        stepIdx: Int,
        kind: TimelineItemKind = .modelStep,
        primaryKind: ToolActionKind,
        primaryBadge: String,
        primaryText: String,
        extraActionCount: Int,
        copyPayload: String?,
        copyButtonLabel: String?,
        rateText: String,
        isStreamRate: Bool,
        outputTokens: Int,
        contextText: String,
        compactTimeText: String,
        fullTimeText: String,
        shortDurationText: String = "",
        stepCache: TimelineStepCacheDisplay? = nil,
        subMetadataTooltip: String? = nil,
        timestampText: String? = nil,
        attachmentCount: Int = 0,
        isManualCompact: Bool = false,
        orchestratorPhase: OrchestratorPhase?,
        modelBadgeText: String?,
        modelTooltip: String,
        transitionAfter: TimelineTransitionDisplay?,
        isPrefetchTrigger: Bool,
        compactDisplay: TimelineCompactDisplay? = nil
    ) {
        self.stepIdx = stepIdx
        self.kind = kind
        self.primaryKind = primaryKind
        self.primaryBadge = primaryBadge
        self.primaryText = primaryText
        self.extraActionCount = extraActionCount
        self.copyPayload = copyPayload
        self.copyButtonLabel = copyButtonLabel
        self.rateText = rateText
        self.isStreamRate = isStreamRate
        self.outputTokens = outputTokens
        self.contextText = contextText
        self.compactTimeText = compactTimeText
        self.fullTimeText = fullTimeText
        self.shortDurationText = shortDurationText
        self.stepCache = stepCache
        self.subMetadataTooltip = subMetadataTooltip
        self.timestampText = timestampText
        self.attachmentCount = attachmentCount
        self.isManualCompact = isManualCompact
        self.orchestratorPhase = orchestratorPhase
        self.modelBadgeText = modelBadgeText
        self.modelTooltip = modelTooltip
        self.transitionAfter = transitionAfter
        self.isPrefetchTrigger = isPrefetchTrigger
        self.compactDisplay = compactDisplay
    }

    /// 根据原始步骤快照构建单条模型步骤渲染条目
    public static func build(
        step: StepMetrics,
        showModelTag: Bool,
        allModelsUsed: [String],
        transitionAfter: TimelineTransitionDisplay? = nil,
        isPrefetchTrigger: Bool = false
    ) -> TimelineRenderItem {
        let primary = step.actions.first ?? ToolAction(
            kind: .think,
            badge: L10n.tr("推理", en: "Think"),
            text: L10n.tr("思考与规划", en: "Thinking & Planning"),
            detail: step.thinkingPreview
        )
        let copyable = step.actions.first { $0.copyPayload?.isEmpty == false }
        let extraCount = max(0, step.actions.reduce(0) { $0 + max(1, $1.count) } - 1)
        let rateText = String(format: "%.1f tok/s", step.streamTps ?? step.e2eTps)
        let compactTimeText = L10n.tr(
            String(format: "%.1fs (首 %.1fs)", step.totalSec, step.ttftSec),
            en: String(format: "%.1fs (TTFT %.1fs)", step.totalSec, step.ttftSec)
        )
        let fullTimeText = L10n.tr(
            String(format: "耗时 %.1fs (TTFT %.1fs)", step.totalSec, step.ttftSec),
            en: String(format: "Total %.1fs (TTFT %.1fs)", step.totalSec, step.ttftSec)
        )
        let stepCache = TimelineStepCacheDisplay.build(from: step)
        let modelBadgeText = buildModelBadgeText(
            step: step,
            showModelTag: showModelTag,
            allModelsUsed: allModelsUsed
        )

        return TimelineRenderItem(
            stepIdx: step.idx, kind: .modelStep, primaryKind: primary.kind,
            primaryBadge: primary.badge, primaryText: primary.text, extraActionCount: extraCount,
            copyPayload: copyable?.copyPayload,
            copyButtonLabel: copyable.map { TelemetryCopyFormatter.copyButtonLabel(for: $0) },
            rateText: rateText, isStreamRate: step.streamTps != nil,
            outputTokens: step.outputTokens,
            contextText: TelemetryCopyFormatter.formatCompactTokens(step.contextTokens),
            compactTimeText: compactTimeText, fullTimeText: fullTimeText,
            shortDurationText: String(format: "%.1fs", step.totalSec),
            stepCache: stepCache,
            subMetadataTooltip: TimelineStepMetadataFormatter.buildSubRowTooltip(step: step, cache: stepCache),
            orchestratorPhase: step.orchestratorPhase, modelBadgeText: modelBadgeText,
            modelTooltip: TelemetryCopyFormatter.stepModelTooltip(for: step),
            transitionAfter: transitionAfter, isPrefetchTrigger: isPrefetchTrigger
        )
    }

    private static func buildModelBadgeText(
        step: StepMetrics,
        showModelTag: Bool,
        allModelsUsed: [String]
    ) -> String? {
        guard showModelTag else { return nil }
        let modelTag = TelemetryCopyFormatter.stepModelTag(step.modelLabel, in: allModelsUsed)
        return phasePrefix(for: step.orchestratorPhase).map { "\($0) \(modelTag)" } ?? modelTag
    }

    private static func phasePrefix(for phase: OrchestratorPhase?) -> String? {
        switch phase {
        case .planning:
            return L10n.tr("规", en: "P")
        case .executing:
            return L10n.tr("执", en: "E")
        case nil:
            return nil
        }
    }
}

/// 时间轴底部分页哨兵所需轻量状态（避免加载开关或其它无关字段变化牵连列表重绘）
public struct TimelinePaginationState: Equatable, Sendable {
    public let loadedCount: Int
    public let totalSteps: Int
    public let hasMoreSteps: Bool
    public let cappedByMaxLimit: Bool

    public static let empty = TimelinePaginationState(
        loadedCount: 0,
        totalSteps: 0,
        hasMoreSteps: false,
        cappedByMaxLimit: false
    )

    public init(
        loadedCount: Int,
        totalSteps: Int,
        hasMoreSteps: Bool,
        cappedByMaxLimit: Bool
    ) {
        self.loadedCount = loadedCount
        self.totalSteps = totalSteps
        self.hasMoreSteps = hasMoreSteps
        self.cappedByMaxLimit = cappedByMaxLimit
    }
}

/// 时间轴整段预计算渲染状态（与 0.7s 活跃态计时跳动完全解耦）
public struct TimelineRenderState: Equatable, Sendable {
    public let items: [TimelineRenderItem]
    public let showModelTag: Bool
    public let subtitleText: String
    public let pagination: TimelinePaginationState

    public static var empty: TimelineRenderState {
        TimelineRenderState(
            items: [],
            showModelTag: false,
            subtitleText: L10n.tr("共 0 步", en: "0 steps"),
            pagination: .empty
        )
    }

    public init(
        items: [TimelineRenderItem],
        showModelTag: Bool,
        subtitleText: String,
        pagination: TimelinePaginationState
    ) {
        self.items = items
        self.showModelTag = showModelTag
        self.subtitleText = subtitleText
        self.pagination = pagination
    }

    /// 根据会话统计快照一次性构建倒序时间轴、用户输入轮次归并、阶段交接分隔条与预加载哨兵标记
    public static func build(from stats: ConversationStatsSnapshot) -> TimelineRenderState {
        let reversedSteps = Array(stats.steps.reversed())
        let showModelTag = stats.modelsUsed.count > 1 || stats.orchestrator != nil
        let prefetchIdx = TimelinePaginationPlanner.prefetchTriggerStepIdx(
            inReversedSteps: reversedSteps,
            hasMoreSteps: stats.hasMoreSteps
        )

        var modelItems: [TimelineRenderItem] = []
        modelItems.reserveCapacity(reversedSteps.count)
        for (index, step) in reversedSteps.enumerated() {
            let transitionAfter: TimelineTransitionDisplay?
            if index + 1 < reversedSteps.count {
                transitionAfter = TimelineTransitionEvaluator.transition(
                    from: reversedSteps[index + 1],
                    to: step,
                    allModelsUsed: stats.modelsUsed
                )
            } else {
                transitionAfter = nil
            }
            modelItems.append(
                TimelineRenderItem.build(
                    step: step,
                    showModelTag: showModelTag,
                    allModelsUsed: stats.modelsUsed,
                    transitionAfter: transitionAfter,
                    isPrefetchTrigger: prefetchIdx == step.idx
                )
            )
        }

        let compactItems = stats.compactSteps
            .sorted { $0.idx > $1.idx }
            .map { TimelineRenderItem.build(compactStep: $0, allModelsUsed: stats.modelsUsed) }
        let userItems = stats.userInputs
            .sorted { $0.idx > $1.idx }
            .map { TimelineRenderItem.build(userInput: $0) }
        let modelAndCompactItems = mergeDescendingItems(modelItems: modelItems, userItems: compactItems)
        let items = mergeDescendingItems(modelItems: modelAndCompactItems, userItems: userItems)

        let pagination = TimelinePaginationState(
            loadedCount: stats.steps.count,
            totalSteps: stats.totalSteps,
            hasMoreSteps: stats.hasMoreSteps,
            cappedByMaxLimit: stats.cappedByMaxLimit
        )
        return TimelineRenderState(
            items: items,
            showModelTag: showModelTag,
            subtitleText: buildSubtitleText(from: stats),
            pagination: pagination
        )
    }

    private static func buildSubtitleText(from stats: ConversationStatsSnapshot) -> String {
        let countDesc = stats.totalSteps > stats.steps.count
            ? L10n.tr(
                "最近 \(stats.steps.count)/\(stats.totalSteps) 步",
                en: "Last \(stats.steps.count)/\(stats.totalSteps) steps"
            )
            : L10n.tr(
                "共 \(stats.totalSteps) 步",
                en: stats.totalSteps == 1 ? "1 step" : "\(stats.totalSteps) steps"
            )
        if stats.modelsUsed.count > 1 {
            if stats.orchestrator != nil {
                let modelDesc = stats.modelsUsed.count == 2
                    ? L10n.tr("编排双模型", en: "2-model orch")
                    : L10n.tr("编排 \(stats.modelsUsed.count) 模型", en: "\(stats.modelsUsed.count)-model orch")
                return "\(modelDesc) · \(countDesc)"
            }
            return L10n.tr(
                "切换 \(stats.modelsUsed.count) 模型 · \(countDesc)",
                en: "\(stats.modelsUsed.count) models · \(countDesc)"
            )
        }
        if stats.orchestrator != nil {
            return L10n.tr("编排模式 · \(countDesc)", en: "Orchestrator · \(countDesc)")
        }
        return countDesc
    }
}

/// Hero 主指标卡专用轻量切片（剔除 elapsedSec 等高频字段，避免每 0.7s 牵连重绘）
public struct HUDHeroRenderSlice: Equatable, Sendable {
    public let totalSteps: Int
    public let summary: ConversationSummaryMetrics
    public let latestStreamSec: Double?
    public let latestBadgeText: String?
    public let latestBadgePhase: OrchestratorPhase?
    public let latestBadgeUsesModelColor: Bool
    public let latestBadgeTooltip: String?
    public let activityState: LiveActivityState
    public let cacheDisplay: CacheHitDisplayModel
    public let contextRatio: Double
    public let contextSeverity: ContextRingSeverity

    public static let empty = build(from: .empty(), contextRatio: 0, contextSeverity: .normal)

    /// 按会话统计与水滴上下文进度构建 Hero 卡片独立渲染切片
    public static func build(
        from stats: ConversationStatsSnapshot,
        contextRatio: Double,
        contextSeverity: ContextRingSeverity
    ) -> HUDHeroRenderSlice {
        let latest = stats.steps.last
        let showStepModel = stats.orchestrator != nil || stats.modelsUsed.count > 1
        var badgeText: String?
        var badgePhase: OrchestratorPhase?
        var usesModelColor = false
        var badgeTooltip: String?

        if let latest {
            let modelTag = TelemetryCopyFormatter.stepModelTag(latest.modelLabel, in: stats.modelsUsed)
            let shouldAppendModel = showStepModel && !modelTag.isEmpty && modelTag != "-" && modelTag != "Unknown"
            badgeText = shouldAppendModel ? "#\(latest.idx) · \(modelTag)" : "#\(latest.idx)"
            badgePhase = latest.orchestratorPhase
            usesModelColor = shouldAppendModel
            badgeTooltip = TelemetryCopyFormatter.stepModelTooltip(for: latest)
        }

        return HUDHeroRenderSlice(
            totalSteps: stats.totalSteps,
            summary: stats.summary,
            latestStreamSec: latest?.streamSec,
            latestBadgeText: badgeText,
            latestBadgePhase: badgePhase,
            latestBadgeUsesModelColor: usesModelColor,
            latestBadgeTooltip: badgeTooltip,
            activityState: stats.liveActivity.state,
            cacheDisplay: CacheHitEvaluator.evaluate(stats: stats),
            contextRatio: contextRatio,
            contextSeverity: contextSeverity
        )
    }
}

/// 速率趋势图卡片专用轻量切片（仅随趋势样本与模型变化更新）
public struct HUDTrendRenderSlice: Equatable, Sendable {
    public let trendSteps: [StepMetrics]
    public let modelsUsed: [String]
    public let isOrchestrator: Bool

    public static let empty = HUDTrendRenderSlice(trendSteps: [], modelsUsed: [], isOrchestrator: false)

    public init(
        trendSteps: [StepMetrics],
        modelsUsed: [String],
        isOrchestrator: Bool
    ) {
        self.trendSteps = trendSteps
        self.modelsUsed = modelsUsed
        self.isOrchestrator = isOrchestrator
    }

    public static func build(from stats: ConversationStatsSnapshot) -> HUDTrendRenderSlice {
        HUDTrendRenderSlice(
            trendSteps: stats.trendSteps,
            modelsUsed: stats.modelsUsed,
            isOrchestrator: stats.orchestrator != nil
        )
    }
}
