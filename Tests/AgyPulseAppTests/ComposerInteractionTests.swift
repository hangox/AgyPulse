@testable import AgyPulse
import AgyPulseCore
import AppKit
import SwiftUI
import XCTest

@MainActor
final class ComposerInteractionTests: XCTestCase {
    private let zone = CGRect(x: 20, y: 40, width: 905, height: 36)
    private let start: UInt64 = 10_000_000_000

    private func options(_ intent: ComposerPopupIntent, rebind: Bool = false) -> ComposerGeometryProbe.ProbeOptions {
        ComposerGeometryProbe.ProbeOptions(
            forceRebind: rebind, forcePopupCheck: intent != .routine, forceFloatingControlCheck: false,
            isHostActive: true, expectedBarHeight: 34, pointerQuartz: nil, isPointerOnStatusBar: false, popupIntent: intent
        )
    }

    func testTypingBurstRotatesAllFivePointsAndRetainsPeriodicFullChecks() async throws {
        var gate = ComposerPopupGate()
        var reads = 0
        var selected = Set<Float>()
        var deepChecks = 0
        var previous: UInt64 = 0
        for index in 0..<30 {
            let now = start + UInt64(index) * 400_000_000
            let plan = try XCTUnwrap(gate.plan(zone: zone, now: now, previous: previous, obscured: false, options: options(.typing)))
            if plan.scanTree {
                deepChecks += 1
                XCTAssertEqual(plan.sampleXs.count, 5)
            } else {
                XCTAssertEqual(plan.sampleXs.count, 1)
                selected.formUnion(plan.sampleXs)
            }
            reads += plan.sampleXs.count
            previous = now
        }
        XCTAssertEqual(selected, Set(ComposerGeometryProbe.buildPointHitSampleXs(for: zone)))
        XCTAssertGreaterThanOrEqual(deepChecks, 4)
        XCTAssertLessThan(reads, 60)
    }

    func testHoverAndFocusRespectCooldownWithoutRestartingTreeScan() async throws {
        let delays: [ComposerPopupIntent: UInt64] = [.hover: 180_000_000, .focus: 120_000_000]
        for (intent, delay) in delays {
            var gate = ComposerPopupGate()
            _ = gate.plan(zone: zone, now: start, previous: 0, obscured: false, options: options(.typing))
            XCTAssertNil(gate.plan(zone: zone, now: start + delay - 1, previous: start, obscured: false, options: options(intent)))
            let plan = try XCTUnwrap(gate.plan(
                zone: zone, now: start + delay, previous: start, obscured: false, options: options(intent)
            ))
            XCTAssertEqual(plan.sampleXs, [36, 68, 472.5, 877, 909])
            XCTAssertFalse(plan.scanTree)
        }
    }

    func testMenuRebindAndObscuredRecoveryAreImmediate() async throws {
        var gate = ComposerPopupGate()
        _ = gate.plan(zone: zone, now: start, previous: 0, obscured: false, options: options(.typing))
        for option in [options(.menu), options(.focus, rebind: true), options(.routine)] {
            let plan = try XCTUnwrap(gate.plan(
                zone: zone, now: start + 1, previous: start, obscured: option.popupIntent == .routine, options: option
            ))
            XCTAssertTrue(plan.scanTree)
            XCTAssertEqual(plan.sampleXs.count, 5)
        }
    }

    func testNegativeRoutineProbeUsesOnePointBeforeNextTreeScan() async throws {
        var gate = ComposerPopupGate()
        let interval = ComposerGeometryProbe.popupProbeThrottleNs
        _ = gate.plan(zone: zone, now: start, previous: 0, obscured: false, options: options(.routine))
        let plan = try XCTUnwrap(gate.plan(
            zone: zone, now: start + interval, previous: start, obscured: false, options: options(.routine)
        ))
        XCTAssertFalse(plan.scanTree)
        XCTAssertEqual(plan.sampleXs.count, 1)
    }

    func testRoutineScrollCannotRepeatHitsButNewGeometryAndRebindCan() async throws {
        var gate = ComposerPopupGate()
        _ = gate.plan(zone: zone, now: start, previous: 0, obscured: false, options: options(.routine))
        var scroll = options(.routine)
        for tick in 1...9 {
            let now = start + UInt64(tick) * 350_000_000
            XCTAssertNil(gate.plan(zone: zone, now: now, previous: start, obscured: false, options: scroll))
        }
        let moved = zone.offsetBy(dx: 530, dy: -87)
        let now = start + 3_500_000_000
        let plan = try XCTUnwrap(gate.plan(zone: moved, now: now, previous: start, obscured: false, options: scroll))
        XCTAssertTrue(plan.scanTree)
        XCTAssertEqual(plan.sampleXs.count, 5)
        scroll = options(.routine, rebind: true)
        XCTAssertEqual(gate.plan(zone: moved, now: now + 1, previous: now, obscured: false, options: scroll)?.sampleXs.count, 5)
    }

    func testMenuTriggerKeysAndOrdinaryText() async {
        XCTAssertTrue(ComposerPopupIntent.isMenuKey(44, flags: []))
        XCTAssertTrue(ComposerPopupIntent.isMenuKey(19, flags: [.shift]))
        XCTAssertTrue(ComposerPopupIntent.isMenuKey(33, flags: []))
        XCTAssertTrue(ComposerPopupIntent.isMenuKey(9, flags: [.command]))
        XCTAssertFalse(ComposerPopupIntent.isMenuKey(19, flags: []))
        XCTAssertFalse(ComposerPopupIntent.isMenuKey(0, flags: []))
        XCTAssertFalse(ComposerPopupIntent.isMenuKey(44, flags: [.command]))
    }

    func testMenuIntentSurvivesMergeButNeverLeaksToAnotherHost() async {
        let menu = ComposerProbeRequest(pid: 42, windowID: 8, frame: zone, active: true, popup: true, popupIntent: .menu)
        let next = ComposerProbeRequest(pid: 42, windowID: 8, frame: zone, active: true, popupIntent: .typing)
        XCTAssertEqual(next.merging(menu).popupIntent, .menu)
        XCTAssertEqual(menu.merging(next).popupIntent, .menu)
        let other = ComposerProbeRequest(pid: 42, windowID: 9, frame: zone, active: true, popupIntent: .typing)
        XCTAssertEqual(other.merging(menu).popupIntent, .typing)
    }

    func testReflowAndColumnSwitchAreDifferent() async {
        let wide = CGRect(x: 943, y: 753, width: 1068, height: 492)
        let narrow = CGRect(x: 413, y: 840, width: 905, height: 492)
        XCTAssertTrue(ComposerStatusBarRelocationPlanner.changedComposerColumn(wide, narrow))
        XCTAssertTrue(ComposerStatusBarRelocationPlanner.changedComposerColumn(narrow, wide))
        XCTAssertFalse(ComposerStatusBarRelocationPlanner.changedComposerColumn(wide, wide.offsetBy(dx: 0, dy: 87)))
    }

    func testRelocationKeepsWindowVisibleAndCancellationRestoresContent() async throws {
        let bar = ComposerStatusBarController { EmptyView() }
        defer { bar.tearDown(destroyPanel: true) }
        bar.panel.orderFrontRegardless()
        let layer = try XCTUnwrap(bar.containerView.layer)
        let number = bar.panel.windowNumber
        bar.animateCompanionFade(showing: false, duration: 0.11, relocation: true) {}
        XCTAssertNotNil(layer.animation(forKey: ComposerStatusBarController.relocationFadeKey))
        XCTAssertEqual(layer.opacity, 0)
        XCTAssertEqual(bar.panel.alphaValue, 1)
        XCTAssertTrue(bar.panel.isVisible)
        bar.stopRevealAnimator()
        XCTAssertNil(layer.animation(forKey: ComposerStatusBarController.relocationFadeKey))
        XCTAssertEqual(layer.opacity, 1)
        XCTAssertEqual(bar.panel.windowNumber, number)
    }

    func testLiveColumnMigrationAppliesOnlyLatestEnvelopeAndRestoresReceiver() async throws {
        let bar = ComposerStatusBarController { EmptyView() }
        defer { bar.tearDown(destroyPanel: true) }
        bar.lastTrackedState = TrackedWindowState(
            isAntigravityActive: true, hostWindowID: 8,
            hostFrameCocoa: CGRect(x: 0, y: 0, width: 1600, height: 900), windowTitle: nil, isAccessibilityTrusted: true
        )
        func layout(_ x: CGFloat, _ width: CGFloat) -> ComposerStatusBarLayout {
            let envelope = CGRect(x: x, y: 80, width: width, height: 492)
            let capsule = CGRect(x: 14, y: 14, width: width - 28, height: 26)
            return ComposerStatusBarLayout(
                barFrameCocoa: capsule.offsetBy(dx: x, dy: 80), panelEnvelopeFrame: envelope,
                barRectInPanel: capsule, availableWidth: width - 28, splitGap: nil
            )
        }
        let old = layout(440, 1068)
        let final = layout(40, 905)
        bar.panel.applyManagedFrame(old.panelEnvelopeFrame)
        bar.syncLayoutHitSurface(old)
        bar.panel.orderFrontRegardless()
        bar.syncDropReceiver()
        let receiver = try XCTUnwrap(bar.dropReceiver)
        XCTAssertTrue(receiver.panel.isVisible)
        let number = bar.panel.windowNumber
        var widths: [CGFloat] = []
        bar.onAvailableWidthChanged = { widths.append($0) }
        bar.beginRelocationTransition(to: layout(45, 910), composerFrame: zone)
        bar.updatePendingRelocationLayout(final, composerFrame: zone)
        XCTAssertEqual(bar.panel.frame, old.panelEnvelopeFrame)
        XCTAssertFalse(receiver.panel.isVisible)
        XCTAssertFalse(bar.pendingForcePopupCheck)
        XCTAssertFalse(bar.pendingForceFloatingControlCheck)
        for _ in 0..<160 {
            CATransaction.flush()
            if bar.revealAnimator.isAnimating || bar.isAnimatingRevealFadeIn { XCTAssertFalse(receiver.panel.isVisible) }
            if receiver.panel.isVisible { break }
            try await Task.sleep(for: .milliseconds(12))
        }
        XCTAssertEqual(widths, [final.availableWidth])
        XCTAssertEqual(bar.panel.windowNumber, number)
        XCTAssertEqual(bar.panel.frame, final.panelEnvelopeFrame)
        XCTAssertEqual(bar.containerView.layer?.opacity, 1)
        XCTAssertTrue(receiver.panel.isVisible)
        XCTAssertEqual(receiver.panel.frame, final.barFrameCocoa)
    }
}
