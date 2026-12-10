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

        XCTAssertTrue(state.isDrawerBouncing)
        XCTAssertFalse(state.isJumpingGap)
        XCTAssertEqual(state.pose, .jump)
        XCTAssertGreaterThan(state.drawerBounceOffsetY, 0)
        XCTAssertEqual(state.totalElevationY, state.y + state.drawerBounceOffsetY, accuracy: 0.001)
        XCTAssertTrue(state.floaters.contains { $0.kind == .heart })
        XCTAssertGreaterThan(state.happyTimer, 0)
        XCTAssertEqual(state.preferredCadence, .high)

        let roofHeight = Double(ComposerStatusBarLayoutCalculator.petRoofHeight(forScale: 1.0))
        var maxElevation = 0.0
        for _ in 0..<30 {
            state.step(makeInput(dt: 1.0 / 60.0))
            maxElevation = max(maxElevation, state.drawerBounceOffsetY)
            XCTAssertEqual(state.x, 160, accuracy: 0.001)
        }

        XCTAssertGreaterThanOrEqual(maxElevation, 16.0)
        XCTAssertLessThanOrEqual(maxElevation, 19.0)
        XCTAssertLessThanOrEqual(maxElevation + 32.0, roofHeight)
        XCTAssertFalse(state.isDrawerBouncing)
        XCTAssertEqual(state.drawerBounceOffsetY, 0, accuracy: 0.001)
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

        XCTAssertTrue(state.isDrawerBouncing)
        XCTAssertEqual(state.idleTimer, 0)
        XCTAssertEqual(state.stretchTimer, 0)
        XCTAssertFalse(state.floaters.contains { $0.kind == .zzz })
        XCTAssertTrue(state.floaters.contains { $0.kind == .bang })
        XCTAssertEqual(state.pose, .jump)

        for _ in 0..<32 {
            state.step(makeInput(dt: 1.0 / 60.0))
        }

        XCTAssertFalse(state.isDrawerBouncing)
        XCTAssertEqual(state.drawerBounceOffsetY, 0, accuracy: 0.001)
        XCTAssertEqual(state.y, 0, accuracy: 0.001)
        XCTAssertEqual(state.pose, .sit)
    }

    func testDrawerCollapseTriggersLighterHopWithoutHeart() {
        var state = ComposerStatusBarPetState(initialX: 180)
        state.pose = .sit

        state.triggerDrawerBounce(isExpanding: false)

        XCTAssertTrue(state.isDrawerBouncing)
        XCTAssertEqual(state.pose, .jump)
        XCTAssertEqual(state.happyTimer, 0)
        XCTAssertFalse(state.floaters.contains { $0.kind == .heart })

        var maxElevation = 0.0
        for _ in 0..<24 {
            state.step(makeInput(dt: 1.0 / 60.0))
            maxElevation = max(maxElevation, state.drawerBounceOffsetY)
        }

        XCTAssertGreaterThanOrEqual(maxElevation, 9.5)
        XCTAssertLessThanOrEqual(maxElevation, 11.5)
        XCTAssertFalse(state.isDrawerBouncing)
        XCTAssertEqual(state.drawerBounceOffsetY, 0, accuracy: 0.001)
        XCTAssertEqual(state.y, 0, accuracy: 0.001)
        XCTAssertEqual(state.pose, .sit)
    }

    func testRapidDrawerToggleMidAirKeepsContinuousElevationAndLandsCleanly() {
        var state = ComposerStatusBarPetState(initialX: 200)
        state.triggerDrawerBounce(isExpanding: true)

        for _ in 0..<10 {
            state.step(makeInput(dt: 1.0 / 60.0))
        }
        let liftBeforeCollapse = state.drawerBounceOffsetY
        XCTAssertGreaterThan(liftBeforeCollapse, 6.0)

        state.triggerDrawerBounce(isExpanding: false)
        XCTAssertEqual(state.x, 200, accuracy: 0.001)
        XCTAssertGreaterThan(state.drawerBounceOffsetY, 0.5)
        XCTAssertLessThan(abs(state.drawerBounceOffsetY - min(10.5 * 0.65, liftBeforeCollapse)), 2.5)

        for _ in 0..<30 {
            state.step(makeInput(dt: 1.0 / 60.0))
        }

        XCTAssertFalse(state.isDrawerBouncing)
        XCTAssertEqual(state.x, 200, accuracy: 0.001)
        XCTAssertEqual(state.drawerBounceOffsetY, 0, accuracy: 0.001)
        XCTAssertEqual(state.y, 0, accuracy: 0.001)
    }

    func testDrawerBounceDuringBasketballShotLiftsWholeStageWithoutInterruptingShot() {
        var state = ComposerStatusBarPetState(initialX: 160)
        state.direction = 1
        _ = state.triggerThreePointShot(companion: .basketballChick, barWidth: 640, splitGap: nil)
        XCTAssertEqual(state.pose, .shooting)
        XCTAssertNotNil(state.activeShot)

        // 前进 0.44s 到投篮刚出手离手空中阶段
        for _ in 0..<22 {
            state.step(makeInput(dt: 0.02, activity: .idle, companion: .basketballChick))
        }
        XCTAssertEqual(state.pose, .shooting)
        XCTAssertGreaterThanOrEqual(state.activeShot?.elapsed ?? 0, 0.42)

        let baselineHitY = state.petHitRectInBar(roofHeight: 82.0, petScale: 1.0).minY
        state.triggerDrawerBounce(isExpanding: true)
        XCTAssertTrue(state.isDrawerBouncing)
        XCTAssertEqual(state.pose, .shooting)
        XCTAssertNotNil(state.activeShot)

        var maxStageBounce = 0.0
        var sawElevatedHitRect = false
        var sawSwish = false
        for _ in 0..<90 {
            state.step(makeInput(dt: 0.02, activity: .idle, companion: .basketballChick))
            maxStageBounce = max(maxStageBounce, state.drawerBounceOffsetY)
            if state.drawerBounceOffsetY > 8.0 {
                let hitMinY = state.petHitRectInBar(roofHeight: 82.0, petScale: 1.0).minY
                if hitMinY < baselineHitY - 4.0 {
                    sawElevatedHitRect = true
                }
            }
            if state.activeShot?.swishTriggered == true {
                sawSwish = true
            }
        }

        XCTAssertGreaterThanOrEqual(maxStageBounce, 16.0)
        XCTAssertLessThanOrEqual(maxStageBounce, 19.0)
        XCTAssertTrue(sawElevatedHitRect)
        XCTAssertTrue(sawSwish)
        XCTAssertFalse(state.isDrawerBouncing)
        XCTAssertNil(state.activeShot)
    }

    func testDrawerBounceAppliesWholeStageToOtherInteractiveAndTreatStates() {
        for blockedPose in [
            ComposerStatusBarPetPose.backflip,
            .frozen,
            .falling,
            .celebrate,
        ] {
            var special = ComposerStatusBarPetState(initialX: 160)
            special.pose = blockedPose
            special.y = 4.0
            special.celebrationTimer = blockedPose == .celebrate ? 1.0 : 0
            special.triggerDrawerBounce(isExpanding: true)
            XCTAssertEqual(special.pose, blockedPose)
            XCTAssertTrue(special.isDrawerBouncing)
            XCTAssertGreaterThan(special.drawerBounceOffsetY, 0)
        }

        var treating = ComposerStatusBarPetState(initialX: 160)
        treating.activeTreat = ComposerStatusBarPetTreat(kind: .bone, x: 190, y: 0, landed: true)
        treating.triggerDrawerBounce(isExpanding: true)
        XCTAssertTrue(treating.isDrawerBouncing)
        XCTAssertNotNil(treating.activeTreat)

        var gapJumping = ComposerStatusBarPetState(initialX: 140)
        gapJumping.isJumpingGap = true
        gapJumping.jumpStartX = 140
        gapJumping.jumpTargetX = 240
        gapJumping.pose = .jump
        gapJumping.triggerDrawerBounce(isExpanding: false)
        XCTAssertTrue(gapJumping.isDrawerBouncing)
        XCTAssertEqual(gapJumping.jumpStartX, 140)
        XCTAssertEqual(gapJumping.jumpTargetX, 240)

        var dragged = ComposerStatusBarPetState(initialX: 160)
        dragged.pose = .dragged
        dragged.triggerDrawerBounce(isExpanding: true)
        XCTAssertFalse(dragged.isDrawerBouncing)
        XCTAssertEqual(dragged.drawerBounceOffsetY, 0)

        var reduced = ComposerStatusBarPetState(initialX: 160)
        reduced.triggerDrawerBounce(isExpanding: true, reduceMotion: true)
        XCTAssertFalse(reduced.isDrawerBouncing)
        XCTAssertEqual(reduced.drawerBounceOffsetY, 0)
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
        XCTAssertFalse(chick.isDrawerBouncing)
        XCTAssertEqual(chick.drawerBounceOffsetY, 0, accuracy: 0.001)
        XCTAssertEqual(chick.y, 0, accuracy: 0.001)

        var sleigh = ComposerStatusBarPetState(initialX: 240)
        sleigh.activeCompanion = .westernSantaSleigh
        sleigh.gaitProfile = .sleighGlide
        sleigh.triggerDrawerBounce(isExpanding: true)

        XCTAssertLessThan(sleigh.sleighLanternVelocity, 0)
        XCTAssertFalse(sleigh.ripples.isEmpty)

        var sleighMaxLift = 0.0
        for _ in 0..<36 {
            sleigh.step(makeInput(dt: 1.0 / 60.0, companion: .westernSantaSleigh))
            sleighMaxLift = max(sleighMaxLift, sleigh.drawerBounceOffsetY)
        }
        XCTAssertGreaterThanOrEqual(sleighMaxLift, 17.5)
        XCTAssertLessThanOrEqual(sleighMaxLift, 20.0)
        XCTAssertFalse(sleigh.isDrawerBouncing)
        XCTAssertEqual(sleigh.drawerBounceOffsetY, 0, accuracy: 0.001)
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
