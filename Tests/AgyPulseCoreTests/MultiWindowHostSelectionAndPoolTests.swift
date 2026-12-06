import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// Antigravity 多窗口焦点防抢窗与多窗遮挡互免单元测试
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
        let droplet1 = makeWindow(
            id: 9001, pid: selfPID, name: "AgyPulse", layer: 1, bounds: CGRect(x: 680, y: 10, width: 140, height: 140)
        )
        let droplet2 = makeWindow(
            id: 9002, pid: selfPID, name: "AgyPulse", layer: 1, bounds: CGRect(x: 1180, y: 10, width: 140, height: 140)
        )
        let bar1 = makeWindow(id: 9003, pid: selfPID, name: "AgyPulse", layer: 1, bounds: CGRect(x: 400, y: 10, width: 440, height: 600))
        let bar2 = makeWindow(
            id: 9004, pid: selfPID, name: "AgyPulse", layer: 1, bounds: CGRect(x: 100, y: 600, width: 600, height: 48)
        )

        let allCompanions: Set<Int> = [9001, 9002, 9003, 9004]
        let windowsFrontToBack = [bar1, bar2, droplet1, win1, droplet2, win2]
        let droplet2Context = WindowOcclusionContext(
            hostWindowID: 202,
            hostPID: hostPID,
            selfPID: selfPID,
            selfCompanionWindowID: 9002,
            additionalCompanionWindowIDs: allCompanions.subtracting([9002])
        )

        XCTAssertFalse(
            WindowOcclusionEvaluator.isTargetOccluded(
                anchorRectQuartz: droplet2.boundsQuartz, context: droplet2Context,
                windowsFrontToBack: windowsFrontToBack, minOverlapRatio: 0.72, requireCenterHitShortcut: false
            )
        )
        XCTAssertFalse(
            WindowOcclusionEvaluator.shouldReorderCompanionAboveHost(
                context: droplet2Context, windowsFrontToBack: windowsFrontToBack
            )
        )

        let occludedRect = CGRect(x: 680, y: 50, width: 120, height: 120)
        XCTAssertTrue(
            WindowOcclusionEvaluator.isTargetOccluded(
                anchorRectQuartz: occludedRect, context: droplet2Context,
                windowsFrontToBack: windowsFrontToBack, minOverlapRatio: 0.72, requireCenterHitShortcut: false
            )
        )
    }

    private func makeWindow(id: Int, pid: Int32, name: String, layer: Int, bounds: CGRect) -> ScreenWindowEntry {
        ScreenWindowEntry(windowID: id, ownerPID: pid, ownerName: name, layer: layer, alpha: 1.0, boundsQuartz: bounds)
    }
}
