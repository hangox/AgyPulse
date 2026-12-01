import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// 3D 透明水滴偏好持久化、外围发丝环指标评估与背景自动反色亮度算法单元测试
final class DropletAndRingMetricsTests: XCTestCase {
    func testDropletPreferencesDefaultAndStoreRoundTrip() throws {
        let suiteName = "com.agypulse.droplet.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = DropletPreferencesStore(userDefaults: defaults)
        let initial = store.load()
        XCTAssertEqual(initial.contrastMode, .auto)
        XCTAssertEqual(initial.contextCapMode, .practical500k)
        XCTAssertEqual(initial.showSpeedUnit, true)
        XCTAssertEqual(initial.outerHairlineWidth, 1.0, accuracy: 0.0001)
        XCTAssertEqual(initial.glassIntensity, .clear)
        XCTAssertEqual(initial.ringGlowStyle, .soft)
        XCTAssertEqual(initial.showTaskHintPill, true)
        XCTAssertEqual(initial.showDroplet, true)
        XCTAssertEqual(initial.inactivePanelOpacity, 1.0, accuracy: 0.0001)

        let custom = DropletDisplayPreferences(
            contrastMode: .darkBackdrop, contextCapMode: .modelWindow, showSpeedUnit: false,
            outerHairlineWidth: 0.75, glassIntensity: .frosted, ringGlowStyle: .vivid,
            showTaskHintPill: false, showDroplet: false, inactivePanelOpacity: 0.45
        )
        store.save(custom)
        XCTAssertEqual(store.load(), custom)

        // 验证旧版配置 JSON（无新字段）可向后兼容解码并安全回退默认值
        let legacyJSON = """
        {"contrastMode":"lightBackdrop","contextCapMode":"modelWindow","showSpeedUnit":false,"outerHairlineWidth":0.5}
        """
        defaults.set(Data(legacyJSON.utf8), forKey: DropletPreferencesStore.defaultStorageKey)
        let migrated = store.load()
        XCTAssertEqual(migrated.contrastMode, .lightBackdrop)
        XCTAssertEqual(migrated.contextCapMode, .modelWindow)
        XCTAssertEqual(migrated.showSpeedUnit, false)
        XCTAssertEqual(migrated.outerHairlineWidth, 0.5, accuracy: 0.0001)
        XCTAssertEqual(migrated.glassIntensity, .clear)
        XCTAssertEqual(migrated.ringGlowStyle, .soft)
        XCTAssertEqual(migrated.showTaskHintPill, true)
        XCTAssertEqual(migrated.showDroplet, true)
        XCTAssertEqual(migrated.inactivePanelOpacity, 1.0, accuracy: 0.0001)

        XCTAssertEqual(DropletDisplayPreferences.clampRingWidth(0.1), 0.5, accuracy: 0.0001)
        XCTAssertEqual(DropletDisplayPreferences.clampRingWidth(5.0), 2.5, accuracy: 0.0001)
        XCTAssertEqual(DropletDisplayPreferences.clampRingWidth(.nan), 1.0, accuracy: 0.0001)
        XCTAssertEqual(DropletDisplayPreferences.formatRingWidth(0.75), "0.75 pt")
        XCTAssertEqual(DropletDisplayPreferences.formatRingWidth(1.0), "1.0 pt")

        let resetValue = store.resetToDefault()
        XCTAssertEqual(resetValue, .defaultPreferences)
        XCTAssertEqual(store.load(), .defaultPreferences)
    }

    func testMiniDotContextCapResolution() {
        XCTAssertEqual(MiniDotRingEvaluator.contextCapTokens(for: "Gemini 2.5 Pro (High)", mode: .practical500k), 500_000)
        XCTAssertEqual(MiniDotRingEvaluator.contextCapTokens(for: "Gemini 2.5 Pro (High)", mode: .modelWindow), 1_000_000)
        XCTAssertEqual(MiniDotRingEvaluator.contextCapTokens(for: "Orchestrator (Pro)", mode: .modelWindow), 1_000_000)
        XCTAssertEqual(MiniDotRingEvaluator.contextCapTokens(for: "Claude Opus 4 (High)", mode: .modelWindow), 200_000)
    }

    func testMiniDotSeverityAndDisplayTextFormatting() {
        let prefsPure = DropletDisplayPreferences(contextCapMode: .practical500k, showSpeedUnit: false)
        let normalStats = makeStats(
            model: "Gemini 2.5 Pro (High)", steps: 10, contextTokens: 310_000, streamTps: 115.4, activity: .idleWaiting
        )
        let normalDisplay = MiniDotRingEvaluator.evaluate(stats: normalStats, preferences: prefsPure)
        XCTAssertEqual(normalDisplay.contextRatio, 0.62, accuracy: 0.001)
        XCTAssertEqual(normalDisplay.severity, .normal)
        XCTAssertEqual(normalDisplay.primaryText, "115")
        XCTAssertNil(normalDisplay.unitText)
        XCTAssertFalse(normalDisplay.isAnimatedPulse)

        var prefsUnit = DropletDisplayPreferences(contextCapMode: .modelWindow, showSpeedUnit: true)
        let claudeElevated = makeStats(
            model: "Claude Sonnet 4 (Med)", steps: 15, contextTokens: 150_000, streamTps: 8.43,
            activity: LiveActivity(state: .streaming, stepIdx: 15, title: "生成中", elapsedSec: 1.2)
        )
        let elevatedDisplay = MiniDotRingEvaluator.evaluate(stats: claudeElevated, preferences: prefsUnit)
        XCTAssertEqual(elevatedDisplay.contextCapTokens, 200_000)
        XCTAssertEqual(elevatedDisplay.severity, .elevated)
        XCTAssertEqual(elevatedDisplay.primaryText, "8.4")
        XCTAssertEqual(elevatedDisplay.unitText, "t/s")
        XCTAssertTrue(elevatedDisplay.isAnimatedPulse)

        prefsUnit.contextCapMode = .practical500k
        let criticalThinking = makeStats(
            model: "Gemini 2.5 Lite (High)", steps: 22, contextTokens: 460_000, streamTps: 102.0,
            activity: LiveActivity(state: .thinking, stepIdx: 23, title: "思考", elapsedSec: 3.24)
        )
        let criticalDisplay = MiniDotRingEvaluator.evaluate(stats: criticalThinking, preferences: prefsUnit)
        XCTAssertEqual(criticalDisplay.contextRatio, 0.92, accuracy: 0.001)
        XCTAssertEqual(criticalDisplay.severity, .critical)
        XCTAssertEqual(criticalDisplay.primaryText, "102")
        XCTAssertEqual(criticalDisplay.unitText, "t/s")

        let emptyDisplay = MiniDotRingEvaluator.evaluate(stats: .empty(), preferences: prefsPure)
        XCTAssertEqual(emptyDisplay.primaryText, "–")
        XCTAssertNil(emptyDisplay.unitText)
    }

    func testMiniDotCompactingDisplay() {
        let prefsUnit = DropletDisplayPreferences(contextCapMode: .practical500k, showSpeedUnit: true)
        let compactLong = makeStats(
            model: "Gemini 2.5 Lite (High)", steps: 22, contextTokens: 460_000, streamTps: 102.0,
            activity: LiveActivity(state: .compacting, stepIdx: 339, title: "压缩中", elapsedSec: 24.3)
        )
        let compactLongDisplay = MiniDotRingEvaluator.evaluate(stats: compactLong, preferences: prefsUnit)
        XCTAssertEqual(compactLongDisplay.primaryText, "24s")
        XCTAssertEqual(compactLongDisplay.unitText, "压缩")
        XCTAssertEqual(compactLongDisplay.activityState, .compacting)

        let compactShort = makeStats(
            model: "Gemini 2.5 Lite (High)", steps: 22, contextTokens: 460_000, streamTps: 102.0,
            activity: LiveActivity(state: .compacting, stepIdx: 339, title: "压缩中", elapsedSec: 0.4)
        )
        let compactShortDisplay = MiniDotRingEvaluator.evaluate(stats: compactShort, preferences: prefsUnit)
        XCTAssertEqual(compactShortDisplay.primaryText, "压缩")
        XCTAssertNil(compactShortDisplay.unitText)
    }

    func testMiniDotOneShotFallsBackToE2eTps() {
        let prefs = DropletDisplayPreferences(contextCapMode: .practical500k, showSpeedUnit: true)
        let oneShotStats = makeStats(
            model: "Gemini 2.5 Pro (High)", steps: 1, contextTokens: 80_000,
            streamTps: 0, e2eTps: 42.6, activity: .idleWaiting
        )
        let display = MiniDotRingEvaluator.evaluate(stats: oneShotStats, preferences: prefs)
        XCTAssertEqual(display.primaryText, "43")
        XCTAssertEqual(display.unitText, "t/s")
    }

    func testBackdropLuminanceCalculationAndBufferSafety() {
        XCTAssertEqual(BackdropContrastEvaluator.relativeLuminance(red: 0, green: 0, blue: 0), 0.0, accuracy: 0.0001)
        XCTAssertEqual(BackdropContrastEvaluator.relativeLuminance(red: 1, green: 1, blue: 1), 1.0, accuracy: 0.0001)
        XCTAssertEqual(BackdropContrastEvaluator.relativeLuminance(red: 0, green: 1, blue: 0), 0.7152, accuracy: 0.0001)

        let shortBytes: [UInt8] = [10, 20]
        XCTAssertNil(shortBytes.withUnsafeBufferPointer { BackdropContrastEvaluator.averageLuminance(rgba8Bytes: $0) })

        let darkPixels: [UInt8] = [0, 0, 0, 255, 51, 51, 51, 255]
        let avgLum = darkPixels.withUnsafeBufferPointer { BackdropContrastEvaluator.averageLuminance(rgba8Bytes: $0) }
        XCTAssertEqual(avgLum ?? -1, 0.1, accuracy: 0.001)
    }

    func testBackdropContrastHysteresisDeadband() {
        XCTAssertTrue(BackdropContrastEvaluator.resolveDarkBackdrop(
            mode: .auto, sampledLuminance: 0.30, systemIsDark: false, previousIsDark: false
        ))
        XCTAssertFalse(BackdropContrastEvaluator.resolveDarkBackdrop(
            mode: .auto, sampledLuminance: 0.75, systemIsDark: true, previousIsDark: true
        ))
        XCTAssertTrue(BackdropContrastEvaluator.resolveDarkBackdrop(
            mode: .auto, sampledLuminance: 0.50, systemIsDark: false, previousIsDark: true
        ))
        XCTAssertFalse(BackdropContrastEvaluator.resolveDarkBackdrop(
            mode: .auto, sampledLuminance: 0.50, systemIsDark: true, previousIsDark: false
        ))
    }

    func testBackdropContrastModeOverridesAndFallback() {
        XCTAssertTrue(BackdropContrastEvaluator.resolveDarkBackdrop(
            mode: .auto, sampledLuminance: nil, systemIsDark: true, previousIsDark: false
        ))
        XCTAssertTrue(BackdropContrastEvaluator.resolveDarkBackdrop(
            mode: .darkBackdrop, sampledLuminance: 0.99, systemIsDark: false, previousIsDark: false
        ))
        XCTAssertFalse(BackdropContrastEvaluator.resolveDarkBackdrop(
            mode: .lightBackdrop, sampledLuminance: 0.01, systemIsDark: true, previousIsDark: true
        ))
    }

    func testMiniDotSizeAndDropletDangerTokens() {
        XCTAssertEqual(DockAnchorCalculator.miniDotSize, CGSize(width: 42, height: 42))
        XCTAssertEqual(SemanticTokens.dangerSpec.light.hexRGB, "#DC2626")
        XCTAssertEqual(SemanticTokens.dangerSpec.dark.hexRGB, "#E0626E")
        XCTAssertEqual(SemanticTokens.dangerTintSpec.light.alpha, 0.12, accuracy: 0.001)
        XCTAssertEqual(SemanticTokens.dangerTintSpec.dark.alpha, 0.16, accuracy: 0.001)

        XCTAssertEqual(
            DropletVisualTokens.arcColorSpec(severity: .normal, activityState: .idle, isDarkBackdrop: true).hexRGB,
            "#30B87A"
        )
        XCTAssertEqual(
            DropletVisualTokens.arcColorSpec(severity: .elevated, activityState: .tool, isDarkBackdrop: false).hexRGB,
            "#D97706"
        )
        XCTAssertEqual(
            DropletVisualTokens.arcColorSpec(severity: .elevated, activityState: .tool, isDarkBackdrop: true).hexRGB,
            "#D99B26"
        )
        XCTAssertEqual(
            DropletVisualTokens.arcColorSpec(severity: .critical, activityState: .streaming, isDarkBackdrop: true).hexRGB,
            "#E0626E"
        )
        // 思考态与工具态不再覆写外环颜色，纯粹保持上下文容量警戒语义
        XCTAssertEqual(
            DropletVisualTokens.arcColorSpec(severity: .normal, activityState: .thinking, isDarkBackdrop: false).hexRGB,
            "#10B981"
        )
        // 压缩态统一使用专属低眩光青碧色
        XCTAssertEqual(
            DropletVisualTokens.arcColorSpec(severity: .critical, activityState: .compacting, isDarkBackdrop: false).hexRGB,
            "#0891B2"
        )
        XCTAssertEqual(
            DropletVisualTokens.arcColorSpec(severity: .critical, activityState: .compacting, isDarkBackdrop: true).hexRGB,
            "#2DB8C4"
        )
    }
}

/// 展开大面板离开不透明度夹紧、格式化与活跃态解析单元测试
final class DropletOpacityPreferencesTests: XCTestCase {
    func testInactivePanelOpacityClampingFormattingAndResolution() {
        XCTAssertEqual(DropletDisplayPreferences.clampInactivePanelOpacity(0.05), 0.20, accuracy: 0.0001)
        XCTAssertEqual(DropletDisplayPreferences.clampInactivePanelOpacity(1.5), 1.0, accuracy: 0.0001)
        XCTAssertEqual(DropletDisplayPreferences.clampInactivePanelOpacity(.nan), 1.0, accuracy: 0.0001)
        XCTAssertEqual(DropletDisplayPreferences.formatOpacityPercent(0.65), "65%")
        XCTAssertEqual(DropletDisplayPreferences.formatOpacityPercent(1.0), "100%")

        let dimmedPrefs = DropletDisplayPreferences(inactivePanelOpacity: 0.55)
        XCTAssertEqual(dimmedPrefs.resolvedPanelAlpha(isExpanded: false, isPointerActive: false), 1.0, accuracy: 0.0001)
        XCTAssertEqual(dimmedPrefs.resolvedPanelAlpha(isExpanded: true, isPointerActive: false), 0.55, accuracy: 0.0001)
        XCTAssertEqual(dimmedPrefs.resolvedPanelAlpha(isExpanded: true, isPointerActive: true), 1.0, accuracy: 0.0001)
        XCTAssertEqual(dimmedPrefs.resolvedExpandedPanelOpacity(isPointerActive: false), 0.55, accuracy: 0.0001)
        XCTAssertEqual(dimmedPrefs.resolvedExpandedPanelOpacity(isPointerActive: true), 1.0, accuracy: 0.0001)
    }

    func testHudScaleClampingFormattingAndPersistence() throws {
        XCTAssertEqual(DropletDisplayPreferences.defaultPreferences.hudScale, 1.0, accuracy: 0.0001)
        XCTAssertEqual(DropletDisplayPreferences.clampHudScale(0.2), 0.65, accuracy: 0.0001)
        XCTAssertEqual(DropletDisplayPreferences.clampHudScale(2.0), 1.35, accuracy: 0.0001)
        XCTAssertEqual(DropletDisplayPreferences.clampHudScale(.nan), 1.0, accuracy: 0.0001)
        XCTAssertEqual(DropletDisplayPreferences.formatScalePercent(0.85), "85%")
        XCTAssertEqual(DropletDisplayPreferences.formatScalePercent(1.25), "125%")

        let suiteName = "com.agypulse.hudscale.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = DropletPreferencesStore(userDefaults: defaults)
        store.save(DropletDisplayPreferences(hudScale: 1.2))
        XCTAssertEqual(store.load().hudScale, 1.2, accuracy: 0.0001)

        // 旧版配置不含 hudScale 字段时安全回退 1.0
        let legacyJSON = #"{"contrastMode":"auto","contextCapMode":"practical500k"}"#
        defaults.set(Data(legacyJSON.utf8), forKey: DropletPreferencesStore.defaultStorageKey)
        XCTAssertEqual(store.load().hudScale, 1.0, accuracy: 0.0001)
    }

    func testSettingsNavigationStoreAndDisplayCopyGuidelines() throws {
        let suiteName = "com.agypulse.settings.nav.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let navStore = SettingsNavigationStore(userDefaults: defaults)
        XCTAssertEqual(navStore.load(), .droplet)

        for section in SettingsNavigationSection.allCases {
            navStore.save(section)
            XCTAssertEqual(navStore.load(), section)
            XCTAssertFalse(section.displayTitle.isEmpty)
            XCTAssertFalse(section.symbolName.isEmpty)
        }

        defaults.set("invalid_section", forKey: SettingsNavigationStore.defaultStorageKey)
        XCTAssertEqual(navStore.load(), .droplet)

        XCTAssertEqual(AnchorCorner.bottomRight.displayTitle, "右下角")
        XCTAssertEqual(AnchorCorner.bottomLeft.displayTitle, "左下角")
        XCTAssertEqual(AnchorCorner.topRight.displayTitle, "右上角")
        XCTAssertEqual(AnchorCorner.topLeft.displayTitle, "左上角")

        for intensity in LiquidGlassIntensity.allCases {
            XCTAssertFalse(intensity.detailDescription.isEmpty)
            XCTAssertFalse(intensity.detailDescription.contains(".clear"))
            XCTAssertFalse(intensity.detailDescription.contains(".regular"))
        }
    }
}

private extension DropletAndRingMetricsTests {
    func makeStats(
        model: String, steps: Int, contextTokens: Int,
        streamTps: Double, e2eTps: Double? = nil, activity: LiveActivity
    ) -> ConversationStatsSnapshot {
        let effectiveE2e = e2eTps ?? (streamTps * 0.7)
        let summary = ConversationSummaryMetrics(
            stepCount: steps, latestStreamTps: streamTps, latestE2eTps: effectiveE2e, latestTtftSec: 1.4,
            latestContextTokens: contextTokens, latestOutputTokens: 320, avgStreamTps: streamTps, avgE2eTps: effectiveE2e,
            peakStreamTps: streamTps, sumInput: 10_000, sumCached: max(0, contextTokens - 10_000),
            sumOutput: 4_000, sumThink: 1_200, sumCandidate: 2_800, cacheHitRate: 90.0
        )
        return ConversationStatsSnapshot(
            conversationId: "test-conv", exists: true, activeModel: model, modelsUsed: [model],
            liveActivity: activity, steps: [], trendSteps: [], totalSteps: steps, hasMoreSteps: false,
            cappedByMaxLimit: false, appliedLimit: 40, maxStepLimit: 2000,
            stepsFingerprint: "test-conv:\(steps)", summary: summary
        )
    }
}

extension DropletAndRingMetricsTests {
    func testSwitchMotionCurveContinuityAndBoundsAcrossAllStyles() {
        for style in SessionSwitchAnimationStyle.allCases {
            let duration = DropletSwitchMotionCurve.totalDuration(for: style)
            if style == .none {
                XCTAssertEqual(duration, 0.0, accuracy: 0.0001)
                XCTAssertEqual(DropletSwitchMotionCurve.evaluate(style: style, elapsedSec: 0), .identity)
                continue
            }
            XCTAssertGreaterThan(duration, 0.4)
            XCTAssertEqual(DropletSwitchMotionCurve.evaluate(style: style, elapsedSec: -0.01), .identity)
            XCTAssertEqual(DropletSwitchMotionCurve.evaluate(style: style, elapsedSec: duration), .identity)

            // t = 0 严格零跳变，且全程禁止缩放玻璃本体（scale 恒为 1.0）
            let zeroFrame = DropletSwitchMotionCurve.evaluate(style: style, elapsedSec: 0)
            XCTAssertEqual(zeroFrame.scale, 1.0, accuracy: 0.0001)
            XCTAssertEqual(zeroFrame.textOffsetY, 0.0, accuracy: 0.0001)
            XCTAssertEqual(zeroFrame.textOpacity, 1.0, accuracy: 0.0001)

            for t in stride(from: 0.0, to: duration, by: 0.03) {
                let sampled = DropletSwitchMotionCurve.evaluate(style: style, elapsedSec: t)
                XCTAssertEqual(sampled.scale, 1.0, accuracy: 0.0001)
            }
        }

        // 方案 C（默认）：textOpacity 全程 >= 0.80 不闪黑，亮环首尾 0、中段 > 0.8，文字平滑微沉
        XCTAssertEqual(DropletSwitchMotionCurve.evaluate(style: .dialSnap, elapsedSec: 0).dialRingOpacity, 0, accuracy: 0.001)
        XCTAssertGreaterThan(DropletSwitchMotionCurve.evaluate(style: .dialSnap, elapsedSec: 0.14).dialRingOpacity, 0.99)
        let dialMid = DropletSwitchMotionCurve.evaluate(style: .dialSnap, elapsedSec: 0.17)
        XCTAssertGreaterThan(dialMid.textOffsetY, 1.0)
        XCTAssertGreaterThan(dialMid.dialRingOpacity, 0.8)
        for t in stride(from: 0.0, through: 0.47, by: 0.03) {
            let frame = DropletSwitchMotionCurve.evaluate(style: .dialSnap, elapsedSec: t)
            XCTAssertGreaterThanOrEqual(frame.textOpacity, 0.80)
        }

        // 方案 A：rippleScale 单调扩至 ~1.46 且首尾透明度归 0
        let aStart = DropletSwitchMotionCurve.evaluate(style: .liquidRipple, elapsedSec: 0)
        let aMid = DropletSwitchMotionCurve.evaluate(style: .liquidRipple, elapsedSec: 0.10)
        let aLate = DropletSwitchMotionCurve.evaluate(style: .liquidRipple, elapsedSec: 0.50)
        XCTAssertEqual(aStart.rippleOpacity, 0, accuracy: 0.001)
        XCTAssertGreaterThan(aMid.rippleOpacity, 0.8)
        XCTAssertGreaterThan(aLate.rippleScale, aMid.rippleScale)
        XCTAssertGreaterThan(aLate.rippleScale, 1.40)

        // 方案 B：sweepProgress 跨越 [-1.15, 1.15] 且首尾透明度归 0
        let bStart = DropletSwitchMotionCurve.evaluate(style: .refractSweep, elapsedSec: 0)
        let bMid = DropletSwitchMotionCurve.evaluate(style: .refractSweep, elapsedSec: 0.24)
        let bEnd = DropletSwitchMotionCurve.evaluate(style: .refractSweep, elapsedSec: 0.479)
        XCTAssertEqual(bStart.sweepOpacity, 0, accuracy: 0.001)
        XCTAssertGreaterThan(bMid.sweepOpacity, 0.9)
        XCTAssertEqual(bStart.sweepProgress, -1.15, accuracy: 0.01)
        XCTAssertGreaterThan(bEnd.sweepProgress, 1.10)
        XCTAssertLessThan(bEnd.sweepOpacity, 0.02)
    }

    func testSamplePixelSizePreservesWideStatusBarAspectRatio() {
        let droplet = BackdropContrastEvaluator.samplePixelSize(forAspectSize: CGSize(width: 42, height: 42))
        XCTAssertTrue(droplet.width == 8 && droplet.height == 8)
        let wide = BackdropContrastEvaluator.samplePixelSize(forAspectSize: CGSize(width: 760, height: 28))
        XCTAssertTrue(wide.width == 217 && wide.height == 8)
        let extremeWide = BackdropContrastEvaluator.samplePixelSize(forAspectSize: CGSize(width: 5000, height: 10))
        XCTAssertTrue(extremeWide.width == 256 && extremeWide.height == 8)
        let tall = BackdropContrastEvaluator.samplePixelSize(forAspectSize: CGSize(width: 28, height: 280))
        XCTAssertTrue(tall.width == 8 && tall.height == 80)
        let invalid = BackdropContrastEvaluator.samplePixelSize(forAspectSize: .zero)
        XCTAssertTrue(invalid.width == 8 && invalid.height == 8)
    }

    func testSplitBackdropResolutionForMixedLightComposerAndDarkDroplet() {
        let lightHost = AntigravityThemeSnapshot(themeMode: .light, surfaceBackgroundLuminance: 0.96)
        let dropletDark = BackdropContrastEvaluator.resolveDarkBackdrop(
            mode: .auto, sampledLuminance: 0.04, hostTheme: lightHost, systemIsDark: false, previousIsDark: false
        )
        let barLight = BackdropContrastEvaluator.resolveDarkBackdrop(
            mode: .auto, sampledLuminance: 0.94, hostTheme: lightHost, systemIsDark: false, previousIsDark: true
        )
        XCTAssertTrue(dropletDark)
        XCTAssertFalse(barLight)

        XCTAssertTrue(BackdropContrastEvaluator.resolveDarkBackdrop(
            mode: .darkBackdrop, sampledLuminance: 0.94, hostTheme: lightHost, systemIsDark: false, previousIsDark: false
        ))
        XCTAssertFalse(BackdropContrastEvaluator.resolveDarkBackdrop(
            mode: .lightBackdrop, sampledLuminance: 0.04, hostTheme: lightHost, systemIsDark: true, previousIsDark: true
        ))
    }
}
