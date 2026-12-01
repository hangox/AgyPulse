import Foundation

/// 最近活跃会话下拉列表项
public struct ConversationListItem: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var mtimeMs: Double

    public init(id: String, title: String, mtimeMs: Double) {
        self.id = id
        self.title = title
        self.mtimeMs = mtimeMs
    }
}

/// 模型配额桶状态（来自 Language Server RetrieveUserQuotaSummary）
public struct QuotaBucket: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var group: String
    public var window: String
    public var remainingPct: Double
    /// 保留两位小数精度的高精度剩余配额百分比（用于差值实测计算）
    public var exactRemainingPct: Double
    public var resetTime: String?

    public init(
        id: String,
        group: String,
        window: String,
        remainingPct: Double,
        exactRemainingPct: Double? = nil,
        resetTime: String? = nil
    ) {
        self.id = id
        self.group = group
        self.window = window
        self.remainingPct = remainingPct
        self.exactRemainingPct = exactRemainingPct ?? remainingPct
        self.resetTime = resetTime
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.group = try container.decode(String.self, forKey: .group)
        self.window = try container.decode(String.self, forKey: .window)
        let pct = try container.decode(Double.self, forKey: .remainingPct)
        self.remainingPct = pct
        self.exactRemainingPct = try container.decodeIfPresent(Double.self, forKey: .exactRemainingPct) ?? pct
        self.resetTime = try container.decodeIfPresent(String.self, forKey: .resetTime)
    }
}

/// TelemetryService 聚合输出的顶层界面数据快照
public struct TelemetrySnapshot: Codable, Equatable, Sendable {
    public var conversationId: String
    public var conversationTitle: String
    public var matchedByWindowTitle: Bool
    public var preselectedModelId: Int?
    public var preselectedModelLabel: String?
    public var recentConversations: [ConversationListItem]
    public var stats: ConversationStatsSnapshot
    public var quotas: [QuotaBucket]
    public var timestampMs: Int64

    public init(
        conversationId: String,
        conversationTitle: String,
        matchedByWindowTitle: Bool = false,
        preselectedModelId: Int? = nil,
        preselectedModelLabel: String? = nil,
        recentConversations: [ConversationListItem],
        stats: ConversationStatsSnapshot,
        quotas: [QuotaBucket],
        timestampMs: Int64
    ) {
        self.conversationId = conversationId
        self.conversationTitle = conversationTitle
        self.matchedByWindowTitle = matchedByWindowTitle
        self.preselectedModelId = preselectedModelId
        self.preselectedModelLabel = preselectedModelLabel
        self.recentConversations = recentConversations
        self.stats = stats
        self.quotas = quotas
        self.timestampMs = timestampMs
    }

    /// 忽略单调时间戳比较实际业务展示内容是否完全一致（避免轮询无变化时误触发 SwiftUI 重绘）
    public func hasSameDisplayContent(as other: TelemetrySnapshot) -> Bool {
        conversationId == other.conversationId
            && conversationTitle == other.conversationTitle
            && matchedByWindowTitle == other.matchedByWindowTitle
            && preselectedModelId == other.preselectedModelId
            && preselectedModelLabel == other.preselectedModelLabel
            && recentConversations == other.recentConversations
            && stats == other.stats
            && quotas == other.quotas
    }
}

/// 时间轴分页步长计算、失败冷却与预加载定位纯函数规划器
public enum TimelinePaginationPlanner {
    public static let defaultStepLimit = 40
    public static let maxStepLimit = 2000
    public static let pageStepIncrement = 40
    public static let prefetchTailOffset = 5
    public static let failureRetryCooldownSec: TimeInterval = 0.6

    /// 计算下一页应请求的历史步骤上限；不满足翻页条件时返回 nil
    public static func nextStepLimit(
        currentLimit: Int,
        loadedCount: Int,
        hasMoreSteps: Bool,
        isLoadingMore: Bool,
        maxStepLimit: Int = Self.maxStepLimit,
        pageIncrement: Int = Self.pageStepIncrement
    ) -> Int? {
        guard hasMoreSteps, !isLoadingMore, currentLimit < maxStepLimit else {
            return nil
        }
        let next = min(maxStepLimit, max(currentLimit + pageIncrement, loadedCount + pageIncrement))
        return next > currentLimit ? next : nil
    }

    /// 判断当前是否允许触发下一页加载（用户主动点击始终放行，自动触底失败后需等待短暂冷却）
    public static func canTriggerLoadMore(
        userInitiated: Bool,
        nowUptimeSec: TimeInterval,
        lastFailureUptimeSec: TimeInterval?,
        cooldownSec: TimeInterval = Self.failureRetryCooldownSec
    ) -> Bool {
        if userInitiated { return true }
        guard let lastFailureUptimeSec else { return true }
        return nowUptimeSec - lastFailureUptimeSec >= cooldownSec
    }

    /// 在倒序时间轴步骤数组中定位预加载触发行的 step.idx（默认取倒数第 5 行）
    public static func prefetchTriggerStepIdx(
        inReversedSteps steps: [StepMetrics],
        hasMoreSteps: Bool,
        tailOffset: Int = Self.prefetchTailOffset
    ) -> Int? {
        guard hasMoreSteps, !steps.isEmpty else { return nil }
        let safeOffset = max(1, tailOffset)
        let targetIndex = max(0, steps.count - safeOffset)
        return steps[targetIndex].idx
    }

    /// 自动跟随模式下发生真实会话切换时，判断是否需要重置分页上限回默认页大小
    public static func shouldResetStepLimit(
        previousSessionKey: String?,
        nextSessionKey: String
    ) -> Bool {
        guard let previousSessionKey else { return false }
        return previousSessionKey != nextSessionKey
    }
}
