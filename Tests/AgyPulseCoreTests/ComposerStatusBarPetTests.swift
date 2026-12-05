import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// 输入框顶部状态条 3D Emoji 屋顶萌宠偏好、顶部出血区几何与物理状态机单测
final class ComposerStatusBarPetTests: XCTestCase {
    func testPetCompanionDefaultsRoundTripAndLegacyCompatibility() throws {
        XCTAssertEqual(ComposerStatusBarPetCompanion.defaultStyle, .husky)
        XCTAssertEqual(ComposerStatusBarPetRenderStyle.defaultStyle, .emoji3d)
        XCTAssertEqual(DropletDisplayPreferences.defaultPreferences.statusBarPetCompanion, .husky)
        XCTAssertEqual(DropletDisplayPreferences.defaultPreferences.statusBarPetRenderStyle, .emoji3d)
        XCTAssertEqual(ComposerStatusBarPetCompanion.allCases.count, 14)
        XCTAssertEqual(ComposerStatusBarPetCompanion.enabledCases.count, 13)
        XCTAssertEqual(ComposerStatusBarMotionStyle.enabledCases.count, 4)
        XCTAssertEqual(ComposerStatusBarPetRenderStyle.allCases, [.emoji3d])
        XCTAssertEqual(DropletDisplayPreferences.defaultPreferences.lastEnabledStatusBarPetCompanion, .husky)
        XCTAssertEqual(DropletDisplayPreferences.defaultPreferences.lastEnabledStatusBarMotionStyle, .plainLine)
        XCTAssertFalse(ComposerStatusBarPetCompanion.off.isEnabled)
        XCTAssertTrue(ComposerStatusBarPetCompanion.blackCat.isEnabled)
        XCTAssertFalse(ComposerStatusBarPetCompanion.calicoCat.isDog)
        XCTAssertTrue(ComposerStatusBarPetCompanion.husky.isDog)
        XCTAssertTrue(ComposerStatusBarPetCompanion.goldenRetriever.isDog)

        let suiteName = "com.agypulse.statusbar.pet.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = DropletPreferencesStore(userDefaults: defaults)
        XCTAssertEqual(store.load().statusBarPetCompanion, .husky)
        XCTAssertEqual(store.load().statusBarPetRenderStyle, .emoji3d)

        // 验证历史配置中的 pixel / cartoon / nativeEmoji 值均无痛迁移回退为 .emoji3d
        for legacyStyle in ["pixel", "cartoon", "nativeEmoji", "unknown"] {
            let legacyStyleJSON = """
            {"statusBarPetRenderStyle":"\(legacyStyle)"}
            """
            defaults.set(Data(legacyStyleJSON.utf8), forKey: DropletPreferencesStore.defaultStorageKey)
            XCTAssertEqual(store.load().statusBarPetRenderStyle, .emoji3d)
        }

        for companion in ComposerStatusBarPetCompanion.allCases {
            var prefs = DropletDisplayPreferences.defaultPreferences
            prefs.statusBarPetCompanion = companion
            store.save(prefs)
            XCTAssertEqual(store.load().statusBarPetCompanion, companion)
            XCTAssertFalse(companion.shortTitle.isEmpty)
            XCTAssertFalse(companion.displayTitle.isEmpty)
            XCTAssertFalse(companion.subtitle.isEmpty)
            XCTAssertFalse(companion.nativeEmojiGlyph.isEmpty)
            let metrics = ComposerStatusBarPetBodyMetrics.metrics(for: companion)
            XCTAssertGreaterThan(metrics.bodyLen, 10)
        }

        for renderStyle in ComposerStatusBarPetRenderStyle.allCases {
            var prefs = DropletDisplayPreferences.defaultPreferences
            prefs.statusBarPetRenderStyle = renderStyle
            store.save(prefs)
            XCTAssertEqual(store.load().statusBarPetRenderStyle, renderStyle)
            XCTAssertFalse(renderStyle.shortTitle.isEmpty)
            XCTAssertFalse(renderStyle.displayTitle.isEmpty)
            XCTAssertFalse(renderStyle.subtitle.isEmpty)
        }
    }

    func testLastEnabledMemoryPersistenceAndLegacyFallback() throws {
        let suiteName = "com.agypulse.statusbar.pet.memory.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = DropletPreferencesStore(userDefaults: defaults)
        let legacyJSON = """
        {"contrastMode":"auto","statusBarMotionStyle":"plainLine"}
        """
        defaults.set(Data(legacyJSON.utf8), forKey: DropletPreferencesStore.defaultStorageKey)
        XCTAssertEqual(store.load().statusBarPetCompanion, .husky)
        XCTAssertEqual(store.load().lastEnabledStatusBarPetCompanion, .husky)
        XCTAssertEqual(store.load().lastEnabledStatusBarMotionStyle, .plainLine)
        XCTAssertEqual(store.load().statusBarPetRenderStyle, .emoji3d)

        // 验证历史配置中的 pixel / cartoon / nativeEmoji 值均无痛迁移回退为 .emoji3d
        for legacyStyle in ["pixel", "cartoon", "nativeEmoji", "unknown"] {
            let legacyStyleJSON = """
            {"statusBarPetRenderStyle":"\(legacyStyle)"}
            """
            defaults.set(Data(legacyStyleJSON.utf8), forKey: DropletPreferencesStore.defaultStorageKey)
            XCTAssertEqual(store.load().statusBarPetRenderStyle, .emoji3d)
        }

        // 验证关闭开关时保留上次启用品种与流光记忆，以及历史显式记忆字段持久化往返
        var offWithMemory = DropletDisplayPreferences.defaultPreferences
        offWithMemory.statusBarPetCompanion = .off
        offWithMemory.lastEnabledStatusBarPetCompanion = .corgi
        offWithMemory.statusBarMotionStyle = .off
        offWithMemory.lastEnabledStatusBarMotionStyle = .diffusionReflect
        store.save(offWithMemory)
        let loadedMemory = store.load()
        XCTAssertEqual(loadedMemory.statusBarPetCompanion, .off)
        XCTAssertEqual(loadedMemory.lastEnabledStatusBarPetCompanion, .corgi)
        XCTAssertEqual(loadedMemory.statusBarMotionStyle, .off)
        XCTAssertEqual(loadedMemory.lastEnabledStatusBarMotionStyle, .diffusionReflect)
    }

    func testExtraTopBleedExpandsEnvelopeOnlyWithoutShiftingInteractiveBar() throws {
        let composerFrame = CGRect(x: 100, y: 80, width: 640, height: 60)
        let hostFrame = CGRect(x: 40, y: 40, width: 960, height: 700)

        let baseLayout = try XCTUnwrap(
            ComposerStatusBarLayoutCalculator.solveLayout(
                composerFrameCocoa: composerFrame,
                hostFrameCocoa: hostFrame
            )
        )
        let petLayout = try XCTUnwrap(
            ComposerStatusBarLayoutCalculator.solveLayout(
                composerFrameCocoa: composerFrame,
                hostFrameCocoa: hostFrame,
                extraTopBleed: ComposerStatusBarLayoutCalculator.petRoofExtraBleed
            )
        )

        XCTAssertEqual(baseLayout.barFrameCocoa, petLayout.barFrameCocoa)
        XCTAssertEqual(baseLayout.barRectInPanel, petLayout.barRectInPanel)
        XCTAssertEqual(baseLayout.interactiveRectsInPanel, petLayout.interactiveRectsInPanel)
        XCTAssertEqual(
            petLayout.panelEnvelopeFrame.height - baseLayout.panelEnvelopeFrame.height,
            ComposerStatusBarLayoutCalculator.petRoofExtraBleed,
            accuracy: 0.01
        )
        XCTAssertEqual(petLayout.panelEnvelopeFrame.minY, baseLayout.panelEnvelopeFrame.minY, accuracy: 0.01)
    }

    func testIdleTransitionFromSitToStretchToSleepAndLowPowerCadence() {
        var state = ComposerStatusBarPetState(initialX: 200)
        let sitInput = ComposerStatusBarPetStepInput(dt: 0.05, barWidth: 600, activityState: .idle, streamTps: 0)

        // 1. 0~18s 处于坐姿待机
        for _ in 0..<20 {
            state.step(sitInput)
        }
        XCTAssertEqual(state.pose, .sit)
        XCTAssertEqual(state.y, 0, accuracy: 0.001)
        XCTAssertTrue(state.prefersLowPowerCadence)

        // 2. 越过 18s 先伸懒腰
        for _ in 0..<345 {
            state.step(sitInput)
        }
        XCTAssertEqual(state.pose, .stretch)

        // 3. 伸完懒腰团睡并飘 z
        for _ in 0..<60 {
            state.step(sitInput)
        }
        XCTAssertEqual(state.pose, .sleep)
        XCTAssertFalse(state.floaters.filter { $0.kind == .zzz }.isEmpty)
    }

    func testStreamingSpeedScalesWithTpsAndBeamSyncFollowsPet() {
        var slowState = ComposerStatusBarPetState(initialX: 100)
        var fastState = ComposerStatusBarPetState(initialX: 100)

        for _ in 0..<30 {
            slowState.step(ComposerStatusBarPetStepInput(dt: 1.0 / 60.0, barWidth: 640, activityState: .streaming, streamTps: 18))
            fastState.step(ComposerStatusBarPetStepInput(dt: 1.0 / 60.0, barWidth: 640, activityState: .streaming, streamTps: 110))
        }

        XCTAssertEqual(fastState.pose, .run)
        XCTAssertGreaterThan(fastState.x, slowState.x)
        XCTAssertLessThanOrEqual(fastState.y, 0.6)
        XCTAssertFalse(fastState.footprints.isEmpty)
        XCTAssertEqual(fastState.syncedBeamCenterX(for: .streaming), fastState.x - fastState.direction * 10.0, accuracy: 0.001)
    }

    func testSplitGapHurdleJumpToolRipplesAndReduceMotion() {
        XCTAssertEqual(ComposerStatusBarLayoutCalculator.petRoofExtraBleed, 70, accuracy: 0.01)

        // 调工具产生波纹与节拍亮度联动
        var toolState = ComposerStatusBarPetState(initialX: 180)
        for _ in 0..<25 {
            toolState.step(ComposerStatusBarPetStepInput(dt: 1.0 / 60.0, barWidth: 600, activityState: .tool, streamTps: 0))
        }
        XCTAssertEqual(toolState.pose, .paw)
        XCTAssertFalse(toolState.ripples.isEmpty)
        XCTAssertLessThanOrEqual(toolState.syncedBeamAlphaMultiplier(for: .tool), 1.0)

        // 减弱动态效果：静止右端且零水平位移
        var rmState = ComposerStatusBarPetState(initialX: 120)
        rmState.step(
            ComposerStatusBarPetStepInput(
                dt: 0.05, barWidth: 600, activityState: .streaming, streamTps: 90, reduceMotion: true
            )
        )
        let lockedX = rmState.x
        rmState.step(
            ComposerStatusBarPetStepInput(
                dt: 0.05, barWidth: 600, activityState: .streaming, streamTps: 90, reduceMotion: true
            )
        )
        XCTAssertEqual(rmState.x, lockedX, accuracy: 0.001)
        XCTAssertEqual(rmState.y, 0, accuracy: 0.001)
    }

    func testSplitGapBidirectionalHurdleJumpAndIdleEscape() {
        let gap = ComposerStatusBarSplitGap(gapMinXInBar: 276, gapMaxXInBar: 324)

        // 1. 左 -> 右飞越缺口
        var state = ComposerStatusBarPetState(initialX: Double(gap.gapMinXInBar) - 6.0)
        var maxJumpY = 0.0
        for _ in 0..<45 {
            state.step(
                ComposerStatusBarPetStepInput(
                    dt: 1.0 / 60.0, barWidth: 600, activityState: .streaming, streamTps: 64, splitGap: gap
                )
            )
            if state.isJumpingGap { maxJumpY = max(maxJumpY, state.y) }
        }
        XCTAssertGreaterThanOrEqual(maxJumpY, 16.0)
        XCTAssertFalse(state.isJumpingGap)
        XCTAssertGreaterThanOrEqual(state.x, Double(gap.gapMaxXInBar) + 12.0)

        // 2. 右 -> 左反向飞越缺口
        var revState = ComposerStatusBarPetState(initialX: Double(gap.gapMaxXInBar) + 6.0)
        revState.direction = -1
        var revMaxY = 0.0
        for _ in 0..<45 {
            revState.step(
                ComposerStatusBarPetStepInput(
                    dt: 1.0 / 60.0, barWidth: 600, activityState: .thinking, streamTps: 0, splitGap: gap
                )
            )
            if revState.isJumpingGap { revMaxY = max(revMaxY, revState.y) }
        }
        XCTAssertGreaterThanOrEqual(revMaxY, 16.0)
        XCTAssertFalse(revState.isJumpingGap)
        XCTAssertLessThanOrEqual(revState.x, Double(gap.gapMinXInBar) - 12.0)

        // 3. 待机时若裂口刚好在脚下打开，闪现 ! 并跳至较近一翼且落地直接恢复 .sit
        var idleTrap = ComposerStatusBarPetState(initialX: 290)
        idleTrap.step(ComposerStatusBarPetStepInput(dt: 1.0 / 60.0, barWidth: 600, activityState: .idle, streamTps: 0, splitGap: gap))
        XCTAssertTrue(idleTrap.isJumpingGap)
        XCTAssertFalse(idleTrap.floaters.filter { $0.kind == .bang }.isEmpty)
        for _ in 0..<30 {
            idleTrap.step(ComposerStatusBarPetStepInput(dt: 1.0 / 60.0, barWidth: 600, activityState: .idle, streamTps: 0, splitGap: gap))
        }
        XCTAssertFalse(idleTrap.isJumpingGap)
        XCTAssertEqual(idleTrap.pose, .sit)
        XCTAssertLessThanOrEqual(idleTrap.x, Double(gap.gapMinXInBar) - 12.0)
    }
}
