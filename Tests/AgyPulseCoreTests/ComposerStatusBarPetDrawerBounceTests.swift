import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// 状态条展开/收起抽屉联动屋顶桌宠原地起跳、惊醒、连续切换、高优防打断与篮球鸡/雪橇适配单测
final class ComposerStatusBarPetDrawerBounceTests: XCTestCase {
    func testDrawerExpandTriggersInPlaceJumpAndLandsWithDust() {
        var state = ComposerStatusBarPetState(initialX: 160)
        state.pose = .sit

        state.triggerDrawerBounce(isExpanding: true)

        XCTAssertTrue(state.isJumpingGap)
        XCTAssertEqual(state.pose, .jump)
        XCTAssertEqual(state.jumpStartX, 160)
        XCTAssertEqual(state.jumpTargetX, 160)
        XCTAssertTrue(state.floaters.contains { $0.kind == .heart })
        XCTAssertGreaterThan(state.happyTimer, 0)
        XCTAssertEqual(state.preferredCadence, .high)

        let roofHeight = Double(ComposerStatusBarLayoutCalculator.petRoofHeight(forScale: 1.0))
        var maxY = 0.0
        for _ in 0..<30 {
            state.step(makeInput(dt: 1.0 / 60.0))
            maxY = max(maxY, state.y)
            XCTAssertEqual(state.x, 160, accuracy: 0.001)
        }

        XCTAssertGreaterThanOrEqual(maxY, 16.0)
        XCTAssertLessThanOrEqual(maxY, 19.0)
        XCTAssertLessThanOrEqual(maxY + 32.0, roofHeight)
        XCTAssertFalse(state.isJumpingGap)
        XCTAssertEqual(state.y, 0, accuracy: 0.001)
        XCTAssertEqual(state.pose, .sit)
        XCTAssertFalse(state.landingDust.isEmpty)
        XCTAssertGreaterThan(state.squashX, 1.05)
        XCTAssertLessThan(state.squashY, 0.95)
    }

    func testDrawerExpandWakesSleepingPetAndClearsZzz() {
        var state = ComposerStatusBarPetState(initialX: 140)
        state.pose = .sleep
        state.idleTimer = ComposerStatusBarPetState.idleToSleepThresholdSec + 5.0
        state.stretchTimer = 0.5
        state.floaters.append(
            ComposerStatusBarPetFloater(kind: .zzz, x: 148, y: 16, vx: 4, vy: 11, life: 1.2, maxLife: 1.2)
        )

        state.triggerDrawerBounce(isExpanding: true)

        XCTAssertEqual(state.idleTimer, 0)
        XCTAssertEqual(state.stretchTimer, 0)
        XCTAssertFalse(state.floaters.contains { $0.kind == .zzz })
        XCTAssertTrue(state.floaters.contains { $0.kind == .bang })
        XCTAssertEqual(state.pose, .jump)

        for _ in 0..<32 {
            state.step(makeInput(dt: 1.0 / 60.0))
        }

        XCTAssertFalse(state.isJumpingGap)
        XCTAssertEqual(state.y, 0, accuracy: 0.001)
        XCTAssertEqual(state.pose, .sit)
    }

    func testDrawerCollapseTriggersLighterHopWithoutHeart() {
        var state = ComposerStatusBarPetState(initialX: 180)
        state.pose = .sit

        state.triggerDrawerBounce(isExpanding: false)

        XCTAssertTrue(state.isJumpingGap)
        XCTAssertEqual(state.pose, .jump)
        XCTAssertEqual(state.happyTimer, 0)
        XCTAssertFalse(state.floaters.contains { $0.kind == .heart })

        var maxY = 0.0
        for _ in 0..<24 {
            state.step(makeInput(dt: 1.0 / 60.0))
            maxY = max(maxY, state.y)
        }

        XCTAssertGreaterThanOrEqual(maxY, 9.5)
        XCTAssertLessThanOrEqual(maxY, 11.5)
        XCTAssertFalse(state.isJumpingGap)
        XCTAssertEqual(state.y, 0, accuracy: 0.001)
        XCTAssertEqual(state.pose, .sit)
    }

    func testRapidDrawerToggleMidAirKeepsContinuousElevationAndLandsCleanly() {
        var state = ComposerStatusBarPetState(initialX: 200)
        state.triggerDrawerBounce(isExpanding: true)

        for _ in 0..<10 {
            state.step(makeInput(dt: 1.0 / 60.0))
        }
        let yBeforeCollapse = state.y
        XCTAssertGreaterThan(yBeforeCollapse, 6.0)

        state.triggerDrawerBounce(isExpanding: false)
        XCTAssertEqual(state.x, 200, accuracy: 0.001)
        XCTAssertGreaterThan(state.y, 0.5)
        XCTAssertLessThan(abs(state.y - min(10.5 * 0.65, yBeforeCollapse)), 2.5)

        for _ in 0..<30 {
            state.step(makeInput(dt: 1.0 / 60.0))
        }

        XCTAssertFalse(state.isJumpingGap)
        XCTAssertEqual(state.x, 200, accuracy: 0.001)
        XCTAssertEqual(state.y, 0, accuracy: 0.001)
    }

    func testDrawerBounceRespectsPriorityInteractionsGapJumpAndReduceMotion() {
        for blockedPose in [
            ComposerStatusBarPetPose.dragged,
            .shooting,
            .backflip,
            .frozen,
            .falling,
        ] {
            var blocked = ComposerStatusBarPetState(initialX: 160)
            blocked.pose = blockedPose
            blocked.y = 4.0
            blocked.triggerDrawerBounce(isExpanding: true)
            XCTAssertEqual(blocked.pose, blockedPose)
            XCTAssertFalse(blocked.isJumpingGap)
        }

        var treating = ComposerStatusBarPetState(initialX: 160)
        treating.activeTreat = ComposerStatusBarPetTreat(kind: .bone, x: 190, y: 0, landed: true)
        treating.triggerDrawerBounce(isExpanding: true)
        XCTAssertFalse(treating.isJumpingGap)

        var gapJumping = ComposerStatusBarPetState(initialX: 140)
        gapJumping.isJumpingGap = true
        gapJumping.jumpStartX = 140
        gapJumping.jumpTargetX = 240
        gapJumping.pose = .jump
        gapJumping.triggerDrawerBounce(isExpanding: false)
        XCTAssertEqual(gapJumping.jumpStartX, 140)
        XCTAssertEqual(gapJumping.jumpTargetX, 240)

        var reduced = ComposerStatusBarPetState(initialX: 160)
        reduced.triggerDrawerBounce(isExpanding: true, reduceMotion: true)
        XCTAssertFalse(reduced.isJumpingGap)
        XCTAssertEqual(reduced.y, 0)
    }

    func testDrawerBounceSupportsBasketballChickHairInertiaAndSleighArc() {
        var chick = ComposerStatusBarPetState(initialX: 180)
        chick.activeCompanion = .basketballChick
        chick.gaitProfile = .dribbleBounce
        chick.triggerDrawerBounce(isExpanding: true)

        var sawHairInertia = false
        for _ in 0..<30 {
            chick.step(makeInput(dt: 1.0 / 60.0, companion: .basketballChick))
            if abs(chick.partHairSwingAngle) > 0.02 {
                sawHairInertia = true
            }
        }
        XCTAssertTrue(sawHairInertia)
        XCTAssertFalse(chick.isJumpingGap)
        XCTAssertEqual(chick.y, 0, accuracy: 0.001)

        var sleigh = ComposerStatusBarPetState(initialX: 240)
        sleigh.activeCompanion = .westernSantaSleigh
        sleigh.gaitProfile = .sleighGlide
        sleigh.triggerDrawerBounce(isExpanding: true)

        XCTAssertLessThan(sleigh.sleighLanternVelocity, 0)
        XCTAssertFalse(sleigh.ripples.isEmpty)

        var sleighMaxY = 0.0
        for _ in 0..<36 {
            sleigh.step(makeInput(dt: 1.0 / 60.0, companion: .westernSantaSleigh))
            sleighMaxY = max(sleighMaxY, sleigh.y)
        }
        XCTAssertGreaterThanOrEqual(sleighMaxY, 17.5)
        XCTAssertLessThanOrEqual(sleighMaxY, 20.0)
        XCTAssertFalse(sleigh.isJumpingGap)
        XCTAssertEqual(sleigh.y, 0, accuracy: 0.001)
    }

    private func makeInput(
        dt: Double,
        activity: LiveActivityState = .idle,
        companion: ComposerStatusBarPetCompanion = .husky
    ) -> ComposerStatusBarPetStepInput {
        ComposerStatusBarPetStepInput(
            dt: dt,
            barWidth: 520,
            activityState: activity,
            streamTps: 0,
            companion: companion
        )
    }
}
