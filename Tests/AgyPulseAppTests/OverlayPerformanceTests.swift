@testable import AgyPulse
import AgyPulseCore
import AppKit
import Combine
import SwiftUI
import XCTest

@MainActor
final class OverlayPerformanceTests: XCTestCase {
    private let frame = CGRect(x: 60, y: 80, width: 800, height: 600)

    func testAbsentDropletAndHiddenReceiverDoNotReorderVisibleBar() async {
        let tracker = AntigravityWindowTracker(hostProvider: CodexWindowProvider.shared)
        var reordered: [Int] = []
        tracker.onHostZOrderNeedsReorder = { reordered.append($0) }
        let host = ScreenWindowEntry(windowID: 5, ownerPID: 20, ownerName: "ChatGPT", layer: 0, alpha: 1, boundsQuartz: frame)
        let bar = ScreenWindowEntry(windowID: 6, ownerPID: 21, ownerName: "AgyPulse", layer: 0, alpha: 1, boundsQuartz: frame)
        tracker.reorderCompanionIfNeeded(hostWindowID: 5, hostPID: 20, windows: [bar, host])
        XCTAssertTrue(reordered.isEmpty)
        tracker.companionWindowIDsForHostProvider = { _ in [6, 7] }
        let tracked = TrackedHostWindow(windowID: 5, frameCocoa: frame, frameQuartz: frame)
        for windows in [[bar, host], [host], [host, bar]] {
            tracker.reorderMultiWindowCompanionsIfNeeded(
                visibleHostWindows: [tracked], isAntigravityActive: false,
                primaryHostWindowID: 5, hostPID: 20, windows: windows
            )
        }
        XCTAssertEqual(reordered, [5])
    }

    func testEmptyContentOrdersOutMainPanelAndPathReceiver() async throws {
        let controller = ComposerStatusBarController { EmptyView() }
        defer { controller.tearDown(destroyPanel: true) }
        let receiver = try XCTUnwrap(controller.dropReceiver)
        controller.panel.orderFrontRegardless()
        receiver.sync(frame: CGRect(x: 80, y: 90, width: 280, height: 26), below: controller.panel, reorder: true)
        XCTAssertTrue(controller.panel.isVisible && receiver.panel.isVisible)
        controller.updateContentVisibility(rows: [ComposerStatusBarRow(id: "empty", leading: [])], hasPet: false)
        XCTAssertFalse(controller.panel.isVisible)
        XCTAssertFalse(receiver.panel.isVisible)
        XCTAssertNil(controller.pollTimer)
        controller.updateContentVisibility(rows: [], hasPet: true)
        XCTAssertTrue(controller.hasDisplayContent)
        XCTAssertFalse(controller.panel.isVisible)
    }

    func testSeparateScreensOrderOutOnlyTheEmptyCompanionAndReceiver() async throws {
        let screens = Array(NSScreen.screens.prefix(2))
        guard screens.count == 2, !screens[0].frame.intersects(screens[1].frame) else {
            throw XCTSkip("需要两块非镜像显示器")
        }
        let controllers = screens.map { _ in ComposerStatusBarController { EmptyView() } }
        defer { controllers.forEach { $0.tearDown(destroyPanel: true) } }
        var pairs: [Set<Int>] = []
        for (controller, screen) in zip(controllers, screens) {
            let receiver = try XCTUnwrap(controller.dropReceiver)
            let rect = CGRect(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY, width: 200, height: 26)
            controller.panel.applyManagedFrame(rect)
            controller.panel.orderFrontRegardless()
            receiver.sync(frame: rect, below: controller.panel, reorder: true)
            XCTAssertEqual(controller.panel.screen, screen)
            pairs.append([controller.panel.windowNumber, receiver.panel.windowNumber])
        }

        func onScreen() -> Set<Int> {
            let entries = WindowGeometryProbe.readOnScreenWindowsFrontToBack(maxAgeNs: 0)
            return Set(entries.filter { $0.ownerPID == ProcessInfo.processInfo.processIdentifier }.map(\.windowID))
        }
        let all = pairs[0].union(pairs[1])
        func assertVisible(_ expected: Set<Int>) async throws {
            CATransaction.flush()
            for _ in 0..<20 {
                if onScreen().intersection(all) == expected { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(onScreen().intersection(all), expected, "已创建的窗口 \(pairs)，实际在屏 \(onScreen())")
        }
        try await assertVisible(all)
        controllers[0].updateContentVisibility(rows: [], hasPet: false)
        try await assertVisible(pairs[1])
        controllers[1].updateContentVisibility(rows: [], hasPet: false)
        try await assertVisible([])
    }

    func testUnchangedStateDoesNotPublish() async {
        let controller = FloatingPanelController { EmptyView() }
        defer { controller.tearDownMonitors() }
        var changes = 0
        let subscription = controller.$stateMachine.dropFirst().sink { _ in changes += 1 }
        controller.mutateState { _ in }
        XCTAssertEqual(changes, 0)
        subscription.cancel()
    }

    func testLayoutBurstDoesNotKeepFastPollingAlive() async {
        let controller = ComposerStatusBarController { EmptyView() }
        defer { controller.tearDown(destroyPanel: true) }
        for _ in 0..<50 {
            controller.handleAXObserverNotification(name: kAXUIElementDestroyedNotification as String)
        }
        XCTAssertEqual(controller.hotTrackingUntilUptime, 0)
        XCTAssertFalse(controller.handleLayoutChangedAXNotification())
    }

    func testFocusChangeValidatesExistingComposerBeforeRebinding() async {
        let controller = ComposerStatusBarController { EmptyView() }
        defer { controller.tearDown(destroyPanel: true) }
        controller.handleAXObserverNotification(name: kAXFocusedUIElementChangedNotification as String)
        XCTAssertFalse(controller.pendingForceRebind)
        XCTAssertTrue(controller.pendingForcePopupCheck)
        XCTAssertEqual(controller.hotTrackingUntilUptime, 0)
        controller.isHostWindowTransitioning = true
        controller.handleAXObserverNotification(name: kAXFocusedUIElementChangedNotification as String)
        XCTAssertTrue(controller.pendingForceRebind)
    }

    func testHostChangeCancelsPendingModalProbe() async {
        let probe = HostInternalModalProbe()
        let pid = ProcessInfo.processInfo.processIdentifier
        for host in [3, 4] {
            let context = HostModalProbeContext(pid: pid, hostWindowID: host, hostFrameQuartz: frame, onScreenWindows: [])
            let visible = probe.detectInternalModal(context: context, isHostActive: true) { _ in
                XCTFail("切窗后不允许旧探针回写")
            }
            XCTAssertFalse(visible)
        }
        probe.reset()
        await Task.yield()
    }

    func testMovementFanoutPreservesExitAndDragMasks() async {
        let source = OverlayPointerMonitor()
        var points: [CGPoint] = []
        var drags: [CGPoint] = []
        let movement = source.observe(includingDrags: false) { points.append($0) }
        let all = source.observe(includingDrags: true) { drags.append($0) }
        let outside = CGPoint(x: -100, y: 900)
        source.dispatch(.zero, dragging: true)
        source.dispatch(outside, dragging: false)
        source.remove(movement)
        source.dispatch(.zero, dragging: false)
        source.remove(all)
        source.dispatch(outside, dragging: false)
        XCTAssertEqual(points, [outside])
        XCTAssertEqual(drags, [.zero, outside, .zero])
    }

    func testPassiveRoofRespectsInteraction() async {
        let panel = FloatingCompanionPanel(contentRect: CGRect(x: 0, y: 0, width: 300, height: 100))
        defer { panel.close() }
        let view = PetRoofCALayerView(frame: panel.frame)
        panel.contentView = view
        view.petState.triggerHappyReaction()
        let active = view.resolvedSwarmCadence
        XCTAssertNotEqual(active, .lowPower)
        panel.isPassiveComposer = true
        XCTAssertEqual(view.resolvedSwarmCadence, .lowPower)
        view.isDraggingPet = true
        XCTAssertEqual(view.resolvedSwarmCadence, active)
        view.isDraggingPet = false
        view.isPointerInsidePet = true
        XCTAssertEqual(view.resolvedSwarmCadence, active)
    }

    func testAmbientTimerReleasesDetachedView() async throws {
        var view: NSView? = NSView()
        let timer = OverlayRestPolicy.ambientTimer(for: try XCTUnwrap(view)) { _ in
            XCTFail("视图释放后不应继续渲染")
        }
        defer { timer.invalidate() }
        view = nil
        timer.fire()
        XCTAssertFalse(timer.isValid)
    }

    func testUnavailableComposerBackoffIsBounded() async {
        XCTAssertEqual(ComposerGeometryProbe.retryDelay(failures: 1), 320_000_000)
        XCTAssertEqual(ComposerGeometryProbe.retryDelay(failures: 3), 640_000_000)
        XCTAssertEqual(ComposerGeometryProbe.retryDelay(failures: 100), 2_560_000_000)
    }

    func testHostWithoutRouteSupportConsumesForcedProbe() async {
        let tracker = AntigravityWindowTracker(hostProvider: CodexWindowProvider.shared)
        let host = HostWindowCandidateSnapshot(
            windowID: 5, zOrderIndex: 1, frameCocoa: frame, frameQuartz: frame,
            title: nil, isFocused: true, isMain: true, axElement: nil
        )
        tracker.forceNextRouteProbe = true
        XCTAssertNil(tracker.resolveRouteSignal(for: host, trusted: true))
        XCTAssertFalse(tracker.forceNextRouteProbe)
        XCTAssertEqual(tracker.lastRouteProbeUptimeNs, 0)
    }

    func testQuietHoldExcludesInteractionAndWakesOnMovement() async {
        let controller = CornerPetPanelController(preferences: CornerPetPreferences(), fixedHostWindowID: nil)
        defer { controller.tearDown() }
        let view = controller.stageView
        var snapshot = CornerPetRenderSnapshot.initial
        snapshot.behaviorState = .tracking
        XCTAssertTrue(view.canHoldQuietPose(snapshot))
        snapshot.behaviorState = .petted
        XCTAssertFalse(view.canHoldQuietPose(snapshot))
        snapshot.behaviorState = .sleeping
        snapshot.eyelidClosure = 0.5
        XCTAssertFalse(view.canHoldQuietPose(snapshot))
        view.holdingSleepPose = true
        view.quietSince = CACurrentMediaTime()
        OverlayPerformance.shared.corners.add(view)
        OverlayRestPolicy.watchForInput()
        OverlayPointerMonitor().dispatch(.zero, dragging: false)
        XCTAssertNil(view.quietSince)
        XCTAssertFalse(view.holdingSleepPose)
    }

    func testPauseChoicesAndStats() async {
        let state = OverlayPerformance()
        state.setPaused(roof: true, corner: false)
        XCTAssertEqual(state.makeItem().submenu?.items.map(\.state), [.off, .on, .off, .off, .off])
        state.setPaused(roof: true, corner: true)
        XCTAssertEqual(state.makeItem().submenu?.items.first?.state, .on)
        var counts = OverlayPerformance.Counts()
        XCTAssertTrue(counts.report(seconds: 1).contains("—"))
        counts.hits = 3
        counts.misses = 1
        XCTAssertTrue(counts.report(seconds: 1).contains("75%"))
    }

    func testOverlayPointerMonitorSharesAndReleasesGlobalMonitors() async {
        let hub = OverlayPointerMonitor()
        var events: [String] = []
        let t1 = hub.observeMouseDown { type in events.append("d1:\(type.rawValue)") }
        let t2 = hub.observeMouseDown { type in events.append("d2:\(type.rawValue)") }
        let t3 = hub.observeLeftMouseUp { events.append("up") }
        let t4 = hub.observeKeyDown { code, _ in events.append("k:\(code)") }
        let t5 = hub.observeScrollWheel { events.append("sw") }
        let t6 = hub.observeLeftMouseDragged { events.append("drag") }

        XCTAssertEqual(hub.activeGlobalMonitorCount, 5)
        hub.dispatchMouseDown(type: .leftMouseDown)
        hub.dispatchLeftMouseUp()
        hub.dispatchKeyDown(keyCode: 53, modifierFlags: [])
        hub.dispatchScrollWheel()
        hub.dispatchLeftMouseDragged()
        XCTAssertTrue(events.contains("up"))
        XCTAssertTrue(events.contains("k:53"))
        XCTAssertTrue(events.contains("sw"))
        XCTAssertTrue(events.contains("drag"))
        XCTAssertEqual(events.filter { $0.hasPrefix("d1:") || $0.hasPrefix("d2:") }.count, 2)

        [t1, t2, t3, t4, t5, t6].forEach { hub.remove($0) }
        XCTAssertEqual(hub.activeGlobalMonitorCount, 0)
    }

    func testSpeechBubbleCacheReusesRenderedSprite() async throws {
        let cache = PetSpeechBubbleCache()
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let first = try XCTUnwrap(cache.sprite(
            text: "鸡你太美", isDark: false, petScale: 1.0, backingScale: 2.0, colorSpace: colorSpace
        ))
        let second = try XCTUnwrap(cache.sprite(
            text: "鸡你太美", isDark: false, petScale: 1.0, backingScale: 2.0, colorSpace: colorSpace
        ))
        let dark = try XCTUnwrap(cache.sprite(
            text: "鸡你太美", isDark: true, petScale: 1.0, backingScale: 2.0, colorSpace: colorSpace
        ))
        let other = try XCTUnwrap(cache.sprite(
            text: "练习时长两年半", isDark: false, petScale: 1.0, backingScale: 2.0, colorSpace: colorSpace
        ))
        XCTAssertTrue(first.image === second.image, "同文案与外观应直接复用缓存 CGImage")
        XCTAssertFalse(first.image === dark.image, "切换暗亮主题应生成新纹理")
        XCTAssertFalse(first.image === other.image, "切换文案应生成新纹理")
        cache.clear()
    }
}
