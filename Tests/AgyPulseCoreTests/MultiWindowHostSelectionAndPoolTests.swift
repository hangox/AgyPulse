import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// Antigravity 多窗口焦点防抢窗、多窗遮挡互免与萌宠实例池分发单元测试
final class MultiWindowHostSelectionAndPoolTests: XCTestCase {
    private let hostPID: Int32 = 8100
    private let selfPID: Int32 = 9100

    func testActiveSwitchUpdatesLastFocusedAndBackgroundLocksRememberedWindow() {
        let smallWinA = HostWindowSelectionCandidate(
            windowID: 101,
            zOrderIndex: 1,
            boundsQuartz: CGRect(x: 40, y: 40, width: 900, height: 640),
            isFocused: true,
            isMain: true
        )
        let largeWinB = HostWindowSelectionCandidate(
            windowID: 202,
            zOrderIndex: 0,
            boundsQuartz: CGRect(x: 980, y: 40, width: 1600, height: 1000),
            isFocused: false,
            isMain: false
        )

        let activeResult = HostWindowSelectionPolicy.selectTargetHostWindow(
            candidates: [largeWinB, smallWinA],
            isAntigravityActive: true,
            lastFocusedHostWindowID: nil
        )
        XCTAssertEqual(activeResult.selectedWindowID, 101)
        XCTAssertEqual(activeResult.nextLastFocusedHostWindowID, 101)

        // 退后台或降级 CGWindowList 时锁定 101，避免被面积更大的 202 抢走目标
        let bgA = HostWindowSelectionCandidate(windowID: 101, zOrderIndex: 1, boundsQuartz: smallWinA.boundsQuartz)
        let bgB = HostWindowSelectionCandidate(windowID: 202, zOrderIndex: 0, boundsQuartz: largeWinB.boundsQuartz)
        let bgResult = HostWindowSelectionPolicy.selectTargetHostWindow(
            candidates: [bgB, bgA],
            isAntigravityActive: false,
            lastFocusedHostWindowID: 101
        )
        XCTAssertEqual(bgResult.selectedWindowID, 101)

        let fallbackResult = HostWindowSelectionPolicy.selectTargetHostWindow(
            candidates: [bgB, bgA],
            isAntigravityActive: true,
            lastFocusedHostWindowID: 101
        )
        XCTAssertEqual(fallbackResult.selectedWindowID, 101)
    }

    func testFocusedSwitchAndFallbackToFrontmostWhenClosed() {
        let winA = HostWindowSelectionCandidate(
            windowID: 101, zOrderIndex: 1, boundsQuartz: CGRect(x: 40, y: 40, width: 900, height: 640)
        )
        let winB = HostWindowSelectionCandidate(
            windowID: 202, zOrderIndex: 0, boundsQuartz: CGRect(x: 980, y: 40, width: 1000, height: 700),
            isFocused: true, isMain: true
        )
        let winCHuge = HostWindowSelectionCandidate(
            windowID: 303, zOrderIndex: 2, boundsQuartz: CGRect(x: 0, y: 40, width: 2200, height: 1300)
        )

        let switched = HostWindowSelectionPolicy.selectTargetHostWindow(
            candidates: [winB, winA, winCHuge],
            isAntigravityActive: true,
            lastFocusedHostWindowID: 101
        )
        XCTAssertEqual(switched.selectedWindowID, 202)
        XCTAssertEqual(switched.nextLastFocusedHostWindowID, 202)

        // 202 关闭或切出 Space 后，回退至剩余 Z-Order 最前可见窗 101（而非面积更大的 303）
        let afterClosed = HostWindowSelectionPolicy.selectTargetHostWindow(
            candidates: [winCHuge, winA],
            isAntigravityActive: false,
            lastFocusedHostWindowID: 202
        )
        XCTAssertEqual(afterClosed.selectedWindowID, 101)
        XCTAssertEqual(afterClosed.nextLastFocusedHostWindowID, 101)

        let noneLeft = HostWindowSelectionPolicy.selectTargetHostWindow(
            candidates: [], isAntigravityActive: false, lastFocusedHostWindowID: 101
        )
        XCTAssertNil(noneLeft.selectedWindowID)
        XCTAssertNil(noneLeft.nextLastFocusedHostWindowID)
    }

    func testMultiWindowCompanionsDoNotOccludeOrTriggerReorderLoop() {
        let win1 = makeWindow(id: 101, pid: hostPID, name: "Antigravity", layer: 0, bounds: CGRect(x: 20, y: 40, width: 800, height: 700))
        let win2 = makeWindow(id: 202, pid: hostPID, name: "Antigravity", layer: 0, bounds: CGRect(x: 420, y: 40, width: 900, height: 760))
        let pet1 = makeWindow(id: 9001, pid: selfPID, name: "AgyPulse", layer: 0, bounds: CGRect(x: 680, y: 10, width: 140, height: 140))
        let pet2 = makeWindow(id: 9002, pid: selfPID, name: "AgyPulse", layer: 0, bounds: CGRect(x: 1180, y: 10, width: 140, height: 140))
        let droplet = makeWindow(id: 9003, pid: selfPID, name: "AgyPulse", layer: 1, bounds: CGRect(x: 400, y: 10, width: 440, height: 600))
        let statusBar = makeWindow(
            id: 9004, pid: selfPID, name: "AgyPulse", layer: 1, bounds: CGRect(x: 100, y: 600, width: 600, height: 48)
        )

        let allCompanions: Set<Int> = [9001, 9002, 9003, 9004]
        let windowsFrontToBack = [droplet, statusBar, pet1, win1, pet2, win2]
        let pet2Context = WindowOcclusionContext(
            hostWindowID: 202,
            hostPID: hostPID,
            selfPID: selfPID,
            selfCompanionWindowID: 9002,
            additionalCompanionWindowIDs: allCompanions.subtracting([9002])
        )

        XCTAssertFalse(
            WindowOcclusionEvaluator.isTargetOccluded(
                anchorRectQuartz: pet2.boundsQuartz, context: pet2Context,
                windowsFrontToBack: windowsFrontToBack, minOverlapRatio: 0.72, requireCenterHitShortcut: false
            )
        )
        XCTAssertFalse(
            WindowOcclusionEvaluator.shouldReorderCompanionAboveHost(
                context: pet2Context, windowsFrontToBack: windowsFrontToBack
            )
        )

        let occludedRect = CGRect(x: 680, y: 50, width: 120, height: 120)
        XCTAssertTrue(
            WindowOcclusionEvaluator.isTargetOccluded(
                anchorRectQuartz: occludedRect, context: pet2Context,
                windowsFrontToBack: windowsFrontToBack, minOverlapRatio: 0.72, requireCenterHitShortcut: false
            )
        )
    }

    func testCornerPetPoolPlannerDistributesFocusTypingPowerSavingAndTearDown() {
        let host1 = TrackedHostWindow(
            windowID: 101, frameCocoa: CGRect(x: 20, y: 100, width: 700, height: 700),
            frameQuartz: CGRect(x: 20, y: 100, width: 700, height: 700),
            title: "Project A", isFocused: true, isOccludedByFrontWindow: false
        )
        let host2 = TrackedHostWindow(
            windowID: 202, frameCocoa: CGRect(x: 740, y: 100, width: 700, height: 700),
            frameQuartz: CGRect(x: 740, y: 100, width: 700, height: 700),
            title: "Project B", isFocused: false, isOccludedByFrontWindow: true
        )
        let state = TrackedWindowState(
            isAntigravityActive: true, hostWindowID: 101, hostFrameCocoa: host1.frameCocoa,
            windowTitle: host1.title, hostRouteSignal: .conversation(id: "conv-a"),
            isAccessibilityTrusted: true, isOccludedByFrontWindow: false,
            visibleHostWindows: [host1, host2]
        )

        let plan = CornerPetPoolPlanner.planPool(
            tracked: state, existingPoolHostIDs: [101, 303], isPetEnabled: true, primaryAIState: .coding
        )
        XCTAssertEqual(plan.windowIDsToTearDown, [303])
        XCTAssertEqual(plan.items.count, 2)

        XCTAssertTrue(plan.items[0].isFocusedHost)
        XCTAssertTrue(plan.items[0].isTypingInteractive)
        XCTAssertFalse(plan.items[0].isPowerSavingPassive)
        XCTAssertEqual(plan.items[0].aiState, .coding)

        XCTAssertFalse(plan.items[1].isFocusedHost)
        XCTAssertFalse(plan.items[1].isTypingInteractive)
        XCTAssertTrue(plan.items[1].isPowerSavingPassive)
        XCTAssertEqual(plan.items[1].aiState, .idle)
        XCTAssertTrue(plan.items[1].projectedTrackedState.isOccludedByFrontWindow)
        XCTAssertNil(plan.items[1].projectedTrackedState.hostRouteSignal)
    }

    func testPoolDisableTearDownAndFocusTransferAcrossWindows() {
        let host1 = TrackedHostWindow(
            windowID: 101, frameCocoa: CGRect(x: 20, y: 100, width: 700, height: 700),
            frameQuartz: CGRect(x: 20, y: 100, width: 700, height: 700),
            title: "A", isFocused: false, isOccludedByFrontWindow: false
        )
        let host2 = TrackedHostWindow(
            windowID: 202, frameCocoa: CGRect(x: 740, y: 100, width: 700, height: 700),
            frameQuartz: CGRect(x: 740, y: 100, width: 700, height: 700),
            title: "B", isFocused: true, isOccludedByFrontWindow: false
        )
        let switchedState = TrackedWindowState(
            isAntigravityActive: true, hostWindowID: 202, hostFrameCocoa: host2.frameCocoa,
            windowTitle: "B", isAccessibilityTrusted: true, visibleHostWindows: [host2, host1]
        )

        let transferred = CornerPetPoolPlanner.planPool(
            tracked: switchedState, existingPoolHostIDs: [101, 202], isPetEnabled: true, primaryAIState: .thinking
        )
        XCTAssertTrue(transferred.windowIDsToTearDown.isEmpty)
        XCTAssertEqual(transferred.items[0].hostWindowID, 202)
        XCTAssertTrue(transferred.items[0].isTypingInteractive)
        XCTAssertEqual(transferred.items[0].aiState, .thinking)
        XCTAssertEqual(transferred.items[1].hostWindowID, 101)
        XCTAssertFalse(transferred.items[1].isTypingInteractive)
        XCTAssertTrue(transferred.items[1].isPowerSavingPassive)
        XCTAssertEqual(transferred.items[1].aiState, .idle)

        let disabledPlan = CornerPetPoolPlanner.planPool(
            tracked: switchedState, existingPoolHostIDs: [101, 202], isPetEnabled: false, primaryAIState: .thinking
        )
        XCTAssertEqual(disabledPlan.windowIDsToTearDown, [101, 202])
        XCTAssertTrue(disabledPlan.items.isEmpty)
    }

    func testSettingsPreviewOnlyElevatesPrimaryHostWindow() {
        let host1 = TrackedHostWindow(
            windowID: 101, frameCocoa: CGRect(x: 20, y: 100, width: 700, height: 700),
            frameQuartz: CGRect(x: 20, y: 100, width: 700, height: 700),
            title: "Primary", isFocused: false, isOccludedByFrontWindow: false
        )
        let host2 = TrackedHostWindow(
            windowID: 202, frameCocoa: CGRect(x: 740, y: 100, width: 700, height: 700),
            frameQuartz: CGRect(x: 740, y: 100, width: 700, height: 700),
            title: "Secondary", isFocused: false, isOccludedByFrontWindow: false
        )
        let settingsPreviewState = TrackedWindowState(
            isAntigravityActive: false, hostWindowID: 101, hostFrameCocoa: host1.frameCocoa,
            windowTitle: "Primary", isAccessibilityTrusted: true,
            isSettingsPreviewActive: true, visibleHostWindows: [host1, host2]
        )
        let plan = CornerPetPoolPlanner.planPool(
            tracked: settingsPreviewState, existingPoolHostIDs: [101, 202],
            isPetEnabled: true, primaryAIState: .idle
        )
        XCTAssertEqual(plan.items.count, 2)
        XCTAssertTrue(plan.items[0].isFocusedHost)
        XCTAssertFalse(plan.items[0].isTypingInteractive)
        XCTAssertFalse(plan.items[0].isPowerSavingPassive)
        XCTAssertTrue(plan.items[0].projectedTrackedState.isSettingsPreviewActive)

        XCTAssertFalse(plan.items[1].isFocusedHost)
        XCTAssertFalse(plan.items[1].isTypingInteractive)
        XCTAssertTrue(plan.items[1].isPowerSavingPassive)
        XCTAssertFalse(plan.items[1].projectedTrackedState.isSettingsPreviewActive)
    }

    func testLegacySingleWindowFallbackProjectionWithoutVisibleHostWindows() {
        let legacyState = TrackedWindowState(
            isAntigravityActive: true, hostWindowID: 555,
            hostFrameCocoa: CGRect(x: 100, y: 100, width: 1000, height: 700),
            windowTitle: "Legacy Window", isAccessibilityTrusted: true
        )
        let plan = CornerPetPoolPlanner.planPool(
            tracked: legacyState, existingPoolHostIDs: [], isPetEnabled: true, primaryAIState: .thinking
        )
        XCTAssertTrue(plan.windowIDsToTearDown.isEmpty)
        XCTAssertEqual(plan.items.count, 1)
        XCTAssertEqual(plan.items[0].hostWindowID, 555)
        XCTAssertTrue(plan.items[0].isFocusedHost)
        XCTAssertTrue(plan.items[0].isTypingInteractive)
        XCTAssertEqual(plan.items[0].aiState, .thinking)
    }

    private func makeWindow(id: Int, pid: Int32, name: String, layer: Int, bounds: CGRect) -> ScreenWindowEntry {
        ScreenWindowEntry(windowID: id, ownerPID: pid, ownerName: name, layer: layer, alpha: 1.0, boundsQuartz: bounds)
    }
}
