@testable import AgyPulse
import AgyPulseCore
import AppKit
import SwiftUI
import XCTest

@MainActor
final class StaticPanelEnvelopeTests: XCTestCase {
    private let host = CGRect(x: 40, y: 40, width: 1200, height: 940)

    func testDrawerKeepsFootprintUntilAnimationEndsAndIgnoresOldCollapse() async throws {
        let bar = ComposerStatusBarController { EmptyView() }
        defer { bar.tearDown(destroyPanel: true) }
        let small = try XCTUnwrap(ComposerStatusBarLayoutCalculator.solveLayout(
            composerFrameCocoa: CGRect(x: 240, y: 100, width: 720, height: 80),
            hostFrameCocoa: host, extraTopBleed: 70
        ))
        bar.stableHostFrameCocoa = host
        bar.syncLayoutHitSurface(small)
        bar.panel.applyManagedFrame(small.panelEnvelopeFrame)
        let compactHits = bar.containerView.interactiveRects
        bar.setDrawerExpanded(true)
        let full = bar.panel.frame
        XCTAssertGreaterThan(full.height, 124)
        XCTAssertEqual(full.origin, small.panelEnvelopeFrame.origin)
        XCTAssertEqual(bar.currentLayout?.barFrameCocoa, small.barFrameCocoa)
        XCTAssertNotEqual(bar.containerView.interactiveRects, compactHits)
        bar.dismissDrawerIfExpanded(reason: .escapeKey)
        XCTAssertEqual(bar.containerView.interactiveRects, compactHits)
        XCTAssertEqual(bar.panel.frame, full)
        bar.setDrawerExpanded(true)
        try await Task.sleep(for: .milliseconds(420))
        XCTAssertEqual(bar.panel.frame, full)
        bar.setDrawerExpanded(false)
        try await Task.sleep(for: .milliseconds(420))
        XCTAssertEqual(bar.panel.frame, small.panelEnvelopeFrame)
        XCTAssertEqual(bar.containerView.frame.size, bar.panel.frame.size)
    }

    func testDropletReopenAndFloatingCardPreventContraction() async throws {
        let dot = FloatingPanelController { EmptyView() }
        defer { dot.tearDownMonitors() }
        dot.latestHostFrame = host
        dot.recalculateAndPositionPanel(in: host)
        let compact = dot.panel.frame
        func anchor() -> CGRect {
            dot.containerView.anchorHitRect.offsetBy(dx: dot.panel.frame.minX, dy: dot.panel.frame.minY)
        }
        let original = anchor()
        XCTAssertEqual(compact.size, DockAnchorCalculator.compactPanelEnvelopeSize)
        dot.mutateState { $0.expandDetails() }
        XCTAssertEqual(dot.panel.frame.size, dot.currentEnvelopeSize)
        XCTAssertEqual(anchor(), original)
        dot.mutateState { $0.collapse() }
        XCTAssertTrue(dot.envelopeCollapse.pending)
        dot.mutateState { $0.expandDetails() }
        XCTAssertFalse(dot.envelopeCollapse.pending)
        dot.mutateState { $0.collapse() }
        dot.setFloatingCard(.detail)
        try await Task.sleep(for: .milliseconds(630))
        XCTAssertEqual(dot.panel.frame.size, dot.currentEnvelopeSize)
        XCTAssertEqual(anchor(), original)
        dot.setFloatingCard(.none)
        XCTAssertEqual(dot.panel.frame.size, dot.currentEnvelopeSize)
        try await Task.sleep(for: .milliseconds(630))
        XCTAssertEqual(dot.panel.frame, compact)
        XCTAssertEqual(anchor(), original)
        dot.setFloatingCard(.detail)
        XCTAssertEqual(dot.panel.frame.size, dot.currentEnvelopeSize)
        XCTAssertEqual(anchor(), original)
        dot.setFloatingCard(.none)
        dot.resetTrackingStateAndHidePanel()
        XCTAssertFalse(dot.envelopeCollapse.pending)
    }

    func testHostMigrationInvalidatesOldDrawerTask() async {
        let bar = ComposerStatusBarController { EmptyView() }
        defer { bar.tearDown(destroyPanel: true) }
        bar.setDrawerExpanded(true)
        bar.setDrawerExpanded(false)
        XCTAssertTrue(bar.drawerCollapse.pending)
        bar.fadeOutPanel(reason: .composerRelocation)
        XCTAssertFalse(bar.drawerCollapse.pending)
    }
}

extension StaticPanelEnvelopeTests {
    func testTimelinePromotesForRecapOrHUDAndRevertsOnlyAfterDismissal() async throws {
        let dot = FloatingPanelController { EmptyView() }
        defer { dot.tearDownMonitors() }
        dot.latestHostFrame = host
        dot.recalculateAndPositionPanel(in: host)
        dot.setFloatingCard(.timeline)
        let small = dot.panel.frame
        XCTAssertEqual(small.size, DockAnchorCalculator.timelinePanelEnvelopeSize)
        dot.setFloatingCard(.detail)
        XCTAssertEqual(dot.panel.frame.size, dot.currentEnvelopeSize)
        dot.setFloatingCard(.timeline)
        XCTAssertTrue(dot.envelopeCollapse.pending)
        dot.mutateState { $0.expandDetails() }
        XCTAssertFalse(dot.envelopeCollapse.pending)
        dot.mutateState { $0.collapse() }
        XCTAssertEqual(dot.panel.frame.size, dot.currentEnvelopeSize)
        try await Task.sleep(for: .milliseconds(650))
        XCTAssertEqual(dot.panel.frame, small)
        dot.mutateState { $0.showToast("已复制") }
        XCTAssertEqual(dot.panel.frame.size, dot.currentEnvelopeSize)
    }
}
