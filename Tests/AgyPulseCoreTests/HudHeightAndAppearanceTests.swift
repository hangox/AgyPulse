import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// 展开大面板自由高度调节、包络扩展与右键深浅色外观文案单元测试
final class HudHeightAndAppearanceTests: XCTestCase {
    func testHudHeightPreferencesClampFormatStoreAndBackwardCompatibility() throws {
        let suiteName = "com.agypulse.hudheight.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = DropletPreferencesStore(userDefaults: defaults)
        XCTAssertEqual(store.load().hudHeight, 492.0, accuracy: 0.001)
        XCTAssertEqual(DropletDisplayPreferences.clampHudHeight(100), 360.0, accuracy: 0.001)
        XCTAssertEqual(DropletDisplayPreferences.clampHudHeight(1500), 960.0, accuracy: 0.001)
        XCTAssertEqual(DropletDisplayPreferences.clampHudHeight(.nan), 492.0, accuracy: 0.001)
        XCTAssertEqual(DropletDisplayPreferences.formatHudHeight(720.4), "720 pt")

        var prefs = DropletDisplayPreferences.defaultPreferences
        prefs.hudHeight = 760
        store.save(prefs)
        XCTAssertEqual(store.load().hudHeight, 760.0, accuracy: 0.001)

        // 验证缺少 hudHeight 字段的历史 JSON 可向后兼容解码并安全回退默认值
        let legacyJSON = """
        {"contrastMode":"auto","contextCapMode":"practical500k","showSpeedUnit":true,\
        "outerHairlineWidth":1.0,"glassIntensity":"clear","ringGlowStyle":"soft"}
        """
        let legacyData = try XCTUnwrap(legacyJSON.data(using: .utf8))
        let decodedLegacy = try JSONDecoder().decode(DropletDisplayPreferences.self, from: legacyData)
        XCTAssertEqual(decodedLegacy.hudHeight, 492.0, accuracy: 0.001)
    }

    func testHudHeightEnvelopeAndEdgeDragCalculation() {
        let stretchedHud = DockAnchorCalculator.scaledHudSize(for: 1.0, baseHeight: 720)
        XCTAssertEqual(stretchedHud, CGSize(width: 380, height: 720))

        let stretchedEnv = DockAnchorCalculator.panelEnvelopeSize(forHudScale: 1.0, hudHeight: 720)
        XCTAssertGreaterThan(stretchedEnv.height, DockAnchorCalculator.defaultPanelEnvelopeSize.height)
        XCTAssertEqual(
            DockAnchorCalculator.panelEnvelopeSize(forHudScale: 1.0, hudHeight: 492),
            DockAnchorCalculator.defaultPanelEnvelopeSize
        )

        // 向上展开（topLeft）：鼠标上移 +120pt 应在 1.0 倍率下拉长至 612pt
        let topGrow = DockAnchorCalculator.hudHeightAfterEdgeDrag(
            startHeight: 492,
            screenDeltaY: 120,
            hudScale: 1.0,
            expandDirection: .topLeft
        )
        XCTAssertEqual(topGrow, 612, accuracy: 0.001)

        // 向下展开（bottomRight）+ 0.8 缩放：鼠标下移 -80pt，逻辑高度增加 100pt -> 592pt
        let bottomGrowScaled = DockAnchorCalculator.hudHeightAfterEdgeDrag(
            startHeight: 492,
            screenDeltaY: -80,
            hudScale: 0.8,
            expandDirection: .bottomRight
        )
        XCTAssertEqual(bottomGrowScaled, 592, accuracy: 0.001)

        // 屏幕可用高度保护：0.8 倍率下屏幕最多给 560pt -> 逻辑上限为 700pt
        let cappedByScreen = DockAnchorCalculator.hudHeightAfterEdgeDrag(
            startHeight: 492,
            screenDeltaY: 450,
            hudScale: 0.8,
            expandDirection: .topRight,
            maxAvailableScaledHeight: 560
        )
        XCTAssertEqual(cappedByScreen, 700, accuracy: 0.001)

        // 上下限硬夹紧
        XCTAssertEqual(
            DockAnchorCalculator.hudHeightAfterEdgeDrag(
                startHeight: 492,
                screenDeltaY: 900,
                hudScale: 1.0,
                expandDirection: .topLeft
            ),
            960,
            accuracy: 0.001
        )
        XCTAssertEqual(
            DockAnchorCalculator.hudHeightAfterEdgeDrag(
                startHeight: 492,
                screenDeltaY: -400,
                hudScale: 1.0,
                expandDirection: .topLeft
            ),
            360,
            accuracy: 0.001
        )
    }

    func testContrastModeAppearanceTitlesForContextMenu() {
        XCTAssertEqual(DropletContrastMode.auto.shortAppearanceTitle, "自动")
        XCTAssertEqual(DropletContrastMode.lightBackdrop.shortAppearanceTitle, "浅色")
        XCTAssertEqual(DropletContrastMode.darkBackdrop.shortAppearanceTitle, "深色")

        for mode in DropletContrastMode.allCases {
            XCTAssertFalse(mode.shortAppearanceTitle.isEmpty)
            XCTAssertFalse(mode.contextMenuItemTitle.isEmpty)
        }
    }

    func testSessionSwitchAnimationStyleDefaultCodecAndBackwardCompatibility() throws {
        XCTAssertEqual(
            SessionSwitchAnimationStyle.allCases,
            [.none, .dialSnap, .liquidRipple, .refractSweep]
        )
        XCTAssertEqual(DropletDisplayPreferences.defaultPreferences.sessionSwitchAnimationStyle, .refractSweep)
        XCTAssertEqual(SessionSwitchAnimationStyle.none.displayTitle, "关闭（静默切换）")
        XCTAssertEqual(SessionSwitchAnimationStyle.dialSnap.displayTitle, "精密拨盘")
        XCTAssertEqual(SessionSwitchAnimationStyle.liquidRipple.displayTitle, "液滴涟漪")
        XCTAssertEqual(SessionSwitchAnimationStyle.refractSweep.displayTitle, "折射掠光")

        let suiteName = "com.agypulse.switchanim.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = DropletPreferencesStore(userDefaults: defaults)

        for style in SessionSwitchAnimationStyle.allCases {
            XCTAssertFalse(style.shortTitle.isEmpty)
            var prefs = DropletDisplayPreferences.defaultPreferences
            prefs.sessionSwitchAnimationStyle = style
            store.save(prefs)
            XCTAssertEqual(store.load().sessionSwitchAnimationStyle, style)
        }

        let legacyJSON = """
        {"contrastMode":"auto","contextCapMode":"practical500k","showSpeedUnit":true,\
        "outerHairlineWidth":1.0,"glassIntensity":"clear","ringGlowStyle":"soft"}
        """
        let legacyData = try XCTUnwrap(legacyJSON.data(using: .utf8))
        let decodedLegacy = try JSONDecoder().decode(DropletDisplayPreferences.self, from: legacyData)
        XCTAssertEqual(decodedLegacy.sessionSwitchAnimationStyle, .refractSweep)
    }
}
