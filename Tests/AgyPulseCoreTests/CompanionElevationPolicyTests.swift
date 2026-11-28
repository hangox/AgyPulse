import AgyPulseCore
import CoreGraphics
import XCTest

/// 伴随窗动态层级与鼠标悬停预抬升纯逻辑单元测试
final class CompanionElevationPolicyTests: XCTestCase {
    func testBackgroundWithoutHoverStaysAttachedNormal() {
        XCTAssertEqual(
            CompanionWindowElevationPolicy.resolve(
                isHostActive: false,
                isPointerHoveringExposedHost: false,
                isTargetOccludedByFrontWindow: false
            ),
            .attachedNormal
        )
    }

    func testBackgroundHoverOnExposedHostPreElevatesWhenUnoccluded() {
        XCTAssertEqual(
            CompanionWindowElevationPolicy.resolve(
                isHostActive: false,
                isPointerHoveringExposedHost: true,
                isTargetOccludedByFrontWindow: false
            ),
            .elevatedAboveActiveHost
        )
    }

    func testBackgroundHoverDoesNotPenetrateWhenTargetIsOccluded() {
        XCTAssertEqual(
            CompanionWindowElevationPolicy.resolve(
                isHostActive: false,
                isPointerHoveringExposedHost: true,
                isTargetOccludedByFrontWindow: true
            ),
            .attachedNormal
        )
    }

    func testPointerHoverEvaluationAllowsUnpressedHoverOnHostOrCompanion() {
        let companions: Set<Int> = [201, 202]
        XCTAssertTrue(
            CompanionWindowElevationPolicy.evaluatePointerHoverElevation(
                topWindowIDAtPointer: 100,
                hostWindowID: 100,
                companionWindowIDs: companions,
                pressedMouseButtons: 0,
                isMouseDownEvent: false
            )
        )
        XCTAssertTrue(
            CompanionWindowElevationPolicy.evaluatePointerHoverElevation(
                topWindowIDAtPointer: 202,
                hostWindowID: 100,
                companionWindowIDs: companions,
                pressedMouseButtons: 0,
                isMouseDownEvent: false
            )
        )
        XCTAssertFalse(
            CompanionWindowElevationPolicy.evaluatePointerHoverElevation(
                topWindowIDAtPointer: 999,
                hostWindowID: 100,
                companionWindowIDs: companions,
                pressedMouseButtons: 0,
                isMouseDownEvent: false
            )
        )
    }

    func testPointerHoverEvaluationBlocksDragWhileHandlingMouseDown() {
        let companions: Set<Int> = [201]
        XCTAssertFalse(
            CompanionWindowElevationPolicy.evaluatePointerHoverElevation(
                topWindowIDAtPointer: 100,
                hostWindowID: 100,
                companionWindowIDs: companions,
                pressedMouseButtons: 1,
                isMouseDownEvent: false
            )
        )
        XCTAssertTrue(
            CompanionWindowElevationPolicy.evaluatePointerHoverElevation(
                topWindowIDAtPointer: 100,
                hostWindowID: 100,
                companionWindowIDs: companions,
                pressedMouseButtons: 1,
                isMouseDownEvent: true
            )
        )
        XCTAssertFalse(
            CompanionWindowElevationPolicy.evaluatePointerHoverElevation(
                topWindowIDAtPointer: 888,
                hostWindowID: 100,
                companionWindowIDs: companions,
                pressedMouseButtons: 1,
                isMouseDownEvent: true
            )
        )
    }

    func testTrackedWindowStateDecouplesCompanionTargetOcclusion() {
        let hostFrame = CGRect(x: 100, y: 100, width: 1200, height: 800)
        let dropletOccludedHoverState = TrackedWindowState(
            isAntigravityActive: false,
            hostWindowID: 100,
            hostFrameCocoa: hostFrame,
            windowTitle: "AgyPulse",
            isAccessibilityTrusted: true,
            isOccludedByFrontWindow: true,
            isPointerHoveringExposedHost: true
        )
        XCTAssertEqual(dropletOccludedHoverState.companionElevationMode, .attachedNormal)
        XCTAssertEqual(
            dropletOccludedHoverState.companionElevationMode(isTargetOccluded: false),
            .elevatedAboveActiveHost
        )

        let activeDropletClearBarOccluded = TrackedWindowState(
            isAntigravityActive: true,
            hostWindowID: 100,
            hostFrameCocoa: hostFrame,
            windowTitle: "AgyPulse",
            isAccessibilityTrusted: true,
            isOccludedByFrontWindow: false,
            isPointerHoveringExposedHost: false
        )
        XCTAssertEqual(activeDropletClearBarOccluded.companionElevationMode, .elevatedAboveActiveHost)
        XCTAssertEqual(
            activeDropletClearBarOccluded.companionElevationMode(isTargetOccluded: true),
            .attachedNormal
        )
    }
}
