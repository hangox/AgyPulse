import Foundation

/// 单个模型在单会话中的紧凑累加器
struct DailyUsageModelTotals: Codable, Equatable {
    var inputTokens: Int = 0
    var cachedTokens: Int = 0
    var outputTokens: Int = 0
    var thinkingTokens: Int = 0
    var candidateTokens: Int = 0
    var stepCount: Int = 0

    var totalTokens: Int {
        inputTokens + cachedTokens + outputTokens
    }
}

/// 单小时在单会话中的紧凑累加器
struct DailyUsageHourTotals: Codable, Equatable {
    var totalTokens: Int = 0
    var netTokens: Int = 0
    var stepCount: Int = 0
}

/// 单会话（已终态 / 未终态）的当日轻量累加切片
struct DailyUsageSessionAccumulator: Codable, Equatable {
    var inputTokens: Int = 0
    var cachedTokens: Int = 0
    var outputTokens: Int = 0
    var thinkingTokens: Int = 0
    var candidateTokens: Int = 0
    var stepCount: Int = 0
    var byModel: [Int: DailyUsageModelTotals] = [:]
    var byHour: [Int: DailyUsageHourTotals] = [:]
    var byEpochHour: [Int: DailyUsageHourTotals] = [:]

    mutating func appendStep(_ step: DailyParsedStepUsage) {
        inputTokens += step.inputTokens
        cachedTokens += step.cachedTokens
        outputTokens += step.outputTokens
        thinkingTokens += step.thinkingTokens
        candidateTokens += step.candidateTokens
        stepCount += 1

        var modelTotals = byModel[step.modelId] ?? DailyUsageModelTotals()
        modelTotals.inputTokens += step.inputTokens
        modelTotals.cachedTokens += step.cachedTokens
        modelTotals.outputTokens += step.outputTokens
        modelTotals.thinkingTokens += step.thinkingTokens
        modelTotals.candidateTokens += step.candidateTokens
        modelTotals.stepCount += 1
        byModel[step.modelId] = modelTotals

        let stepTotal = step.inputTokens + step.cachedTokens + step.outputTokens
        let stepNet = step.inputTokens + step.outputTokens
        var hourTotals = byHour[step.hour] ?? DailyUsageHourTotals()
        hourTotals.totalTokens += stepTotal
        hourTotals.netTokens += stepNet
        hourTotals.stepCount += 1
        byHour[step.hour] = hourTotals

        if step.epochHour > 0 {
            var ep = byEpochHour[step.epochHour] ?? DailyUsageHourTotals()
            ep.totalTokens += stepTotal
            ep.netTokens += stepNet
            ep.stepCount += 1
            byEpochHour[step.epochHour] = ep
        }
    }

    mutating func merge(_ other: DailyUsageSessionAccumulator) {
        inputTokens += other.inputTokens
        cachedTokens += other.cachedTokens
        outputTokens += other.outputTokens
        thinkingTokens += other.thinkingTokens
        candidateTokens += other.candidateTokens
        stepCount += other.stepCount

        for (modelId, item) in other.byModel {
            var cur = byModel[modelId] ?? DailyUsageModelTotals()
            cur.inputTokens += item.inputTokens
            cur.cachedTokens += item.cachedTokens
            cur.outputTokens += item.outputTokens
            cur.thinkingTokens += item.thinkingTokens
            cur.candidateTokens += item.candidateTokens
            cur.stepCount += item.stepCount
            byModel[modelId] = cur
        }

        for (hour, item) in other.byHour {
            var cur = byHour[hour] ?? DailyUsageHourTotals()
            cur.totalTokens += item.totalTokens
            cur.netTokens += item.netTokens
            cur.stepCount += item.stepCount
            byHour[hour] = cur
        }

        for (epHour, item) in other.byEpochHour {
            var cur = byEpochHour[epHour] ?? DailyUsageHourTotals()
            cur.totalTokens += item.totalTokens
            cur.netTokens += item.netTokens
            cur.stepCount += item.stepCount
            byEpochHour[epHour] = cur
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.inputTokens = try c.decodeIfPresent(Int.self, forKey: .inputTokens) ?? 0
        self.cachedTokens = try c.decodeIfPresent(Int.self, forKey: .cachedTokens) ?? 0
        self.outputTokens = try c.decodeIfPresent(Int.self, forKey: .outputTokens) ?? 0
        self.thinkingTokens = try c.decodeIfPresent(Int.self, forKey: .thinkingTokens) ?? 0
        self.candidateTokens = try c.decodeIfPresent(Int.self, forKey: .candidateTokens) ?? 0
        self.stepCount = try c.decodeIfPresent(Int.self, forKey: .stepCount) ?? 0
        self.byModel = try c.decodeIfPresent([Int: DailyUsageModelTotals].self, forKey: .byModel) ?? [:]
        self.byHour = try c.decodeIfPresent([Int: DailyUsageHourTotals].self, forKey: .byHour) ?? [:]
        self.byEpochHour = try c.decodeIfPresent([Int: DailyUsageHourTotals].self, forKey: .byEpochHour) ?? [:]
    }

    init() {}
}

/// 单个对话数据库当天的增量扫描进度（已终态累加 + 未终态覆盖暂存）
struct DailyUsageTrackedFileRecord: Codable, Equatable {
    var dbMtimeNs: Int64
    var dbSize: Int64
    var walMtimeNs: Int64
    var walSize: Int64
    var lastCommittedIdx: Int
    var lastTouchedSec: Double
    var committed: DailyUsageSessionAccumulator
    var transient: DailyUsageSessionAccumulator
}

/// 单步已解析出的今日消耗轻量结构
struct DailyParsedStepUsage {
    let idx: Int
    let isTerminal: Bool
    let modelId: Int
    let hour: Int
    let epochHour: Int
    let inputTokens: Int
    let cachedTokens: Int
    let outputTokens: Int
    let thinkingTokens: Int
    let candidateTokens: Int

    init(
        idx: Int, isTerminal: Bool, modelId: Int, hour: Int, epochHour: Int = 0,
        inputTokens: Int, cachedTokens: Int, outputTokens: Int,
        thinkingTokens: Int, candidateTokens: Int
    ) {
        self.idx = idx; self.isTerminal = isTerminal; self.modelId = modelId
        self.hour = hour; self.epochHour = epochHour
        self.inputTokens = inputTokens; self.cachedTokens = cachedTokens
        self.outputTokens = outputTokens; self.thinkingTokens = thinkingTokens
        self.candidateTokens = candidateTokens
    }
}

/// 磁盘持久化缓存信封（保留跨自然日持续积累的动态汇率观测、最近 7 天摘要与 14 天配额历史）
struct DailyUsageDiskEnvelope: Codable {
    var version: Int = 4
    var dateKey: String = ""
    var lastFullScanAtSec: Double = 0
    var historyScannedDateKey: String = ""
    var fileRecords: [String: DailyUsageTrackedFileRecord] = [:]
    var localPastDaysByDate: [String: DailyUsageDayBrief] = [:]
    var localPastEpochHours: [Int: DailyUsageHourTotals] = [:]
    var quotaDropByGroup: [String: DailyQuotaDropRecord] = [:]
    var quotaHistoryByGroup: [String: [DailyQuotaHistoryEntry]] = [:]
    var burnRateObservations: [QuotaBurnRateObservation] = []
    var burnRateProfile: QuotaBurnRateProfile = .empty
    var calibrationAnchors: [String: QuotaCalibrationAnchor] = [:]
    var recentDays: [DailyUsageDayBrief] = []
    var snapshot: DailyUsageSnapshot = .empty

    init(
        version: Int = 4, dateKey: String = "", lastFullScanAtSec: Double = 0,
        historyScannedDateKey: String = "",
        fileRecords: [String: DailyUsageTrackedFileRecord] = [:],
        localPastDaysByDate: [String: DailyUsageDayBrief] = [:],
        localPastEpochHours: [Int: DailyUsageHourTotals] = [:],
        quotaDropByGroup: [String: DailyQuotaDropRecord] = [:],
        quotaHistoryByGroup: [String: [DailyQuotaHistoryEntry]] = [:],
        burnRateObservations: [QuotaBurnRateObservation] = [],
        burnRateProfile: QuotaBurnRateProfile = .empty,
        calibrationAnchors: [String: QuotaCalibrationAnchor] = [:],
        recentDays: [DailyUsageDayBrief] = [], snapshot: DailyUsageSnapshot = .empty
    ) {
        self.version = version; self.dateKey = dateKey; self.lastFullScanAtSec = lastFullScanAtSec
        self.historyScannedDateKey = historyScannedDateKey
        self.fileRecords = fileRecords; self.localPastDaysByDate = localPastDaysByDate
        self.localPastEpochHours = localPastEpochHours; self.quotaDropByGroup = quotaDropByGroup
        self.quotaHistoryByGroup = quotaHistoryByGroup
        self.burnRateObservations = burnRateObservations; self.burnRateProfile = burnRateProfile
        self.calibrationAnchors = calibrationAnchors; self.recentDays = recentDays; self.snapshot = snapshot
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        self.dateKey = try c.decodeIfPresent(String.self, forKey: .dateKey) ?? ""
        self.lastFullScanAtSec = try c.decodeIfPresent(Double.self, forKey: .lastFullScanAtSec) ?? 0
        self.historyScannedDateKey = try c.decodeIfPresent(String.self, forKey: .historyScannedDateKey) ?? ""
        self.fileRecords = try c.decodeIfPresent([String: DailyUsageTrackedFileRecord].self, forKey: .fileRecords) ?? [:]
        self.localPastDaysByDate = try c.decodeIfPresent([String: DailyUsageDayBrief].self, forKey: .localPastDaysByDate) ?? [:]
        self.localPastEpochHours = try c.decodeIfPresent([Int: DailyUsageHourTotals].self, forKey: .localPastEpochHours) ?? [:]
        self.quotaDropByGroup = try c.decodeIfPresent([String: DailyQuotaDropRecord].self, forKey: .quotaDropByGroup) ?? [:]
        self.quotaHistoryByGroup = try c.decodeIfPresent(
            [String: [DailyQuotaHistoryEntry]].self,
            forKey: .quotaHistoryByGroup
        ) ?? [:]
        self.burnRateObservations = try c.decodeIfPresent([QuotaBurnRateObservation].self, forKey: .burnRateObservations) ?? []
        self.burnRateProfile = try c.decodeIfPresent(QuotaBurnRateProfile.self, forKey: .burnRateProfile) ?? .empty
        self.calibrationAnchors = try c.decodeIfPresent([String: QuotaCalibrationAnchor].self, forKey: .calibrationAnchors) ?? [:]
        self.recentDays = try c.decodeIfPresent([DailyUsageDayBrief].self, forKey: .recentDays) ?? []
        self.snapshot = try c.decodeIfPresent(DailyUsageSnapshot.self, forKey: .snapshot) ?? .empty
    }
}

/// 内存状态容器
struct DailyUsageMemoryState {
    // 只在内存复用。用量、同步来源、跨日和配额周期变化均使上一次采样失效。
    var sampledQuotas: [QuotaBucket] = []
    var quotaRecheckSec = 0.0
    var dateKey: String = ""
    var lastFullScanAtSec: Double = 0
    var historyScannedDateKey: String = ""
    var fileRecords: [String: DailyUsageTrackedFileRecord] = [:] { didSet { sampledQuotas = [] } }
    var localPastDaysByDate: [String: DailyUsageDayBrief] = [:]
    var localPastEpochHours: [Int: DailyUsageHourTotals] = [:]
    var quotaDropByGroup: [String: DailyQuotaDropRecord] = [:]
    var quotaHistoryByGroup: [String: [DailyQuotaHistoryEntry]] = [:]
    var burnRateObservations: [QuotaBurnRateObservation] = []
    var burnRateProfile: QuotaBurnRateProfile = .empty
    var calibrationAnchors: [String: QuotaCalibrationAnchor] = [:]
    var recentDays: [DailyUsageDayBrief] = []
    var syncPreferences: DailyUsageSyncPreferences = DailyUsageSyncPreferences(
        isEnabled: false,
        deviceId: "mac-local",
        deviceDisplayName: "Mac"
    ) { didSet { sampledQuotas = [] } }
    var remoteShards: [DailyUsageDeviceShard] = [] { didSet { sampledQuotas = [] } }
    var allRemoteShards: [DailyUsageDeviceShard] = []
    var lastShardWriteAtSec: Double = 0
    var lastWrittenLocalTokens: Int = -1
    var snapshot: DailyUsageSnapshot = .empty

    /// 将指定自然日的实时配额掉额账本归档合并进历史字典，并裁剪保留最近 14 天
    static func archivedQuotaHistory(
        merging currentDrops: [String: DailyQuotaDropRecord],
        dateKey: String,
        into existing: [String: [DailyQuotaHistoryEntry]],
        updatedAtSec: Double
    ) -> [String: [DailyQuotaHistoryEntry]] {
        guard !dateKey.isEmpty, !currentDrops.isEmpty else { return existing }
        var incoming: [String: [DailyQuotaHistoryEntry]] = [:]
        for (groupKey, record) in currentDrops {
            if let entry = DailyQuotaHistoryEntry.from(
                record: record,
                dateKey: dateKey,
                updatedAtSec: updatedAtSec
            ) {
                incoming[groupKey] = [entry]
            }
        }
        guard !incoming.isEmpty else { return existing }
        return DailyQuotaHistoryMerger.merge(local: existing, incoming: incoming)
    }

    /// 跨零点重置当天流水账，同时归档旧日配额掉额历史并保留动态汇率与同步配置
    func rolledOverForNewDay(_ newDateKey: String) -> DailyUsageMemoryState {
        let archivedHistory = Self.archivedQuotaHistory(
            merging: quotaDropByGroup,
            dateKey: dateKey,
            into: quotaHistoryByGroup,
            updatedAtSec: max(lastFullScanAtSec, snapshot.updatedAtSec)
        )
        return DailyUsageMemoryState(
            dateKey: newDateKey,
            quotaHistoryByGroup: archivedHistory,
            burnRateObservations: burnRateObservations,
            burnRateProfile: burnRateProfile,
            recentDays: recentDays,
            syncPreferences: syncPreferences,
            allRemoteShards: allRemoteShards
        )
    }
}
