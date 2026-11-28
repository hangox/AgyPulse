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

    private func makeSampleStep(
        idx: Int,
        model: String,
        tps: Double,
        phase: OrchestratorPhase?
    ) -> StepMetrics {
        StepMetrics(
            idx: idx, modelId: 1528, modelLabel: model,
            ttftSec: 5.2, streamSec: 2.6, totalSec: 7.8,
            inputTokens: 100, cachedTokens: 900, contextTokens: 1000,
            thinkingTokens: 200, candidateTokens: 588, outputTokens: 788,
            streamTps: tps, e2eTps: 100.9, displayTps: tps, isOneShot: false,
            actions: [], thinkingPreview: "", orchestratorPhase: phase
        )
    }
}
