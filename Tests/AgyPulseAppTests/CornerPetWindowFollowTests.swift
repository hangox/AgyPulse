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

        try await Task.sleep(nanoseconds: UInt64(AgyMotion.windowFollowSettleDebounceMs + 80) * 1_000_000)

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
        try await Task.sleep(nanoseconds: 60_000_000)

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

    private func makeTestController() -> CornerPetPanelController {
        let prefs = CornerPetPreferences(
            isEnabled: true,
            selectedPet: .corgiRedScarf,
            sizePreset: .standard,
            avoidWindowCornerControls: true,
            eyeTrackingEnabled: true,
            typingReactionEnabled: true,
            dockPosition: .rightEdge
        )
        return CornerPetPanelController(preferences: prefs, fixedHostWindowID: nil)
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
