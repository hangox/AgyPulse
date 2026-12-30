import XCTest
@testable import AgyPulseCore

final class CompanionModePolicyTests: XCTestCase {
    func testLegacyDecodingAndRoundTripPreserveEverySwitchCombination() throws {
        for droplet in [true, false] {
            for bar in [true, false] {
                let legacy = #"{"showDroplet":\#(droplet),"showComposerStatusBar":\#(bar),"showTaskHintPill":false}"#
                var prefs = try JSONDecoder().decode(DropletDisplayPreferences.self, from: Data(legacy.utf8))
                XCTAssertFalse(prefs.unifiedStatusBarEnabled)
                XCTAssertEqual(CompanionModePolicy(prefs).effectiveShowDroplet, droplet)
                XCTAssertEqual(CompanionModePolicy(prefs).effectiveShowStatusBar, bar)
                prefs.enableStatusBarOverride(for: .antigravity)
                prefs.updateStatusBar(for: .host(.antigravity)) { $0.showComposerStatusBar = !bar }
                let original = prefs
                prefs.unifiedStatusBarEnabled = true
                XCTAssertFalse(CompanionModePolicy(prefs).effectiveShowDroplet)
                XCTAssertTrue(CompanionModePolicy(prefs).effectiveShowStatusBar)
                let data = try JSONEncoder().encode(prefs)
                prefs = try JSONDecoder().decode(DropletDisplayPreferences.self, from: data)
                XCTAssertTrue(prefs.unifiedStatusBarEnabled)
                prefs.unifiedStatusBarEnabled = false
                XCTAssertEqual(prefs, original)
                XCTAssertEqual(CompanionModePolicy(prefs).effectiveShowStatusBar, !bar)
            }
        }
    }

    func testHostCapabilitiesAndHotZones() {
        var prefs = DropletDisplayPreferences.defaultPreferences
        XCTAssertFalse(prefs.unifiedStatusBarEnabled)
        prefs.unifiedStatusBarEnabled = true
        prefs.enableCodexStatusBar = false
        XCTAssertFalse(CompanionModePolicy(prefs, host: .codex).effectiveShowStatusBar)
        XCTAssertEqual(CompanionModePolicy.tabs(for: .codex), [.overview])
        XCTAssertEqual(CompanionModePolicy.tabs(for: .antigravity), [.overview, .steps])
        XCTAssertFalse(CompanionModePolicy.showsTabSwitcher(for: .codex))
        XCTAssertTrue(CompanionModePolicy.showsTabSwitcher(for: .antigravity))
        XCTAssertEqual(CompanionModePolicy.zone(x: 701.99, trailingStart: 702, host: .antigravity), .overview)
        XCTAssertEqual(CompanionModePolicy.zone(x: 702, trailingStart: 702, host: .antigravity), .steps)
        XCTAssertEqual(CompanionModePolicy.zone(x: 705, trailingStart: 702, host: .codex), .overview)
    }

    func testRepeatedClickAndPinnedSelection() {
        XCTAssertNil(CompanionModePolicy.selection(active: .steps, tapped: .steps, pinned: false))
        XCTAssertEqual(CompanionModePolicy.selection(active: .steps, tapped: .steps, pinned: true), .steps)
        XCTAssertEqual(CompanionModePolicy.selection(active: .steps, tapped: .overview, pinned: false), .overview)
        XCTAssertEqual(CompanionModePolicy.selection(active: nil, tapped: .steps, pinned: false), .steps)
    }

    func testLossAndTrustRecovery() {
        var prefs = DropletDisplayPreferences.defaultPreferences
        XCTAssertEqual(CompanionModePolicy(prefs).placement(trusted: false, found: false, missingFor: 2), .hidden)
        prefs.unifiedStatusBarEnabled = true
        let mode = CompanionModePolicy(prefs)
        XCTAssertEqual(mode.placement(trusted: true, found: false, missingFor: 0.499), .wait)
        XCTAssertEqual(mode.placement(trusted: true, found: false, missingFor: 0.5), .capsule)
        XCTAssertEqual(mode.placement(trusted: false, found: true, missingFor: 0), .capsule)
        XCTAssertEqual(mode.placement(trusted: true, found: true, missingFor: 10), .attached)
    }

    func testAlertPriorityAndAttachment() {
        typealias Router = AlertOverlayHostRouter
        XCTAssertEqual(Router.host(unified: false, compact: true), .droplet)
        XCTAssertEqual(Router.host(unified: true, compact: true), .capsule)
        XCTAssertEqual(Router.host(unified: true, compact: false), .statusBar)
        XCTAssertEqual(Router.highest(disk: true, audit: true, recap: true), .disk)
        XCTAssertEqual(Router.highest(disk: false, audit: true, recap: true), .audit)
        XCTAssertEqual(Router.highest(disk: false, audit: false, recap: true), .recap)
        XCTAssertNil(Router.highest(disk: false, audit: false, recap: false))
    }

    func testFixedEnvelopeAndTransparentGap() throws {
        let safe = CGRect(x: -1200, y: 90, width: 1200, height: 900)
        let bar = CGRect(x: -186, y: 110, width: 166, height: 30)
        let base = ComposerStatusBarLayout(
            barFrameCocoa: bar, panelEnvelopeFrame: bar.insetBy(dx: -14, dy: -14),
            barRectInPanel: CGRect(x: 14, y: 14, width: 166, height: 30), availableWidth: 166
        )
        let popup = UnifiedBarGeometry.layout(base: base, safe: safe, compact: true, height: 138, reserve: true)
        let drawer = UnifiedBarGeometry.layout(base: base, safe: safe, compact: true, height: 560, reserve: true)
        let tallDrawer = UnifiedBarGeometry.layout(base: base, safe: safe, compact: true, height: 760, reserve: true)
        XCTAssertEqual(popup.layout.panelEnvelopeFrame, drawer.layout.panelEnvelopeFrame)
        XCTAssertEqual(drawer.layout.panelEnvelopeFrame, tallDrawer.layout.panelEnvelopeFrame)
        let card = try XCTUnwrap(popup.card)
        let tallCard = try XCTUnwrap(tallDrawer.card)
        XCTAssertEqual(tallCard.height, 760)
        XCTAssertLessThanOrEqual(tallCard.maxY + tallDrawer.layout.panelEnvelopeFrame.minY, safe.maxY)
        XCTAssertEqual(card.minY - popup.layout.barRectInPanel.maxY, 8)
        XCTAssertEqual(popup.layout.interactiveRectsInPanel, [popup.layout.barRectInPanel])
        XCTAssertEqual(popup.layout.barFrameCocoa, bar)
        XCTAssertLessThanOrEqual(card.maxX + popup.layout.panelEnvelopeFrame.minX, safe.maxX)
        XCTAssertEqual(UnifiedBarGeometry.layout(base: base, safe: safe, compact: true, height: 0, reserve: false).layout, base)
    }

    func testUnifiedBarGeometryFusedModeAndCompactPopupEnvelope() throws {
        let safe = CGRect(x: 120, y: 120, width: 1100, height: 860)
        let bar = CGRect(x: 260, y: 190, width: 820, height: 26)
        let bleed = ComposerStatusBarLayoutCalculator.panelShadowBleed
        let base = ComposerStatusBarLayout(
            barFrameCocoa: bar,
            panelEnvelopeFrame: bar.insetBy(dx: -bleed, dy: -bleed),
            barRectInPanel: CGRect(x: bleed, y: bleed, width: bar.width, height: bar.height),
            availableWidth: bar.width
        )

        let thin = UnifiedBarGeometry.layout(
            base: base, safe: safe, compact: false, height: 34, reserve: true,
            fusedWithBar: true, maxReservedHeight: UnifiedBarGeometry.maxPopupEnvelopeHeight
        )
        let expanded = UnifiedBarGeometry.layout(
            base: base, safe: safe, compact: false, height: 104, reserve: true,
            fusedWithBar: true, maxReservedHeight: UnifiedBarGeometry.maxPopupEnvelopeHeight
        )
        let drawer = UnifiedBarGeometry.layout(
            base: base, safe: safe, compact: false, height: 560, reserve: true
        )

        let thinCard = try XCTUnwrap(thin.card)
        let expandedCard = try XCTUnwrap(expanded.card)
        XCTAssertEqual(thinCard.minY, thin.layout.barRectInPanel.maxY)
        XCTAssertEqual(thinCard.width, thin.layout.barRectInPanel.width)
        XCTAssertEqual(thinCard.height, 34)
        XCTAssertEqual(expandedCard.minY, expanded.layout.barRectInPanel.maxY)
        XCTAssertEqual(expandedCard.width, expanded.layout.barRectInPanel.width)
        XCTAssertEqual(expandedCard.height, 104)
        XCTAssertEqual(thin.layout.panelEnvelopeFrame, expanded.layout.panelEnvelopeFrame)
        XCTAssertLessThan(thin.layout.panelEnvelopeFrame.height, drawer.layout.panelEnvelopeFrame.height - 200)
        XCTAssertLessThanOrEqual(thin.layout.panelEnvelopeFrame.height, 250)
        XCTAssertEqual(thin.layout.interactiveRectsInPanel, [thin.layout.barRectInPanel])
    }

    func testUnifiedDrawerHeightDefaultAndClamp() throws {
        let legacy = #"{"showDroplet":true,"showComposerStatusBar":true}"#
        let decoded = try JSONDecoder().decode(DropletDisplayPreferences.self, from: Data(legacy.utf8))
        XCTAssertEqual(decoded.unifiedDrawerHeight, DropletDisplayPreferences.defaultUnifiedDrawerHeight)
        XCTAssertEqual(decoded.unifiedDrawerHeight, 560.0)
        XCTAssertEqual(DropletDisplayPreferences.clampUnifiedDrawerHeight(120), 360.0)
        XCTAssertEqual(DropletDisplayPreferences.clampUnifiedDrawerHeight(1400), 820.0)
        XCTAssertEqual(DropletDisplayPreferences.clampUnifiedDrawerHeight(.nan), 560.0)
        XCTAssertEqual(DropletDisplayPreferences.formatUnifiedDrawerHeight(680.4), "680 pt")
    }
}
