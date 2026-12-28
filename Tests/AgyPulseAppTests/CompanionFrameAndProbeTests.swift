@testable import AgyPulse
import AgyPulseCore
import AppKit
import SwiftUI
import XCTest

@MainActor
final class CompanionFrameAndProbeTests: XCTestCase {
    func testSharedFrameRestoresNestedActionFlags() async {
        CATransaction.begin()
        defer { CATransaction.commit() }
        for previous in [true, false] {
            CATransaction.setDisableActions(previous)
            OverlayLayerUpdates.withoutActions {
                XCTAssertTrue(CATransaction.disableActions())
                OverlayLayerUpdates.withoutActions {
                    XCTAssertTrue(CATransaction.disableActions())
                }
                XCTAssertTrue(CATransaction.disableActions())
            }
            XCTAssertEqual(CATransaction.disableActions(), previous)
        }
    }

    func testRepeatedSpriteUpdatesKeepTextureAndGeometry() async throws {
        let layer = CALayer()
        layer.isHidden = true
        let image = try XCTUnwrap(ComposerStatusBarPetRenderer.renderGroundShadow(
            isDark: false, scale: 2, colorSpace: nil, isWideSleigh: false
        ))
        let origin = CGPoint(x: 30, y: 45)
        let size = CGSize(width: 28, height: 8)
        OverlayLayerUpdates.withoutActions {
            for _ in 0..<120 {
                layer.applySprite(image, size: size, origin: origin, scale: 2, alpha: 0.75)
                layer.applyDepth(3)
            }
        }
        XCTAssertFalse(layer.isHidden)
        XCTAssertTrue(layer.contents as AnyObject? === image)
        XCTAssertEqual(layer.contentsScale, 2)
        XCTAssertEqual(layer.position, origin)
        XCTAssertEqual(layer.bounds.size, size)
        XCTAssertEqual(layer.opacity, 0.75)
        XCTAssertEqual(layer.zPosition, 3)
        XCTAssertNil(layer.animationKeys())
    }

    func testWidthMigrationKeepsPanelOrderedAndLocksFinalEnvelope() async throws {
        let bar = ComposerStatusBarController { EmptyView() }
        defer { bar.tearDown(destroyPanel: true) }
        let panel = bar.panel
        let host = try XCTUnwrap(bar.containerView.subviews.first as? NSHostingView<AnyView>)
        XCTAssertEqual(host.sizingOptions, [])
        let origin = CGPoint(x: 60, y: 80)
        panel.applyManagedFrame(CGRect(origin: origin, size: CGSize(width: 905, height: 492)))
        panel.orderFrontRegardless()
        let number = panel.windowNumber
        for width: CGFloat in [1068, 905, 1068, 905] {
            let size = CGSize(width: width, height: 492)
            bar.prepareRevealFrame(origin: origin, size: size)
            XCTAssertTrue(panel.isVisible)
            XCTAssertTrue(panel.ignoresMouseEvents)
            XCTAssertEqual(panel.windowNumber, number)
            XCTAssertEqual(panel.frame, CGRect(origin: origin, size: size))
            XCTAssertEqual(panel.contentView?.bounds.size, size)
            XCTAssertEqual(panel.minSize, size)
            XCTAssertEqual(panel.maxSize, size)
            panel.alphaValue = 1
        }
    }

    func testManagedMoveEchoSkipsWindowStackGuard() async {
        let rect = CGRect(x: 50, y: 60, width: 320, height: 75)
        let panel = FloatingCompanionPanel(contentRect: rect)
        defer { panel.close() }
        panel.orderFrontRegardless()
        var checks = 0
        panel.onBeforeExternalGeometryCorrection = { checks += 1; return true }
        let moved = rect.offsetBy(dx: 10, dy: 20)
        panel.applyManagedFrame(moved)
        NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: panel)
        NotificationCenter.default.post(name: NSWindow.didResizeNotification, object: panel)
        XCTAssertEqual(checks, 0)
        XCTAssertEqual(panel.frame, moved)
        XCTAssertEqual(panel.minSize, rect.size)
        XCTAssertEqual(panel.maxSize, rect.size)
    }

    func testTypingBurstHasOneLeadingAndTrailingProbe() async throws {
        let gate = ComposerTypingProbe()
        defer { gate.cancel() }
        var events: [ComposerTypingProbe.Phase] = []
        for _ in 0..<100 { gate.submit { events.append($0) } }
        XCTAssertEqual(events, [.first])
        for _ in 0..<100 where events.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(events, [.first, .followUp])
        gate.submit { events.append($0) }
        XCTAssertEqual(events, [.first, .followUp, .first])
    }

    func testTypingCancelsOldHostAndBoundsContinuousInput() async throws {
        XCTAssertEqual(ComposerTypingProbe.deadline(lastInput: 10.05, lastCheck: 10), 10.23, accuracy: 0.001)
        XCTAssertEqual(ComposerTypingProbe.deadline(lastInput: 10.39, lastCheck: 10), 10.40, accuracy: 0.001)
        let gate = ComposerTypingProbe()
        var events: [ComposerTypingProbe.Phase] = []
        gate.submit { events.append($0) }
        gate.cancel()
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(events, [.first])
    }

    func testRouteIdentityRequiresBothTitlesAndLiveFullSizeArea() async {
        let rect = CGRect(x: 80, y: 60, width: 900, height: 640)
        let identity = HostWindowProbeWorker.AreaIdentity(window: rect, title: "主窗口", pageTitle: "工作区")
        var page = HostWebAreaRouteCandidate(url: "https://example.org/one", title: "工作区", frameQuartz: rect)
        XCTAssertTrue(identity.matches(page, window: rect, title: "主窗口"))
        page.url = "https://example.org/two"
        XCTAssertTrue(identity.matches(page, window: rect, title: "主窗口"))
        XCTAssertFalse(identity.matches(page, window: rect, title: "其他窗口"))
        XCTAssertFalse(identity.matches(page, window: rect.offsetBy(dx: 1, dy: 0), title: "主窗口"))
        page.title = "上一会话"
        XCTAssertFalse(identity.matches(page, window: rect, title: "主窗口"))
        page.title = "工作区"
        page.frameQuartz = rect.insetBy(dx: 125, dy: 125)
        XCTAssertFalse(identity.matches(page, window: rect, title: "主窗口"))
        page.frameQuartz = rect
        page.hasChildren = false
        XCTAssertFalse(identity.matches(page, window: rect, title: "主窗口"))
    }
}
