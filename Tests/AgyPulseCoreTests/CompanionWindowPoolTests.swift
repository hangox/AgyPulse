import CoreGraphics
import XCTest
@testable import AgyPulseCore

final class CompanionWindowPoolTests: XCTestCase {
    func testCompanionPoolSpawnsConcurrentHostInstancesAndIsolatesFocus() {
        let hostOrig = TrackedHostWindow(
            windowID: 40628,
            frameCocoa: CGRect(x: 40, y: 120, width: 900, height: 700),
            frameQuartz: CGRect(x: 40, y: 120, width: 900, height: 700),
            title: "Workspace Orig",
            isFocused: false,
            isOccludedByFrontWindow: false
        )
        let hostTest = TrackedHostWindow(
            windowID: 41466,
            frameCocoa: CGRect(x: 960, y: 120, width: 900, height: 700),
            frameQuartz: CGRect(x: 960, y: 120, width: 900, height: 700),
            title: "Workspace Test",
            isFocused: true,
            isOccludedByFrontWindow: false
        )
        let state = TrackedWindowState(
            isAntigravityActive: true,
            hostWindowID: 41466,
            hostFrameCocoa: hostTest.frameCocoa,
            windowTitle: hostTest.title,
            hostRouteSignal: .conversation(id: "conv-test"),
            isAccessibilityTrusted: true,
            isOccludedByFrontWindow: false,
            visibleHostWindows: [hostTest, hostOrig]
        )

        let plan = CompanionWindowPoolPlanner.planPool(
            tracked: state,
            existingPoolHostIDs: [40628]
        )
        XCTAssertTrue(plan.windowIDsToTearDown.isEmpty)
        XCTAssertEqual(plan.items.count, 2)

        // 聚焦窗作为主目标：水滴/状态栏与路由信号均保持激活
        XCTAssertEqual(plan.items[0].hostWindowID, 41466)
        XCTAssertTrue(plan.items[0].isFocusedHost)
        XCTAssertTrue(plan.items[0].isPrimaryTarget)
        XCTAssertTrue(plan.items[0].projectedTrackedState.isAntigravityActive)
        XCTAssertEqual(plan.items[0].projectedTrackedState.hostRouteSignal, .conversation(id: "conv-test"))

        // 非聚焦窗同步持有独立实例，但关闭活跃焦点态避免重复抢占 AXObserver
        XCTAssertEqual(plan.items[1].hostWindowID, 40628)
        XCTAssertFalse(plan.items[1].isFocusedHost)
        XCTAssertFalse(plan.items[1].isPrimaryTarget)
        XCTAssertFalse(plan.items[1].projectedTrackedState.isAntigravityActive)
        XCTAssertEqual(plan.items[1].projectedTrackedState.hostFrameCocoa, hostOrig.frameCocoa)
        XCTAssertNil(plan.items[1].projectedTrackedState.hostRouteSignal)
    }

    func testClosingFocusedHostTearsDownOnlyClosedWindowAndPromotesRemainingHost() {
        let hostOrig = TrackedHostWindow(
            windowID: 40628,
            frameCocoa: CGRect(x: 40, y: 120, width: 900, height: 700),
            frameQuartz: CGRect(x: 40, y: 120, width: 900, height: 700),
            title: "Workspace Orig",
            isFocused: true,
            isOccludedByFrontWindow: false
        )
        let afterCloseState = TrackedWindowState(
            isAntigravityActive: true,
            hostWindowID: 40628,
            hostFrameCocoa: hostOrig.frameCocoa,
            windowTitle: hostOrig.title,
            hostRouteSignal: .conversation(id: "conv-orig"),
            isAccessibilityTrusted: true,
            isOccludedByFrontWindow: false,
            visibleHostWindows: [hostOrig]
        )

        let plan = CompanionWindowPoolPlanner.planPool(
            tracked: afterCloseState,
            existingPoolHostIDs: [40628, 41466]
        )
        // 已关闭的 W_test(41466) 必须进入释放队列（确保 panel.close() 销毁 WindowServer 残留）
        XCTAssertEqual(plan.windowIDsToTearDown, [41466])
        XCTAssertEqual(plan.items.count, 1)
        XCTAssertEqual(plan.items[0].hostWindowID, 40628)
        XCTAssertTrue(plan.items[0].isFocusedHost)
        XCTAssertTrue(plan.items[0].isPrimaryTarget)
        XCTAssertTrue(plan.items[0].projectedTrackedState.isAntigravityActive)
    }

    func testDisableOrEmptySpaceTearsDownEntireCompanionPool() {
        let hostOrig = TrackedHostWindow(
            windowID: 40628,
            frameCocoa: CGRect(x: 40, y: 120, width: 900, height: 700),
            frameQuartz: CGRect(x: 40, y: 120, width: 900, height: 700),
            title: "Workspace Orig",
            isFocused: true,
            isOccludedByFrontWindow: false
        )
        let activeState = TrackedWindowState(
            isAntigravityActive: true,
            hostWindowID: 40628,
            hostFrameCocoa: hostOrig.frameCocoa,
            windowTitle: hostOrig.title,
            isAccessibilityTrusted: true,
            visibleHostWindows: [hostOrig]
        )

        let disabledPlan = CompanionWindowPoolPlanner.planPool(
            tracked: activeState,
            existingPoolHostIDs: [40628, 41466],
            isFeatureEnabled: false
        )
        XCTAssertEqual(disabledPlan.windowIDsToTearDown, [40628, 41466])
        XCTAssertTrue(disabledPlan.items.isEmpty)

        // 当宿主切出当前 Space 或全部最小化时，visibleHostWindows 为空且 hostFrameCocoa 为 nil
        let leftSpaceState = TrackedWindowState(
            isAntigravityActive: false,
            hostWindowID: nil,
            hostFrameCocoa: nil,
            windowTitle: nil,
            isAccessibilityTrusted: true,
            visibleHostWindows: []
        )
        let leftSpacePlan = CompanionWindowPoolPlanner.planPool(
            tracked: leftSpaceState,
            existingPoolHostIDs: [40628]
        )
        XCTAssertEqual(leftSpacePlan.windowIDsToTearDown, [40628])
        XCTAssertTrue(leftSpacePlan.items.isEmpty)
    }

    func testTwoCompanionsMutualOcclusionImmunityAcrossConcurrentHosts() {
        let hostOrig = makeEntry(id: 40628, isHost: true, layer: 0, rect: CGRect(x: 40, y: 100, width: 900, height: 700))
        let hostTest = makeEntry(id: 41466, isHost: true, layer: 0, rect: CGRect(x: 500, y: 100, width: 900, height: 700))
        let dropletOrig = makeEntry(id: 9101, isHost: false, layer: 3, rect: CGRect(x: 780, y: 120, width: 120, height: 120))
        let barOrig = makeEntry(id: 9102, isHost: false, layer: 3, rect: CGRect(x: 200, y: 640, width: 540, height: 130))
        let dropletTest = makeEntry(id: 9201, isHost: false, layer: 3, rect: CGRect(x: 1200, y: 120, width: 120, height: 120))
        let barTest = makeEntry(id: 9202, isHost: false, layer: 3, rect: CGRect(x: 680, y: 640, width: 540, height: 130))
        let allCompanions: Set<Int> = [9101, 9102, 9201, 9202]
        // 另一组伴随窗位于当前状态栏正上方同层前序位置，均应相互豁免
        let windowsFrontToBack = [dropletOrig, dropletTest, barTest, hostTest, barOrig, hostOrig]

        let barOrigContext = WindowOcclusionContext(
            hostWindowID: 40628,
            hostPID: 888,
            selfPID: 999,
            selfCompanionWindowID: 9102,
            additionalCompanionWindowIDs: allCompanions.subtracting([9102])
        )
        XCTAssertFalse(
            WindowOcclusionEvaluator.shouldReorderCompanionAboveHost(
                context: barOrigContext,
                windowsFrontToBack: windowsFrontToBack
            )
        )
        XCTAssertTrue(
            WindowOcclusionEvaluator.isTargetOccluded(
                anchorRectQuartz: CGRect(x: 600, y: 640, width: 300, height: 120),
                context: barOrigContext,
                windowsFrontToBack: windowsFrontToBack
            )
        )
        XCTAssertFalse(
            WindowOcclusionEvaluator.isTargetOccluded(
                anchorRectQuartz: CGRect(x: 120, y: 640, width: 300, height: 120),
                context: barOrigContext,
                windowsFrontToBack: windowsFrontToBack
            )
        )
    }

    private func makeEntry(id: Int, isHost: Bool, layer: Int, rect: CGRect) -> ScreenWindowEntry {
        ScreenWindowEntry(
            windowID: id,
            ownerPID: isHost ? 888 : 999,
            ownerName: isHost ? "Antigravity" : "AgyPulse",
            layer: layer,
            alpha: 1.0,
            boundsQuartz: rect
        )
    }
}
