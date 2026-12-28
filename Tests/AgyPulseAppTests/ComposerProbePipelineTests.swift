@testable import AgyPulse
import AgyPulseCore
import AppKit
import SwiftUI
import XCTest

@MainActor
final class ComposerProbePipelineTests: XCTestCase {
    private let frame = CGRect(x: 40, y: 20, width: 900, height: 650)

    func testMergeRetainsIntentAndLatestGeometryOnlyForSameHost() async {
        let old = ComposerProbeRequest(pid: 101, windowID: 1, frame: frame, active: false, rebind: true, floating: true, reveal: true)
        var next = ComposerProbeRequest(pid: 101, windowID: 1, frame: .zero, active: true, popup: true)
        next.onBar = true
        let merged = next.merging(old)
        XCTAssertTrue(merged.popup && merged.floating && merged.rebind && merged.reveal)
        XCTAssertTrue(merged.active && merged.onBar)
        XCTAssertEqual(merged.frame, .zero)
        let changed = ComposerProbeRequest(pid: 101, windowID: 2, frame: frame, active: false)
        XCTAssertFalse(changed.merging(old).reveal)
        let restarted = ComposerProbeRequest(pid: 102, windowID: 1, frame: frame, active: false)
        XCTAssertFalse(restarted.merging(old).rebind)
    }

    func testCancellationAndSameTurnBurst() async throws {
        let pipeline = ComposerProbePipeline(CodexWindowProvider.shared)
        let invalid = ComposerProbeRequest(pid: 0, windowID: 2, frame: frame, active: true)
        pipeline.enqueue(invalid) { _, _ in XCTFail("已撤销的请求回写了窗口") }
        pipeline.invalidate()
        var replies: [Int] = []
        for index in 0..<100 {
            pipeline.enqueue(invalid) { _, result in
                XCTAssertNil(result)
                replies.append(index)
            }
        }
        for _ in 0..<100 where replies.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(replies, [99])
        pipeline.invalidate()
    }

    func testExternalMouseUpDoesNotArmHotTracking() async {
        let controller = ComposerStatusBarController { EmptyView() }
        defer { controller.tearDown(destroyPanel: true) }
        controller.lastTrackedState = TrackedWindowState(
            isAntigravityActive: true, hostWindowID: 23, hostFrameCocoa: frame, windowTitle: nil, isAccessibilityTrusted: true
        )
        XCTAssertTrue(controller.acceptsHostPointer(at: CGPoint(x: 200, y: 200)))
        XCTAssertFalse(controller.acceptsHostPointer(at: CGPoint(x: 200, y: 0)))
        controller.isPointOccludedProvider = { _ in true }
        controller.handleGlobalLeftMouseDown()
        controller.handleGlobalLeftMouseUp()
        XCTAssertFalse(controller.hostPressStarted)
        XCTAssertEqual(controller.hotTrackingUntilUptime, 0)
        XCTAssertFalse(controller.pendingForceFloatingControlCheck)
        controller.isHostWindowTransitioning = true
        controller.handleGlobalLeftMouseUp()
        XCTAssertNotNil(controller.hostSettleTask)
    }

    func testIdleWindowEndsOnBlinkSleepOrInteraction() async {
        var pet = ComposerStatusBarPetState()
        XCTAssertEqual(pet.staticHoldDuration(sleepDelay: nil), 2.6)
        pet.idleTimer = 17
        XCTAssertEqual(pet.staticHoldDuration(sleepDelay: nil), 1)
        pet.isBlinking = true
        XCTAssertNil(pet.staticHoldDuration(sleepDelay: nil))
        pet.isBlinking = false
        pet.gaitProfile = .dribbleBounce
        XCTAssertNil(pet.staticHoldDuration(sleepDelay: nil))
        pet.gaitProfile = .quadruped
        pet.triggerHappyReaction()
        XCTAssertNil(pet.staticHoldDuration(sleepDelay: nil))
    }

    func testStageGeometryAndBounceRecovery() async {
        let view = PetRoofCALayerView(frame: frame)
        for _ in 0..<2 { view.syncStageGeometry(roofHeight: 82, bounce: 4) }
        XCTAssertEqual(view.stageContainerLayer.bounds.size, frame.size)
        XCTAssertEqual(view.stageContainerLayer.transform.m42, -4)
        XCTAssertEqual(view.swarmGuestClipLayer.bounds.height, 203)
        view.syncStageGeometry(roofHeight: 60, bounce: 0)
        XCTAssertTrue(CATransform3DIsIdentity(view.stageContainerLayer.transform))
        XCTAssertEqual(view.swarmGuestClipLayer.bounds.height, 181)
    }

    func testCommandsWakeParkedCornerPet() async {
        let controller = CornerPetPanelController(preferences: CornerPetPreferences(), fixedHostWindowID: nil)
        defer { controller.tearDown() }
        let view = controller.stageView
        view.holdingSleepPose = true
        controller.patHead()
        XCTAssertFalse(view.holdingSleepPose)
        view.holdingSleepPose = true
        controller.triggerCompletedPatrol()
        XCTAssertFalse(view.holdingSleepPose)
        view.holdingSleepPose = true
        controller.toggleSleep()
        XCTAssertFalse(view.holdingSleepPose)
    }

    func testSleepHoldWakesOnFocusAndPreservesInteractiveAnimations() async {
        let controller = CornerPetPanelController(preferences: CornerPetPreferences(), fixedHostWindowID: nil)
        defer { controller.tearDown() }
        let view = controller.stageView
        var snapshot = CornerPetRenderSnapshot.initial
        snapshot.behaviorState = .sleeping
        snapshot.eyelidClosure = 1
        XCTAssertFalse(view.canHoldSleepPose(snapshot))
        view.setPowerSavingPassiveMode(true)
        XCTAssertTrue(view.canHoldSleepPose(snapshot))
        snapshot.mouthYawnOpacity = 0.5
        XCTAssertFalse(view.canHoldSleepPose(snapshot))
        view.holdingSleepPose = true
        view.setPowerSavingPassiveMode(false)
        XCTAssertFalse(view.holdingSleepPose)
    }
}

extension ComposerProbePipelineTests {
    func testBackgroundHitTestRejectsSelfAndInvalidTargets() async {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        XCTAssertNil(ComposerHostHitTarget(pid: ownPID))
        XCTAssertNil(ComposerHostHitTarget(pid: 0))
        XCTAssertNil(ComposerHostHitTarget(pid: -1))
        for profile in ComposerHostProfile.allCases {
            let worker = ComposerProbeWorker(provider: HostWindowProviderRegistry.provider(for: profile))
            let request = ComposerProbeRequest(pid: ownPID, windowID: 42, frame: frame, active: true)
            let result = await worker.resolve(request, height: 900)
            XCTAssertNil(result)
        }
    }
}

extension ComposerProbePipelineTests {
    func testStablePollDoesNotDuplicateAnEventDrivenProbe() async {
        let controller = ComposerStatusBarController { EmptyView() }
        defer { controller.tearDown(destroyPanel: true) }
        controller.currentPollCadence = .fast
        XCTAssertEqual(controller.stableLayoutPollInterval, 0.24)
        controller.currentPollCadence = nil
        XCTAssertGreaterThanOrEqual(controller.stableLayoutPollInterval, 2)
    }
}

extension ComposerProbePipelineTests {
    func testRepeatedNegativeTreeScansBackOffButResumeImmediatelyAfterPauseOrMovement() {
        var gate = ComposerTreeScanGate()
        func scan(_ time: Double) -> Bool { gate.shouldScan(zone: frame, now: time, recovering: false) }
        XCTAssertTrue(scan(0))
        XCTAssertFalse(scan(1))
        XCTAssertTrue(scan(1.5))
        XCTAssertFalse(scan(2.5))
        XCTAssertFalse(scan(3.5))
        XCTAssertTrue(scan(4.5))
        XCTAssertTrue(scan(6))
        XCTAssertTrue(gate.shouldScan(zone: .zero, now: 6.1, recovering: false))
        XCTAssertTrue(gate.shouldScan(zone: .zero, now: 6.2, recovering: true))
        XCTAssertTrue(scan(0))
    }

    func testOnlyBurstingTitlesWaitForRouteCooldown() {
        typealias Tracker = AntigravityWindowTracker
        XCTAssertEqual(Tracker.axRefreshDelay(titleOnly: true, now: 100, lastProbe: 0), 120_000_000)
        XCTAssertEqual(Tracker.axRefreshDelay(titleOnly: true, now: 100_000_001, lastProbe: 1), 500_000_000)
        XCTAssertEqual(Tracker.axRefreshDelay(titleOnly: true, now: 1_000_000_001, lastProbe: 1), 120_000_000)
        XCTAssertEqual(Tracker.axRefreshDelay(titleOnly: false, now: 100, lastProbe: 99), 32_000_000)
        XCTAssertEqual(Tracker.axRefreshDelay(titleOnly: true, now: 99, lastProbe: 100), 120_000_000)
    }

    func testFailedBatchDoesNotFanOutOnTimeoutOrInvalidNode() {
        XCTAssertFalse(AXNodeSnapshot.permitsSingleReads(after: .cannotComplete))
        XCTAssertFalse(AXNodeSnapshot.permitsSingleReads(after: .invalidUIElement))
        XCTAssertFalse(AXNodeSnapshot.permitsSingleReads(after: .apiDisabled))
        XCTAssertTrue(AXNodeSnapshot.permitsSingleReads(after: .notImplemented))
        XCTAssertTrue(AXNodeSnapshot.permitsSingleReads(after: .attributeUnsupported))
    }

    func testRecapPulseIsSingleAndStopsOnSuspension() {
        let view = RecapPulseView()
        view.wantsLayer = true
        view.setPulseEnabled(true)
        view.setPulseEnabled(true)
        XCTAssertEqual(view.layer?.animationKeys(), ["recapPulse"])
        view.setPulseEnabled(false)
        XCTAssertNil(view.layer?.animation(forKey: "recapPulse"))
    }
}

extension ComposerProbePipelineTests {
    func testRouteRevalidationRejectsPreviewOldTitleAndDetachedPage() async {
        let window = CGRect(x: 100, y: 50, width: 1200, height: 900)
        var page = HostWebAreaRouteCandidate(url: "about:blank", title: "主会话", frameQuartz: window)
        func matches() -> Bool { HostWindowProbeWorker.matchesMainArea(page, window: window, title: "主会话") }
        XCTAssertTrue(matches())
        page.title = "上一会话"
        XCTAssertFalse(matches())
        page.title = "主会话"
        page.frameQuartz = window.offsetBy(dx: 1200, dy: 0)
        XCTAssertFalse(matches())
        page.frameQuartz = window.insetBy(dx: 300, dy: 0)
        XCTAssertFalse(matches())
        page.frameQuartz = window
        page.hasChildren = false
        XCTAssertFalse(matches())
    }
}

extension ComposerProbePipelineTests {
    func testResizeCursorTrackingIsScopedToTheHotZone() async {
        let container = PassthroughHostingContainerView(frameRect: frame, rootView: EmptyView())
        defer { container.tearDown() }
        func ownAreas() -> [NSTrackingArea] { container.trackingAreas.filter { $0.owner === container } }
        container.updateTrackingAreas()
        XCTAssertTrue(ownAreas().isEmpty)
        container.activeResizeCursorZone = .corner(.topLeft)
        container.updateTrackingAreas()
        container.activeResizeCursorZone = .corner(.bottomRight)
        XCTAssertEqual(ownAreas().count, 1)
        container.activeResizeCursorZone = nil
        XCTAssertTrue(ownAreas().isEmpty)
    }

    func testSpringComparesBothAxesAtCurrentBackingScale() async {
        let origin = CGPoint(x: -24, y: 18)
        let offset = CGPoint(x: -23.6, y: 18)
        XCTAssertTrue(PanelSpringFollowAnimator.occupiesSamePixel(origin, offset, scale: 1))
        XCTAssertFalse(PanelSpringFollowAnimator.occupiesSamePixel(origin, offset, scale: 2))
        XCTAssertFalse(PanelSpringFollowAnimator.occupiesSamePixel(origin, CGPoint(x: -24, y: 18.5), scale: 2))
        XCTAssertFalse(PanelSpringFollowAnimator.occupiesSamePixel(origin, origin, scale: 0))
    }

    func testWindowGeometryReuseRequiresStableHostAndStopsOnInteraction() async {
        let controller = ComposerStatusBarController { EmptyView() }
        defer { controller.tearDown(destroyPanel: true) }
        controller.trackedHostWindowID = 9
        controller.stableHostFrameCocoa = frame
        controller.lastGeometryReadUptime = 10
        func read(_ id: Int = 9, tracked: CGRect? = nil, reveal: Bool = false, now: Double = 10.2) -> CGRect? {
            controller.reusableHostFrame(for: id, tracked: tracked ?? frame, reveal: reveal, now: now)
        }
        XCTAssertEqual(read(), frame)
        XCTAssertNil(read(10))
        XCTAssertNil(read(tracked: frame.offsetBy(dx: 1, dy: 0)))
        XCTAssertNil(read(reveal: true))
        XCTAssertNil(read(now: 10.5))
        XCTAssertNil(read(now: 9.9))
        controller.hostPressStarted = true
        XCTAssertNil(read())
        controller.hostPressStarted = false
        controller.isHostWindowTransitioning = true
        XCTAssertNil(read())
    }
}

extension ComposerProbePipelineTests {
    func testOrdinaryClickKeepsPopupRecheckWithoutBurst() async {
        let controller = ComposerStatusBarController { EmptyView() }
        defer { controller.tearDown(destroyPanel: true) }
        controller.lastTrackedState = TrackedWindowState(
            isAntigravityActive: true, hostWindowID: 23, hostFrameCocoa: frame, windowTitle: nil, isAccessibilityTrusted: true
        )
        controller.currentLayout = ComposerStatusBarLayout(
            barFrameCocoa: frame, panelEnvelopeFrame: frame, barRectInPanel: CGRect(origin: .zero, size: frame.size),
            availableWidth: frame.width, splitGap: nil
        )
        controller.hostPressStarted = true
        controller.handleGlobalLeftMouseUp()
        XCTAssertNotNil(controller.popupRecheckTask)
        XCTAssertFalse(controller.pendingForcePopupCheck)
        XCTAssertFalse(controller.pendingForceFloatingControlCheck)
        XCTAssertEqual(controller.hotTrackingUntilUptime, 0)
        controller.hostPressStarted = true
        controller.isHiddenByPopup = true
        controller.handleGlobalLeftMouseUp()
        XCTAssertTrue(controller.pendingForcePopupCheck)
        XCTAssertTrue(controller.pendingForceFloatingControlCheck)
        XCTAssertGreaterThan(controller.hotTrackingUntilUptime, 0)
    }

    func testOcclusionPreloadFollowsCurrentSubscriber() async {
        var request = ComposerProbeRequest(pid: 101, windowID: 1, frame: frame, active: true)
        let detached = request
        request.needsWindowList = true
        XCTAssertTrue(request.merging(detached).needsWindowList)
        XCTAssertFalse(detached.merging(request).needsWindowList)
    }
}
