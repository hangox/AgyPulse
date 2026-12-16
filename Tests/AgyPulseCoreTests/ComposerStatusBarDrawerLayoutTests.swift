import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// 一体式抽屉阈值标签智能避让、固定包络穿透、安全钳制与动效降级单测
final class ComposerStatusBarDrawerLayoutTests: XCTestCase {
    private let hostFrame = CGRect(x: 0, y: 30, width: 1440, height: 870)

    func testFixedEnvelopePreservesBarAndSwitchesPassthroughInteractiveRects() throws {
        let composerFrame = CGRect(x: 320, y: 64, width: 760, height: 82)
        let ballFrame = CGRect(x: composerFrame.midX - 18, y: composerFrame.maxY + 2, width: 36, height: 36)

        let legacyLayout = try XCTUnwrap(
            ComposerStatusBarLayoutCalculator.solveLayout(
                composerFrameCocoa: composerFrame,
                hostFrameCocoa: hostFrame,
                visibleScreenFrame: hostFrame
            )
        )
        XCTAssertEqual(legacyLayout.drawerEnvelopeTopReserve, 0)

        let drawerLayout = try XCTUnwrap(
            ComposerStatusBarLayoutCalculator.solveLayout(
                composerFrameCocoa: composerFrame,
                hostFrameCocoa: hostFrame,
                visibleScreenFrame: hostFrame,
                floatingControlFrameCocoa: ballFrame,
                drawerEnvelope: ComposerStatusBarDrawerEnvelopeConfig(uiScale: 1.0, petRoofHeight: 82)
            )
        )
        XCTAssertEqual(drawerLayout.barFrameCocoa.width, legacyLayout.barFrameCocoa.width)
        XCTAssertGreaterThan(drawerLayout.drawerEnvelopeTopReserve, 250)
        XCTAssertNotNil(drawerLayout.splitGap)
        assertCollapsedAndExpandedInteractiveRects(drawerLayout: drawerLayout)
    }

    func testDrawerHeightClampsSafelyNearTopAndEnablesScrollFallback() {
        let tightHost = CGRect(x: 100, y: 400, width: 900, height: 320)
        let highBar = CGRect(x: 150, y: 500, width: 700, height: 26)
        let resolved = ComposerStatusBarDrawerLayoutPlanner.resolveExpandedHeight(
            hasDiagnostics: true,
            barFrameCocoa: highBar,
            hostFrameCocoa: tightHost,
            visibleScreenFrame: tightHost,
            uiScale: 1.0,
            petRoofHeight: 0
        )
        XCTAssertLessThanOrEqual(resolved.totalHeight, 168)
        XCTAssertGreaterThan(resolved.totalHeight, highBar.height)
        XCTAssertTrue(resolved.needsScrollFallback)
    }

    func testMotionSpecsAndReduceMotionFallbackAndSemanticDualTokens() {
        let expand = ComposerStatusBarDrawerLayoutPlanner.resolvedTransitionSpec(isExpanding: true, reduceMotion: false)
        XCTAssertTrue(expand.usesSpring)
        XCTAssertEqual(expand.duration, 0.36, accuracy: 0.001)
        XCTAssertEqual(expand.bounce, 0.16, accuracy: 0.001)

        let collapse = ComposerStatusBarDrawerLayoutPlanner.resolvedTransitionSpec(isExpanding: false, reduceMotion: false)
        XCTAssertTrue(collapse.usesTimingCurve)
        XCTAssertEqual(collapse.duration, 0.21, accuracy: 0.001)

        let reduced = ComposerStatusBarDrawerLayoutPlanner.resolvedTransitionSpec(isExpanding: true, reduceMotion: true)
        XCTAssertFalse(reduced.usesSpring)
        XCTAssertFalse(reduced.usesTimingCurve)
        XCTAssertEqual(reduced.duration, 0.14, accuracy: 0.001)

        XCTAssertNotEqual(SemanticTokens.textPrimarySpec.light.hexRGB, SemanticTokens.textPrimarySpec.dark.hexRGB)
        XCTAssertNotEqual(SemanticTokens.dangerSpec.light.hexRGB, SemanticTokens.dangerSpec.dark.hexRGB)
        XCTAssertNotEqual(ComposerStatusBarDrawerDismissReason.outsideMouseDown, .escapeKey)
        XCTAssertNotEqual(ComposerStatusBarDrawerDismissReason.hostDeactivated, .hostPopupObscured)
    }

    func testThresholdLabelLayoutAvoidsCurveCollisionsAcrossOccupancyStates() {
        let canvasH = ComposerStatusBarDrawerLayoutPlanner.trajectoryCanvasHeight
        let maxTop = canvasH - ComposerStatusBarDrawerLayoutPlanner.thresholdLabelHeight

        // 1. 低占比轨迹（20% -> 42%）：右上角安全净空，维持经典 topTrailing
        let lowPoints = makeTrajectoryPoints([0.20, 0.30, 0.38, 0.42])
        let lowLayout = ComposerStatusBarDrawerLayoutPlanner.resolveThresholdLabelLayout(
            points: lowPoints,
            autoCompactLineYRatio: 0.85
        )
        XCTAssertEqual(lowLayout.placement, .topTrailing)
        XCTAssertFalse(lowLayout.needsBackdropShield)
        XCTAssertGreaterThanOrEqual(lowLayout.topOffsetPt, 0)
        XCTAssertLessThanOrEqual(lowLayout.topOffsetPt, maxTop)

        // 2. 高占比爬坡轨迹（35% -> 89%）：右端穿过 85% 线，智能切到左上角 topLeading 避让折线与末端圆点
        let climbPoints = makeTrajectoryPoints([0.35, 0.52, 0.71, 0.89])
        let climbLayout = ComposerStatusBarDrawerLayoutPlanner.resolveThresholdLabelLayout(
            points: climbPoints,
            autoCompactLineYRatio: 0.85
        )
        XCTAssertEqual(climbLayout.placement, .topLeading)
        XCTAssertTrue(climbLayout.isLeading)
        XCTAssertFalse(climbLayout.needsBackdropShield)
        XCTAssertGreaterThanOrEqual(climbLayout.topOffsetPt, 0)
        XCTAssertLessThanOrEqual(climbLayout.topOffsetPt, maxTop)

        // 3. 全程持续高位（88% -> 94%）：左右上方均被占据，落至右下方虚线下面 (+2pt) 且不溢出 54pt
        let highPoints = makeTrajectoryPoints([0.88, 0.90, 0.92, 0.94])
        let highLayout = ComposerStatusBarDrawerLayoutPlanner.resolveThresholdLabelLayout(
            points: highPoints,
            autoCompactLineYRatio: 0.85
        )
        XCTAssertEqual(highLayout.placement, .bottomTrailing)
        XCTAssertFalse(highLayout.isLeading)
        XCTAssertGreaterThan(highLayout.topOffsetPt, 12)
        XCTAssertLessThanOrEqual(highLayout.topOffsetPt, maxTop)
    }

    func testIdealTotalHeightPreservesBodyHeightAcrossUIScalesAndAccountsForWeeklyDailyDrop() {
        let barHeight = ComposerStatusBarLayoutCalculator.barHeight
        XCTAssertEqual(
            ComposerStatusBarDrawerLayoutPlanner.idealTotalHeight(hasDiagnostics: false, barHeight: barHeight, uiScale: 1.0),
            246
        )
        XCTAssertEqual(
            ComposerStatusBarDrawerLayoutPlanner.idealTotalHeight(hasDiagnostics: true, barHeight: barHeight, uiScale: 1.0),
            362
        )

        let compactBodyBase = 246.0 - ComposerStatusBarDrawerLayoutPlanner.expandedFooterBarHeight
        let fullBodyBase = 362.0 - ComposerStatusBarDrawerLayoutPlanner.expandedFooterBarHeight
        for scale in [0.90, 1.0, 1.20, 1.30] as [CGFloat] {
            let footer = ComposerStatusBarDrawerLayoutPlanner.footerBarHeight(forUIScale: scale)
            let compactTotal = ComposerStatusBarDrawerLayoutPlanner.idealTotalHeight(
                hasDiagnostics: false, barHeight: barHeight, uiScale: scale
            )
            let fullTotal = ComposerStatusBarDrawerLayoutPlanner.idealTotalHeight(
                hasDiagnostics: true, barHeight: barHeight, uiScale: scale
            )
            XCTAssertEqual(compactTotal - footer, compactBodyBase, accuracy: 0.5)
            XCTAssertEqual(fullTotal - footer, fullBodyBase, accuracy: 0.5)
        }
        XCTAssertEqual(ComposerStatusBarDrawerLayoutPlanner.footerBarHeight(forUIScale: 1.20), 26.5, accuracy: 0.01)
        XCTAssertEqual(ComposerStatusBarDrawerLayoutPlanner.footerBarHeight(forUIScale: 1.30), 26.5, accuracy: 0.01)
    }

    func testResolveExpandedHeightMatchesIdealHeightsInStandardHost() {
        let barHeight = ComposerStatusBarLayoutCalculator.barHeight
        let standardBar = CGRect(x: 320, y: 152, width: 748, height: barHeight)
        let compactResolved = ComposerStatusBarDrawerLayoutPlanner.resolveExpandedHeight(
            hasDiagnostics: false, barFrameCocoa: standardBar, hostFrameCocoa: hostFrame,
            visibleScreenFrame: hostFrame, uiScale: 1.0, petRoofHeight: 82
        )
        XCTAssertFalse(compactResolved.needsScrollFallback)
        XCTAssertEqual(compactResolved.totalHeight, 246, accuracy: 0.5)

        let fullResolved = ComposerStatusBarDrawerLayoutPlanner.resolveExpandedHeight(
            hasDiagnostics: true, barFrameCocoa: standardBar, hostFrameCocoa: hostFrame,
            visibleScreenFrame: hostFrame, uiScale: 1.0, petRoofHeight: 82
        )
        XCTAssertFalse(fullResolved.needsScrollFallback)
        XCTAssertEqual(fullResolved.totalHeight, 362, accuracy: 0.5)
    }
}

private extension ComposerStatusBarDrawerLayoutTests {
    func assertCollapsedAndExpandedInteractiveRects(drawerLayout: ComposerStatusBarLayout) {
        let petRectInBar = CGRect(x: 120, y: 12, width: 42, height: 42)
        let expanded = ComposerStatusBarDrawerLayoutPlanner.resolveExpandedHeight(
            hasDiagnostics: true,
            barFrameCocoa: drawerLayout.barFrameCocoa,
            hostFrameCocoa: hostFrame,
            visibleScreenFrame: hostFrame,
            uiScale: 1.0,
            petRoofHeight: 82
        )
        XCTAssertFalse(expanded.needsScrollFallback)

        let collapsedRects = ComposerStatusBarDrawerLayoutPlanner.resolveInteractiveRectsInPanel(
            layout: drawerLayout,
            isDrawerExpanded: false,
            expandedTotalHeight: expanded.totalHeight,
            petHitRectInBar: petRectInBar,
            petRoofHeight: 82
        )
        XCTAssertEqual(collapsedRects.count, 3)
        let hoverPoint = CGPoint(x: drawerLayout.barRectInPanel.midX, y: drawerLayout.barRectInPanel.maxY + 120)
        XCTAssertFalse(collapsedRects.contains(where: { $0.contains(hoverPoint) }))

        let expandedRects = ComposerStatusBarDrawerLayoutPlanner.resolveInteractiveRectsInPanel(
            layout: drawerLayout,
            isDrawerExpanded: true,
            expandedTotalHeight: expanded.totalHeight,
            petHitRectInBar: petRectInBar,
            petRoofHeight: 82
        )
        XCTAssertEqual(expandedRects.count, 2)
        XCTAssertEqual(expandedRects[0].height, expanded.totalHeight, accuracy: 0.5)
        XCTAssertTrue(expandedRects[0].contains(hoverPoint))
        XCTAssertGreaterThan(expandedRects[1].minY, collapsedRects[2].minY + 200)
    }

    func makeTrajectoryPoints(_ ratios: [Double]) -> [ComposerStatusBarDrawerTrajectoryPoint] {
        ratios.enumerated().map { idx, ratio in
            ComposerStatusBarDrawerTrajectoryPoint(
                stepIdx: idx + 1,
                contextTokens: Int(ratio * 500_000),
                ratioToScaleMax: ratio,
                isCompactionDrop: false,
                dropTokens: 0
            )
        }
    }
}
