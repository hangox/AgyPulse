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
