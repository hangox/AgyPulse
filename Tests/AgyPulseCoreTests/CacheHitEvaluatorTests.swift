import XCTest
@testable import AgyPulseCore

final class CacheHitEvaluatorTests: XCTestCase {
    func testEmptyConversationReturnsNeutralPlaceholder() {
        let stats = ConversationStatsSnapshot.empty(conversationId: "empty-conv")
        let model = CacheHitEvaluator.evaluate(stats: stats)

        XCTAssertNil(model.primaryRate)
        XCTAssertEqual(model.primaryText, "-")
        XCTAssertFalse(model.showsPercentSymbol)
        XCTAssertNil(model.cumulativeRate)
        XCTAssertEqual(model.tone, .neutral)
        XCTAssertNil(model.badgeText)
        XCTAssertEqual(model.footnoteText, "累计 -")
        XCTAssertEqual(model.barRatio, 0.0)
    }

    func testFirstStepColdStartReturnsNeutralWarmupState() {
        let step1 = makeStep(idx: 1, input: 32_279, cached: 0)
        let stats = buildSnapshot(steps: [step1])
        let model = CacheHitEvaluator.evaluate(stats: stats)

        XCTAssertNil(model.primaryRate)
        XCTAssertEqual(model.primaryText, "预热中")
        XCTAssertFalse(model.showsPercentSymbol)
        XCTAssertNil(model.cumulativeRate)
        XCTAssertEqual(model.tone, .neutral)
        XCTAssertEqual(model.badgeText, "首轮")
        XCTAssertEqual(model.footnoteText, "首步写入缓存")
        XCTAssertEqual(model.barRatio, 0.0)
    }

    func testSecondStepWithHighCacheHitShowsLatestStepRateAndCumulativeFootnote() {
        let step1 = makeStep(idx: 1, input: 32_279, cached: 0)
        let step2 = makeStep(idx: 3, input: 3_783, cached: 30_230)
        let stats = buildSnapshot(steps: [step1, step2])
        let model = CacheHitEvaluator.evaluate(stats: stats)

        XCTAssertEqual(model.primaryRate ?? -1, 88.9, accuracy: 0.05)
        XCTAssertEqual(model.primaryText, "88.9")
        XCTAssertTrue(model.showsPercentSymbol)
        XCTAssertEqual(model.cumulativeRate ?? -1, 45.6, accuracy: 0.05)
        XCTAssertEqual(model.tone, .healthy)
        XCTAssertEqual(model.badgeText, "高命中")
        XCTAssertEqual(model.footnoteText, "累计 45.6%")
        XCTAssertEqual(model.barRatio, 0.889, accuracy: 0.005)
    }

    func testModerateCacheHitReturnsWarningTone() {
        let step1 = makeStep(idx: 1, input: 30_000, cached: 0)
        let step2 = makeStep(idx: 2, input: 3_500, cached: 6_500)
        let stats = buildSnapshot(steps: [step1, step2])
        let model = CacheHitEvaluator.evaluate(stats: stats)

        XCTAssertEqual(model.primaryRate ?? -1, 65.0, accuracy: 0.05)
        XCTAssertEqual(model.tone, .warning)
        XCTAssertEqual(model.badgeText, "偏低")
        XCTAssertEqual(model.barRatio, 0.65, accuracy: 0.005)
    }

    func testCacheMissMidLongSessionReturnsCriticalMissState() {
        let step1 = makeStep(idx: 1, input: 20_000, cached: 80_000)
        let step2 = makeStep(idx: 2, input: 239_109, cached: 0)
        let stats = buildSnapshot(steps: [step1, step2])
        let model = CacheHitEvaluator.evaluate(stats: stats)

        XCTAssertEqual(model.primaryRate, 0.0)
        XCTAssertEqual(model.tone, .critical)
        XCTAssertEqual(model.badgeText, "未命中")
        XCTAssertEqual(model.barRatio, 0.0)
    }

    private func makeStep(idx: Int, input: Int, cached: Int) -> StepMetrics {
        StepMetrics(
            idx: idx,
            modelId: 1535,
            modelLabel: "Gemini 2.5 Pro",
            ttftSec: 2.0,
            streamSec: 2.5,
            totalSec: 4.5,
            inputTokens: input,
            cachedTokens: cached,
            contextTokens: input + cached,
            thinkingTokens: 100,
            candidateTokens: 200,
            outputTokens: 300,
            streamTps: 120.0,
            e2eTps: 66.7,
            displayTps: 120.0,
            isOneShot: false,
            actions: [],
            thinkingPreview: ""
        )
    }

    private func buildSnapshot(steps: [StepMetrics]) -> ConversationStatsSnapshot {
        StepRowParser.buildStatsSnapshot(
            conversationId: "test-cache-conv",
            allSteps: steps,
            liveActivity: .idleWaiting,
            options: SnapshotSliceOptions(
                clampedLimit: 80,
                maxStepLimit: 2000,
                trendBarCount: 24
            )
        )
    }
}
