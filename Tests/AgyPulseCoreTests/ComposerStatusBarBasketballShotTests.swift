import Foundation
import XCTest
@testable import AgyPulseCore

/// 中分篮球鸡（Hoop Chick）4 幕投篮动作、迷你篮筐定位与 Swish 物理单测
final class ComposerStatusBarBasketballShotTests: XCTestCase {
    func testHoopTargetingAvoidsEdgesSplitGapTurnsWallAndShrinksNarrowWing() {
        // 1. 靠右墙自动向左转身投篮，且第 0 帧即转身
        var wallState = ComposerStatusBarPetState(initialX: 608)
        wallState.direction = 1
        _ = wallState.triggerThreePointShot(companion: .basketballChick, barWidth: 640, splitGap: nil)
        XCTAssertEqual(wallState.pose, .shooting)
        XCTAssertEqual(wallState.direction, -1)
        let wallShot = wallState.activeShot!
        XCTAssertLessThan(wallShot.hoopX, wallState.x)
        XCTAssertGreaterThanOrEqual(wallShot.hoopX, 28.0)

        // 2. 遭遇 splitGap 时篮筐稳妥避开裂口不落入禁区
        var gapState = ComposerStatusBarPetState(initialX: 255)
        gapState.direction = 1
        let gap = ComposerStatusBarSplitGap(gapMinXInBar: 290, gapMaxXInBar: 340)
        _ = gapState.triggerThreePointShot(companion: .basketballChick, barWidth: 640, splitGap: gap)
        let gapShot = gapState.activeShot!
        XCTAssertTrue(gapShot.hoopX <= 272.0 || gapShot.hoopX >= 358.0)

        // 3. 窄玻璃翼 (< 90pt) 自动缩短投篮距为近距离抛投
        var narrowState = ComposerStatusBarPetState(initialX: 35)
        narrowState.direction = 1
        let narrowGap = ComposerStatusBarSplitGap(gapMinXInBar: 112, gapMaxXInBar: 162)
        _ = narrowState.triggerThreePointShot(companion: .basketballChick, barWidth: 640, splitGap: narrowGap)
        let narrowShot = narrowState.activeShot!
        let dist = abs(narrowShot.hoopX - narrowShot.shooterStartX)
        XCTAssertLessThanOrEqual(dist, 48.0 + 0.01)
        XCTAssertGreaterThanOrEqual(dist, 30.0)
        XCTAssertFalse(narrowShot.isLongRange)
    }

    func testFourActShotTrajectoryPeakClampedSwishRollAndLowPowerReturn() {
        var state = ComposerStatusBarPetState(initialX: 160)
        state.direction = 1
        _ = state.triggerThreePointShot(companion: .basketballChick, barWidth: 640, splitGap: nil)
        XCTAssertEqual(state.pose, .shooting)
        XCTAssertTrue(state.activeShot?.isLongRange == true)
        XCTAssertFalse(state.prefersLowPowerCadence)

        var maxBallY = 0.0
        var maxJumpY = 0.0
        var sawFollowThrough = false
        var sawSwish = false
        var sawSparkle = false
        var sawNote = false
        var sawParticles = false

        for _ in 0..<110 {
            state.step(makeInput(dt: 0.02, activity: .idle, tps: 0))
            maxJumpY = max(maxJumpY, state.y)
            if let shot = state.activeShot {
                maxBallY = max(maxBallY, shot.ballWorldY)
                if shot.isFollowThroughPose { sawFollowThrough = true }
                if shot.swishTriggered { sawSwish = true }
            }
            if state.floaters.contains(where: { $0.kind == .sparkle }) { sawSparkle = true }
            if state.floaters.contains(where: { $0.kind == .note }) { sawNote = true }
            if !state.celebrationParticles.isEmpty { sawParticles = true }
        }

        XCTAssertLessThanOrEqual(maxBallY, 40.0)
        XCTAssertGreaterThan(maxBallY, 20.0)
        XCTAssertGreaterThan(maxJumpY, 4.0)
        XCTAssertTrue(sawFollowThrough)
        XCTAssertTrue(sawSwish)
        XCTAssertTrue(sawSparkle)
        XCTAssertTrue(sawNote)
        XCTAssertTrue(sawParticles)
        XCTAssertNil(state.activeShot)
        XCTAssertNotEqual(state.pose, .shooting)
        XCTAssertEqual(state.y, 0, accuracy: 0.001)

        // 演出消散后继续空闲，确认可恢复 12fps 节能态
        for _ in 0..<150 {
            state.step(makeInput(dt: 0.02, activity: .idle, tps: 0))
        }
        XCTAssertTrue(state.prefersLowPowerCadence)
    }

    func testCelebrationTiersHotHandStreamingResetAndThreeTapUpgrade() {
        // 1. 重任务 vs 轻任务庆祝分流
        var heavyState = ComposerStatusBarPetState(initialX: 180)
        heavyState.step(makeInput(dt: 0.02, activity: .tool, tps: 0))
        heavyState.startCelebration(tier: .heavy, style: .tieredCeremony, reduceMotion: false)
        XCTAssertEqual(heavyState.pose, .shooting)
        XCTAssertEqual(heavyState.activeShot?.isLongRange, true)
        XCTAssertEqual(heavyState.activeShot?.spawnConfettiOnSwish, true)

        var lightState = ComposerStatusBarPetState(initialX: 180)
        lightState.step(makeInput(dt: 0.02, activity: .tool, tps: 0))
        lightState.startCelebration(tier: .light, style: .tieredCeremony, reduceMotion: false)
        XCTAssertEqual(lightState.pose, .shooting)
        XCTAssertEqual(lightState.activeShot?.isLongRange, false)
        XCTAssertEqual(lightState.activeShot?.spawnConfettiOnSwish, false)

        // 2. streaming ~25s 热手跳投 & 退出流式/切换会话立即清零
        var hotState = ComposerStatusBarPetState(initialX: 180)
        for _ in 0..<500 {
            hotState.step(makeInput(dt: 0.02, activity: .streaming, tps: 90, sessionToken: 1, convId: "c1"))
        }
        XCTAssertGreaterThan(hotState.hotHandStreamingTimer, 9.0)
        // 切会话应立即清零计时器
        hotState.step(makeInput(dt: 0.02, activity: .streaming, tps: 90, sessionToken: 2, convId: "c2"))
        XCTAssertEqual(hotState.hotHandStreamingTimer, 0, accuracy: 0.001)

        // 从零连续 streaming 到 25s 触发热手跳投
        for _ in 0..<1300 {
            hotState.step(makeInput(dt: 0.02, activity: .streaming, tps: 90, sessionToken: 2, convId: "c2"))
            if hotState.pose == .shooting { break }
        }
        XCTAssertEqual(hotState.pose, .shooting)

        // 3. 3 连击摸头彩蛋升级为投篮进筐
        var comboState = ComposerStatusBarPetState(initialX: 200)
        let tapCtx = ComposerStatusBarPetTapContext(companion: .basketballChick, activityState: .streaming, streamTps: 60)
        XCTAssertEqual(comboState.triggerTapInteraction(context: tapCtx), .petHead)
        XCTAssertEqual(comboState.triggerTapInteraction(context: tapCtx), .petHead)
        XCTAssertEqual(comboState.triggerTapInteraction(context: tapCtx), .comboCheer)
        XCTAssertEqual(comboState.pose, .shooting)
        XCTAssertNotNil(comboState.activeShot)
    }

    func testInterruptionsReduceMotionFallbackAndEnglishNoCJK() {
        // 拖拽与喂食立即打断投篮
        var dragState = ComposerStatusBarPetState(initialX: 220)
        _ = dragState.triggerThreePointShot(companion: .basketballChick, barWidth: 640)
        XCTAssertNotNil(dragState.activeShot)
        dragState.beginOrUpdateDrag(x: 240, yOffset: 12, barWidth: 640)
        XCTAssertNil(dragState.activeShot)
        XCTAssertEqual(dragState.pose, .dragged)

        // reduceMotion 温和降级不弹筐不抛球，保留英文零 CJK
        L10n.withLanguage(.english) {
            var rmState = ComposerStatusBarPetState(initialX: 200)
            rmState.startCelebration(tier: .heavy, style: .tieredCeremony, reduceMotion: true)
            XCTAssertEqual(rmState.pose, .celebrate)
            XCTAssertNil(rmState.activeShot)
            assertNoCJK(rmState.speechBubble?.text ?? "")

            var enShot = ComposerStatusBarPetState(initialX: 200)
            _ = enShot.triggerThreePointShot(companion: .basketballChick, reduceMotion: false, barWidth: 640)
            assertNoCJK(enShot.activeShot?.swishBubbleText ?? "")
        }
    }

    private func assertNoCJK(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let hasCJK = text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
        XCTAssertFalse(hasCJK, "English output must not contain CJK: \(text)", file: file, line: line)
    }

    private func makeInput(
        dt: Double,
        activity: LiveActivityState,
        tps: Double,
        splitGap: ComposerStatusBarSplitGap? = nil,
        sessionToken: Int = 1,
        convId: String = "conv-shot"
    ) -> ComposerStatusBarPetStepInput {
        ComposerStatusBarPetStepInput(
            dt: dt,
            barWidth: 640,
            activityState: activity,
            streamTps: tps,
            splitGap: splitGap,
            isCriticalContext: false,
            reduceMotion: false,
            sessionSwitchToken: sessionToken,
            conversationId: convId,
            celebrationStyle: .tieredCeremony,
            customPet: nil,
            companion: .basketballChick
        )
    }
}
