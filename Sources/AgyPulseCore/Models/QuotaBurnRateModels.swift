import Foundation

/// 动态配额汇率校准来源（按当前模型独立拟合，或按配额组回退拟合）
public enum QuotaBurnRateSource: String, Codable, Equatable, Sendable {
    case modelDynamic
    case groupDynamic
}

/// 单次「实测周额度掉额 ↔ 同时间窗全设备加权等效 Token」校准样本
public struct QuotaBurnRateObservation: Codable, Equatable, Sendable {
    public var observedAtSec: Double
    public var groupKey: String
    public var modelId: Int?
    public var deltaWeeklyPct: Double
    public var deltaEquivalentTokens: Int

    /// 折算每 1M 等效 Token 消耗的周额度百分比
    public var pctPerMillionEqTokens: Double {
        guard deltaEquivalentTokens > 0 else { return 0 }
        return (deltaWeeklyPct * 1_000_000.0) / Double(deltaEquivalentTokens)
    }

    public init(
        observedAtSec: Double,
        groupKey: String,
        modelId: Int?,
        deltaWeeklyPct: Double,
        deltaEquivalentTokens: Int
    ) {
        self.observedAtSec = observedAtSec
        self.groupKey = groupKey
        self.modelId = modelId
        self.deltaWeeklyPct = deltaWeeklyPct
        self.deltaEquivalentTokens = deltaEquivalentTokens
    }
}

/// 单个模型或配额组的在线拟合汇率估计
public struct QuotaBurnRateEstimate: Codable, Equatable, Sendable {
    public var pctPerMillionEqTokens: Double
    public var sampleCount: Int
    public var source: QuotaBurnRateSource

    public init(pctPerMillionEqTokens: Double, sampleCount: Int, source: QuotaBurnRateSource) {
        self.pctPerMillionEqTokens = pctPerMillionEqTokens
        self.sampleCount = sampleCount
        self.source = source
    }
}

/// 当前全本机/跨机自学习出的配额消耗汇率画像
public struct QuotaBurnRateProfile: Codable, Equatable, Sendable {
    public static let empty = QuotaBurnRateProfile(byModelId: [:], byGroupKey: [:], updatedAtSec: 0)

    public var byModelId: [Int: QuotaBurnRateEstimate]
    public var byGroupKey: [String: QuotaBurnRateEstimate]
    public var updatedAtSec: Double

    public init(
        byModelId: [Int: QuotaBurnRateEstimate] = [:],
        byGroupKey: [String: QuotaBurnRateEstimate] = [:],
        updatedAtSec: Double = 0
    ) {
        self.byModelId = byModelId
        self.byGroupKey = byGroupKey
        self.updatedAtSec = updatedAtSec
    }

    /// 优先按模型取汇率，未满冷启动样本数时回退同配额组汇率
    public func resolveEstimate(modelId: Int?, groupKey: String) -> QuotaBurnRateEstimate? {
        if let modelId, let modelEst = byModelId[modelId] {
            return modelEst
        }
        return byGroupKey[groupKey]
    }

    /// 根据会话汇总用量与在线汇率反推该会话消耗的周额度百分比（未完成冷启动返回 nil）
    public func estimateWeeklyPct(
        summary: ConversationSummaryMetrics,
        modelId: Int?,
        groupKey: String
    ) -> (pct: Double, estimate: QuotaBurnRateEstimate)? {
        guard let estimate = resolveEstimate(modelId: modelId, groupKey: groupKey) else {
            return nil
        }
        let eqTokens = QuotaBurnRateEstimator.equivalentTokens(
            input: summary.sumInput,
            cached: summary.sumCached,
            output: summary.sumOutput
        )
        guard eqTokens > 0 else { return nil }
        let rawPct = (Double(eqTokens) / 1_000_000.0) * estimate.pctPerMillionEqTokens
        let rounded = ProtobufWireDecoder.roundTo1(rawPct)
        return (min(100.0, max(0.0, rounded)), estimate)
    }
}

/// 加权等效 Token 与动态配额汇率纯函数拟合器（10 天时间衰减半衰期 + 加权中位数抗离群）
public enum QuotaBurnRateEstimator {
    public static let cachedTokenWeight: Double = 0.15
    public static let outputTokenWeight: Int = 5
    public static let minSamplesForEstimate: Int = 3
    public static let minValidRatePctPerM: Double = 0.01
    public static let maxValidRatePctPerM: Double = 200.0
    public static let recencyHalfLifeSec: TimeInterval = 10.0 * 86400.0
    public static let maxStoredObservations: Int = 160

    /// 计算加权等效 Token：1.0 × 新增输入 + 0.15 × 缓存读取 + 5.0 × 模型输出
    public static func equivalentTokens(input: Int, cached: Int, output: Int) -> Int {
        let safeIn = max(0, input)
        let safeCache = Int((Double(max(0, cached)) * cachedTokenWeight).rounded())
        let safeOut = max(0, output) * outputTokenWeight
        return safeIn + safeCache + safeOut
    }

    /// 从历史观测样本构建按模型与按组的最新动态汇率画像
    public static func buildProfile(
        observations: [QuotaBurnRateObservation],
        nowSec: Double
    ) -> QuotaBurnRateProfile {
        let valid = observations.filter { obs in
            let rate = obs.pctPerMillionEqTokens
            return obs.deltaWeeklyPct > 0
                && obs.deltaEquivalentTokens > 0
                && rate >= minValidRatePctPerM
                && rate <= maxValidRatePctPerM
        }
        guard !valid.isEmpty else { return .empty }

        var byModelId: [Int: QuotaBurnRateEstimate] = [:]
        let modelGrouped = Dictionary(grouping: valid.compactMap { obs -> (Int, QuotaBurnRateObservation)? in
            guard let mid = obs.modelId, mid > 0 else { return nil }
            return (mid, obs)
        }, by: \.0)
        for (modelId, pairs) in modelGrouped where pairs.count >= minSamplesForEstimate {
            if let rate = weightedMedianRate(observations: pairs.map(\.1), nowSec: nowSec) {
                byModelId[modelId] = QuotaBurnRateEstimate(
                    pctPerMillionEqTokens: rate,
                    sampleCount: pairs.count,
                    source: .modelDynamic
                )
            }
        }

        var byGroupKey: [String: QuotaBurnRateEstimate] = [:]
        let groupGrouped = Dictionary(grouping: valid, by: \.groupKey)
        for (groupKey, items) in groupGrouped where items.count >= minSamplesForEstimate {
            if let rate = weightedMedianRate(observations: items, nowSec: nowSec) {
                byGroupKey[groupKey] = QuotaBurnRateEstimate(
                    pctPerMillionEqTokens: rate,
                    sampleCount: items.count,
                    source: .groupDynamic
                )
            }
        }

        return QuotaBurnRateProfile(byModelId: byModelId, byGroupKey: byGroupKey, updatedAtSec: nowSec)
    }

    private static func weightedMedianRate(
        observations: [QuotaBurnRateObservation],
        nowSec: Double
    ) -> Double? {
        let weightedPairs: [(rate: Double, weight: Double)] = observations.map { obs in
            let age = max(0.0, nowSec - obs.observedAtSec)
            let decay = pow(0.5, age / recencyHalfLifeSec)
            return (obs.pctPerMillionEqTokens, max(0.05, decay))
        }
        .sorted { $0.rate < $1.rate }

        let totalWeight = weightedPairs.reduce(0.0) { $0 + $1.weight }
        guard totalWeight > 0 else { return nil }
        let halfWeight = totalWeight * 0.5
        var cumulative = 0.0
        for item in weightedPairs {
            cumulative += item.weight
            if cumulative >= halfWeight {
                return ProtobufWireDecoder.roundTo2(item.rate)
            }
        }
        return weightedPairs.last.map { ProtobufWireDecoder.roundTo2($0.rate) }
    }
}
