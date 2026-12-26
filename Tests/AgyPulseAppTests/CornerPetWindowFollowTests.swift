@testable import AgyPulse
import AgyPulseCore
import AppKit
import XCTest

/// 萌宠宿主窗口移动/缩放/分屏过渡状态机与停表揭幕测试（对齐水滴小球：消失 → 停稳 → 原地柔滑重现）
@MainActor
final class CornerPetWindowFollowTests: XCTestCase {
    func testResizeTriggersImmediateFadeOutSuspendsRenderingAndRevealsInPlaceAfterSettle() async throws {
        let controller = makeTestController()
        defer { controller.tearDown() }

        let initialFrame = CGRect(x: 0, y: 89, width: 660, height: 860)
        let resizedFrame = CGRect(x: 0, y: 0, width: 1512, height: 949)
        controller.applyTrackedWindowState(makeTrackedState(hostID: 46101, frame: initialFrame))
        XCTAssertTrue(controller.panel.isVisible)
        XCTAssertFalse(controller.isHostWindowTransitioning)
        XCTAssertFalse(controller.stageView.isRenderingSuspended)

        controller.applyTrackedWindowState(makeTrackedState(hostID: 46101, frame: resizedFrame))
        XCTAssertTrue(controller.isHostWindowTransitioning)
        XCTAssertTrue(controller.stageView.isRenderingSuspended)
        XCTAssertTrue(controller.panel.ignoresMouseEvents)

        try await Task.sleep(nanoseconds: UInt64(AgyMotion.cornerPetHostSettleDebounceMs + 80) * 1_000_000)

        XCTAssertFalse(controller.isHostWindowTransitioning)
        XCTAssertTrue(controller.panel.isVisible)
        XCTAssertFalse(controller.stageView.isRenderingSuspended)
        XCTAssertFalse(controller.followAnimator.isAnimating)
        let visual = controller.assetLoader.loadVisual(for: .corgiRedScarf)
        let expected = controller.solvePetLayout(for: resizedFrame, spec: visual.spec)
        XCTAssertEqual(controller.panel.frame.origin.x, expected.petFrameCocoa.origin.x, accuracy: 0.5)
        XCTAssertEqual(controller.panel.frame.origin.y, expected.petFrameCocoa.origin.y, accuracy: 0.5)
    }

    func testDebounceTimerNotStarvedUnderHighFrequencyIdenticalHostFrames() async throws {
        let controller = makeTestController()
        defer { controller.tearDown() }

        let initialFrame = CGRect(x: 0, y: 89, width: 660, height: 860)
        let restoredFrame = CGRect(x: 0, y: 0, width: 1512, height: 949)
        controller.applyTrackedWindowState(makeTrackedState(hostID: 46102, frame: initialFrame))
        XCTAssertTrue(controller.panel.isVisible)

        let restoredState = makeTrackedState(hostID: 46102, frame: restoredFrame)
        controller.applyTrackedWindowState(restoredState)
        XCTAssertTrue(controller.isHostWindowTransitioning)
        XCTAssertTrue(controller.stageView.isRenderingSuspended)

        for _ in 0..<8 {
            try await Task.sleep(nanoseconds: 25_000_000)
            controller.applyTrackedWindowState(restoredState)
        }
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertFalse(controller.isHostWindowTransitioning)
        XCTAssertTrue(controller.panel.isVisible)
        XCTAssertFalse(controller.stageView.isRenderingSuspended)
    }

    func testTinyHostJitterDoesNotTriggerFadeOutTransition() {
        let controller = makeTestController()
        defer { controller.tearDown() }

        let initialFrame = CGRect(x: 40, y: 80, width: 1100, height: 820)
        let tinyJitterFrame = CGRect(x: 41, y: 80, width: 1100, height: 820)
        controller.applyTrackedWindowState(makeTrackedState(hostID: 46103, frame: initialFrame))
        XCTAssertTrue(controller.panel.isVisible)
        XCTAssertFalse(controller.isHostWindowTransitioning)

        controller.applyTrackedWindowState(makeTrackedState(hostID: 46103, frame: tinyJitterFrame))
        XCTAssertFalse(controller.isHostWindowTransitioning)
        XCTAssertFalse(controller.stageView.isRenderingSuspended)
        XCTAssertTrue(controller.panel.isVisible)
    }

    func testContinuousSteppedHostMovementStaysHiddenWithoutMidwayFlicker() async throws {
        let controller = makeTestController()
        defer { controller.tearDown() }

        let initialFrame = CGRect(x: 40, y: 80, width: 1000, height: 820)
        controller.applyTrackedWindowState(makeTrackedState(hostID: 46104, frame: initialFrame))
        XCTAssertTrue(controller.panel.isVisible)

        var latestFrame = initialFrame
        for step in 1...5 {
            latestFrame = CGRect(x: 40 + CGFloat(step * 30), y: 80, width: 1000, height: 820)
            controller.applyTrackedWindowState(makeTrackedState(hostID: 46104, frame: latestFrame))
            XCTAssertTrue(controller.isHostWindowTransitioning)
            XCTAssertTrue(controller.stageView.isRenderingSuspended)
            XCTAssertTrue(controller.panel.ignoresMouseEvents)
            try await Task.sleep(nanoseconds: 70_000_000)
            XCTAssertTrue(controller.isHostWindowTransitioning)
            XCTAssertTrue(controller.stageView.isRenderingSuspended)
        }

        try await Task.sleep(nanoseconds: UInt64(AgyMotion.cornerPetHostSettleDebounceMs + 80) * 1_000_000)

        XCTAssertFalse(controller.isHostWindowTransitioning)
        XCTAssertTrue(controller.panel.isVisible)
        XCTAssertFalse(controller.stageView.isRenderingSuspended)
        let visual = controller.assetLoader.loadVisual(for: .corgiRedScarf)
        let expected = controller.solvePetLayout(for: latestFrame, spec: visual.spec)
        XCTAssertEqual(controller.panel.frame.origin.x, expected.petFrameCocoa.origin.x, accuracy: 0.5)
        XCTAssertEqual(controller.panel.frame.origin.y, expected.petFrameCocoa.origin.y, accuracy: 0.5)
    }

    func testLiveHostFrameStillMovingAtDebounceExpiryExtendsHiddenState() async throws {
        let controller = makeTestController()
        defer { controller.tearDown() }

        let initialFrame = CGRect(x: 40, y: 80, width: 1000, height: 820)
        let movedFrame1 = CGRect(x: 160, y: 80, width: 1000, height: 820)
        let movedFrame2 = CGRect(x: 260, y: 80, width: 1000, height: 820)
        var currentLiveFrame = initialFrame
        controller.liveHostFrameProvider = { _ in currentLiveFrame }

        controller.applyTrackedWindowState(makeTrackedState(hostID: 46105, frame: initialFrame))
        XCTAssertTrue(controller.panel.isVisible)

        currentLiveFrame = movedFrame1
        controller.applyTrackedWindowState(makeTrackedState(hostID: 46105, frame: movedFrame1))
        XCTAssertTrue(controller.isHostWindowTransitioning)

        try await Task.sleep(nanoseconds: 160_000_000)
        currentLiveFrame = movedFrame2
        try await Task.sleep(nanoseconds: UInt64(AgyMotion.cornerPetHostSettleDebounceMs - 120) * 1_000_000)

        XCTAssertTrue(controller.isHostWindowTransitioning)
        XCTAssertTrue(controller.stageView.isRenderingSuspended)
        XCTAssertTrue(controller.panel.ignoresMouseEvents)

        try await Task.sleep(nanoseconds: UInt64(AgyMotion.cornerPetHostSettleDebounceMs + 80) * 1_000_000)

        XCTAssertFalse(controller.isHostWindowTransitioning)
        XCTAssertTrue(controller.panel.isVisible)
        XCTAssertFalse(controller.stageView.isRenderingSuspended)
        let visual = controller.assetLoader.loadVisual(for: .corgiRedScarf)
        let expected = controller.solvePetLayout(for: movedFrame2, spec: visual.spec)
        XCTAssertEqual(controller.panel.frame.origin.x, expected.petFrameCocoa.origin.x, accuracy: 0.5)
        XCTAssertEqual(controller.panel.frame.origin.y, expected.petFrameCocoa.origin.y, accuracy: 0.5)
    }

}

extension CornerPetWindowFollowTests {
    func testReleaseAfterSecondMoveUsesLiveFrameOnFirstSettle() async throws {
        let controller = makeTestController()
        defer { controller.tearDown() }
        let initial = CGRect(x: 40, y: 80, width: 1000, height: 820)
        let moved = initial.offsetBy(dx: 120, dy: 0)
        let final = initial.offsetBy(dx: 220, dy: 0)
        controller.applyTrackedWindowState(makeTrackedState(hostID: 46105, frame: initial))
        controller.applyTrackedWindowState(makeTrackedState(hostID: 46105, frame: moved))
        controller.liveHostFrameProvider = { _ in final }
        controller.isLeftMouseButtonPressed = { true }
        let first = try XCTUnwrap(controller.followDebounceTask)
        await first.value
        XCTAssertTrue(controller.hasDeferredHostFrame)
        XCTAssertTrue(controller.isHostWindowTransitioning)
        XCTAssertTrue(controller.stageView.isRenderingSuspended)
        controller.isLeftMouseButtonPressed = { false }
        controller.handleGlobalLeftMouseUp()
        let release = try XCTUnwrap(controller.followDebounceTask)
        await release.value
        XCTAssertFalse(controller.isHostWindowTransitioning)
        XCTAssertTrue(controller.panel.isVisible)
        XCTAssertFalse(controller.stageView.isRenderingSuspended)
        let visual = controller.assetLoader.loadVisual(for: .corgiRedScarf)
        let expected = controller.solvePetLayout(for: final, spec: visual.spec)
        XCTAssertEqual(controller.panel.frame.origin.x, expected.petFrameCocoa.origin.x, accuracy: 0.5)
        XCTAssertEqual(controller.panel.frame.origin.y, expected.petFrameCocoa.origin.y, accuracy: 0.5)
        XCTAssertNil(controller.followDebounceTask)
    }

    func testHostMovementDuringActiveEdgeTransitionHidesWithoutOpacityFlash() async throws {
        try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        let controller = makeTestController(dockPosition: .auto)
        defer { controller.tearDown() }

        let initialFrame = CGRect(x: 40, y: 80, width: 1000, height: 500)
        let movedFrame = CGRect(x: 220, y: 80, width: 1000, height: 500)
        controller.applyTrackedWindowState(makeTrackedState(hostID: 46106, frame: initialFrame))
        XCTAssertTrue(controller.panel.isVisible)

        let bottomLeftPrefs = CornerPetPreferences(
            isEnabled: true,
            selectedPet: .corgiRedScarf,
            sizePreset: .standard,
            avoidWindowCornerControls: true,
            eyeTrackingEnabled: true,
            typingReactionEnabled: true,
            dockPosition: .bottomLeft
        )
        controller.updatePreferences(bottomLeftPrefs)
        XCTAssertTrue(controller.edgeTransitionStateMachine.isActive)

        let stepResult = controller.edgeTransitionStateMachine.step(dt: 0.10)
        controller.stageView.applyEdgeTransitionVisualState(
            retractProgress: stepResult.retractProgress,
            opacity: stepResult.opacity,
            isActive: controller.edgeTransitionStateMachine.isActive
        )
        let frozenOpacityBeforeMove = controller.stageView.edgeTransitionOpacity
        XCTAssertLessThan(frozenOpacityBeforeMove, 0.95)
        XCTAssertGreaterThan(frozenOpacityBeforeMove, 0.1)

        controller.applyTrackedWindowState(makeTrackedState(hostID: 46106, frame: movedFrame))
        XCTAssertTrue(controller.isHostWindowTransitioning)
        XCTAssertTrue(controller.stageView.isRenderingSuspended)
        XCTAssertTrue(controller.panel.ignoresMouseEvents)
        XCTAssertTrue(controller.edgeTransitionStateMachine.isActive)
        XCTAssertEqual(controller.stageView.edgeTransitionOpacity, frozenOpacityBeforeMove, accuracy: 0.01)

        try await Task.sleep(nanoseconds: UInt64(AgyMotion.cornerPetHostSettleDebounceMs + 100) * 1_000_000)

        XCTAssertFalse(controller.isHostWindowTransitioning)
        XCTAssertTrue(controller.panel.isVisible)
        let visual = controller.assetLoader.loadVisual(for: .corgiRedScarf)
        let expected = controller.solvePetLayout(for: movedFrame, spec: visual.spec)
        XCTAssertEqual(controller.panel.frame.origin.x, expected.petFrameCocoa.origin.x, accuracy: 0.5)
        XCTAssertEqual(controller.panel.frame.origin.y, expected.petFrameCocoa.origin.y, accuracy: 0.5)
    }

    func testImmediateHostGeometryNotificationTriggersFadeOutBeforeTrackedStatePoll() async throws {
        let controller = makeTestController()
        defer { controller.tearDown() }

        let initialFrame = CGRect(x: 40, y: 80, width: 1000, height: 820)
        let movedFrame = CGRect(x: 240, y: 80, width: 1000, height: 820)
        var currentLiveFrame = initialFrame
        controller.liveHostFrameProvider = { _ in currentLiveFrame }

        controller.applyTrackedWindowState(makeTrackedState(hostID: 46107, frame: initialFrame))
        XCTAssertTrue(controller.panel.isVisible)
        XCTAssertFalse(controller.isHostWindowTransitioning)

        currentLiveFrame = movedFrame
        controller.handleImmediateHostGeometryNotification()

        XCTAssertTrue(controller.isHostWindowTransitioning)
        XCTAssertTrue(controller.stageView.isRenderingSuspended)
        XCTAssertTrue(controller.panel.ignoresMouseEvents)

        try await Task.sleep(nanoseconds: UInt64(AgyMotion.cornerPetHostSettleDebounceMs + 80) * 1_000_000)

        XCTAssertFalse(controller.isHostWindowTransitioning)
        XCTAssertTrue(controller.panel.isVisible)
        XCTAssertFalse(controller.stageView.isRenderingSuspended)
        let visual = controller.assetLoader.loadVisual(for: .corgiRedScarf)
        let expected = controller.solvePetLayout(for: movedFrame, spec: visual.spec)
        XCTAssertEqual(controller.panel.frame.origin.x, expected.petFrameCocoa.origin.x, accuracy: 0.5)
        XCTAssertEqual(controller.panel.frame.origin.y, expected.petFrameCocoa.origin.y, accuracy: 0.5)
    }

    func testDedicatedSidePeekAnchorsWallSeamWithZeroRotationAcrossPettedState() throws {
        let controller = makeTestController()
        defer { controller.tearDown() }

        let visual = controller.assetLoader.loadVisual(for: .corgiRedScarf)
        let sideSpec = try XCTUnwrap(visual.spec.sidePeek)
        let width: CGFloat = 137
        let wallR = CGFloat(min(max(sideSpec.wallAnchorNormalizedX, 0.5), 0.98))
        let baseSlideX = width * (1.0 - wallR)

        let stageView = CornerPetStageView(frame: CGRect(x: 0, y: 0, width: width, height: width), visual: visual)
        stageView.setResolvedDockEdge(.rightEdge)
        stageView.layoutSubtreeIfNeeded()
        XCTAssertTrue(stageView.isUsingDedicatedSidePeek)

        var idleSnap = CornerPetRenderSnapshot.initial
        idleSnap.wallRetractProgress = 0.34
        XCTAssertGreaterThanOrEqual(stageView.dedicatedSidePeekSlideX(for: idleSnap, width: width), baseSlideX + 1.0)
        stageView.applyRenderSnapshot(idleSnap)
        XCTAssertEqual(stageView.layerRig.bodyTransformLayer.anchorPoint.x, wallR, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(stageView.layerRig.bodyTransformLayer.position.x, width + 1.0)
        XCTAssertEqual(stageView.layerRig.bodyTransformLayer.transform.m12, 0.0, accuracy: 1e-6)
        XCTAssertEqual(stageView.layerRig.bodyTransformLayer.transform.m21, 0.0, accuracy: 1e-6)

        var pettedSnap = CornerPetRenderSnapshot.initial
        pettedSnap.behaviorState = .petted
        pettedSnap.wallRetractProgress = 0.20
        pettedSnap.headTiltRadians = 0.14
        pettedSnap.pawLeftLiftNormalizedY = -0.03
        XCTAssertGreaterThanOrEqual(stageView.dedicatedSidePeekSlideX(for: pettedSnap, width: width), baseSlideX + 1.0)
        stageView.applyRenderSnapshot(pettedSnap)
        XCTAssertEqual(stageView.layerRig.bodyTransformLayer.anchorPoint.x, wallR, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(stageView.layerRig.bodyTransformLayer.position.x, width + 1.0)
        XCTAssertEqual(stageView.layerRig.bodyTransformLayer.transform.m12, 0.0, accuracy: 1e-6)
        XCTAssertEqual(stageView.layerRig.bodyTransformLayer.transform.m21, 0.0, accuracy: 1e-6)
        XCTAssertGreaterThan(stageView.layerRig.bodyTransformLayer.transform.m11, 1.03)
    }

    private func makeTestController(dockPosition: CornerPetDockPosition = .auto) -> CornerPetPanelController {
        let prefs = CornerPetPreferences(
            isEnabled: true,
            selectedPet: .corgiRedScarf,
            sizePreset: .standard,
            avoidWindowCornerControls: true,
            eyeTrackingEnabled: true,
            typingReactionEnabled: true,
            dockPosition: dockPosition
        )
        let controller = CornerPetPanelController(preferences: prefs, fixedHostWindowID: nil)
        // 几何测试由用例显式驱动输入，不接收桌面上其他应用的按键和松手事件。
        controller.removeInteractionMonitors()
        controller.isLeftMouseButtonPressed = { false }
        controller.stageView.isHidden = true
        return controller
    }

    private func makeTrackedState(hostID: Int, frame: CGRect) -> TrackedWindowState {
        let host = TrackedHostWindow(
            windowID: hostID,
            frameCocoa: frame,
            frameQuartz: frame,
            title: "Antigravity",
            isFocused: true,
            isOccludedByFrontWindow: false
        )
        return TrackedWindowState(
            isAntigravityActive: true,
            hostWindowID: hostID,
            hostFrameCocoa: frame,
            windowTitle: "Antigravity",
            isAccessibilityTrusted: true,
            isOccludedByFrontWindow: false,
            visibleHostWindows: [host]
        )
    }
}

extension CornerPetWindowFollowTests {
    func testPauseRetainsPanelAndRestoresPassiveRateAndPassthrough() async throws {
        let controller = makeTestController()
        let state = OverlayPerformance.shared
        defer {
            state.setPaused(roof: false, corner: false)
            controller.tearDown()
        }
        controller.applyTrackedWindowState(makeTrackedState(hostID: 46108, frame: CGRect(x: 0, y: 89, width: 660, height: 860)))
        let view = controller.stageView
        XCTAssertNil(view.displayLink)
        try await waitForPanelVisibility(controller.panel)
        view.isHidden = false
        view.setPowerSavingPassiveMode(true)
        state.setPaused(roof: true, corner: false)
        XCTAssertNotNil(view.displayLink)
        state.setPaused(roof: false, corner: true)
        XCTAssertNil(view.displayLink)
        XCTAssertTrue(controller.panel.isVisible)
        controller.panel.ignoresMouseEvents = false
        controller.syncMousePassthrough(at: CGPoint(x: -999, y: -999))
        XCTAssertTrue(controller.panel.ignoresMouseEvents)
        state.setPaused(roof: false, corner: false)
        XCTAssertEqual(view.displayLink?.preferredFrameRateRange.preferred, 8)
    }
}
