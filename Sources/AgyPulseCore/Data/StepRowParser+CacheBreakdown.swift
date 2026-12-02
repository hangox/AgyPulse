import Foundation

/// StepRowParser 的稳态与分模型 Prompt Cache 口径 A 聚合扩展
extension StepRowParser {
    private struct StepCacheSample {
        let step: StepMetrics
        let input: Int
        let cached: Int
        let totalPrompt: Int
        let isInitialColdStart: Bool
        let isTransitionColdStart: Bool

        var isExcluded: Bool {
            isInitialColdStart || isTransitionColdStart
        }
    }

    private struct ModelCacheBucket {
        let modelLabel: String
        let firstOrder: Int
        var phases = Set<OrchestratorPhase>()
        var stepCount = 0
        var sumInput = 0
        var sumCached = 0
        var steadyCached = 0
        var steadyTotal = 0
        var transitionColdStartCount = 0
        var excludedColdStartCount = 0

        mutating func record(_ sample: StepCacheSample) {
            stepCount += 1
            sumInput += sample.input
            sumCached += sample.cached
            if !sample.isExcluded && sample.totalPrompt > 0 {
                steadyCached += sample.cached
                steadyTotal += sample.totalPrompt
            }
            if sample.isTransitionColdStart {
                transitionColdStartCount += 1
            }
            if sample.isExcluded {
                excludedColdStartCount += 1
            }
            if let phase = sample.step.orchestratorPhase {
                phases.insert(phase)
            }
        }

        func toMetrics() -> ModelCacheMetrics {
            let total = sumInput + sumCached
            let hitRate = total > 0
                ? ProtobufWireDecoder.roundTo1((Double(sumCached) / Double(total)) * 100.0)
                : 0
            let steadyRate = steadyTotal > 0
                ? ProtobufWireDecoder.roundTo1((Double(steadyCached) / Double(steadyTotal)) * 100.0)
                : nil
            return ModelCacheMetrics(
                modelLabel: modelLabel,
                dominantPhase: phases.count == 1 ? phases.first : nil,
                stepCount: stepCount,
                sumInput: sumInput,
                sumCached: sumCached,
                cacheHitRate: hitRate,
                steadyCacheHitRate: steadyRate,
                transitionColdStartCount: transitionColdStartCount,
                excludedColdStartCount: excludedColdStartCount
            )
        }
    }

    /// 基于全量步骤聚合稳态缓存命中率与分模型明细（口径 A：仅剔除会话第 1 步冷启动及跨模型/阶段切换首步 0 缓存）
    static func computeCacheBreakdown(from allSteps: [StepMetrics]) -> SessionCacheBreakdown {
        guard !allSteps.isEmpty else { return .empty }

        var steadyCached = 0
        var steadyTotal = 0
        var transitionCount = 0
        var transitionColdStartCount = 0
        var excludedInitialColdStart = false
        var bucketsByLabel: [String: ModelCacheBucket] = [:]

        for (index, step) in allSteps.enumerated() {
            let previousStep = index > 0 ? allSteps[index - 1] : nil
            let isTransition = previousStep.map {
                TimelineTransitionEvaluator.isTransition(from: $0, to: step)
            } ?? false
            if isTransition {
                transitionCount += 1
            }
            let sample = makeCacheSample(step: step, index: index, isTransition: isTransition)
            if sample.isInitialColdStart { excludedInitialColdStart = true }
            if sample.isTransitionColdStart { transitionColdStartCount += 1 }
            if !sample.isExcluded && sample.totalPrompt > 0 {
                steadyCached += sample.cached
                steadyTotal += sample.totalPrompt
            }
            recordBucket(sample, into: &bucketsByLabel)
        }

        let sortedBuckets = bucketsByLabel.values.sorted(by: compareModelBuckets)
        let steadyRate = steadyTotal > 0
            ? ProtobufWireDecoder.roundTo1((Double(steadyCached) / Double(steadyTotal)) * 100.0)
            : nil

        return SessionCacheBreakdown(
            steadyCacheHitRate: steadyRate,
            steadyCachedTokens: steadyCached,
            steadyTotalTokens: steadyTotal,
            transitionCount: transitionCount,
            transitionColdStartCount: transitionColdStartCount,
            excludedInitialColdStart: excludedInitialColdStart,
            perModel: sortedBuckets.map { $0.toMetrics() }
        )
    }

    private static func makeCacheSample(
        step: StepMetrics,
        index: Int,
        isTransition: Bool
    ) -> StepCacheSample {
        let input = max(0, step.inputTokens)
        let cached = max(0, step.cachedTokens)
        let totalPrompt = input + cached
        return StepCacheSample(
            step: step,
            input: input,
            cached: cached,
            totalPrompt: totalPrompt,
            isInitialColdStart: index == 0 && cached == 0 && totalPrompt > 0,
            isTransitionColdStart: isTransition && cached == 0 && totalPrompt > 0
        )
    }

    private static func recordBucket(
        _ sample: StepCacheSample,
        into bucketsByLabel: inout [String: ModelCacheBucket]
    ) {
        guard let validLabel = TelemetryCopyFormatter.validModelLabel(sample.step.modelLabel) else {
            return
        }
        var bucket = bucketsByLabel[validLabel] ?? ModelCacheBucket(
            modelLabel: validLabel,
            firstOrder: bucketsByLabel.count
        )
        bucket.record(sample)
        bucketsByLabel[validLabel] = bucket
    }

    private static func compareModelBuckets(_ lhs: ModelCacheBucket, _ rhs: ModelCacheBucket) -> Bool {
        let lhsRank = phaseSortRank(lhs.phases.count == 1 ? lhs.phases.first : nil)
        let rhsRank = phaseSortRank(rhs.phases.count == 1 ? rhs.phases.first : nil)
        if lhsRank != rhsRank {
            return lhsRank < rhsRank
        }
        return lhs.firstOrder < rhs.firstOrder
    }

    private static func phaseSortRank(_ phase: OrchestratorPhase?) -> Int {
        switch phase {
        case .planning:
            return 0
        case .executing:
            return 1
        case nil:
            return 2
        }
    }
}
