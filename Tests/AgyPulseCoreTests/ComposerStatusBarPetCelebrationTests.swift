import Foundation
import XCTest
@testable import AgyPulseCore

/// 屋顶萌宠任务完成庆祝动作状态机单测（防秒闪、轻重分档、切会话清零、冷却防抖、交互与新任务打断、降级与帧率回落）
final class ComposerStatusBarPetCelebrationTests: XCTestCase {
    func testSkipsShortActivityBelowThreshold() {
        var state = ComposerStatusBarPetState(initialX: 220)
        // 先经过 2.0 秒流式活跃（低于 2.5 秒门槛）
        step(state: &state, seconds: 2.0, activity: .streaming, tps: 60)
        // 切回 idle
        state.step(makeInput(dt: 0.016, activity: .idle))

        XCTAssertNotEqual(state.pose, .celebrate)
        XCTAssertTrue(state.celebrationParticles.isEmpty)
    }

    func testTriggersLightAndHeavyTiersWithParticles() {
        // 1. 轻度完成：3.0s 纯流式且未超过 18s，未经过 tool/compacting
        var lightState = ComposerStatusBarPetState(initialX: 220)
        step(state: &lightState, seconds: 3.0, activity: .streaming, tps: 50)
        lightState.step(makeInput(dt: 0.016, activity: .idle))

        XCTAssertEqual(lightState.pose, .celebrate)
        XCTAssertEqual(lightState.celebrationTier, .light)
        XCTAssertFalse(lightState.celebrationParticles.isEmpty)

        // 2. 重度完成：经历 tool 调用且满足 2.5s 阈值
        var heavyState = ComposerStatusBarPetState(initialX: 220)
        step(state: &heavyState, seconds: 1.5, activity: .streaming, tps: 60)
        step(state: &heavyState, seconds: 1.5, activity: .tool, tps: 0)
        heavyState.step(makeInput(dt: 0.016, activity: .idle))

        XCTAssertEqual(heavyState.pose, .celebrate)
        XCTAssertEqual(heavyState.celebrationTier, .heavy)
        // 空翻期间存在浮空/旋转，约 0.7s 后落地炸出闪星与彩屑粒子
        step(state: &heavyState, seconds: 0.25, activity: .idle, tps: 0)
        XCTAssertGreaterThan(heavyState.y, 0)
        step(state: &heavyState, seconds: 0.55, activity: .idle, tps: 0)
        XCTAssertGreaterThanOrEqual(heavyState.celebrationParticles.count, 5)
        XCTAssertTrue(heavyState.celebrationParticles.contains { $0.kind == .confetti })
    }

    func testSessionSwitchResetsAccumulatorWithoutFalseCelebration() {
        var state = ComposerStatusBarPetState(initialX: 220)
        step(state: &state, seconds: 4.0, activity: .streaming, tps: 80, sessionToken: 1, convId: "conv-a")

        // 切换到新会话且新会话处于 idle，不应误播上一会话的完成庆祝，且直接进入打盹态
        state.step(makeInput(dt: 0.016, activity: .idle, sessionToken: 2, convId: "conv-b"))

        XCTAssertNotEqual(state.pose, .celebrate)
        XCTAssertEqual(state.pose, .sleep)
        XCTAssertEqual(state.activeWorkDuration, 0, accuracy: 0.0001)
    }

    func testCooldownPreventsBackToBackCelebrationUntilExpired() {
        var state = ComposerStatusBarPetState(initialX: 220)
        step(state: &state, seconds: 3.0, activity: .streaming, tps: 70)
        state.step(makeInput(dt: 0.016, activity: .idle))
        XCTAssertEqual(state.pose, .celebrate)

        // 立刻再次活跃 3s 并转 idle，此时仍在 4s 冷却期内，不应再次触发庆祝
        step(state: &state, seconds: 3.0, activity: .streaming, tps: 70)
        state.step(makeInput(dt: 0.016, activity: .idle))
        XCTAssertNotEqual(state.pose, .celebrate)

        // 等待冷却彻底过去，再次跑满 3s 可正常触发
        step(state: &state, seconds: 5.0, activity: .idle, tps: 0)
        step(state: &state, seconds: 3.0, activity: .streaming, tps: 70)
        state.step(makeInput(dt: 0.016, activity: .idle))
        XCTAssertEqual(state.pose, .celebrate)
    }

    func testInterruptedByNewTaskOrMouseInteractionAndRespectsStyles() {
        // 1. 新任务到达立刻打断庆祝
        var interruptByTask = ComposerStatusBarPetState(initialX: 220)
        interruptByTask.startCelebration(tier: .heavy, style: .tieredCeremony, reduceMotion: false)
        XCTAssertEqual(interruptByTask.pose, .celebrate)
        interruptByTask.step(makeInput(dt: 0.016, activity: .thinking))
        XCTAssertNotEqual(interruptByTask.pose, .celebrate)
        XCTAssertEqual(interruptByTask.celebrationTimer, 0, accuracy: 0.0001)

        // 2. 鼠标摸头立刻退出庆祝进入交互态
        var interruptByTap = ComposerStatusBarPetState(initialX: 220)
        interruptByTap.startCelebration(tier: .heavy, style: .joyfulSprint, reduceMotion: false)
        _ = interruptByTap.triggerTapInteraction(
            context: ComposerStatusBarPetTapContext(companion: .husky, activityState: .idle)
        )
        XCTAssertNotEqual(interruptByTap.pose, .celebrate)

        // 3. off 风格不触发庆祝
        var offState = ComposerStatusBarPetState(initialX: 220)
        step(state: &offState, seconds: 4.0, activity: .streaming, tps: 60)
        offState.step(makeInput(dt: 0.016, activity: .idle, style: .off))
        XCTAssertNotEqual(offState.pose, .celebrate)

        // 4. gentleBow 与 joyfulSprint 风格均各自生效
        var bowState = ComposerStatusBarPetState(initialX: 220)
        step(state: &bowState, seconds: 3.0, activity: .streaming, tps: 60)
        bowState.step(makeInput(dt: 0.016, activity: .idle, style: .gentleBow))
        XCTAssertEqual(bowState.pose, .celebrate)
        XCTAssertEqual(bowState.celebrationStyleActive, .gentleBow)
    }

    func testReduceMotionDegradesCleanlyAndRestoresLowPowerCadence() {
        var reducedState = ComposerStatusBarPetState(initialX: 220)
        reducedState.startCelebration(tier: .heavy, style: .tieredCeremony, reduceMotion: true)
        XCTAssertEqual(reducedState.pose, .celebrate)
        XCTAssertTrue(reducedState.celebrationParticles.isEmpty)
        XCTAssertEqual(reducedState.y, 0, accuracy: 0.0001)
        XCTAssertEqual(reducedState.flipAngle, 0, accuracy: 0.0001)

        // 正常高燃重度庆祝期间需锁定 60fps（prefersLowPowerCadence == false）
        var fullState = ComposerStatusBarPetState(initialX: 220)
        fullState.startCelebration(tier: .heavy, style: .tieredCeremony, reduceMotion: false)
        XCTAssertFalse(fullState.prefersLowPowerCadence)

        // 推进 4 秒后，庆祝动作、撒花粒子、气泡与开心反应均收口完毕，重新回到 12fps 节能态
        step(state: &fullState, seconds: 4.5, activity: .idle, tps: 0)
        XCTAssertTrue(fullState.celebrationParticles.isEmpty)
        XCTAssertEqual(fullState.celebrationTimer, 0, accuracy: 0.0001)
        XCTAssertTrue(fullState.prefersLowPowerCadence)
    }

    private func makeInput(
        dt: Double,
        activity: LiveActivityState,
        tps: Double = 0,
        sessionToken: Int = 1,
        convId: String = "conv-1",
        style: ComposerStatusBarPetCelebrationStyle = .tieredCeremony
    ) -> ComposerStatusBarPetStepInput {
        ComposerStatusBarPetStepInput(
            dt: dt,
            barWidth: 640,
            activityState: activity,
            streamTps: tps,
            splitGap: nil,
            isCriticalContext: false,
            reduceMotion: false,
            sessionSwitchToken: sessionToken,
            conversationId: convId,
            celebrationStyle: style,
            customPet: nil
        )
    }

    private func step(
        state: inout ComposerStatusBarPetState,
        seconds: Double,
        activity: LiveActivityState,
        tps: Double,
        sessionToken: Int = 1,
        convId: String = "conv-1"
    ) {
        let frames = Int((seconds / 0.02).rounded())
        for _ in 0..<frames {
            state.step(makeInput(dt: 0.02, activity: activity, tps: tps, sessionToken: sessionToken, convId: convId))
        }
    }
}
