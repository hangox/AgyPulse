import Foundation
import XCTest
@testable import AgyPulseCore

/// 综合编排模式单步模型防碰撞短标签、顶栏双段胶囊、阶段交接与趋势图图例格式化单测
final class OrchestratorDisplayFormatterTests: XCTestCase {
    func testStepModelTagAndCompactReasoningTierCollisionResolution() {
        XCTAssertEqual(TelemetryCopyFormatter.compactReasoningTier(from: "Gemini 2.5 Pro (XHigh)"), "XH")
        XCTAssertEqual(TelemetryCopyFormatter.compactReasoningTier(from: "Gemini 2.5 Pro (High)"), "H")
        XCTAssertEqual(TelemetryCopyFormatter.compactReasoningTier(from: "Gemini 2.5 Flash (Medium)"), "M")
        XCTAssertEqual(TelemetryCopyFormatter.compactReasoningTier(from: "Gemini 2.5 Flash Lite (Low)"), "L")
        XCTAssertNil(TelemetryCopyFormatter.compactReasoningTier(from: "2.5 Pro"))

        // 不同基础模型无碰撞：输出紧凑短名
        let dualModels = ["Gemini 2.5 Pro (XHigh)", "Gemini 2.5 Flash (XHigh)"]
        XCTAssertEqual(TelemetryCopyFormatter.stepModelTag("Gemini 2.5 Pro (XHigh)", in: dualModels), "2.5 Pro")
        XCTAssertEqual(TelemetryCopyFormatter.stepModelTag("Gemini 2.5 Flash (XHigh)", in: dualModels), "2.5 Flash")

        // 同基础模型多档位混用：自动保留紧凑档位后缀防碰撞
        let sameBaseTiers = ["Gemini 2.5 Pro (XHigh)", "Gemini 2.5 Pro (High)"]
        XCTAssertEqual(TelemetryCopyFormatter.stepModelTag("Gemini 2.5 Pro (XHigh)", in: sameBaseTiers), "2.5 Pro·XH")
        XCTAssertEqual(TelemetryCopyFormatter.stepModelTag("Gemini 2.5 Pro (High)", in: sameBaseTiers), "2.5 Pro·H")
    }

    func testHeaderModelBadgeDualSegmentAndPlanningFallback() {
        let dualModels = ["Gemini 2.5 Pro (XHigh)", "Gemini 2.5 Flash (XHigh)"]
        var stats = ConversationStatsSnapshot.empty(conversationId: "orch-badge")
        stats.modelsUsed = dualModels
        stats.activeModel = "Gemini 2.5 Flash (XHigh)"
        stats.orchestrator = OrchestratorSessionInfo(
            phase: .executing,
            primaryModelLabel: "Gemini 2.5 Pro (XHigh)",
            currentStepModelLabel: "Gemini 2.5 Flash (XHigh)"
        )

        let execBadge = TelemetryCopyFormatter.headerModelBadge(stats: stats)
        XCTAssertEqual(
            execBadge,
            HeaderModelBadgeDisplay(
                isOrchestrator: true,
                primaryText: "Orch · 2.5 Pro",
                activeExecutionModel: "2.5 Flash",
                activePhase: .executing
            )
        )

        // 同模型跨档位执行同样清晰展示
        stats.modelsUsed = ["Gemini 2.5 Pro (XHigh)", "Gemini 2.5 Pro (High)"]
        stats.activeModel = "Gemini 2.5 Pro (High)"
        stats.orchestrator = OrchestratorSessionInfo(
            phase: .executing,
            primaryModelLabel: "Gemini 2.5 Pro (XHigh)",
            currentStepModelLabel: "Gemini 2.5 Pro (High)"
        )
        let tierBadge = TelemetryCopyFormatter.headerModelBadge(stats: stats)
        XCTAssertEqual(tierBadge.primaryText, "Orch · 2.5 Pro·XH")
        XCTAssertEqual(tierBadge.activeExecutionModel, "2.5 Pro·H")

        // 规划阶段保持单段主名
        stats.modelsUsed = dualModels
        stats.orchestrator = OrchestratorSessionInfo(
            phase: .planning,
            primaryModelLabel: "Gemini 2.5 Pro (XHigh)",
            currentStepModelLabel: "Gemini 2.5 Pro (XHigh)"
        )
        let planBadge = TelemetryCopyFormatter.headerModelBadge(stats: stats)
        XCTAssertEqual(planBadge.primaryText, "Orchestrator · 2.5 Pro (XHigh)")
        XCTAssertNil(planBadge.activeExecutionModel)
    }

    func testPhaseTransitionLabelStepTooltipAndTrendLegend() {
        let dualModels = ["Gemini 2.5 Pro (XHigh)", "Gemini 2.5 Flash (XHigh)"]
        XCTAssertEqual(
            TelemetryCopyFormatter.phaseTransitionLabel(
                to: .executing,
                modelLabel: "Gemini 2.5 Flash (XHigh)",
                in: dualModels
            ),
            "交接执行 · 2.5 Flash"
        )
        XCTAssertEqual(
            TelemetryCopyFormatter.phaseTransitionLabel(
                to: .planning,
                modelLabel: "Gemini 2.5 Pro (XHigh)",
                in: dualModels
            ),
            "返回规划 · 2.5 Pro"
        )

        let planStep = makeSampleStep(idx: 162, model: "Gemini 2.5 Pro (XHigh)", tps: 111.1, phase: .planning)
        let execStep = makeSampleStep(idx: 169, model: "Gemini 2.5 Flash (XHigh)", tps: 301.4, phase: .executing)

        XCTAssertEqual(
            TelemetryCopyFormatter.stepModelTooltip(for: execStep),
            "步骤 #169 · Gemini 2.5 Flash (XHigh) · 执行阶段"
        )
        XCTAssertEqual(
            TelemetryCopyFormatter.trendOrchestratorLegend(from: [planStep, execStep], allModelsUsed: dualModels),
            [
                TrendModelLegendItem(phase: .planning, label: "2.5 Pro"),
                TrendModelLegendItem(phase: .executing, label: "2.5 Flash"),
            ]
        )
    }

    func testTimelineTransitionColdStartAndCacheHit() {
        let dualModels = ["Gemini 2.5 Pro (High)", "Gemini 2.5 Flash (High)"]
        let planStep = makeSampleStep(
            idx: 167, model: "Gemini 2.5 Pro (High)", tps: 122.9, phase: .planning,
            inputTokens: 8_200, cachedTokens: 195_000, contextTokens: 203_200, ttftSec: 8.1
        )
        // 交接执行时缓存完全失效（从零重算）
        let coldExecStep = makeSampleStep(
            idx: 170, model: "Gemini 2.5 Flash (High)", tps: 372.3, phase: .executing,
            inputTokens: 196_900, cachedTokens: 0, contextTokens: 196_900, ttftSec: 5.7
        )
        let toExec = TimelineTransitionEvaluator.transition(
            from: planStep,
            to: coldExecStep,
            allModelsUsed: dualModels
        )
        XCTAssertEqual(toExec?.toPhase, .executing)
        XCTAssertEqual(toExec?.primaryLabel, "交接执行 · 2.5 Flash")
        XCTAssertEqual(toExec?.cacheBadge?.status, .coldStart)
        XCTAssertEqual(toExec?.cacheBadge?.tone, .critical)
        XCTAssertEqual(toExec?.cacheBadge?.label, "从零重算 196.9k")
        XCTAssertEqual(toExec?.cacheBadge?.symbolName, "arrow.counterclockwise")
        XCTAssertTrue(toExec?.tooltip.contains("从零重算 196.9k tokens") == true)

        // 返回规划时命中热缓存
        let warmPlanStep = makeSampleStep(
            idx: 191, model: "Gemini 2.5 Pro (High)", tps: 22.5, phase: .planning,
            inputTokens: 7_600, cachedTokens: 206_000, contextTokens: 213_600, ttftSec: 5.8
        )
        let backPlan = TimelineTransitionEvaluator.transition(
            from: coldExecStep,
            to: warmPlanStep,
            allModelsUsed: dualModels
        )
        XCTAssertEqual(backPlan?.toPhase, .planning)
        XCTAssertEqual(backPlan?.primaryLabel, "返回规划 · 2.5 Pro")
        XCTAssertEqual(backPlan?.cacheBadge?.status, .hit)
        XCTAssertEqual(backPlan?.cacheBadge?.tone, .healthy)
        XCTAssertEqual(backPlan?.cacheBadge?.label, "命中 96%")
        XCTAssertEqual(backPlan?.cacheBadge?.symbolName, "bolt.fill")
        XCTAssertTrue(backPlan?.tooltip.contains("缓存命中 96.4%") == true)
    }

    func testTimelineTransitionPartialLowAndManualModelSwitch() {
        let sameBaseTiers = ["Gemini 2.5 Pro (High)", "Gemini 2.5 Pro (Medium)"]
        let highStep = makeSampleStep(
            idx: 10, model: "Gemini 2.5 Pro (High)", tps: 100.0, phase: nil,
            inputTokens: 1_000, cachedTokens: 99_000, contextTokens: 100_000, ttftSec: 2.1
        )
        let medPartialStep = makeSampleStep(
            idx: 12, model: "Gemini 2.5 Pro (Medium)", tps: 120.0, phase: nil,
            inputTokens: 38_000, cachedTokens: 62_000, contextTokens: 100_000, ttftSec: 4.5
        )
        let manualSwitch = TimelineTransitionEvaluator.transition(
            from: highStep,
            to: medPartialStep,
            allModelsUsed: sameBaseTiers
        )
        XCTAssertNil(manualSwitch?.toPhase)
        XCTAssertEqual(manualSwitch?.primaryLabel, "切换模型 · 2.5 Pro·M")
        XCTAssertEqual(manualSwitch?.cacheBadge?.status, .partialHit)
        XCTAssertEqual(manualSwitch?.cacheBadge?.tone, .warning)
        XCTAssertEqual(manualSwitch?.cacheBadge?.label, "部分命中 62%")

        // 微弱命中 (<1%) 与高命中非全量封顶 (99%) 及全量命中 (100%) 边界
        let tinyHitStep = makeSampleStep(
            idx: 13, model: "Gemini 2.5 Pro (High)", tps: 90.0, phase: nil,
            inputTokens: 99_700, cachedTokens: 300, contextTokens: 100_000, ttftSec: 6.0
        )
        XCTAssertEqual(TimelineTransitionEvaluator.evaluateCacheBadge(for: tinyHitStep)?.label, "低命中 <1%")

        let nearFullStep = makeSampleStep(
            idx: 14, model: "Gemini 2.5 Pro (High)", tps: 90.0, phase: nil,
            inputTokens: 100, cachedTokens: 99_900, contextTokens: 100_000, ttftSec: 2.0
        )
        XCTAssertEqual(TimelineTransitionEvaluator.evaluateCacheBadge(for: nearFullStep)?.label, "命中 99%")

        let fullStep = makeSampleStep(
            idx: 15, model: "Gemini 2.5 Pro (High)", tps: 90.0, phase: nil,
            inputTokens: 0, cachedTokens: 100_000, contextTokens: 100_000, ttftSec: 1.5
        )
        XCTAssertEqual(TimelineTransitionEvaluator.evaluateCacheBadge(for: fullStep)?.label, "命中 100%")

        // 同模型同阶段不产生切换条
        XCTAssertNil(TimelineTransitionEvaluator.transition(from: highStep, to: tinyHitStep, allModelsUsed: sameBaseTiers))

        // 无上下文数据时 cacheBadge 为 nil
        let zeroCtxStep = makeSampleStep(
            idx: 16, model: "Gemini 2.5 Pro (Medium)", tps: 90.0, phase: nil,
            inputTokens: 0, cachedTokens: 0, contextTokens: 0, ttftSec: 1.0
        )
        XCTAssertNil(TimelineTransitionEvaluator.evaluateCacheBadge(for: zeroCtxStep))
    }

    private func makeSampleStep(
        idx: Int,
        model: String,
        tps: Double,
        phase: OrchestratorPhase?,
        inputTokens: Int = 100,
        cachedTokens: Int = 900,
        contextTokens: Int = 1000,
        ttftSec: Double = 5.2
    ) -> StepMetrics {
        StepMetrics(
            idx: idx, modelId: 1528, modelLabel: model,
            ttftSec: ttftSec, streamSec: 2.6, totalSec: 7.8,
            inputTokens: inputTokens, cachedTokens: cachedTokens, contextTokens: contextTokens,
            thinkingTokens: 200, candidateTokens: 588, outputTokens: 788,
            streamTps: tps, e2eTps: 100.9, displayTps: tps, isOneShot: false,
            actions: [], thinkingPreview: "", orchestratorPhase: phase
        )
    }
}
