import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// 输入框状态条超宽匹配与整体缩放倍率单元测试
final class ComposerStatusBarWidthAndScaleTests: XCTestCase {
    private let hostFrame = CGRect(x: 0, y: 30, width: 2560, height: 1410)

    func testLayoutMatchesUltrawideComposerAndRespectsExplicitMaxWidth() throws {
        let wideComposer = CGRect(x: 720, y: 54, width: 1120, height: 82)
        let matchedLayout = try XCTUnwrap(
            ComposerStatusBarLayoutCalculator.solveLayout(
                composerFrameCocoa: wideComposer,
                hostFrameCocoa: hostFrame,
                visibleScreenFrame: hostFrame
            )
        )
        XCTAssertEqual(matchedLayout.barFrameCocoa.width, 1108, accuracy: 0.5)
        XCTAssertEqual(matchedLayout.availableWidth, 1108, accuracy: 0.5)
        XCTAssertEqual(matchedLayout.barFrameCocoa.midX, wideComposer.midX, accuracy: 0.5)

        let cappedLayout = try XCTUnwrap(
            ComposerStatusBarLayoutCalculator.solveLayout(
                composerFrameCocoa: wideComposer,
                hostFrameCocoa: hostFrame,
                visibleScreenFrame: hostFrame,
                maxBarWidth: 700
            )
        )
        XCTAssertEqual(cappedLayout.barFrameCocoa.width, 700, accuracy: 0.5)
    }

    func testStatusBarScalePreferencesClampingAndBackwardCompatibility() throws {
        let suiteName = "com.agypulse.statusbarscale.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = DropletPreferencesStore(userDefaults: defaults)
        XCTAssertEqual(store.load().statusBarScale, 1.0, accuracy: 0.001)

        var custom = DropletDisplayPreferences.defaultPreferences
        custom.statusBarScale = 1.35
        store.save(custom)
        XCTAssertEqual(store.load().statusBarScale, 1.35, accuracy: 0.001)

        XCTAssertEqual(DropletDisplayPreferences.clampStatusBarScale(0.4), 0.85, accuracy: 0.001)
        XCTAssertEqual(DropletDisplayPreferences.clampStatusBarScale(2.5), 1.50, accuracy: 0.001)
        XCTAssertEqual(DropletDisplayPreferences.clampStatusBarScale(.nan), 1.0, accuracy: 0.001)

        let legacyJSON = """
        {"contrastMode":"auto","contextCapMode":"practical500k","showSpeedUnit":true}
        """
        defaults.set(Data(legacyJSON.utf8), forKey: DropletPreferencesStore.defaultStorageKey)
        XCTAssertEqual(store.load().statusBarScale, 1.0, accuracy: 0.001)
    }

    func testEvaluatorScalesStyleAndAdjustsEffectiveWidthAndPetRoofGeometry() {
        let snapshot = ComposerStatusBarPreviewFixtures.makeSampleSnapshot()
        var prefs = DropletDisplayPreferences.defaultPreferences
        prefs.statusBarScale = 1.4

        let mediumScaled = ComposerStatusBarEvaluator.evaluate(
            snapshot: snapshot,
            preferences: prefs,
            availableWidth: 760
        )
        XCTAssertEqual(mediumScaled.style.uiScale, 1.4, accuracy: 0.001)
        XCTAssertEqual(mediumScaled.computedBarHeight, 36.5, accuracy: 0.1)
        XCTAssertFalse(mediumScaled.segments.contains { $0.id == "session" })
        XCTAssertFalse(mediumScaled.segments.contains { $0.id == "compact" })

        let ultrawideScaled = ComposerStatusBarEvaluator.evaluate(
            snapshot: snapshot,
            preferences: prefs,
            availableWidth: 1060
        )
        XCTAssertTrue(ultrawideScaled.segments.contains { $0.id == "session" })
        XCTAssertTrue(ultrawideScaled.segments.contains { $0.id == "compact" })

        let roofH15 = ComposerStatusBarLayoutCalculator.petRoofHeight(forScale: 1.5)
        let bleed15 = ComposerStatusBarLayoutCalculator.petRoofExtraBleed(forScale: 1.5)
        XCTAssertEqual(roofH15, 123)
        XCTAssertEqual(bleed15, 111)

        let pet = ComposerStatusBarPetState(initialX: 200)
        let roofH10 = Double(ComposerStatusBarLayoutCalculator.petRoofHeight(forScale: 1.0))
        let hit10 = pet.petHitRectInBar(roofHeight: roofH10, petScale: 1.0)
        let hit15 = pet.petHitRectInBar(roofHeight: Double(roofH15), petScale: 1.5)
        XCTAssertEqual(hit15.width, hit10.width * 1.5, accuracy: 0.1)
        XCTAssertEqual(hit15.height, hit10.height * 1.5, accuracy: 0.1)

        let customStyle = ComposerStatusBarStyleSpec(rowHeight: 36, fontSize: 14, maxWidth: 2400)
        let scaledCustom = customStyle.scaled(by: 1.4).clamped()
        XCTAssertEqual(scaledCustom.uiScale, 1.4, accuracy: 0.001)
        XCTAssertEqual(scaledCustom.rowHeight, 36.0 * 1.4, accuracy: 0.5)
        XCTAssertEqual(scaledCustom.fontSize, 14.0 * 1.4, accuracy: 0.01)
    }

    func testIndependentPetScalePreferencesClampingAndEffectiveMultiplier() throws {
        let suiteName = "com.agypulse.petscale.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = DropletPreferencesStore(userDefaults: defaults)
        XCTAssertEqual(store.load().statusBarPetScale, 1.0, accuracy: 0.001)

        var custom = DropletDisplayPreferences.defaultPreferences
        custom.statusBarPetScale = 1.75
        store.save(custom)
        XCTAssertEqual(store.load().statusBarPetScale, 1.75, accuracy: 0.001)

        XCTAssertEqual(DropletDisplayPreferences.clampStatusBarPetScale(0.3), 0.75, accuracy: 0.001)
        XCTAssertEqual(DropletDisplayPreferences.clampStatusBarPetScale(3.5), 2.00, accuracy: 0.001)
        XCTAssertEqual(DropletDisplayPreferences.clampStatusBarPetScale(.nan), 1.0, accuracy: 0.001)

        let legacyJSON = """
        {"contrastMode":"auto","statusBarScale":1.25}
        """
        defaults.set(Data(legacyJSON.utf8), forKey: DropletPreferencesStore.defaultStorageKey)
        let loadedLegacy = store.load()
        XCTAssertEqual(loadedLegacy.statusBarScale, 1.25, accuracy: 0.001)
        XCTAssertEqual(loadedLegacy.statusBarPetScale, 1.0, accuracy: 0.001)

        XCTAssertEqual(
            DropletDisplayPreferences.resolvedEffectivePetScale(statusBarScale: 1.0, petScale: 1.8),
            1.8,
            accuracy: 0.001
        )
        XCTAssertEqual(
            DropletDisplayPreferences.resolvedEffectivePetScale(statusBarScale: 1.5, petScale: 2.0),
            2.5,
            accuracy: 0.001
        )
        XCTAssertEqual(
            DropletDisplayPreferences.resolvedEffectivePetScale(statusBarScale: 0.85, petScale: 0.75),
            0.65,
            accuracy: 0.001
        )

        XCTAssertEqual(ComposerStatusBarLayoutCalculator.petRoofHeight(forScale: 2.0), 164)
        XCTAssertEqual(ComposerStatusBarLayoutCalculator.petRoofExtraBleed(forScale: 2.0), 152)
        XCTAssertEqual(ComposerStatusBarLayoutCalculator.petRoofHeight(forScale: 2.5), 205)
        XCTAssertEqual(ComposerStatusBarLayoutCalculator.petRoofExtraBleed(forScale: 2.5), 193)
    }

    func testScaleSliderMathNormalizationSnappingAndFloatingPlacement() {
        let petRange = ComposerStatusBarScaleSliderRange.pet
        XCTAssertEqual(ComposerStatusBarScaleSliderMath.normalizedProgress(for: 0.5, range: petRange), 0.0, accuracy: 0.001)
        XCTAssertEqual(ComposerStatusBarScaleSliderMath.normalizedProgress(for: 2.5, range: petRange), 1.0, accuracy: 0.001)

        let pDefault = ComposerStatusBarScaleSliderMath.normalizedProgress(for: 1.0, range: petRange)
        XCTAssertEqual(pDefault, 0.2, accuracy: 0.001)
        XCTAssertEqual(
            ComposerStatusBarScaleSliderMath.value(forNormalizedProgress: pDefault + 0.008, range: petRange),
            1.0,
            accuracy: 0.0001
        )
        XCTAssertNotEqual(
            ComposerStatusBarScaleSliderMath.value(forNormalizedProgress: 0.5, range: petRange),
            1.0
        )

        XCTAssertEqual(
            ComposerStatusBarScaleSliderMath.value(
                forTrackX: 14, trackMinX: 14, trackMaxX: 202, range: .statusBar
            ),
            0.85,
            accuracy: 0.001
        )
        XCTAssertEqual(
            ComposerStatusBarScaleSliderMath.value(
                forTrackX: 300, trackMinX: 14, trackMaxX: 202, range: .statusBar
            ),
            1.50,
            accuracy: 0.001
        )

        let visible = CGRect(x: 0, y: 30, width: 1440, height: 870)
        let centered = ComposerStatusBarScaleSliderMath.floatingPanelFrame(
            matchingMenuItemRect: CGRect(x: 500, y: 400, width: 216, height: 52),
            panelSize: CGSize(width: 216, height: 52),
            visibleScreenFrame: visible
        )
        XCTAssertEqual(centered, CGRect(x: 500, y: 400, width: 216, height: 52))

        let clampedEdge = ComposerStatusBarScaleSliderMath.floatingPanelFrame(
            matchingMenuItemRect: CGRect(x: 1380, y: 10, width: 216, height: 52),
            panelSize: CGSize(width: 216, height: 52),
            visibleScreenFrame: visible
        )
        XCTAssertEqual(clampedEdge.maxX, visible.maxX - 8, accuracy: 0.5)
        XCTAssertEqual(clampedEdge.minY, visible.minY + 8, accuracy: 0.5)
    }

    func testFloatingScaleBleedCardBodyAndCornerPetRange() {
        let visible = CGRect(x: 0, y: 30, width: 1440, height: 870)
        let bleed = ComposerStatusBarScaleSliderMath.floatingShadowBleed
        XCTAssertEqual(bleed, 14)

        let centeredWithBleed = ComposerStatusBarScaleSliderMath.floatingPanelFrame(
            matchingMenuItemRect: CGRect(x: 500, y: 400, width: 216, height: 52),
            panelSize: CGSize(width: 216, height: 52),
            visibleScreenFrame: visible,
            shadowBleed: bleed
        )
        XCTAssertEqual(centeredWithBleed, CGRect(x: 486, y: 386, width: 244, height: 80))
        XCTAssertEqual(
            ComposerStatusBarScaleSliderMath.cardBodyFrame(inPanelFrame: centeredWithBleed),
            CGRect(x: 500, y: 400, width: 216, height: 52)
        )

        let clampedWithBleed = ComposerStatusBarScaleSliderMath.floatingPanelFrame(
            matchingMenuItemRect: CGRect(x: 1380, y: 10, width: 216, height: 52),
            panelSize: CGSize(width: 216, height: 52),
            visibleScreenFrame: visible,
            shadowBleed: bleed
        )
        let clampedBody = ComposerStatusBarScaleSliderMath.cardBodyFrame(inPanelFrame: clampedWithBleed)
        XCTAssertEqual(clampedBody.maxX, visible.maxX - 8, accuracy: 0.5)
        XCTAssertEqual(clampedBody.minY, visible.minY + 8, accuracy: 0.5)

        XCTAssertEqual(ComposerStatusBarScaleSliderRange.cornerPet.min, 0.60, accuracy: 0.001)
        XCTAssertEqual(ComposerStatusBarScaleSliderRange.cornerPet.max, 1.60, accuracy: 0.001)
        XCTAssertEqual(ComposerStatusBarScaleSliderRange.cornerPet.defaultValue, 1.00, accuracy: 0.001)
    }

    func testMaxPetScaleRoofEnvelopeSafetyAndZeroBarShift() throws {
        let scales = [1.0, 1.5, 2.0, 2.5]
        for scale in scales {
            let roofHeight = ComposerStatusBarLayoutCalculator.petRoofHeight(forScale: scale)
            let extraBleed = ComposerStatusBarLayoutCalculator.petRoofExtraBleed(forScale: scale)
            XCTAssertGreaterThanOrEqual(roofHeight, ceil((30.0 + 50.0) * scale))
            XCTAssertGreaterThanOrEqual(
                ComposerStatusBarLayoutCalculator.panelShadowBleed + extraBleed,
                roofHeight + 2.0
            )
        }

        let composerFrame = CGRect(x: 100, y: 80, width: 640, height: 60)
        let hostFrame = CGRect(x: 40, y: 40, width: 960, height: 700)
        let baseLayout = try XCTUnwrap(
            ComposerStatusBarLayoutCalculator.solveLayout(
                composerFrameCocoa: composerFrame,
                hostFrameCocoa: hostFrame,
                extraTopBleed: 0
            )
        )
        let maxPetBleed = ComposerStatusBarLayoutCalculator.petRoofExtraBleed(forScale: 2.5)
        let maxPetLayout = try XCTUnwrap(
            ComposerStatusBarLayoutCalculator.solveLayout(
                composerFrameCocoa: composerFrame,
                hostFrameCocoa: hostFrame,
                extraTopBleed: maxPetBleed
            )
        )
        XCTAssertEqual(maxPetLayout.barFrameCocoa, baseLayout.barFrameCocoa)
        XCTAssertEqual(maxPetLayout.barRectInPanel, baseLayout.barRectInPanel)
        XCTAssertEqual(maxPetLayout.interactiveRectsInPanel, baseLayout.interactiveRectsInPanel)
        XCTAssertEqual(
            maxPetLayout.panelEnvelopeFrame.height - baseLayout.panelEnvelopeFrame.height,
            maxPetBleed,
            accuracy: 0.01
        )
    }
}

extension ComposerStatusBarWidthAndScaleTests {
    func testSingleContentLeadingClipBleedPreservesDotHaloWithoutShiftingOrigin() {
        for s in [0.85, 1.0, 1.25, 1.50] as [CGFloat] {
            let haloBleed = ComposerStatusBarStyleSpec.activityDotHaloBleed(uiScale: s)
            let maxPulseOverflow = (((6.0 + 1.0) * 1.90) - 6.0) * 0.5 * s
            XCTAssertGreaterThanOrEqual(haloBleed, maxPulseOverflow)

            let defaultScaled = ComposerStatusBarStyleSpec.defaultStyle.scaled(by: s)
            XCTAssertEqual(defaultScaled.singleContentLeadingClipBleed, haloBleed, accuracy: 0.001)
            let defaultOuter = defaultScaled.horizontalPadding - defaultScaled.singleContentLeadingClipBleed
            XCTAssertGreaterThanOrEqual(defaultOuter, 0)
            XCTAssertEqual(
                defaultOuter + defaultScaled.singleContentLeadingClipBleed,
                defaultScaled.horizontalPadding,
                accuracy: 0.001
            )

            let minPadStyle = ComposerStatusBarStyleSpec(
                horizontalPadding: 6.0 * s,
                showActivityDot: true,
                uiScale: s
            ).clamped()
            XCTAssertEqual(minPadStyle.singleContentLeadingClipBleed, haloBleed, accuracy: 0.001)
            let minPadOuter = minPadStyle.horizontalPadding - minPadStyle.singleContentLeadingClipBleed
            XCTAssertGreaterThanOrEqual(minPadOuter, 0)
            XCTAssertEqual(
                minPadOuter + minPadStyle.singleContentLeadingClipBleed,
                minPadStyle.horizontalPadding,
                accuracy: 0.001
            )
        }

        let hiddenDotStyle = ComposerStatusBarStyleSpec(horizontalPadding: 10, showActivityDot: false, uiScale: 1.0)
        XCTAssertEqual(hiddenDotStyle.singleContentLeadingClipBleed, 0)

        let tinyPaddingStyle = ComposerStatusBarStyleSpec(horizontalPadding: 2.0, showActivityDot: true, uiScale: 1.0)
        XCTAssertEqual(tinyPaddingStyle.singleContentLeadingClipBleed, 2.0, accuracy: 0.001)
    }
}
