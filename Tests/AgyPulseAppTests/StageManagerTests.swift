@testable import AgyPulse
import AgyPulseCore
import AppKit
import XCTest

@MainActor
final class StageManagerTests: XCTestCase {
    private let card = CGRect(x: -221, y: 1009, width: 175, height: 161)
    private let full = CGRect(x: 0, y: 44, width: 1800, height: 1083)

    private func host(_ frame: CGRect, id: Int = 10) -> ScreenWindowEntry {
        ScreenWindowEntry(windowID: id, ownerPID: 8, ownerName: "宿主", layer: 0, alpha: 1, boundsQuartz: frame)
    }

    private func overlay(
        _ frame: CGRect, name: String? = nil, owner: String = "WindowManager", layer: Int = 0, alpha: Double = 1
    ) -> ScreenWindowEntry {
        ScreenWindowEntry(
            windowID: 20, ownerPID: 9, ownerName: owner, layer: layer, alpha: alpha,
            boundsQuartz: frame, windowName: name
        )
    }

    func testNamedGestureWindowIsRejectedByAllSelectionPaths() async {
        let entries = [overlay(card, name: "Gesture Blocking Overlay"), host(card)]
        XCTAssertTrue(WindowGeometryProbe.hostStack(pid: 8, windows: entries).onlyThumbnails)
        XCTAssertNil(WindowGeometryProbe.resolveHostWindowID(pid: 8, preferredQuartzRect: card, in: entries))
        XCTAssertNil(WindowGeometryProbe.resolveHostWindowID(pid: 8, preferredQuartzRect: full, in: entries))
        XCTAssertNil(WindowGeometryProbe.resolveHostWindowID(pid: 8, preferredQuartzRect: nil, in: entries))
        XCTAssertTrue(WindowGeometryProbe.enumerateCGWindowListHostWindows(
            pid: 8, windows: entries, primaryScreenHeight: 1440
        ).isEmpty)
        XCTAssertNil(WindowOcclusionEvaluator.selectPrimaryHostWindow(
            pid: 8, minWidth: 160, minHeight: 120, windowsFrontToBack: entries
        ))
    }

    func testUnnamedOverlayAndCachedManagerPID() async {
        for frame in [card, CGRect(x: 15, y: 22, width: 129, height: 134)] {
            let entries = [overlay(frame), host(frame)]
            XCTAssertTrue(WindowGeometryProbe.hostStack(pid: 8, windows: entries).onlyThumbnails)
            XCTAssertTrue(HostWindowStack(
                pid: 8, windows: [overlay(frame, owner: ""), host(frame)], minWidth: 160, minHeight: 120,
                windowManagerPIDs: [9]
            ).onlyThumbnails)
        }
    }

    func testLargeWindowSurvivesEvenWithNamedFullSizeOverlay() async {
        for name in [nil, "Gesture Blocking Overlay"] {
            let entries = [overlay(full, name: name), host(full)]
            XCTAssertEqual(WindowGeometryProbe.resolveHostWindowID(pid: 8, preferredQuartzRect: full, in: entries), 10)
        }
    }

    func testNormalSmallWindowNeedsVisibleMatchingOverlayInFront() async {
        for entries in [
            [host(card), overlay(card)], [overlay(card, owner: "其他"), host(card)],
            [overlay(card, layer: 1), host(card)], [overlay(card, alpha: 0.05), host(card)],
            [overlay(full), host(card)], [overlay(card.offsetBy(dx: 50, dy: 0)), host(card)]
        ] {
            XCTAssertEqual(WindowGeometryProbe.hostStack(pid: 8, windows: entries).candidates.map(\.entry.windowID), [10])
        }
    }

    func testCoverageThresholdAndNamedGroup() async {
        let frame = CGRect(x: 20, y: 40, width: 200, height: 150)
        for offset in [30.0, 31.0] {
            let stack = WindowGeometryProbe.hostStack(pid: 8, windows: [overlay(frame.offsetBy(dx: offset, dy: 0)), host(frame)])
            XCTAssertEqual(stack.onlyThumbnails, offset == 30)
        }
        let group = CGRect(x: 0, y: 0, width: 360, height: 330)
        let entries = [overlay(group, name: "Gesture Blocking Overlay"), host(group)]
        XCTAssertTrue(WindowGeometryProbe.hostStack(pid: 8, windows: entries).onlyThumbnails)
    }

    func testOtherHostSurvivesWithOriginalZOrderAndNoStaleRoute() async {
        let entries = [overlay(card), host(card), host(full, id: 11)]
        let live = WindowGeometryProbe.enumerateCGWindowListHostWindows(pid: 8, windows: entries, primaryScreenHeight: 1440)
        XCTAssertEqual(live.map(\.windowID), [11])
        XCTAssertEqual(live.first?.zOrderIndex, 2)
        var state = TrackedWindowState.initial
        state.hostWindowID = 10
        state.hostFrameCocoa = full
        state.hostRouteSignal = .conversation(id: "old")
        state.visibleHostWindows = [10, 11].map { TrackedHostWindow(windowID: $0, frameCocoa: full, frameQuartz: full) }
        let next = state.removingThumbnails([10])
        XCTAssertEqual(next.hostWindowID, 11)
        XCTAssertNil(next.hostRouteSignal)
        XCTAssertEqual(next.visibleHostWindows.map(\.windowID), [11])
        XCTAssertEqual(state.removingThumbnails([11]).hostRouteSignal, state.hostRouteSignal)
    }

    func testParkingAndReturningSameIDTearsDownBothPoolsAndRecovers() async {
        let tracker = AntigravityWindowTracker()
        var live = TrackedWindowState.initial
        live.hostWindowID = 10
        live.hostFrameCocoa = full
        tracker.publishIfChanged(live)
        tracker.hideStageManagerHosts(trusted: true, active: false, preview: false)
        XCTAssertFalse(tracker.state.shouldShowOverlay)
        let pets = CornerPetPoolPlanner.planPool(
            tracked: tracker.state, existingPoolHostIDs: [10], isPetEnabled: true, primaryAIState: .idle
        )
        XCTAssertEqual(pets.windowIDsToTearDown, [10])
        XCTAssertEqual(CompanionWindowPoolPlanner.planPool(tracked: tracker.state, existingPoolHostIDs: [10]).windowIDsToTearDown, [10])
        XCTAssertEqual(WindowGeometryProbe.resolveHostWindowID(pid: 8, preferredQuartzRect: full, in: [host(full)]), 10)
        tracker.publishIfChanged(live)
        XCTAssertTrue(tracker.state.shouldShowOverlay)
        XCTAssertEqual(CompanionWindowPoolPlanner.planPool(tracked: tracker.state, existingPoolHostIDs: []).items.count, 1)
    }
}
