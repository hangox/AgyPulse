import Foundation
import XCTest
@testable import AgyPulseCore

/// 第二波「西方丧尸 × 中国僵尸」双足步态、贴符定身与再点揭符、摇铃唤醒、专属庆祝及 gaitProfile 兼容单测
final class ComposerStatusBarBipedalZombieTests: XCTestCase {
    func testBuiltInZombieCompanionsMetadataAndTreats() {
        XCTAssertEqual(ComposerStatusBarPetCompanion.enabledCases.count, 11)
        XCTAssertTrue(ComposerStatusBarPetCompanion.westernZombie.isBipedalZombie)
        XCTAssertTrue(ComposerStatusBarPetCompanion.chineseZombie.isBipedalZombie)
        XCTAssertEqual(ComposerStatusBarPetCompanion.westernZombie.defaultGaitProfile, .zombieShuffle)
        XCTAssertEqual(ComposerStatusBarPetCompanion.chineseZombie.defaultGaitProfile, .jiangshiHop)
        XCTAssertEqual(ComposerStatusBarPetCompanion.westernZombie.defaultTreatEmoji, "🧠")
        XCTAssertEqual(ComposerStatusBarPetCompanion.chineseZombie.defaultTreatEmoji, "🍡")

        var zombie = ComposerStatusBarPetState(initialX: 200)
        _ = zombie.triggerFeedTreat(companion: .westernZombie, barWidth: 640, splitGap: nil)
        XCTAssertEqual(zombie.activeTreat?.customEmoji, "🧠")

        var jiangshi = ComposerStatusBarPetState(initialX: 200)
        _ = jiangshi.triggerFeedTreat(companion: .chineseZombie, barWidth: 640, splitGap: nil)
        XCTAssertEqual(jiangshi.activeTreat?.customEmoji, "🍡")
    }

    func testZombieShuffleAndJiangshiHopWithTalismanFlutter() {
        var zombie = ComposerStatusBarPetState(initialX: 160)
        for _ in 0..<45 {
            zombie.step(makeInput(dt: 0.02, activity: .thinking, tps: 0, companion: .westernZombie))
        }
        XCTAssertEqual(zombie.gaitProfile, .zombieShuffle)
        XCTAssertEqual(zombie.pose, .walk)
        XCTAssertGreaterThan(zombie.x, 165)

        let tapCtx = ComposerStatusBarPetTapContext(companion: .westernZombie, activityState: .thinking)
        _ = zombie.triggerTapInteraction(context: tapCtx)
        XCTAssertGreaterThan(zombie.lostBandageTimer, 1.0)
        XCTAssertNotNil(zombie.speechBubble)

        var jiangshi = ComposerStatusBarPetState(initialX: 180)
        var observedAirborne = false
        var observedDust = false
        var maxFlutter = 0.0
        for _ in 0..<60 {
            jiangshi.step(makeInput(dt: 0.02, activity: .streaming, tps: 90, companion: .chineseZombie))
            if jiangshi.y > 1.0 { observedAirborne = true }
            if !jiangshi.landingDust.isEmpty { observedDust = true }
            maxFlutter = max(maxFlutter, abs(jiangshi.talismanFlutterAngle))
        }
        XCTAssertEqual(jiangshi.gaitProfile, .jiangshiHop)
        XCTAssertTrue(observedAirborne)
        XCTAssertTrue(observedDust)
        XCTAssertGreaterThan(maxFlutter, 0.01)
    }

    func testChineseZombieTalismanFreezeUnsealExpireAndRingBell() {
        var jiangshi = ComposerStatusBarPetState(initialX: 220)
        let ctx = ComposerStatusBarPetTapContext(companion: .chineseZombie, activityState: .streaming, streamTps: 60)

        // 1. 首次单击按紧黄符：触发 1.5s 定身且原地不动
        XCTAssertEqual(jiangshi.triggerTapInteraction(context: ctx), .petHead)
        XCTAssertEqual(jiangshi.pose, .frozen)
        XCTAssertEqual(jiangshi.talismanFreezeTimer, 1.5, accuracy: 0.001)
        let frozenX = jiangshi.x
        for _ in 0..<20 {
            jiangshi.step(makeInput(dt: 0.02, activity: .streaming, tps: 80, companion: .chineseZombie))
        }
        XCTAssertEqual(jiangshi.pose, .frozen)
        XCTAssertEqual(jiangshi.x, frozenX, accuracy: 0.001)
        XCTAssertEqual(jiangshi.y, 0, accuracy: 0.001)

        // 2. 定身期间再点一下：揭符满血蹦起恢复
        XCTAssertEqual(jiangshi.triggerTapInteraction(context: ctx), .comboCheer)
        XCTAssertEqual(jiangshi.talismanFreezeTimer, 0, accuracy: 0.001)
        XCTAssertEqual(jiangshi.pose, .falling)
        XCTAssertLessThan(jiangshi.vy, 0)

        // 3. 再次定身并自然等满 1.55 秒到期自动解封
        jiangshi.pose = .sit
        jiangshi.y = 0
        XCTAssertEqual(jiangshi.triggerTapInteraction(context: ctx), .petHead)
        XCTAssertEqual(jiangshi.pose, .frozen)
        for _ in 0..<85 {
            jiangshi.step(makeInput(dt: 0.02, activity: .idle, tps: 0, companion: .chineseZombie))
        }
        XCTAssertNotEqual(jiangshi.pose, .frozen)
        XCTAssertEqual(jiangshi.talismanFreezeTimer, 0, accuracy: 0.001)

        // 4. 摇铃叫醒可立即唤醒睡眠或定身并激起波纹
        jiangshi.pose = .sleep
        _ = jiangshi.triggerRingBellWake(companion: .chineseZombie)
        XCTAssertNotEqual(jiangshi.pose, .sleep)
        XCTAssertFalse(jiangshi.ripples.isEmpty)
        XCTAssertNotNil(jiangshi.speechBubble)
    }

    func testZombieCelebrationsAndCustomPetGaitProfileDecoding() throws {
        // 1. 中国僵尸重度庆祝触发黄符高跳飞起并回位
        var jiangshi = ComposerStatusBarPetState(initialX: 220)
        for _ in 0..<155 {
            jiangshi.step(makeInput(dt: 0.02, activity: .tool, tps: 0, companion: .chineseZombie))
        }
        jiangshi.step(makeInput(dt: 0.02, activity: .idle, tps: 0, companion: .chineseZombie))
        XCTAssertEqual(jiangshi.pose, .celebrate)
        XCTAssertEqual(jiangshi.celebrationTier, .heavy)

        var sawDetachedTalisman = false
        for _ in 0..<45 {
            jiangshi.step(makeInput(dt: 0.02, activity: .idle, tps: 0, companion: .chineseZombie))
            if jiangshi.talismanDetachedOffsetY > 0.5 { sawDetachedTalisman = true }
        }
        XCTAssertTrue(sawDetachedTalisman)

        // 2. 西方丧尸轻度庆祝也有对应歪头比耶台词
        var zombie = ComposerStatusBarPetState(initialX: 220)
        for _ in 0..<150 {
            zombie.step(makeInput(dt: 0.02, activity: .streaming, tps: 60, companion: .westernZombie))
        }
        zombie.step(makeInput(dt: 0.02, activity: .idle, tps: 0, companion: .westernZombie))
        XCTAssertEqual(zombie.pose, .celebrate)
        XCTAssertNotNil(zombie.speechBubble)

        // 3. pet.json 的 behavior.gaitProfile 与 supportsTalismanFreeze 兼容性解码
        let legacyJSON = Data("{\"id\":\"old_cat\",\"name\":\"老橘猫\"}".utf8)
        let decodedLegacy = try JSONDecoder().decode(CustomPetDefinition.self, from: legacyJSON)
        XCTAssertEqual(decodedLegacy.behavior.gaitProfile, .quadruped)
        XCTAssertFalse(decodedLegacy.behavior.supportsTalismanFreeze)

        let unknownGaitJSON = Data("{\"id\":\"u_pet\",\"name\":\"奇行\",\"behavior\":{\"gaitProfile\":\"moonwalk\"}}".utf8)
        let decodedUnknown = try JSONDecoder().decode(CustomPetDefinition.self, from: unknownGaitJSON)
        XCTAssertEqual(decodedUnknown.behavior.gaitProfile, .quadruped)

        let jiangshiJSON = Data(
            "{\"id\":\"taoist\",\"name\":\"小道士\",\"behavior\":{\"gaitProfile\":\"jiangshiHop\",\"supportsTalismanFreeze\":true}}"
                .utf8
        )
        let decodedJiangshi = try JSONDecoder().decode(CustomPetDefinition.self, from: jiangshiJSON)
        XCTAssertEqual(decodedJiangshi.behavior.gaitProfile, .jiangshiHop)
        XCTAssertTrue(decodedJiangshi.behavior.supportsTalismanFreeze)
    }

    private func makeInput(
        dt: Double,
        activity: LiveActivityState,
        tps: Double,
        companion: ComposerStatusBarPetCompanion
    ) -> ComposerStatusBarPetStepInput {
        ComposerStatusBarPetStepInput(
            dt: dt,
            barWidth: 640,
            activityState: activity,
            streamTps: tps,
            splitGap: nil,
            isCriticalContext: false,
            reduceMotion: false,
            sessionSwitchToken: 1,
            conversationId: "conv-z",
            celebrationStyle: .tieredCeremony,
            customPet: nil,
            companion: companion
        )
    }
}
