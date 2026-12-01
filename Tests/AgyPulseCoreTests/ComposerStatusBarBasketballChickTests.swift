import Foundation
import XCTest
@testable import AgyPulseCore

/// 第 11 只官方内置宠「中分篮球鸡（Hoop Chick）」双语零 CJK、独立小篮球物理、指尖转球、3 连击连招与投篮庆祝单测
final class ComposerStatusBarBasketballChickTests: XCTestCase {
    func testBasketballChickMetadataEnglishNoCJKAndCornTreat() {
        XCTAssertEqual(ComposerStatusBarPetCompanion.allCases.count, 12)
        XCTAssertEqual(ComposerStatusBarPetCompanion.enabledCases.count, 11)
        let chick = ComposerStatusBarPetCompanion.basketballChick
        XCTAssertTrue(chick.isBasketballChick)
        XCTAssertEqual(chick.defaultGaitProfile, .dribbleBounce)
        XCTAssertEqual(chick.defaultTreatEmoji, "🌽")
        XCTAssertEqual(chick.nativeEmojiGlyph, "🐔")

        L10n.withLanguage(.zhHans) {
            XCTAssertEqual(chick.displayTitle, "中分篮球鸡")
            XCTAssertEqual(chick.shortTitle, "篮球鸡")
            XCTAssertEqual(chick.subtitle, "篮球练习鸡 · 运球转球")
            XCTAssertEqual(chick.defaultTreatLabel, "玉米粒")
        }

        L10n.withLanguage(.english) {
            XCTAssertEqual(chick.displayTitle, "Hoop Chick")
            assertNoCJK(chick.displayTitle)
            assertNoCJK(chick.shortTitle)
            assertNoCJK(chick.subtitle)
            assertNoCJK(chick.defaultTreatLabel)
        }

        var state = ComposerStatusBarPetState(initialX: 200)
        _ = state.triggerFeedTreat(companion: .basketballChick, barWidth: 640, splitGap: nil)
        XCTAssertEqual(state.activeTreat?.customEmoji, "🌽")
        XCTAssertNotNil(state.speechBubble)
    }

    func testDribblePhysicsSpeedScalingSplitGapLeapAndHairSwing() {
        var state = ComposerStatusBarPetState(initialX: 160)
        var maxBallY = 0.0
        var sawRipple = false
        var maxHairSwing = 0.0

        for _ in 0..<70 {
            state.step(makeInput(dt: 0.02, activity: .streaming, tps: 110))
            maxBallY = max(maxBallY, state.basketballY)
            if !state.ripples.isEmpty { sawRipple = true }
            maxHairSwing = max(maxHairSwing, abs(state.partHairSwingAngle))
        }
        XCTAssertEqual(state.gaitProfile, .dribbleBounce)
        XCTAssertGreaterThan(maxBallY, 5.0)
        XCTAssertTrue(sawRipple)
        XCTAssertGreaterThan(maxHairSwing, 0.01)

        // 遭遇裂口时抱球腾空飞跃
        var jumpState = ComposerStatusBarPetState(initialX: 270)
        jumpState.direction = 1
        let gap = ComposerStatusBarSplitGap(gapMinXInBar: 290, gapMaxXInBar: 340)
        for _ in 0..<25 {
            jumpState.step(makeInput(dt: 0.02, activity: .streaming, tps: 90, splitGap: gap))
        }
        XCTAssertTrue(jumpState.isJumpingGap || jumpState.x > 340)
        XCTAssertGreaterThan(jumpState.basketballY, 3.0)
    }

    func testToolCompactingSleepAndDragHugBasketball() {
        // 1. tool 态单指转球冒音符
        var toolState = ComposerStatusBarPetState(initialX: 220)
        for _ in 0..<30 {
            toolState.step(makeInput(dt: 0.02, activity: .tool, tps: 0))
        }
        XCTAssertGreaterThan(toolState.basketballY, 15.0)
        XCTAssertGreaterThan(toolState.basketballSpinAngle, 1.0)
        XCTAssertTrue(toolState.floaters.contains { $0.kind == .note })

        // 2. compacting 态护球防抢断 + 冒汗珠
        var compactState = ComposerStatusBarPetState(initialX: 220)
        for _ in 0..<55 {
            compactState.step(makeInput(dt: 0.02, activity: .compacting, tps: 0))
        }
        XCTAssertEqual(compactState.pose, .compact)
        XCTAssertEqual(compactState.basketballY, 4.6, accuracy: 0.01)
        XCTAssertTrue(compactState.floaters.contains { $0.kind == .sweat })

        // 3. sleep 抱球打盹
        var sleepState = ComposerStatusBarPetState(initialX: 220)
        for _ in 0..<1050 {
            sleepState.step(makeInput(dt: 0.02, activity: .idle, tps: 0))
        }
        XCTAssertEqual(sleepState.pose, .sleep)
        XCTAssertEqual(sleepState.basketballY, 4.0, accuracy: 0.01)

        // 4. 拖拽抱球不撒手
        sleepState.beginOrUpdateDrag(x: 240, yOffset: 16, barWidth: 640)
        sleepState.step(makeInput(dt: 0.02, activity: .idle, tps: 0))
        XCTAssertEqual(sleepState.pose, .dragged)
        XCTAssertEqual(sleepState.basketballY, 4.6, accuracy: 0.01)
    }

    func testSpinBasketballCommandThreeTapComboCelebrationAndPetJsonDecoding() throws {
        // 1. 右键命令触发 1.5s 指尖转球
        var spinState = ComposerStatusBarPetState(initialX: 220)
        XCTAssertEqual(spinState.triggerSpinBasketball(companion: .basketballChick), .petHead)
        XCTAssertEqual(spinState.fingerSpinTimer, 1.5, accuracy: 0.001)
        spinState.step(makeInput(dt: 0.02, activity: .idle, tps: 0))
        XCTAssertGreaterThan(spinState.basketballY, 15.0)

        // 2. 单击触发指尖转球，3 连击触发「运球晃人→干拔跳投进筐」彩蛋
        var tapState = ComposerStatusBarPetState(initialX: 220)
        let ctx = ComposerStatusBarPetTapContext(companion: .basketballChick, activityState: .streaming, streamTps: 80)
        XCTAssertEqual(tapState.triggerTapInteraction(context: ctx), .petHead)
        XCTAssertGreaterThan(tapState.fingerSpinTimer, 1.0)
        XCTAssertEqual(tapState.triggerTapInteraction(context: ctx), .petHead)
        XCTAssertEqual(tapState.triggerTapInteraction(context: ctx), .comboCheer)
        XCTAssertEqual(tapState.pose, .shooting)
        XCTAssertNotNil(tapState.activeShot)
        for _ in 0..<50 {
            tapState.step(makeInput(dt: 0.02, activity: .streaming, tps: 80))
        }
        XCTAssertTrue(tapState.floaters.contains { $0.kind == .note })

        // 3. 完成庆祝升级为完整投篮绝杀与零 CJK 英文台词
        var celebState = ComposerStatusBarPetState(initialX: 220)
        for _ in 0..<150 {
            celebState.step(makeInput(dt: 0.02, activity: .tool, tps: 0))
        }
        L10n.withLanguage(.english) {
            celebState.step(makeInput(dt: 0.02, activity: .idle, tps: 0))
            XCTAssertEqual(celebState.pose, .shooting)
            XCTAssertNotNil(celebState.activeShot)
            assertNoCJK(celebState.activeShot?.swishBubbleText ?? "")
            for _ in 0..<50 {
                celebState.step(makeInput(dt: 0.02, activity: .idle, tps: 0))
            }
            assertNoCJK(celebState.speechBubble?.text ?? "")
        }

        // 4. pet.json 支持 dribbleBounce 解码与向后兼容
        let chickJSON = Data("{\"id\":\"hoop_custom\",\"name\":\"Baller\",\"behavior\":{\"gaitProfile\":\"dribbleBounce\"}}".utf8)
        let decoded = try JSONDecoder().decode(CustomPetDefinition.self, from: chickJSON)
        XCTAssertEqual(decoded.behavior.gaitProfile, .dribbleBounce)
    }

    private func assertNoCJK(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let hasCJK = text.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value)
        }
        XCTAssertFalse(hasCJK, "English output must not contain CJK: \(text)", file: file, line: line)
    }

    private func makeInput(
        dt: Double,
        activity: LiveActivityState,
        tps: Double,
        splitGap: ComposerStatusBarSplitGap? = nil
    ) -> ComposerStatusBarPetStepInput {
        ComposerStatusBarPetStepInput(
            dt: dt,
            barWidth: 640,
            activityState: activity,
            streamTps: tps,
            splitGap: splitGap,
            isCriticalContext: false,
            reduceMotion: false,
            sessionSwitchToken: 1,
            conversationId: "conv-chick",
            celebrationStyle: .tieredCeremony,
            customPet: nil,
            companion: .basketballChick
        )
    }
}
