import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// 圣诞中西双雪橇（西方圣诞老人拉雪橇 × 中国鳌拜拉雪橇）模型往返、宽画布安全半宽、.sleighGlide 物理步态与牵引模式持久化单测
final class ComposerStatusBarChristmasSleighTests: XCTestCase {
    func testSleighCompanionsMetadataAndBilingualNoCJK() {
        XCTAssertEqual(ComposerStatusBarPetCompanion.allCases.count, 14)
        XCTAssertEqual(ComposerStatusBarPetCompanion.enabledCases.count, 13)

        let santa = ComposerStatusBarPetCompanion.westernSantaSleigh
        let aobai = ComposerStatusBarPetCompanion.aobaiSleigh
        XCTAssertTrue(santa.isSleigh)
        XCTAssertTrue(aobai.isSleigh)
        XCTAssertFalse(ComposerStatusBarPetCompanion.husky.isSleigh)
        XCTAssertEqual(santa.defaultGaitProfile, .sleighGlide)
        XCTAssertEqual(aobai.defaultGaitProfile, .sleighGlide)
        XCTAssertEqual(santa.defaultTreatEmoji, "🍪")
        XCTAssertEqual(aobai.defaultTreatEmoji, "🍡")

        L10n.withLanguage(.zhHans) {
            XCTAssertEqual(santa.displayTitle, "圣诞老人拉雪橇")
            XCTAssertEqual(aobai.displayTitle, "鳌拜拉雪橇")
            XCTAssertEqual(santa.defaultTreatLabel, "姜饼人")
            XCTAssertEqual(aobai.defaultTreatLabel, "冰糖葫芦")
            XCTAssertEqual(AobaiSleighPullMode.beast.shortTitle, "瑞兽拉车")
            XCTAssertEqual(AobaiSleighPullMode.warrior.shortTitle, "勇士亲拉")
        }

        L10n.withLanguage(.english) {
            assertNoCJK(santa.displayTitle)
            assertNoCJK(santa.shortTitle)
            assertNoCJK(santa.subtitle)
            assertNoCJK(santa.defaultTreatLabel)
            assertNoCJK(aobai.displayTitle)
            assertNoCJK(aobai.shortTitle)
            assertNoCJK(aobai.subtitle)
            assertNoCJK(aobai.defaultTreatLabel)
            for mode in AobaiSleighPullMode.allCases {
                assertNoCJK(mode.shortTitle)
                assertNoCJK(mode.displayTitle)
                assertNoCJK(mode.subtitle)
            }
        }
    }

    func testAobaiPullModePersistenceAndLegacyFallback() throws {
        let suiteName = "com.agypulse.statusbar.sleigh.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = DropletPreferencesStore(userDefaults: defaults)
        XCTAssertEqual(store.load().aobaiSleighPullMode, .beast)

        var prefs = DropletDisplayPreferences.defaultPreferences
        prefs.statusBarPetCompanion = .aobaiSleigh
        prefs.aobaiSleighPullMode = .warrior
        store.save(prefs)
        let reloaded = store.load()
        XCTAssertEqual(reloaded.statusBarPetCompanion, .aobaiSleigh)
        XCTAssertEqual(reloaded.aobaiSleighPullMode, .warrior)

        let legacyJSON = Data("{\"statusBarPetCompanion\":\"aobaiSleigh\"}".utf8)
        defaults.set(legacyJSON, forKey: DropletPreferencesStore.defaultStorageKey)
        XCTAssertEqual(store.load().aobaiSleighPullMode, .beast)

        let unknownModeJSON = Data("{\"aobaiSleighPullMode\":\"dragonRocket\"}".utf8)
        defaults.set(unknownModeJSON, forKey: DropletPreferencesStore.defaultStorageKey)
        XCTAssertEqual(store.load().aobaiSleighPullMode, .beast)

        let sleighCustomJSON = Data("{\"id\":\"elf_sled\",\"name\":\"Elf\",\"behavior\":{\"gaitProfile\":\"sleighGlide\"}}".utf8)
        let decoded = try JSONDecoder().decode(CustomPetDefinition.self, from: sleighCustomJSON)
        XCTAssertEqual(decoded.behavior.gaitProfile, .sleighGlide)
    }

    func testWideCanvasBoundaryClampingAndSplitGapSafety() {
        let barWidth = 600.0
        let half1x = ComposerStatusBarPetBodyCanvas.horizontalSafeHalfWidth(companion: .aobaiSleigh, petScale: 1.0)
        let half15x = ComposerStatusBarPetBodyCanvas.horizontalSafeHalfWidth(companion: .aobaiSleigh, petScale: 1.5)
        let half25x = ComposerStatusBarPetBodyCanvas.horizontalSafeHalfWidth(companion: .aobaiSleigh, petScale: 2.5)
        XCTAssertEqual(half1x, 52.0, accuracy: 0.01)
        XCTAssertEqual(half15x, 78.0, accuracy: 0.01)
        XCTAssertEqual(half25x, 130.0, accuracy: 0.01)

        // 1. 滑行抵达右壁与左壁时严格受宽画布安全半宽夹紧，绝不裁切车头车尾
        var edgeState = ComposerStatusBarPetState(initialX: 590)
        edgeState.direction = 1
        edgeState.step(makeInput(dt: 0.02, barWidth: barWidth, activity: .streaming, tps: 180, companion: .aobaiSleigh))
        XCTAssertLessThanOrEqual(edgeState.x, barWidth - 52.0)

        var leftEdge = ComposerStatusBarPetState(initialX: 8)
        leftEdge.direction = -1
        leftEdge.step(makeInput(dt: 0.02, barWidth: barWidth, activity: .streaming, tps: 180, companion: .westernSantaSleigh))
        XCTAssertGreaterThanOrEqual(leftEdge.x, 52.0)

        // 2. 遭遇 splitGap 时提前起跳并抬头(pitch < 0) -> 俯冲着陆(pitch > 0) -> 落地归零停在安全边距外
        let gap = ComposerStatusBarSplitGap(gapMinXInBar: 276, gapMaxXInBar: 324)
        var jumpState = ComposerStatusBarPetState(initialX: 248)
        jumpState.direction = 1
        var sawUpPitch = false
        var sawDownPitch = false
        var maxJumpY = 0.0
        for _ in 0..<60 {
            let stepIn = makeInput(
                dt: 0.02, barWidth: barWidth, activity: .streaming, tps: 260,
                splitGap: gap, companion: .westernSantaSleigh
            )
            jumpState.step(stepIn)
            if jumpState.isJumpingGap {
                maxJumpY = max(maxJumpY, jumpState.y)
                if jumpState.sleighPitch < -0.05 { sawUpPitch = true }
                if jumpState.sleighPitch > 0.05 { sawDownPitch = true }
            }
        }
        XCTAssertTrue(sawUpPitch)
        XCTAssertTrue(sawDownPitch)
        XCTAssertGreaterThanOrEqual(maxJumpY, 20.0)
        XCTAssertFalse(jumpState.isJumpingGap)
        XCTAssertGreaterThanOrEqual(jumpState.x, Double(gap.gapMaxXInBar) + 26.0)

        // 3. 待机时若裂口在雪橇机身安全半宽内打开，自动弹跳到远离裂口一侧
        var trapState = ComposerStatusBarPetState(initialX: 270)
        trapState.step(makeInput(dt: 0.02, barWidth: barWidth, activity: .idle, tps: 0, splitGap: gap, companion: .aobaiSleigh))
        XCTAssertTrue(trapState.isJumpingGap)
        for _ in 0..<40 {
            trapState.step(makeInput(dt: 0.02, barWidth: barWidth, activity: .idle, tps: 0, splitGap: gap, companion: .aobaiSleigh))
        }
        XCTAssertFalse(trapState.isJumpingGap)
        XCTAssertLessThanOrEqual(trapState.x, Double(gap.gapMinXInBar) - 26.0)
    }

    func testSleighGlideLowAltitudeFlightLanternPhysicsCompactAndSleep() {
        // 1. 低速 streaming (TPS < 240) 贴屋顶滑行不触发低空飞行
        var slowSleigh = ComposerStatusBarPetState(initialX: 160)
        for _ in 0..<40 {
            slowSleigh.step(makeInput(dt: 0.02, activity: .streaming, tps: 140, companion: .westernSantaSleigh))
        }
        XCTAssertEqual(slowSleigh.pose, .run)
        XCTAssertFalse(slowSleigh.isSleighLowFlying)
        XCTAssertLessThan(slowSleigh.y, 1.5)

        // 2. 高速 streaming (TPS ≥ 240) 触发离地 2~4.4pt 低空飞行 + 车头微扬 + 灯笼物理摆动 + 尾迹星尘
        var fastSleigh = ComposerStatusBarPetState(initialX: 160)
        var maxLantern = 0.0
        for _ in 0..<50 {
            fastSleigh.step(makeInput(dt: 0.02, activity: .streaming, tps: 420, companion: .aobaiSleigh, pullMode: .warrior))
            maxLantern = max(maxLantern, abs(fastSleigh.sleighLanternAngle))
        }
        XCTAssertEqual(fastSleigh.pose, .run)
        XCTAssertTrue(fastSleigh.isSleighLowFlying)
        XCTAssertEqual(fastSleigh.aobaiPullMode, .warrior)
        XCTAssertGreaterThanOrEqual(fastSleigh.y, 2.0)
        XCTAssertLessThanOrEqual(fastSleigh.y, 4.6)
        XCTAssertLessThan(fastSleigh.sleighPitch, 0)
        XCTAssertGreaterThan(maxLantern, 0.15)
        XCTAssertFalse(fastSleigh.celebrationParticles.isEmpty)

        // 3. 压缩急刹：贴地 y == 0，车头微扬，灯笼惯性前甩
        for _ in 0..<30 {
            fastSleigh.step(makeInput(dt: 0.02, activity: .compacting, tps: 0, companion: .aobaiSleigh, pullMode: .warrior))
        }
        XCTAssertEqual(fastSleigh.pose, .compact)
        XCTAssertEqual(fastSleigh.y, 0, accuracy: 0.001)
        XCTAssertFalse(fastSleigh.isSleighLowFlying)
        XCTAssertLessThan(fastSleigh.sleighPitch, -0.02)
        XCTAssertGreaterThan(fastSleigh.sleighLanternAngle, 0.15)

        // 4. 哄睡打盹归零俯仰与低飞
        fastSleigh.triggerNapNow()
        XCTAssertEqual(fastSleigh.pose, .sleep)
        XCTAssertEqual(fastSleigh.y, 0, accuracy: 0.001)
        XCTAssertEqual(fastSleigh.sleighPitch, 0, accuracy: 0.001)
        XCTAssertNotNil(fastSleigh.speechBubble)
    }

    func testSleighInteractionsTreatsAndHolidayCelebrationBursts() {
        // 1. 圣诞老人单击气泡、姜饼人投喂与重档圣诞彩盒/拐杖糖庆祝（不翻车）
        var santa = ComposerStatusBarPetState(initialX: 220)
        let santaCtx = ComposerStatusBarPetTapContext(companion: .westernSantaSleigh, activityState: .idle)
        XCTAssertEqual(santa.triggerTapInteraction(context: santaCtx), .petHead)
        XCTAssertEqual(santa.speechBubble?.text, "Ho Ho Ho!")
        XCTAssertGreaterThan(santa.petHitRectInBar(roofHeight: 46).width, 80)

        _ = santa.triggerFeedTreat(companion: .westernSantaSleigh, barWidth: 640, splitGap: nil)
        XCTAssertEqual(santa.activeTreat?.customEmoji, "🍪")

        santa.startCelebration(tier: .heavy, style: .tieredCeremony, reduceMotion: false)
        XCTAssertEqual(santa.pose, .celebrate)
        XCTAssertTrue(santa.celebrationParticles.contains { $0.kind == .giftBox || $0.kind == .candyCane || $0.kind == .snowflake })
        for _ in 0..<30 {
            santa.step(makeInput(dt: 0.02, activity: .idle, tps: 0, companion: .westernSantaSleigh))
            XCTAssertEqual(santa.flipAngle, 0, accuracy: 0.0001)
        }

        // 2. 鳌拜单击气泡（含瑞兽/勇士切换）、冰糖葫芦投喂与重档金元宝/小红包庆祝
        var aobai = ComposerStatusBarPetState(initialX: 220)
        let beastCtx = ComposerStatusBarPetTapContext(companion: .aobaiSleigh, activityState: .idle, aobaiPullMode: .beast)
        XCTAssertEqual(aobai.triggerTapInteraction(context: beastCtx), .petHead)
        XCTAssertEqual(aobai.speechBubble?.text, "我全都要！")

        L10n.withLanguage(.english) {
            let warriorCtx = ComposerStatusBarPetTapContext(companion: .aobaiSleigh, activityState: .streaming, aobaiPullMode: .warrior)
            _ = aobai.triggerTapInteraction(context: warriorCtx)
            assertNoCJK(aobai.speechBubble?.text ?? "")
        }

        _ = aobai.triggerFeedTreat(companion: .aobaiSleigh, barWidth: 640, splitGap: nil)
        XCTAssertEqual(aobai.activeTreat?.customEmoji, "🍡")

        aobai.startCelebration(tier: .heavy, style: .tieredCeremony, reduceMotion: false)
        XCTAssertTrue(aobai.celebrationParticles.contains { $0.kind == .goldIngot || $0.kind == .redPacket })
    }

    private func assertNoCJK(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let hasCJK = text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
        XCTAssertFalse(hasCJK, "English output must not contain CJK: \(text)", file: file, line: line)
    }

    private func makeInput(
        dt: Double,
        barWidth: Double = 640,
        activity: LiveActivityState,
        tps: Double,
        splitGap: ComposerStatusBarSplitGap? = nil,
        companion: ComposerStatusBarPetCompanion,
        pullMode: AobaiSleighPullMode = .beast
    ) -> ComposerStatusBarPetStepInput {
        ComposerStatusBarPetStepInput(
            dt: dt,
            barWidth: barWidth,
            activityState: activity,
            streamTps: tps,
            splitGap: splitGap,
            isCriticalContext: false,
            reduceMotion: false,
            sessionSwitchToken: 1,
            conversationId: "conv-sleigh",
            celebrationStyle: .tieredCeremony,
            customPet: nil,
            companion: companion,
            petScale: 1.0,
            aobaiPullMode: pullMode
        )
    }
}
