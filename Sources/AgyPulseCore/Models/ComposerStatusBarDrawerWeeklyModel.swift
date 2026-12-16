import Foundation

/// 当前 7 天周配额周期内单日格子的时间属性
public enum WeeklyQuotaCycleDayKind: Equatable, Sendable {
    case past
    case today
    case future
}

/// 当前 7 天周配额周期内单日掉额展示条目
public struct WeeklyQuotaCycleDayItem: Equatable, Sendable, Identifiable {
    public var id: String { dateKey }
    public let dateKey: String
    public let shortDateLabel: String
    public let kind: WeeklyQuotaCycleDayKind
    /// 实测当日（本周期内）已用周额度百分比；`nil` 表示尚未采集到的过去日期或未来剩余日期
    public let droppedPct: Double?
    public let didReset: Bool

    public init(
        dateKey: String,
        shortDateLabel: String,
        kind: WeeklyQuotaCycleDayKind,
        droppedPct: Double?,
        didReset: Bool = false
    ) {
        self.dateKey = dateKey
        self.shortDateLabel = shortDateLabel
        self.kind = kind
        self.droppedPct = droppedPct
        self.didReset = didReset
    }
}

/// 「周用量」列常驻迷你柱及悬停周期明细浮窗的纯数据视图模型（严格采用方案 A 纯真实口径）
public struct WeeklyQuotaCycleBreakdown: Equatable, Sendable {
    public let groupDisplayName: String
    public let usedPct: Double
    public let remainingPct: Double
    public let resetCountdownText: String
    public let days: [WeeklyQuotaCycleDayItem]
    public let dailyAverageUsedPct: Double
    public let remainingDays: Double
    public let remainingDailyBudgetPct: Double?
    public let untrackedPct: Double?
    public let isMultiDeviceSynced: Bool

    public init(
        groupDisplayName: String,
        usedPct: Double,
        remainingPct: Double,
        resetCountdownText: String,
        days: [WeeklyQuotaCycleDayItem],
        dailyAverageUsedPct: Double,
        remainingDays: Double,
        remainingDailyBudgetPct: Double?,
        untrackedPct: Double?,
        isMultiDeviceSynced: Bool
    ) {
        self.groupDisplayName = groupDisplayName
        self.usedPct = usedPct
        self.remainingPct = remainingPct
        self.resetCountdownText = resetCountdownText
        self.days = days
        self.dailyAverageUsedPct = dailyAverageUsedPct
        self.remainingDays = remainingDays
        self.remainingDailyBudgetPct = remainingDailyBudgetPct
        self.untrackedPct = untrackedPct
        self.isMultiDeviceSynced = isMultiDeviceSynced
    }
}
