import Foundation

/// 按模型统计的今日消耗明细
public struct DailyUsageModelBreakdown: Codable, Equatable, Sendable, Identifiable {
    public var id: Int { modelId }
    public var modelId: Int
    public var modelLabel: String
    public var totalTokens: Int
    public var inputTokens: Int
    public var cachedTokens: Int
    public var outputTokens: Int
    public var stepCount: Int

    public init(
        modelId: Int,
        modelLabel: String,
        totalTokens: Int,
        inputTokens: Int,
        cachedTokens: Int,
        outputTokens: Int,
        stepCount: Int
    ) {
        self.modelId = modelId
        self.modelLabel = modelLabel
        self.totalTokens = totalTokens
        self.inputTokens = inputTokens
        self.cachedTokens = cachedTokens
        self.outputTokens = outputTokens
        self.stepCount = stepCount
    }
}

/// 今日按小时（0...23）聚合的消耗分桶
public struct DailyUsageHourlyBucket: Codable, Equatable, Sendable, Identifiable {
    public var id: Int { hour }
    public var hour: Int
    public var totalTokens: Int
    public var netTokens: Int
    public var stepCount: Int

    public init(hour: Int, totalTokens: Int, netTokens: Int, stepCount: Int) {
        self.hour = hour
        self.totalTokens = totalTokens
        self.netTokens = netTokens
        self.stepCount = stepCount
    }
}

/// 今日实测配额掉额账本记录（按配额组归一化键存储，支持区分周额度重置前/后消耗）
public struct DailyQuotaDropRecord: Codable, Equatable, Sendable {
    public var groupKey: String
    public var dropped5hPct: Double
    public var droppedWeeklyPct: Double
    public var lastRemaining5hPct: Double?
    public var lastRemainingWeeklyPct: Double?
    public var lastReset5h: String?
    public var lastResetWeekly: String?
    public var weeklyResetCountToday: Int
    public var droppedWeeklyBeforeResetPct: Double
    public var droppedWeeklyAfterResetPct: Double

    public init(
        groupKey: String,
        dropped5hPct: Double = 0,
        droppedWeeklyPct: Double = 0,
        lastRemaining5hPct: Double? = nil,
        lastRemainingWeeklyPct: Double? = nil,
        lastReset5h: String? = nil,
        lastResetWeekly: String? = nil,
        weeklyResetCountToday: Int = 0,
        droppedWeeklyBeforeResetPct: Double = 0,
        droppedWeeklyAfterResetPct: Double = 0
    ) {
        self.groupKey = groupKey
        self.dropped5hPct = dropped5hPct
        self.droppedWeeklyPct = droppedWeeklyPct
        self.lastRemaining5hPct = lastRemaining5hPct
        self.lastRemainingWeeklyPct = lastRemainingWeeklyPct
        self.lastReset5h = lastReset5h
        self.lastResetWeekly = lastResetWeekly
        self.weeklyResetCountToday = weeklyResetCountToday
        self.droppedWeeklyBeforeResetPct = droppedWeeklyBeforeResetPct
        self.droppedWeeklyAfterResetPct = droppedWeeklyAfterResetPct
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.groupKey = try c.decode(String.self, forKey: .groupKey)
        self.dropped5hPct = try c.decodeIfPresent(Double.self, forKey: .dropped5hPct) ?? 0
        self.droppedWeeklyPct = try c.decodeIfPresent(Double.self, forKey: .droppedWeeklyPct) ?? 0
        self.lastRemaining5hPct = try c.decodeIfPresent(Double.self, forKey: .lastRemaining5hPct)
        self.lastRemainingWeeklyPct = try c.decodeIfPresent(Double.self, forKey: .lastRemainingWeeklyPct)
        self.lastReset5h = try c.decodeIfPresent(String.self, forKey: .lastReset5h)
        self.lastResetWeekly = try c.decodeIfPresent(String.self, forKey: .lastResetWeekly)
        self.weeklyResetCountToday = try c.decodeIfPresent(Int.self, forKey: .weeklyResetCountToday) ?? 0
        self.droppedWeeklyBeforeResetPct = try c.decodeIfPresent(Double.self, forKey: .droppedWeeklyBeforeResetPct) ?? 0
        self.droppedWeeklyAfterResetPct = try c.decodeIfPresent(Double.self, forKey: .droppedWeeklyAfterResetPct) ?? 0
    }
}

/// 按设备聚合的今日消耗分布明细（来自本机实时统计 + iCloud 远端设备分片）
public struct DailyUsageDeviceBreakdown: Codable, Equatable, Sendable, Identifiable {
    public var id: String { deviceId }
    public var deviceId: String
    public var deviceName: String
    public var isCurrentDevice: Bool
    public var totalTokens: Int
    public var inputTokens: Int
    public var cachedTokens: Int
    public var outputTokens: Int
    public var stepCount: Int
    public var conversationCount: Int

    public init(
        deviceId: String,
        deviceName: String,
        isCurrentDevice: Bool,
        totalTokens: Int,
        inputTokens: Int,
        cachedTokens: Int,
        outputTokens: Int,
        stepCount: Int,
        conversationCount: Int
    ) {
        self.deviceId = deviceId
        self.deviceName = deviceName
        self.isCurrentDevice = isCurrentDevice
        self.totalTokens = totalTokens
        self.inputTokens = inputTokens
        self.cachedTokens = cachedTokens
        self.outputTokens = outputTokens
        self.stepCount = stepCount
        self.conversationCount = conversationCount
    }
}

/// 单个自然日在单设备或聚合视图中的紧凑消耗摘要（用于最近 7 天趋势与昨日回退）
public struct DailyUsageDayBrief: Codable, Equatable, Sendable, Identifiable {
    public var id: String { dateKey }
    public var dateKey: String
    public var totalTokens: Int
    public var inputTokens: Int
    public var cachedTokens: Int
    public var outputTokens: Int
    public var thinkingTokens: Int
    public var candidateTokens: Int
    public var stepCount: Int
    public var conversationCount: Int

    public var hasData: Bool { stepCount > 0 || totalTokens > 0 }

    public var cacheHitRate: Double {
        let promptTotal = max(0, inputTokens) + max(0, cachedTokens)
        guard promptTotal > 0 else { return 0 }
        return ProtobufWireDecoder.roundTo1(Double(max(0, cachedTokens)) * 100.0 / Double(promptTotal))
    }

    public init(
        dateKey: String,
        totalTokens: Int,
        inputTokens: Int,
        cachedTokens: Int,
        outputTokens: Int,
        thinkingTokens: Int = 0,
        candidateTokens: Int = 0,
        stepCount: Int,
        conversationCount: Int
    ) {
        self.dateKey = dateKey
        self.totalTokens = totalTokens
        self.inputTokens = inputTokens
        self.cachedTokens = cachedTokens
        self.outputTokens = outputTokens
        self.thinkingTokens = thinkingTokens
        self.candidateTokens = candidateTokens
        self.stepCount = stepCount
        self.conversationCount = conversationCount
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.dateKey = try c.decode(String.self, forKey: .dateKey)
        self.totalTokens = try c.decodeIfPresent(Int.self, forKey: .totalTokens) ?? 0
        self.inputTokens = try c.decodeIfPresent(Int.self, forKey: .inputTokens) ?? 0
        self.cachedTokens = try c.decodeIfPresent(Int.self, forKey: .cachedTokens) ?? 0
        self.outputTokens = try c.decodeIfPresent(Int.self, forKey: .outputTokens) ?? 0
        self.thinkingTokens = try c.decodeIfPresent(Int.self, forKey: .thinkingTokens) ?? 0
        self.candidateTokens = try c.decodeIfPresent(Int.self, forKey: .candidateTokens) ?? 0
        self.stepCount = try c.decodeIfPresent(Int.self, forKey: .stepCount) ?? 0
        self.conversationCount = try c.decodeIfPresent(Int.self, forKey: .conversationCount) ?? 0
    }
}

/// 按 Unix 小时索引（floor(sec / 3600)）聚合的非零小时消耗桶，用于精确裁剪当前周配额周期总量
public struct DailyUsageEpochHourTotal: Codable, Equatable, Sendable {
    public var epochHour: Int
    public var totalTokens: Int
    public var netTokens: Int

    public init(epochHour: Int, totalTokens: Int, netTokens: Int = 0) {
        self.epochHour = epochHour
        self.totalTokens = totalTokens
        self.netTokens = netTokens
    }
}

/// 今日全本机（或跨设备汇总）Antigravity 会话聚合消耗快照
public struct DailyUsageSnapshot: Codable, Equatable, Sendable {
    public var dateKey: String
    public var totalTokens: Int
    public var inputTokens: Int
    public var cachedTokens: Int
    public var outputTokens: Int
    public var thinkingTokens: Int
    public var candidateTokens: Int
    public var stepCount: Int
    public var conversationCount: Int
    public var modelBreakdowns: [DailyUsageModelBreakdown]
    public var hourlyBuckets: [DailyUsageHourlyBucket]
    public var quotaDropByGroup: [String: DailyQuotaDropRecord]
    public var deviceBreakdowns: [DailyUsageDeviceBreakdown]
    public var burnRateProfile: QuotaBurnRateProfile
    public var recentDays: [DailyUsageDayBrief]
    public var recentEpochHours: [DailyUsageEpochHourTotal]
    public var quotaHistoryByGroup: [String: [DailyQuotaHistoryEntry]]
    public var updatedAtSec: Double

    public static let empty = DailyUsageSnapshot(
        dateKey: "",
        totalTokens: 0,
        inputTokens: 0,
        cachedTokens: 0,
        outputTokens: 0,
        thinkingTokens: 0,
        candidateTokens: 0,
        stepCount: 0,
        conversationCount: 0,
        modelBreakdowns: [],
        hourlyBuckets: [],
        quotaDropByGroup: [:],
        deviceBreakdowns: [],
        burnRateProfile: .empty,
        recentDays: [],
        recentEpochHours: [],
        quotaHistoryByGroup: [:],
        updatedAtSec: 0
    )

    public var hasData: Bool {
        stepCount > 0
    }

    /// 昨日摘要（取最近 7 日切片中今日之前最近一天，仅在有实际数据时返回）
    public var yesterdayBrief: DailyUsageDayBrief? {
        guard recentDays.count >= 2 else { return nil }
        let candidate = recentDays[recentDays.count - 2]
        return candidate.hasData ? candidate : nil
    }

    /// 参与今日汇总的设备数量（至少为 1）
    public var syncedDeviceCount: Int {
        max(1, deviceBreakdowns.count)
    }

    /// 非缓存净消耗（新增输入 + 输出）
    public var netTokens: Int {
        max(0, inputTokens) + max(0, outputTokens)
    }

    /// 今日整体缓存命中率（0...100）
    public var cacheHitRate: Double {
        let promptTotal = max(0, inputTokens) + max(0, cachedTokens)
        guard promptTotal > 0 else { return 0 }
        return ProtobufWireDecoder.roundTo1(Double(max(0, cachedTokens)) * 100.0 / Double(promptTotal))
    }

    public init(
        dateKey: String,
        totalTokens: Int,
        inputTokens: Int,
        cachedTokens: Int,
        outputTokens: Int,
        thinkingTokens: Int,
        candidateTokens: Int,
        stepCount: Int,
        conversationCount: Int,
        modelBreakdowns: [DailyUsageModelBreakdown] = [],
        hourlyBuckets: [DailyUsageHourlyBucket] = [],
        quotaDropByGroup: [String: DailyQuotaDropRecord] = [:],
        deviceBreakdowns: [DailyUsageDeviceBreakdown] = [],
        burnRateProfile: QuotaBurnRateProfile = .empty,
        recentDays: [DailyUsageDayBrief] = [],
        recentEpochHours: [DailyUsageEpochHourTotal] = [],
        quotaHistoryByGroup: [String: [DailyQuotaHistoryEntry]] = [:],
        updatedAtSec: Double = 0
    ) {
        self.dateKey = dateKey
        self.totalTokens = totalTokens
        self.inputTokens = inputTokens
        self.cachedTokens = cachedTokens
        self.outputTokens = outputTokens
        self.thinkingTokens = thinkingTokens
        self.candidateTokens = candidateTokens
        self.stepCount = stepCount
        self.conversationCount = conversationCount
        self.modelBreakdowns = modelBreakdowns
        self.hourlyBuckets = hourlyBuckets
        self.quotaDropByGroup = quotaDropByGroup
        self.deviceBreakdowns = deviceBreakdowns
        self.burnRateProfile = burnRateProfile
        self.recentDays = recentDays
        self.recentEpochHours = recentEpochHours
        self.quotaHistoryByGroup = quotaHistoryByGroup
        self.updatedAtSec = updatedAtSec
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.dateKey = try c.decodeIfPresent(String.self, forKey: .dateKey) ?? ""
        self.totalTokens = try c.decodeIfPresent(Int.self, forKey: .totalTokens) ?? 0
        self.inputTokens = try c.decodeIfPresent(Int.self, forKey: .inputTokens) ?? 0
        self.cachedTokens = try c.decodeIfPresent(Int.self, forKey: .cachedTokens) ?? 0
        self.outputTokens = try c.decodeIfPresent(Int.self, forKey: .outputTokens) ?? 0
        self.thinkingTokens = try c.decodeIfPresent(Int.self, forKey: .thinkingTokens) ?? 0
        self.candidateTokens = try c.decodeIfPresent(Int.self, forKey: .candidateTokens) ?? 0
        self.stepCount = try c.decodeIfPresent(Int.self, forKey: .stepCount) ?? 0
        self.conversationCount = try c.decodeIfPresent(Int.self, forKey: .conversationCount) ?? 0
        self.modelBreakdowns = try c.decodeIfPresent([DailyUsageModelBreakdown].self, forKey: .modelBreakdowns) ?? []
        self.hourlyBuckets = try c.decodeIfPresent([DailyUsageHourlyBucket].self, forKey: .hourlyBuckets) ?? []
        self.quotaDropByGroup = try c.decodeIfPresent([String: DailyQuotaDropRecord].self, forKey: .quotaDropByGroup) ?? [:]
        self.deviceBreakdowns = try c.decodeIfPresent([DailyUsageDeviceBreakdown].self, forKey: .deviceBreakdowns) ?? []
        self.burnRateProfile = try c.decodeIfPresent(QuotaBurnRateProfile.self, forKey: .burnRateProfile) ?? .empty
        self.recentDays = try c.decodeIfPresent([DailyUsageDayBrief].self, forKey: .recentDays) ?? []
        self.recentEpochHours = try c.decodeIfPresent([DailyUsageEpochHourTotal].self, forKey: .recentEpochHours) ?? []
        self.quotaHistoryByGroup = try c.decodeIfPresent(
            [String: [DailyQuotaHistoryEntry]].self,
            forKey: .quotaHistoryByGroup
        ) ?? [:]
        self.updatedAtSec = try c.decodeIfPresent(Double.self, forKey: .updatedAtSec) ?? 0
    }

    /// 将给定时间格式化为本地自然日键 `"YYYY-MM-DD"`
    public static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let year = comps.year ?? 1970
        let month = comps.month ?? 1
        let day = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// 将配额组名归一化为 `"claude"` 或 `"gemini"`（Antigravity 默认历史账本兼容口径）
    public static func normalizedQuotaGroupKey(from rawGroup: String) -> String {
        AntigravityMetricsPolicy.shared.normalizedQuotaGroupKey(from: rawGroup)
    }

    /// 按配额组前缀查找今日掉额记录
    public func quotaDrop(
        forGroupPrefix prefix: String,
        groupKeyResolver: ((String) -> String)? = nil
    ) -> DailyQuotaDropRecord? {
        let key = groupKeyResolver?(prefix) ?? Self.normalizedQuotaGroupKey(from: prefix)
        return quotaDropByGroup[key]
    }

    /// 按配额组前缀获取近 14 天每日周额度历史明细（已按账号去重并升序排列）
    public func quotaHistory(
        forGroupPrefix prefix: String,
        groupKeyResolver: ((String) -> String)? = nil
    ) -> [DailyQuotaHistoryEntry] {
        let key = groupKeyResolver?(prefix) ?? Self.normalizedQuotaGroupKey(from: prefix)
        return quotaHistoryByGroup[key] ?? []
    }
}
