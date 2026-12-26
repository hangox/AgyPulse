@testable import AgyPulse
import AgyPulseCore
import AppKit
import XCTest

@MainActor
final class OverlayRoofCadenceTests: XCTestCase {
    private func makeConfig(_ activity: LiveActivityState) -> PetOverlayConfig {
        PetOverlayConfig(
            petCompanion: .husky, customPet: nil, petRenderStyle: .emoji3d,
            celebrationStyle: .tieredCeremony, aobaiPullMode: .defaultMode, petScale: 1.0,
            activityState: activity, streamTps: 40, isDarkBackdrop: false, isCriticalContext: false,
            splitGap: nil, reduceMotion: false, roofHeight: 34, reactionToken: 0,
            isDrawerExpanded: false, sessionSwitchToken: 0, conversationId: "c1",
            swarmSession: nil, swarmPetsEnabled: false, swarmDemoDirectorEnabled: false
        )
    }

    func testActiveForegroundRoofKeepsSmoothCadence() {
        let panel = FloatingCompanionPanel(contentRect: CGRect(x: 0, y: 0, width: 300, height: 100))
        defer { panel.close() }
        let view = PetRoofCALayerView(frame: panel.frame)
        panel.contentView = view
        panel.isPassiveComposer = false

        // 思考漫步：逻辑档位为标准，实际常驻刷新由调度器限帧
        view.config = makeConfig(.thinking)
        view.petState.pose = .walk
        XCTAssertEqual(view.resolvedSwarmCadence, .standard)

        // 流式奔跑：逻辑档位为高，交互时才使用高刷新率
        view.config = makeConfig(.streaming)
        view.petState.pose = .run
        XCTAssertEqual(view.resolvedSwarmCadence, .high)

        // 压缩：逻辑档位为标准
        view.config = makeConfig(.compacting)
        view.petState.pose = .compact
        XCTAssertEqual(view.resolvedSwarmCadence, .standard)

        // Swarm 龙舟：常规巡航低功耗档，进场转场高档
        view.swarmState.boat.isVisible = true
        view.swarmState.boat.transitionPhase = .cruising
        XCTAssertEqual(view.resolvedSwarmCadence, .lowPower)
        view.swarmState.boat.transitionPhase = .entering
        XCTAssertEqual(view.resolvedSwarmCadence, .high)
        view.swarmState.boat.isVisible = false

        // 切换为后台失焦窗口后，非交互状态统一降为 lowPower
        panel.isPassiveComposer = true
        view.config = makeConfig(.streaming)
        view.petState.pose = .run
        XCTAssertEqual(view.resolvedSwarmCadence, .lowPower)
    }

    func testQuietHoldAndSleepLoopDistinguishActiveFromIdle() {
        let panel = FloatingCompanionPanel(contentRect: CGRect(x: 0, y: 0, width: 300, height: 100))
        defer { panel.close() }
        let view = PetRoofCALayerView(frame: panel.frame)
        panel.contentView = view
        panel.isPassiveComposer = false

        // 活跃循环与睡姿区分，允许无输入或后台时停表
        for (activity, pose) in [(LiveActivityState.thinking, ComposerStatusBarPetPose.walk),
                                 (.streaming, .run),
                                 (.tool, .paw),
                                 (.compacting, .compact)] {
            view.config = makeConfig(activity)
            view.petState.pose = pose
            XCTAssertFalse(view.petState.isQuietSleepOrIdleLoop)
            XCTAssertTrue(view.petState.canHoldPassiveQuietLoop)
        }

        // 后台允许静置时，跳跃或投篮仍禁止停表
        view.petState.isJumpingGap = true
        XCTAssertFalse(view.petState.canHoldPassiveQuietLoop)
        view.petState.isJumpingGap = false
        _ = view.petState.triggerThreePointShot(companion: .basketballChick, barWidth: 300)
        XCTAssertNotNil(view.petState.activeShot)
        XCTAssertFalse(view.petState.canHoldPassiveQuietLoop)
        view.petState.activeShot = nil
        view.petState.pose = .sit
        view.petState.activeCompanion = .husky

        // 待机睡眠（含 Zzz 飘字与眨眼周期翻转）：保持 lowPower 不抖动切档
        view.petState = ComposerStatusBarPetState(initialX: 100)
        view.config = makeConfig(.idle)
        view.petState.pose = .sleep
        view.petState.isBlinking = true
        view.petState.floaters = [
            ComposerStatusBarPetFloater(kind: .zzz, x: 100, y: 16, vx: 4, vy: 11, life: 1.0, maxLife: 1.5)
        ]
        XCTAssertTrue(view.petState.isQuietSleepOrIdleLoop)
        XCTAssertEqual(view.resolvedSwarmCadence, .lowPower)
    }
}

extension OverlayRoofCadenceTests {
    func testBackgroundRenderingStopsAndInteractionCanResume() async throws {
        let panel = FloatingCompanionPanel(contentRect: CGRect(x: 80, y: 80, width: 300, height: 100))
        let view = PetRoofCALayerView(frame: panel.frame)
        panel.contentView = view
        defer {
            view.stopTimer()
            panel.close()
        }
        let config = makeConfig(.streaming)
        view.config = config
        view.petState.pose = .run
        panel.orderFrontRegardless()
        try await waitForPanelVisibility(panel)
        XCTAssertTrue(view.isEffectivelyVisible)
        OverlayRestPolicy.watchForInput()
        OverlayRestPolicy.resume()
        view.updateTimerAndRenderIfNeeded()
        let timer = try XCTUnwrap(view.ambientTimer)
        XCTAssertEqual(timer.timeInterval, 1.0 / 12, accuracy: 0.001)
        panel.isPassiveComposer = true
        XCTAssertTrue(view.holdQuietLoopIfNeeded(config))
        XCTAssertFalse(timer.isValid)
        XCTAssertNil(view.displayLink)
        XCTAssertNil(view.ambientTimer)
        view.applyConfig(makeConfig(.thinking))
        XCTAssertNil(view.ambientTimer)
        XCTAssertNil(view.displayLink)
        view.isDraggingPet = true
        view.updateTimerAndRenderIfNeeded()
        XCTAssertNotNil(view.displayLink)
        XCTAssertFalse(view.holdQuietLoopIfNeeded(config))
        view.isHidden = true
        XCTAssertNil(view.displayLink)
        XCTAssertNil(view.ambientTimer)
        view.isHidden = false
        XCTAssertNotNil(view.displayLink)
        panel.orderOut(nil)
        view.updateTimerAndRenderIfNeeded()
        XCTAssertNil(view.displayLink)
        XCTAssertNil(view.ambientTimer)
    }

    func testSessionAndScreenBlockersMustBothClear() async {
        let motion = OverlayMotion.shared
        let stage = CornerPetPanelController(preferences: CornerPetPreferences(), fixedHostWindowID: nil)
        defer {
            motion.set(.lock, false)
            motion.set(.screen, false)
            stage.tearDown()
        }
        let view = stage.stageView
        OverlayPerformance.shared.corners.add(view)
        view.ambientTimer = OverlayRestPolicy.ambientTimer(for: view) { _ in XCTFail("锁屏后仍在刷新") }
        motion.set(.lock, true)
        XCTAssertNil(view.ambientTimer)
        XCTAssertNil(view.displayLink)
        motion.set(.screen, true)
        motion.set(.screen, false)
        XCTAssertTrue(motion.suspended)
        XCTAssertFalse(view.canRenderFrames)
        motion.set(.lock, false)
        XCTAssertFalse(motion.suspended)
    }

    func testAutoSleepUsesOneDeadline() async {
        var engine = CornerPetRigEngine()
        XCTAssertEqual(engine.remainingTimeToSleep(threshold: 180), 180)
        engine.advanceQuietTime(165)
        XCTAssertEqual(engine.remainingTimeToSleep(threshold: 180), 15)
        engine.setSleeping(true)
        XCTAssertNil(engine.remainingTimeToSleep(threshold: 180))
    }
}

extension OverlayRoofCadenceTests {
    func testCruisingBoatDoesNotRearmForRecurringDrumsOrBlockedSeats() async {
        let panel = FloatingCompanionPanel(contentRect: CGRect(x: 80, y: 80, width: 780, height: 492))
        let view = PetRoofCALayerView(frame: panel.frame)
        panel.contentView = view
        defer { panel.close() }
        let config = makeConfig(.streaming)
        view.config = config
        view.swarmState.boat.isVisible = true
        view.swarmState.boat.transitionPhase = .cruising
        view.swarmState.boat.drumWaves = [SwarmDrumWave()]
        view.swarmState.boat.shakeTimer = 0.45
        view.hoveredSwarmMemberName = "leader"
        XCTAssertTrue(view.isSteadyLoop)
        XCTAssertEqual(view.resolvedSwarmCadence, .lowPower)
        panel.isPassiveComposer = true
        XCTAssertTrue(view.holdQuietLoopIfNeeded(config))
        XCTAssertNil(view.ambientTimer)
        XCTAssertNil(view.displayLink)
        panel.isPassiveComposer = false
        view.swarmState.boat.isJumpingGap = true
        XCTAssertFalse(view.isSteadyLoop)
        XCTAssertEqual(view.resolvedSwarmCadence, .high)
    }
}

extension OverlayRoofCadenceTests {
    func testWorkingForegroundTelemetryKeepsActiveIntervalWithoutInput() {
        for active in [OverlayViewModel.activePollIntervalNs, CodexCompanionCoordinator.activePollIntervalNs] {
            let interval = OverlayRestPolicy.telemetryInterval(
                working: true, foreground: true, active: active, idle: OverlayViewModel.pollIntervalNs
            )
            XCTAssertEqual(interval, active)
        }
    }
}
