import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// 时间轴预计算渲染状态、卡片独立切片隔离与指针遮挡节流单测
final class TimelineRenderStateTests: XCTestCase {
    func testEmptyStatsProducesExpectedRenderState() {
        let empty = ConversationStatsSnapshot.empty(conversationId: "empty-test")
        let state = TimelineRenderState.build(from: empty)

        XCTAssertTrue(state.items.isEmpty)
        XCTAssertFalse(state.showModelTag)
        XCTAssertEqual(state.subtitleText, "共 0 步")
        XCTAssertEqual(state.pagination, .empty)
    }

    func testReversedOrderModelTagCollisionTransitionAndPrefetchMarker() {
        let stats = makeOrchestratorFixtureStats()
        let state = TimelineRenderState.build(from: stats)

        XCTAssertTrue(state.showModelTag)
        XCTAssertEqual(state.subtitleText, "编排双模型 · 最近 8/20 步")
        XCTAssertEqual(state.items.map(\.stepIdx), [80, 70, 60, 50, 40, 30, 20, 10])
        XCTAssertEqual(state.items.first?.extraActionCount, 1)
        XCTAssertEqual(state.items.first?.copyButtonLabel, "复制命令")
        XCTAssertEqual(state.items.first?.modelBadgeText, "执 2.5 Pro·H")
        XCTAssertEqual(state.items.last?.modelBadgeText, "规 2.5 Pro·XH")

        // 倒序中 index 3（stepIdx 50，执）与下方 index 4（stepIdx 40，规）之间存在交接分割条
        XCTAssertEqual(state.items[3].transitionAfter?.toPhase, .executing)
        XCTAssertNil(state.items[0].transitionAfter)

        // 倒序共 8 项，tailOffset = 5 -> index 3 (stepIdx 50) 为预加载哨兵
        let prefetchIds = state.items.filter(\.isPrefetchTrigger).map(\.stepIdx)
        XCTAssertEqual(prefetchIds, [50])
        XCTAssertTrue(state.pagination.hasMoreSteps)
        XCTAssertEqual(state.pagination.loadedCount, 8)
        XCTAssertEqual(state.pagination.totalSteps, 20)
    }

    func testSlicesRemainEqualWhenOnlyLiveActivityElapsedSecChanges() {
        let firstStats = makeSingleStepStats(elapsedSec: 0.7)
        let secondStats = makeSingleStepStats(elapsedSec: 2.1)

        XCTAssertEqual(TimelineRenderState.build(from: firstStats), TimelineRenderState.build(from: secondStats))
        XCTAssertEqual(
            HUDHeroRenderSlice.build(from: firstStats, contextRatio: 0.2, contextSeverity: .normal),
            HUDHeroRenderSlice.build(from: secondStats, contextRatio: 0.2, contextSeverity: .normal)
        )
        XCTAssertEqual(HUDTrendRenderSlice.build(from: firstStats), HUDTrendRenderSlice.build(from: secondStats))
    }

    func testShouldReuseCachedOcclusionBoundaries() {
        let prev = CGPoint(x: 100, y: 200)

        XCTAssertFalse(
            FloatingPointerPassthroughPolicy.shouldReuseCachedOcclusion(
                isActivelyCapturing: false,
                previousPoint: prev,
                currentPoint: CGPoint(x: 101, y: 201),
                elapsedNs: 10_000_000
            )
        )
        XCTAssertTrue(
            FloatingPointerPassthroughPolicy.shouldReuseCachedOcclusion(
                isActivelyCapturing: true,
                previousPoint: prev,
                currentPoint: CGPoint(x: 102, y: 203),
                elapsedNs: 49_000_000
            )
        )
        XCTAssertFalse(
            FloatingPointerPassthroughPolicy.shouldReuseCachedOcclusion(
                isActivelyCapturing: true,
                previousPoint: prev,
                currentPoint: CGPoint(x: 101, y: 201),
                elapsedNs: 50_000_000
            )
        )
        XCTAssertFalse(
            FloatingPointerPassthroughPolicy.shouldReuseCachedOcclusion(
                isActivelyCapturing: true,
                previousPoint: prev,
                currentPoint: CGPoint(x: 103, y: 203),
                elapsedNs: 10_000_000
            )
        )
        XCTAssertFalse(
            FloatingPointerPassthroughPolicy.shouldReuseCachedOcclusion(
                isActivelyCapturing: true,
                previousPoint: nil,
                currentPoint: CGPoint(x: 100, y: 200),
                elapsedNs: 10_000_000
            )
        )
    }

    private func makeOrchestratorFixtureStats() -> ConversationStatsSnapshot {
        let models = ["Gemini 2.5 Pro (XHigh)", "Gemini 2.5 Pro (High)"]
        let steps = (1 ... 8).map { idx -> StepMetrics in
            let isPlan = idx <= 4
            let action = ToolAction(
                kind: isPlan ? .read : .cmd,
                badge: isPlan ? "读取" : "终端",
                text: isPlan ? "File\(idx).swift" : "swift test #\(idx)",
                detail: "detail \(idx)",
                count: idx == 8 ? 2 : 1,
                copyPayload: isPlan ? "/tmp/File\(idx).swift" : "swift test #\(idx)"
            )
            return makeFixtureStep(
                idx: idx * 10,
                modelId: isPlan ? 1 : 2,
                modelLabel: isPlan ? "Gemini 2.5 Pro (XHigh)" : "Gemini 2.5 Pro (High)",
                action: action,
                phase: isPlan ? .planning : .executing
            )
        }
        return ConversationStatsSnapshot(
            conversationId: "orch-timeline",
            exists: true,
            activeModel: "Gemini 2.5 Pro (High)",
            modelsUsed: models,
            liveActivity: LiveActivity(state: .tool, stepIdx: 80, title: "运行中", elapsedSec: 1.4),
            steps: steps,
            trendSteps: steps,
            totalSteps: 20,
            hasMoreSteps: true,
            cappedByMaxLimit: false,
            appliedLimit: 8,
            maxStepLimit: 2000,
            stepsFingerprint: "orch-timeline:8:80:700:8",
            summary: .empty,
            orchestrator: OrchestratorSessionInfo(
                phase: .executing,
                primaryModelLabel: "Gemini 2.5 Pro (XHigh)",
                currentStepModelLabel: "Gemini 2.5 Pro (High)"
            )
        )
    }

    private func makeSingleStepStats(elapsedSec: Double) -> ConversationStatsSnapshot {
        let step = makeFixtureStep(
            idx: 12,
            modelId: 1,
            modelLabel: "Gemini 2.5 Pro (High)",
            action: ToolAction(kind: .read, badge: "读取", text: "Test.swift", detail: ""),
            phase: nil
        )
        let summary = ConversationSummaryMetrics(
            stepCount: 1, latestStreamTps: 200, latestE2eTps: 142.8, latestTtftSec: 0.8,
            latestContextTokens: 20_500, latestOutputTokens: 400,
            avgStreamTps: 200, avgE2eTps: 142.8, peakStreamTps: 200,
            sumInput: 500, sumCached: 20_000, sumOutput: 400, sumThink: 100, sumCandidate: 300,
            cacheHitRate: 97.6
        )
        return ConversationStatsSnapshot(
            conversationId: "conv-1", exists: true,
            activeModel: "Gemini 2.5 Pro (High)", modelsUsed: ["Gemini 2.5 Pro (High)"],
            liveActivity: LiveActivity(state: .thinking, stepIdx: 13, title: "思考中", elapsedSec: elapsedSec),
            steps: [step], trendSteps: [step], totalSteps: 1,
            hasMoreSteps: false, cappedByMaxLimit: false, appliedLimit: 40, maxStepLimit: 2000,
            stepsFingerprint: "conv-1:1:12:400:1", summary: summary
        )
    }

    private func makeFixtureStep(
        idx: Int,
        modelId: Int,
        modelLabel: String,
        action: ToolAction,
        phase: OrchestratorPhase?
    ) -> StepMetrics {
        StepMetrics(
            idx: idx, modelId: modelId, modelLabel: modelLabel,
            ttftSec: 1.0, streamSec: 2.0, totalSec: 3.0,
            inputTokens: 1_000, cachedTokens: 20_000, contextTokens: 21_000,
            thinkingTokens: 100, candidateTokens: 300, outputTokens: 400,
            streamTps: 200.0, e2eTps: 133.3, displayTps: 200.0,
            isOneShot: false, actions: [action], thinkingPreview: "", orchestratorPhase: phase
        )
    }
}
