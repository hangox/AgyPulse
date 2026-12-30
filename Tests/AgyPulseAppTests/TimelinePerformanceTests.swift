@testable import AgyPulse
import AgyPulseCore
import AppKit
import XCTest

extension MultiWindowPanelRootViewTests {
    private func timelineModel() -> OverlayViewModel {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = makeIsolatedViewModel(antigravityDir: directory)
        model.trackedWindow.hostWindowID = 42
        model.snapshot.conversationId = "a"
        return model
    }

    private func longStats(limit: Int) -> ConversationStatsSnapshot {
        var stats = ConversationStatsSnapshot.empty(conversationId: "a", appliedLimit: limit)
        stats.exists = true
        stats.totalSteps = 1323
        stats.hasMoreSteps = stats.totalSteps > limit
        stats.steps = (1...stats.totalSteps).suffix(limit).map { index in
            StepMetrics(
                idx: index, modelId: 1, modelLabel: "Gemini 2.5 Pro", ttftSec: 0.9, streamSec: 1.5,
                totalSec: 2.4, inputTokens: 100, cachedTokens: 0, contextTokens: 100 * index,
                thinkingTokens: 100, candidateTokens: 400, outputTokens: 500, streamTps: 45,
                e2eTps: 40, displayTps: 45, isOneShot: false, actions: [], thinkingPreview: ""
            )
        }
        stats.trendSteps = Array(stats.steps.suffix(20))
        return stats
    }

    func testCollapsedWindowDefersTimelineUntilEntireStepsTabIsAvailable() async {
        let model = timelineModel()
        defer { model.stop() }
        model.dropletPreferences.unifiedStatusBarEnabled = true
        let surface = model.ensureComposerStatusBarController(for: 42).surface
        model.expandedDrawerHostWindowID = 42
        let light = model.effectiveStepLimit(for: 42)
        XCTAssertEqual(light, ConversationSQLiteReader.defaultStepLimit)
        model.snapshot.stats = longStats(limit: light)
        let hero = model.hudHeroSlice
        let trend = model.hudTrendSlice
        surface.expanded = true
        XCTAssertFalse(model.isTimelineDisplayVisible)
        XCTAssertTrue(model.timelineNeedsRebuild)
        XCTAssertNil(model.timelineCache.buildTask)
        XCTAssertEqual(model.timelineRenderState, .empty)
        surface.tab = .steps
        XCTAssertTrue(model.isTimelineDisplayVisible)
        XCTAssertEqual(model.effectiveStepLimit(for: 42), 2000)
        XCTAssertEqual(model.effectiveStepLimit(for: 43), light)
        XCTAssertTrue(model.timelineCache.loading)
        XCTAssertNil(model.timelineCache.buildTask)
        model.snapshot.stats = longStats(limit: model.effectiveStepLimit(for: 42))
        await model.timelineCache.buildTask?.value
        XCTAssertEqual(model.timelineRenderState.pagination.loadedCount, 1323)
        XCTAssertEqual(model.timelineRenderState.items.first?.stepIdx, 1323)
        XCTAssertFalse(model.timelineCache.loading)
        XCTAssertFalse(model.timelineNeedsRebuild)
        XCTAssertEqual(model.hudHeroSlice, hero)
        XCTAssertEqual(model.hudTrendSlice, trend)
        surface.tab = .overview
        model.snapshot.stats = longStats(limit: light)
        XCTAssertTrue(model.timelineNeedsRebuild)
        XCTAssertNil(model.timelineCache.buildTask)
    }

    func testClassicExpansionAndMiddleStepRepairWithUnchangedFingerprint() async {
        let model = timelineModel()
        defer { model.stop() }
        model.dropletPreferences.unifiedStatusBarEnabled = false
        model.snapshot.stats = longStats(limit: 2000)
        XCTAssertNil(model.timelineCache.buildTask)
        model.stateMachine.expandDetails()
        XCTAssertTrue(model.isTimelineDisplayVisible)
        XCTAssertEqual(model.effectiveStepLimit(for: 42), 2000)
        await model.timelineCache.buildTask?.value
        let previous = model.timelineRenderState
        XCTAssertEqual(previous.items.count, 1323)
        model.syncDerivedHudSlices()
        XCTAssertNil(model.timelineCache.buildTask)
        var stats = model.snapshot.stats
        stats.steps[600].actions = [.init(kind: .read, badge: "读取", text: "修正", detail: "修正")]
        stats.steps[600].streamTps = 123
        stats.steps[600].modelLabel = "Gemini 2.5 Flash"
        model.snapshot.stats = stats
        await model.timelineCache.buildTask?.value
        XCTAssertNotEqual(model.timelineRenderState, previous)
        XCTAssertEqual(model.timelineRenderState, TimelineRenderState.build(from: stats))
        model.stateMachine.collapse()
        XCTAssertFalse(model.isTimelineDisplayVisible)
    }

    func testSecondaryStepsDoNotBorrowPrimaryTimeline() async {
        let model = timelineModel()
        defer { model.stop() }
        model.dropletPreferences.unifiedStatusBarEnabled = true
        let surface = model.ensureComposerStatusBarController(for: 43).surface
        model.expandedDrawerHostWindowID = 43
        model.snapshot.stats = longStats(limit: 40)
        var secondary = model.snapshot
        secondary.conversationId = "b"
        secondary.stats = longStats(limit: 2000)
        secondary.stats.conversationId = "b"
        model.snapshotsByHostWindowID[43] = secondary
        surface.tab = .steps
        surface.expanded = true
        XCTAssertEqual(model.effectiveStepLimit(for: 42), 40)
        XCTAssertEqual(model.effectiveStepLimit(for: 43), 2000)
        await model.timelineCache.buildTask?.value
        XCTAssertEqual(model.timelineCache.previous?.conversationId, "b")
        XCTAssertEqual(model.timelineRenderState.pagination.loadedCount, 1323)
    }
}
