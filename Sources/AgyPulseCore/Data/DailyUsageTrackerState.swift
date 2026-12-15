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

        var hourTotals = byHour[step.hour] ?? DailyUsageHourTotals()
        hourTotals.totalTokens += step.inputTokens + step.cachedTokens + step.outputTokens
        hourTotals.netTokens += step.inputTokens + step.outputTokens
        hourTotals.stepCount += 1
        byHour[step.hour] = hourTotals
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
    }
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
    let inputTokens: Int
    let cachedTokens: Int
    let outputTokens: Int
    let thinkingTokens: Int
    let candidateTokens: Int
}

/// 磁盘持久化缓存信封（保留跨自然日持续积累的动态汇率观测与最近 7 天摘要）
struct DailyUsageDiskEnvelope: Codable {
    var version: Int = 2
    var dateKey: String = ""
    var lastFullScanAtSec: Double = 0
    var fileRecords: [String: DailyUsageTrackedFileRecord] = [:]
    var quotaDropByGroup: [String: DailyQuotaDropRecord] = [:]
    var burnRateObservations: [QuotaBurnRateObservation] = []
    var burnRateProfile: QuotaBurnRateProfile = .empty
    var calibrationAnchors: [String: QuotaCalibrationAnchor] = [:]
    var recentDays: [DailyUsageDayBrief] = []
    var snapshot: DailyUsageSnapshot = .empty

    init(
        version: Int = 2, dateKey: String = "", lastFullScanAtSec: Double = 0,
        fileRecords: [String: DailyUsageTrackedFileRecord] = [:],
        quotaDropByGroup: [String: DailyQuotaDropRecord] = [:],
        burnRateObservations: [QuotaBurnRateObservation] = [],
        burnRateProfile: QuotaBurnRateProfile = .empty,
        calibrationAnchors: [String: QuotaCalibrationAnchor] = [:],
        recentDays: [DailyUsageDayBrief] = [], snapshot: DailyUsageSnapshot = .empty
    ) {
        self.version = version; self.dateKey = dateKey; self.lastFullScanAtSec = lastFullScanAtSec
        self.fileRecords = fileRecords; self.quotaDropByGroup = quotaDropByGroup
        self.burnRateObservations = burnRateObservations; self.burnRateProfile = burnRateProfile
        self.calibrationAnchors = calibrationAnchors; self.recentDays = recentDays; self.snapshot = snapshot
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        self.dateKey = try c.decodeIfPresent(String.self, forKey: .dateKey) ?? ""
        self.lastFullScanAtSec = try c.decodeIfPresent(Double.self, forKey: .lastFullScanAtSec) ?? 0
        self.fileRecords = try c.decodeIfPresent([String: DailyUsageTrackedFileRecord].self, forKey: .fileRecords) ?? [:]
        self.quotaDropByGroup = try c.decodeIfPresent([String: DailyQuotaDropRecord].self, forKey: .quotaDropByGroup) ?? [:]
        self.burnRateObservations = try c.decodeIfPresent([QuotaBurnRateObservation].self, forKey: .burnRateObservations) ?? []
        self.burnRateProfile = try c.decodeIfPresent(QuotaBurnRateProfile.self, forKey: .burnRateProfile) ?? .empty
        self.calibrationAnchors = try c.decodeIfPresent([String: QuotaCalibrationAnchor].self, forKey: .calibrationAnchors) ?? [:]
        self.recentDays = try c.decodeIfPresent([DailyUsageDayBrief].self, forKey: .recentDays) ?? []
        self.snapshot = try c.decodeIfPresent(DailyUsageSnapshot.self, forKey: .snapshot) ?? .empty
    }
}

/// 内存状态容器
struct DailyUsageMemoryState {
    var dateKey: String = ""
    var lastFullScanAtSec: Double = 0
    var fileRecords: [String: DailyUsageTrackedFileRecord] = [:]
    var quotaDropByGroup: [String: DailyQuotaDropRecord] = [:]
    var burnRateObservations: [QuotaBurnRateObservation] = []
    var burnRateProfile: QuotaBurnRateProfile = .empty
    var calibrationAnchors: [String: QuotaCalibrationAnchor] = [:]
    var recentDays: [DailyUsageDayBrief] = []
    var syncPreferences: DailyUsageSyncPreferences = DailyUsageSyncPreferences(
        isEnabled: false,
        deviceId: "mac-local",
        deviceDisplayName: "Mac"
    )
    var remoteShards: [DailyUsageDeviceShard] = []
    var lastShardWriteAtSec: Double = 0
    var lastWrittenLocalTokens: Int = -1
    var snapshot: DailyUsageSnapshot = .empty

    /// 跨零点重置当天流水账，同时保留跨天长期学习的汇率观测与同步配置
    func rolledOverForNewDay(_ newDateKey: String) -> DailyUsageMemoryState {
        DailyUsageMemoryState(
            dateKey: newDateKey,
            burnRateObservations: burnRateObservations,
            burnRateProfile: burnRateProfile,
            recentDays: recentDays,
            syncPreferences: syncPreferences
        )
    }
}
