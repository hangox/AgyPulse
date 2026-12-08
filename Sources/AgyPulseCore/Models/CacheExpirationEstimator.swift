import Foundation

/// 历史相邻步骤的缓存保鲜观测点
public struct CacheTTLObservation: Codable, Equatable, Sendable {
    /// 观测发生时间（Unix 秒）
    public let observedAtSec: Double
    /// 本步请求开始与前一步模型响应完成的时间间隔（秒）
    public let gapSec: Double
    /// 本步是否判定为缓存失效（单步缓存命中率低于阈值）
    public let isExpired: Bool

    public init(observedAtSec: Double, gapSec: Double, isExpired: Bool) {
        self.observedAtSec = observedAtSec
        self.gapSec = gapSec
        self.isExpired = isExpired
    }
}

/// 缓存过期阈值的数据来源
public enum CacheTTLSource: String, Codable, Equatable, Sendable {
    /// 基于当前模型自身历史观测动态拟合
    case modelDynamic = "model_dynamic"
    /// 当前模型样本不足，回退至跨模型全局历史动态拟合
    case globalDynamic = "global_dynamic"
    /// 全局样本亦不足，回退至默认 5 分钟参考窗口
    case defaultFallback = "default_fallback"
}

/// 单个模型或全局的动态缓存过期阈值估算结果
public struct CacheTTLEstimate: Codable, Equatable, Sendable {
    public let thresholdSec: Double
    public let sampleCount: Int
    public let expiredSampleCount: Int
    public let source: CacheTTLSource

    public static let defaultFallback = CacheTTLEstimate(
        thresholdSec: CacheTTLEstimator.defaultThresholdSec,
        sampleCount: 0,
        expiredSampleCount: 0,
        source: .defaultFallback
    )

    public init(
        thresholdSec: Double,
        sampleCount: Int,
        expiredSampleCount: Int,
        source: CacheTTLSource
    ) {
        self.thresholdSec = thresholdSec
        self.sampleCount = sampleCount
        self.expiredSampleCount = expiredSampleCount
        self.source = source
    }
}

/// 全部模型的动态缓存过期阈值画像快照
public struct CacheTTLProfileSnapshot: Codable, Equatable, Sendable {
    public let byModelId: [Int: CacheTTLEstimate]
    public let globalEstimate: CacheTTLEstimate
    public let updatedAtSec: Double

    public static let empty = CacheTTLProfileSnapshot(
        byModelId: [:],
        globalEstimate: .defaultFallback,
        updatedAtSec: 0
    )

    public init(
        byModelId: [Int: CacheTTLEstimate],
        globalEstimate: CacheTTLEstimate,
        updatedAtSec: Double
    ) {
        self.byModelId = byModelId
        self.globalEstimate = globalEstimate
        self.updatedAtSec = updatedAtSec
    }

    /// 优先返回指定模型专属动态阈值，样本不足时自动回退至全局动态阈值或默认兜底
    public func resolveEstimate(forModelId modelId: Int?) -> CacheTTLEstimate {
        if let modelId, let modelEstimate = byModelId[modelId] {
            return modelEstimate
        }
        return globalEstimate
    }
}

/// 当前活跃会话的缓存保鲜评估结果
public struct CacheFreshnessStatus: Equatable, Sendable {
    public let isLikelyExpired: Bool
    public let idleSec: Double
    public let estimate: CacheTTLEstimate

    public init(isLikelyExpired: Bool, idleSec: Double, estimate: CacheTTLEstimate) {
        self.isLikelyExpired = isLikelyExpired
        self.idleSec = idleSec
        self.estimate = estimate
    }
}

/// 基于时间衰减加权保序回归（PAV）的 Prompt Cache 动态过期拐点估算器
public enum CacheTTLEstimator {
    public static let minGapSec: Double = 60.0
    public static let maxGapSec: Double = 7200.0
    public static let minContextTokens: Int = 5000
    public static let expiredHitRatioThreshold: Double = 0.25
    public static let minThresholdSec: Double = 180.0
    public static let maxThresholdSec: Double = 3600.0
    public static let defaultThresholdSec: Double = 300.0
    public static let minSampleCount: Int = 12
    public static let minExpiredCount: Int = 4
    public static let halfLifeSec: Double = 14.0 * 86400.0
    private static let bucketBoundsSec: [Double] = [
        60, 120, 180, 240, 300, 360, 480, 600, 900, 1200, 1800, 2400, 3600, 7200,
    ]

    fileprivate struct RegressionBlock {
        var minTime: Double
        var weightedTimeSum: Double
        var weightSum: Double
        var expiredWeightSum: Double

        var avgTime: Double {
            weightSum > 0 ? weightedTimeSum / weightSum : minTime
        }

        var probability: Double {
            weightSum > 0 ? expiredWeightSum / weightSum : 0
        }
    }

    /// 拟合观测序列的单调失效概率曲线并提取 50% 拐点阈值（夹紧在 3m~60m 且取整到整分钟）
    public static func estimateThreshold(
        observations: [CacheTTLObservation],
        nowSec: Double,
        source: CacheTTLSource
    ) -> CacheTTLEstimate? {
        let valid = observations.filter { $0.gapSec >= minGapSec && $0.gapSec <= maxGapSec }
        let expiredCount = valid.reduce(0) { $0 + ($1.isExpired ? 1 : 0) }
        guard valid.count >= minSampleCount, expiredCount >= minExpiredCount else {
            return nil
        }

        let buckets = aggregateBuckets(observations: valid, nowSec: nowSec)
        let monotonicBlocks = poolAdjacentViolators(buckets)
        guard !monotonicBlocks.isEmpty else { return nil }

        let rawThreshold = findHalfProbabilityCrossing(in: monotonicBlocks)
        let clamped = min(maxThresholdSec, max(minThresholdSec, rawThreshold))
        let roundedToMinute = ((clamped / 60.0).rounded()) * 60.0
        let finalThreshold = min(maxThresholdSec, max(minThresholdSec, roundedToMinute))

        return CacheTTLEstimate(
            thresholdSec: finalThreshold,
            sampleCount: valid.count,
            expiredSampleCount: expiredCount,
            source: source
        )
    }

    /// 聚合全部模型观测，生成全局与分模型动态缓存画像
    public static func buildProfile(
        observationsByModel: [Int: [CacheTTLObservation]],
        nowSec: Double
    ) -> CacheTTLProfileSnapshot {
        let allObservations = observationsByModel.values.flatMap { $0 }
        let global = estimateThreshold(
            observations: allObservations,
            nowSec: nowSec,
            source: .globalDynamic
        ) ?? .defaultFallback

        var byModel: [Int: CacheTTLEstimate] = [:]
        for (modelId, list) in observationsByModel where modelId > 0 {
            if let est = estimateThreshold(observations: list, nowSec: nowSec, source: .modelDynamic) {
                byModel[modelId] = est
            }
        }
        return CacheTTLProfileSnapshot(
            byModelId: byModel,
            globalEstimate: global,
            updatedAtSec: nowSec
        )
    }
}

private extension CacheTTLEstimator {
    static func recencyWeight(observedAtSec: Double, nowSec: Double) -> Double {
        let ageSec = max(0, nowSec - observedAtSec)
        return max(0.05, pow(0.5, ageSec / halfLifeSec))
    }

    static func bucketIndex(for gapSec: Double) -> Int {
        for idx in 0..<(bucketBoundsSec.count - 1) where gapSec < bucketBoundsSec[idx + 1] {
            return idx
        }
        return max(0, bucketBoundsSec.count - 2)
    }

    static func aggregateBuckets(
        observations: [CacheTTLObservation],
        nowSec: Double
    ) -> [RegressionBlock] {
        var slots: [Int: RegressionBlock] = [:]
        for obs in observations {
            let idx = bucketIndex(for: obs.gapSec)
            let w = recencyWeight(observedAtSec: obs.observedAtSec, nowSec: nowSec)
            let expW = obs.isExpired ? w : 0
            if var existing = slots[idx] {
                existing.minTime = min(existing.minTime, obs.gapSec)
                existing.weightedTimeSum += obs.gapSec * w
                existing.weightSum += w
                existing.expiredWeightSum += expW
                slots[idx] = existing
            } else {
                slots[idx] = RegressionBlock(
                    minTime: obs.gapSec,
                    weightedTimeSum: obs.gapSec * w,
                    weightSum: w,
                    expiredWeightSum: expW
                )
            }
        }
        return slots.keys.sorted().compactMap { slots[$0] }
    }

    static func poolAdjacentViolators(_ initial: [RegressionBlock]) -> [RegressionBlock] {
        var blocks: [RegressionBlock] = []
        blocks.reserveCapacity(initial.count)
        for next in initial {
            blocks.append(next)
            while blocks.count >= 2 {
                let lastIdx = blocks.count - 1
                let prev = blocks[lastIdx - 1]
                let curr = blocks[lastIdx]
                guard prev.probability > curr.probability else { break }
                let merged = RegressionBlock(
                    minTime: min(prev.minTime, curr.minTime),
                    weightedTimeSum: prev.weightedTimeSum + curr.weightedTimeSum,
                    weightSum: prev.weightSum + curr.weightSum,
                    expiredWeightSum: prev.expiredWeightSum + curr.expiredWeightSum
                )
                blocks.removeLast(2)
                blocks.append(merged)
            }
        }
        return blocks
    }

    static func findHalfProbabilityCrossing(in blocks: [RegressionBlock]) -> Double {
        let target = 0.50
        if let first = blocks.first, first.probability >= target {
            return first.minTime
        }
        for idx in 1..<blocks.count {
            let prev = blocks[idx - 1]
            let curr = blocks[idx]
            guard curr.probability >= target else { continue }
            let deltaP = curr.probability - prev.probability
            if deltaP <= 1e-6 {
                return curr.avgTime
            }
            let ratio = (target - prev.probability) / deltaP
            return prev.avgTime + ratio * (curr.avgTime - prev.avgTime)
        }
        return maxThresholdSec
    }
}

/// 会话空闲缓存保鲜状态纯函数评估器
public enum CacheFreshnessEvaluator {
    /// 仅在空闲且有足够上下文及步骤时间戳时评估，运行中/空会话/冷启动返回 nil（不打扰）
    public static func evaluate(
        stats: ConversationStatsSnapshot,
        profile: CacheTTLProfileSnapshot,
        now: Date
    ) -> CacheFreshnessStatus? {
        guard stats.totalSteps > 0,
              stats.liveActivity.state == .idle,
              stats.summary.latestContextTokens >= CacheTTLEstimator.minContextTokens,
              let endedAtSec = stats.summary.latestStepEndedAtSec,
              endedAtSec > 0 else {
            return nil
        }
        let idleSec = max(0, now.timeIntervalSince1970 - endedAtSec)
        let estimate = profile.resolveEstimate(forModelId: stats.summary.latestStepModelId)
        return CacheFreshnessStatus(
            isLikelyExpired: idleSec >= estimate.thresholdSec,
            idleSec: idleSec,
            estimate: estimate
        )
    }
}
