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
        XCTAssertNil(model.latestStepRate)
        XCTAssertEqual(model.latestStepTone, .neutral)
        XCTAssertEqual(model.tone, .neutral)
        XCTAssertNil(model.badgeText)
        XCTAssertEqual(model.footnoteText, "本步 -")
        XCTAssertNil(model.tooltipText)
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
        XCTAssertNil(model.latestStepRate)
        XCTAssertEqual(model.latestStepTone, .neutral)
        XCTAssertEqual(model.tone, .neutral)
        XCTAssertEqual(model.badgeText, "首轮")
        XCTAssertEqual(model.footnoteText, "首步写入缓存")
        XCTAssertEqual(model.tooltipText?.contains("首步"), true)
        XCTAssertEqual(model.barRatio, 0.0)
    }

    func testLongSessionSingleStepDropKeepsHealthyAverageAndHighlightsStepFootnote() {
        // 还原真实场景：累计平均命中率保持健康（~91.2%），最新一步偶发断层跌至 8.5%
        let step1 = makeStep(idx: 1, input: 30_000, cached: 0)
        let step2 = makeStep(idx: 2, input: 100_000, cached: 5_200_000)
        let step3 = makeStep(idx: 3, input: 336_189, cached: 31_269)
        let stats = buildSnapshot(steps: [step1, step2, step3])
        let model = CacheHitEvaluator.evaluate(stats: stats)

        XCTAssertEqual(model.primaryRate ?? -1, stats.summary.cacheHitRate, accuracy: 0.05)
        XCTAssertEqual(model.primaryRate ?? -1, 91.8, accuracy: 0.05)
        XCTAssertEqual(model.primaryText, String(format: "%.1f", stats.summary.cacheHitRate))
        XCTAssertTrue(model.showsPercentSymbol)
        XCTAssertEqual(model.cumulativeRate ?? -1, stats.summary.cacheHitRate, accuracy: 0.05)
        XCTAssertEqual(model.tone, .healthy)
        XCTAssertEqual(model.badgeText, "高命中")
        XCTAssertEqual(model.latestStepRate ?? -1, 8.5, accuracy: 0.05)
        XCTAssertEqual(model.latestStepTone, .critical)
        XCTAssertEqual(model.footnoteText, "本步 8.5%")
        XCTAssertEqual(model.barRatio, stats.summary.cacheHitRate / 100.0, accuracy: 0.005)
        XCTAssertEqual(model.tooltipText?.contains("平均"), true)
        XCTAssertEqual(model.tooltipText?.contains("本步 8.5%"), true)
    }

    func testSecondStepShowsAveragePrimaryAndHealthyLatestFootnote() {
        let step1 = makeStep(idx: 1, input: 32_279, cached: 0)
        let step2 = makeStep(idx: 3, input: 3_783, cached: 30_230)
        let stats = buildSnapshot(steps: [step1, step2])
        let model = CacheHitEvaluator.evaluate(stats: stats)

        XCTAssertEqual(model.primaryRate ?? -1, 45.6, accuracy: 0.05)
        XCTAssertEqual(model.primaryText, "45.6")
        XCTAssertTrue(model.showsPercentSymbol)
        XCTAssertEqual(model.cumulativeRate ?? -1, 45.6, accuracy: 0.05)
        XCTAssertEqual(model.tone, .critical)
        XCTAssertEqual(model.badgeText, "低命中")
        XCTAssertEqual(model.latestStepRate ?? -1, 88.9, accuracy: 0.05)
        XCTAssertEqual(model.latestStepTone, .healthy)
        XCTAssertEqual(model.footnoteText, "本步 88.9%")
        XCTAssertEqual(model.barRatio, 0.456, accuracy: 0.005)
    }

    func testModerateAverageCacheHitReturnsWarningTone() {
        let step1 = makeStep(idx: 1, input: 30_000, cached: 0)
        let step2 = makeStep(idx: 2, input: 3_500, cached: 66_500)
        let stats = buildSnapshot(steps: [step1, step2])
        let model = CacheHitEvaluator.evaluate(stats: stats)

        XCTAssertEqual(model.primaryRate ?? -1, 66.5, accuracy: 0.05)
        XCTAssertEqual(model.tone, .warning)
        XCTAssertEqual(model.badgeText, "偏低")
        XCTAssertEqual(model.latestStepRate ?? -1, 95.0, accuracy: 0.05)
        XCTAssertEqual(model.latestStepTone, .healthy)
        XCTAssertEqual(model.barRatio, 0.665, accuracy: 0.005)
    }

    func testZeroAverageCacheHitReturnsCriticalMissState() {
        let step1 = makeStep(idx: 1, input: 20_000, cached: 0)
        let step2 = makeStep(idx: 2, input: 30_000, cached: 0)
        let stats = buildSnapshot(steps: [step1, step2])
        let model = CacheHitEvaluator.evaluate(stats: stats)

        XCTAssertEqual(model.primaryRate, 0.0)
        XCTAssertEqual(model.tone, .critical)
        XCTAssertEqual(model.badgeText, "未命中")
        XCTAssertEqual(model.latestStepRate, 0.0)
        XCTAssertEqual(model.latestStepTone, .critical)
        XCTAssertEqual(model.footnoteText, "本步 0.0%")
        XCTAssertEqual(model.barRatio, 0.0)
        XCTAssertNil(model.steadyRate)
        XCTAssertNil(model.steadyFootnoteText)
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
