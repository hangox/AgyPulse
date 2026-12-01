import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// 屋顶萌宠方案 B 完整交互单测（摸头/叫醒/3连击/悬停撸毛/喂小零食/拎后颈裂口避让落地/状态气泡/今日计数）
final class ComposerStatusBarPetInteractionTests: XCTestCase {
    func testTapWakeUpFromSleepAndThreeTapBackflip() {
        var state = ComposerStatusBarPetState(initialX: 220)
        state.pose = .sleep
        state.idleTimer = 25.0

        let ctx = ComposerStatusBarPetTapContext(
            companion: .husky,
            activityState: .streaming,
            streamTps: 96,
            isCriticalContext: false
        )
        let wakeEvent = state.triggerTapInteraction(context: ctx)
        XCTAssertEqual(wakeEvent, .petHead)
        XCTAssertEqual(state.pose, .falling)
        XCTAssertFalse(state.floaters.filter { $0.kind == .bang }.isEmpty)
        XCTAssertNotNil(state.speechBubble)

        state.pose = .sit
        state.y = 0
        XCTAssertEqual(state.triggerTapInteraction(context: ctx), .petHead)
        XCTAssertEqual(state.triggerTapInteraction(context: ctx), .comboCheer)
        XCTAssertEqual(state.pose, .backflip)
        XCTAssertGreaterThanOrEqual(state.floaters.filter { $0.kind == .heart }.count, 3)

        // 模拟 1 秒内完成一整圈翻转并落地
        for _ in 0..<60 {
            state.step(ComposerStatusBarPetStepInput(dt: 1.0 / 60.0, barWidth: 640, activityState: .idle, streamTps: 0))
        }
        XCTAssertNotEqual(state.pose, .backflip)
        XCTAssertEqual(state.y, 0, accuracy: 0.001)
        XCTAssertEqual(state.flipAngle, 0, accuracy: 0.001)
    }

    func testHoverLookAndLeftRightStrokeReaction() {
        var state = ComposerStatusBarPetState(initialX: 200)
        state.direction = 1

        // 鼠标停在宠物左侧，宠物转头向左张望
        XCTAssertFalse(state.updateHoverStroke(localX: 168, isInsidePet: false, dx: -1, dt: 0.016))
        XCTAssertEqual(state.direction, -1)
        XCTAssertGreaterThan(state.hoverLookTimer, 0)

        // 左右抚摸累计位移超过 26pt 触发冒心与计数回调，且进入冷却节流
        let stroked = state.updateHoverStroke(localX: 200, isInsidePet: true, dx: 28, dt: 0.016)
        XCTAssertTrue(stroked)
        XCTAssertFalse(state.updateHoverStroke(localX: 200, isInsidePet: true, dx: 30, dt: 0.016))
        XCTAssertFalse(state.floaters.filter { $0.kind == .heart }.isEmpty)
    }

    func testFeedTreatDropChaseEatAndBackflip() {
        var dogState = ComposerStatusBarPetState(initialX: 180)
        let gap = ComposerStatusBarSplitGap(gapMinXInBar: 295, gapMaxXInBar: 345)
        let dogEvent = dogState.triggerFeedTreat(companion: .corgi, barWidth: 640, splitGap: gap)
        XCTAssertEqual(dogEvent, .feedTreat)
        XCTAssertEqual(dogState.activeTreat?.kind, .bone)

        var catState = ComposerStatusBarPetState(initialX: 280)
        _ = catState.triggerFeedTreat(companion: .orangeCat, barWidth: 640, splitGap: gap)
        let fish = catState.activeTreat
        XCTAssertEqual(fish?.kind, .fish)
        if let fish {
            // 投喂位置必须自动避开裂口
            XCTAssertTrue(fish.x < Double(gap.gapMinXInBar) - 7.0 || fish.x > Double(gap.gapMaxXInBar) + 7.0)
        }

        // 步进至小跑靠近并吃完小零食
        for _ in 0..<150 {
            dogState.step(ComposerStatusBarPetStepInput(dt: 1.0 / 60.0, barWidth: 640, activityState: .idle, streamTps: 0))
        }
        XCTAssertNil(dogState.activeTreat)
        XCTAssertEqual(dogState.y, 0, accuracy: 0.001)
    }

    func testDragAndSplitGapSafeLanding() {
        var state = ComposerStatusBarPetState(initialX: 180)
        let gap = ComposerStatusBarSplitGap(gapMinXInBar: 295, gapMaxXInBar: 345)

        state.beginOrUpdateDrag(x: 318, yOffset: 18, barWidth: 640)
        XCTAssertEqual(state.pose, .dragged)
        XCTAssertEqual(state.y, 18, accuracy: 0.001)
        XCTAssertGreaterThan(abs(state.dragSwing), 0.1)

        // 在裂口正上方松手，应锁定左或右安全玻璃翼落点并在落地时稳稳着陆
        state.endDrag(barWidth: 640, splitGap: gap)
        XCTAssertEqual(state.pose, .falling)
        XCTAssertNotNil(state.safeFallTargetX)

        for _ in 0..<80 {
            state.step(ComposerStatusBarPetStepInput(
                dt: 1.0 / 60.0, barWidth: 640, activityState: .idle, streamTps: 0, splitGap: gap
            ))
        }
        XCTAssertEqual(state.y, 0, accuracy: 0.001)
        XCTAssertTrue(state.x < Double(gap.gapMinXInBar) || state.x > Double(gap.gapMaxXInBar))
    }

    func testContextualSpeechBubblesAndDailyStatsStore() throws {
        var state = ComposerStatusBarPetState(initialX: 200)
        let fastCtx = ComposerStatusBarPetTapContext(companion: .husky, activityState: .streaming, streamTps: 110, isCriticalContext: false)
        state.triggerTapInteraction(context: fastCtx)
        let fastText = try XCTUnwrap(state.speechBubble?.text)
        XCTAssertFalse(fastText.isEmpty)

        state.tapComboCount = 0
        state.tapComboResetTimer = 0
        let criticalCtx = ComposerStatusBarPetTapContext(
            companion: .husky, activityState: .streaming, streamTps: 60, isCriticalContext: true
        )
        state.triggerTapInteraction(context: criticalCtx)
        let criticalText = try XCTUnwrap(state.speechBubble?.text)
        XCTAssertNotEqual(fastText, criticalText)

        let suite = "com.agypulse.pet.stats.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = ComposerStatusBarPetStatsStore(userDefaults: defaults)
        let day1 = Date(timeIntervalSince1970: 1_760_000_000)
        let day2 = day1.addingTimeInterval(86_400)

        XCTAssertEqual(store.load(now: day1).totalInteractions, 0)
        _ = store.recordPet(now: day1)
        let afterTreat = store.recordTreat(now: day1)
        XCTAssertEqual(afterTreat.petCount, 1)
        XCTAssertEqual(afterTreat.treatCount, 1)
        XCTAssertEqual(afterTreat.totalInteractions, 2)

        // 跨日自动清零
        let nextDayStats = store.load(now: day2)
        XCTAssertEqual(nextDayStats.totalInteractions, 0)
        XCTAssertEqual(nextDayStats.petCount, 0)
        XCTAssertEqual(nextDayStats.treatCount, 0)
    }
}
