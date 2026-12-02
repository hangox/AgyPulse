import XCTest
@testable import AgyPulseCore

final class CacheHitBreakdownTests: XCTestCase {
    func testOrchestratorSwitchesExcludeTransitionColdStartsAndShowBreakdown() {
        let steps = [
            makeStep(idx: 1, model: "Gemini 2.5 Pro", input: 20_000, cached: 0, phase: .planning),
            makeStep(idx: 2, model: "Gemini 2.5 Pro", input: 5_000, cached: 95_000, phase: .planning),
            makeStep(idx: 3, model: "Gemini 2.5 Flash", input: 120_000, cached: 0, phase: .executing),
            makeStep(idx: 4, model: "Gemini 2.5 Flash", input: 2_000, cached: 198_000, phase: .executing),
            makeStep(idx: 5, model: "Gemini 2.5 Pro", input: 150_000, cached: 0, phase: .planning),
            makeStep(idx: 6, model: "Gemini 2.5 Pro", input: 6_000, cached: 144_000, phase: .planning)
        ]
        let orchestrator = OrchestratorSessionInfo(
            phase: .planning,
            primaryModelLabel: "Gemini 2.5 Pro",
            currentStepModelLabel: "Gemini 2.5 Pro"
        )
        let stats = buildSnapshot(steps: steps, orchestrator: orchestrator)
        let breakdown = stats.summary.cacheBreakdown

        XCTAssertEqual(stats.summary.cacheHitRate, 59.1, accuracy: 0.05)
        XCTAssertEqual(breakdown.steadyCacheHitRate ?? -1, 97.1, accuracy: 0.05)
        XCTAssertEqual(breakdown.transitionCount, 2)
        XCTAssertEqual(breakdown.transitionColdStartCount, 2)
        XCTAssertTrue(breakdown.excludedInitialColdStart)
        XCTAssertEqual(breakdown.perModel.count, 2)
        XCTAssertEqual(breakdown.perModel[0].modelLabel, "Gemini 2.5 Pro")
        XCTAssertEqual(breakdown.perModel[0].dominantPhase, .planning)
        XCTAssertEqual(breakdown.perModel[0].steadyCacheHitRate ?? -1, 95.6, accuracy: 0.05)
        XCTAssertEqual(breakdown.perModel[1].modelLabel, "Gemini 2.5 Flash")
        XCTAssertEqual(breakdown.perModel[1].dominantPhase, .executing)
        XCTAssertEqual(breakdown.perModel[1].steadyCacheHitRate ?? -1, 99.0, accuracy: 0.05)

        let model = CacheHitEvaluator.evaluate(stats: stats)
        XCTAssertEqual(model.primaryRate ?? -1, 59.1, accuracy: 0.05)
        XCTAssertEqual(model.tone, .warning)
        XCTAssertEqual(model.steadyRate ?? -1, 97.1, accuracy: 0.05)
        XCTAssertEqual(model.steadyTone, .healthy)
        XCTAssertEqual(model.steadyFootnoteText, "稳态 97.1%")
        XCTAssertEqual(model.footnoteText, "本步 96.0%")
        XCTAssertEqual(model.tooltipText?.contains("稳态 97.1%（剔除首步及 2 次切换 0 缓存）"), true)
        XCTAssertEqual(model.tooltipText?.contains("分模型缓存："), true)
        XCTAssertEqual(model.tooltipText?.contains("规 2.5 Pro：稳态 95.6% / 平均 56.9%（4步）"), true)
        XCTAssertEqual(model.tooltipText?.contains("执 2.5 Flash：稳态 99.0% / 平均 61.9%（2步）"), true)
    }

    func testSameModelUnexpectedZeroCacheIsNotExcludedFromSteadyRate() {
        let steps = [
            makeStep(idx: 1, model: "Gemini 2.5 Pro", input: 10_000, cached: 0),
            makeStep(idx: 2, model: "Gemini 2.5 Pro", input: 2_000, cached: 98_000),
            makeStep(idx: 3, model: "Gemini 2.5 Pro", input: 100_000, cached: 0)
        ]
        let stats = buildSnapshot(steps: steps)
        let breakdown = stats.summary.cacheBreakdown

        XCTAssertEqual(breakdown.transitionCount, 0)
        XCTAssertEqual(breakdown.transitionColdStartCount, 0)
        XCTAssertTrue(breakdown.excludedInitialColdStart)
        XCTAssertEqual(breakdown.steadyCacheHitRate ?? -1, 49.0, accuracy: 0.05)
        XCTAssertNil(CacheHitEvaluator.evaluate(stats: stats).steadyFootnoteText)
    }

    func testCrossModelSwitchWithPartialCacheHitIsRetainedInSteadyRate() {
        let steps = [
            makeStep(idx: 1, model: "Gemini 2.5 Pro", input: 10_000, cached: 0, phase: .planning),
            makeStep(idx: 2, model: "Gemini 2.5 Pro", input: 5_000, cached: 95_000, phase: .planning),
            makeStep(idx: 3, model: "Claude Sonnet 4", input: 20_000, cached: 80_000, phase: .executing)
        ]
        let orchestrator = OrchestratorSessionInfo(
            phase: .executing,
            primaryModelLabel: "Gemini 2.5 Pro",
            currentStepModelLabel: "Claude Sonnet 4"
        )
        let stats = buildSnapshot(steps: steps, orchestrator: orchestrator)
        let breakdown = stats.summary.cacheBreakdown

        XCTAssertEqual(breakdown.transitionCount, 1)
        XCTAssertEqual(breakdown.transitionColdStartCount, 0)
        XCTAssertEqual(breakdown.steadyCacheHitRate ?? -1, 87.5, accuracy: 0.05)

        let model = CacheHitEvaluator.evaluate(stats: stats)
        XCTAssertEqual(model.steadyFootnoteText, "稳态 87.5%")
        XCTAssertEqual(model.steadyTone, .healthy)
    }

    func testAllColdStartSwitchesShowPendingSteadyFallbackInTooltip() {
        let steps = [
            makeStep(idx: 1, model: "Gemini 2.5 Pro", input: 10_000, cached: 0, phase: .planning),
            makeStep(idx: 2, model: "Gemini 2.5 Flash", input: 20_000, cached: 0, phase: .executing)
        ]
        let orchestrator = OrchestratorSessionInfo(
            phase: .executing,
            primaryModelLabel: "Gemini 2.5 Pro",
            currentStepModelLabel: "Gemini 2.5 Flash"
        )
        let stats = buildSnapshot(steps: steps, orchestrator: orchestrator)
        let model = CacheHitEvaluator.evaluate(stats: stats)

        XCTAssertNil(stats.summary.cacheBreakdown.steadyCacheHitRate)
        XCTAssertNil(model.steadyRate)
        XCTAssertNil(model.steadyFootnoteText)
        XCTAssertEqual(model.tooltipText?.contains("稳态 待连跑（当前仅含 1 次切换 0 缓存）"), true)
        XCTAssertEqual(model.tooltipText?.contains("仅冷启动"), true)
    }

    func testPaginatedSnapshotPreservesFullBreakdownMetrics() {
        let steps = [
            makeStep(idx: 1, model: "Gemini 2.5 Pro", input: 20_000, cached: 0, phase: .planning),
            makeStep(idx: 2, model: "Gemini 2.5 Pro", input: 5_000, cached: 95_000, phase: .planning),
            makeStep(idx: 3, model: "Gemini 2.5 Flash", input: 100_000, cached: 0, phase: .executing),
            makeStep(idx: 4, model: "Gemini 2.5 Flash", input: 2_000, cached: 98_000, phase: .executing)
        ]
        let orchestrator = OrchestratorSessionInfo(
            phase: .executing,
            primaryModelLabel: "Gemini 2.5 Pro",
            currentStepModelLabel: "Gemini 2.5 Flash"
        )
        let fullStats = buildSnapshot(steps: steps, orchestrator: orchestrator, clampedLimit: 80)
        let pagedStats = buildSnapshot(steps: steps, orchestrator: orchestrator, clampedLimit: 2)

        XCTAssertEqual(pagedStats.steps.count, 2)
        XCTAssertEqual(pagedStats.summary.cacheBreakdown, fullStats.summary.cacheBreakdown)
        XCTAssertEqual(
            CacheHitEvaluator.evaluate(stats: pagedStats).steadyRate,
            CacheHitEvaluator.evaluate(stats: fullStats).steadyRate
        )
    }

    func testLegacySummaryJSONDecodesWithEmptyCacheBreakdown() throws {
        let json = """
        {
          "stepCount": 2,
          "latestStreamTps": 120.0,
          "latestE2eTps": 70.0,
          "latestTtftSec": 1.5,
          "latestContextTokens": 10000,
          "latestOutputTokens": 200,
          "avgStreamTps": 110.0,
          "avgE2eTps": 65.0,
          "peakStreamTps": 130.0,
          "sumInput": 1000,
          "sumCached": 9000,
          "sumOutput": 400,
          "sumThink": 100,
          "sumCandidate": 300,
          "cacheHitRate": 90.0
        }
        """
        let data = try XCTUnwrap(json.data(using: .utf8))
        let decoded = try JSONDecoder().decode(ConversationSummaryMetrics.self, from: data)
        XCTAssertEqual(decoded.cacheBreakdown, .empty)
    }

    private func makeStep(
        idx: Int,
        model: String,
        input: Int,
        cached: Int,
        phase: OrchestratorPhase? = nil
    ) -> StepMetrics {
        StepMetrics(
            idx: idx,
            modelId: 1535,
            modelLabel: model,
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
            thinkingPreview: "",
            orchestratorPhase: phase
        )
    }

    private func buildSnapshot(
        steps: [StepMetrics],
        orchestrator: OrchestratorSessionInfo? = nil,
        clampedLimit: Int = 80
    ) -> ConversationStatsSnapshot {
        StepRowParser.buildStatsSnapshot(
            conversationId: "test-cache-breakdown",
            allSteps: steps,
            liveActivity: .idleWaiting,
            options: SnapshotSliceOptions(
                clampedLimit: clampedLimit,
                maxStepLimit: 2000,
                trendBarCount: 24
            ),
            orchestrator: orchestrator
        )
    }
}
