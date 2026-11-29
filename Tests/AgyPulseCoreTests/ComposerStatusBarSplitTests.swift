import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// 状态条遇底部居中悬浮球「按需动态裂开 / 窄窗回退上移 / 双翼穿透矩形 / CSS 隐藏判定」全量单测
final class ComposerStatusBarSplitTests: XCTestCase {
    private let hostFrame = CGRect(x: 0, y: 30, width: 2560, height: 1410)

    func testResolveSplitGapForCenteredAndOffsetFloatingBall() throws {
        let barFrame = CGRect(x: 1090, y: 142, width: 756, height: 26)
        let centeredBall = CGRect(x: 1451, y: 138, width: 34, height: 34)
        let centeredGap = try XCTUnwrap(
            ComposerStatusBarSplitPlanner.resolveSplitGap(
                obstacleRectCocoa: centeredBall,
                barFrameCocoa: barFrame
            )
        )
        XCTAssertGreaterThanOrEqual(centeredGap.gapWidth, ComposerStatusBarSplitPlanner.minGapWidth)
        XCTAssertEqual((centeredGap.gapMinXInBar + centeredGap.gapMaxXInBar) * 0.5, 378, accuracy: 0.5)

        let offsetBall = CGRect(x: 1380, y: 140, width: 36, height: 36)
        let offsetGap = try XCTUnwrap(
            ComposerStatusBarSplitPlanner.resolveSplitGap(
                obstacleRectCocoa: offsetBall,
                barFrameCocoa: barFrame
            )
        )
        XCTAssertEqual(offsetGap.gapWidth, 47, accuracy: 0.5)
        XCTAssertLessThan(offsetGap.leftWingMaxWidth, offsetGap.rightWingMaxWidth(totalBarWidth: barFrame.width))
        XCTAssertEqual(centeredGap.gapWidth, 45, accuracy: 0.5)

        // 垂直不冲突时不裂开
        let highBall = CGRect(x: 1451, y: 200, width: 34, height: 34)
        XCTAssertNil(
            ComposerStatusBarSplitPlanner.resolveSplitGap(
                obstacleRectCocoa: highBall,
                barFrameCocoa: barFrame
            )
        )

        // 水平越界时不裂开
        let outsideBall = CGRect(x: 900, y: 138, width: 34, height: 34)
        XCTAssertNil(
            ComposerStatusBarSplitPlanner.resolveSplitGap(
                obstacleRectCocoa: outsideBall,
                barFrameCocoa: barFrame
            )
        )

        // 极窄条切不开左右安全最小翼宽时返回 nil
        let ultraNarrowBar = CGRect(x: 1200, y: 142, width: 230, height: 26)
        let narrowCenterBall = CGRect(x: 1298, y: 138, width: 34, height: 34)
        XCTAssertNil(
            ComposerStatusBarSplitPlanner.resolveSplitGap(
                obstacleRectCocoa: narrowCenterBall,
                barFrameCocoa: ultraNarrowBar
            )
        )
    }

    func testPlanSplitPreservesAllSegmentsAtWideAndGracefullyDegradesAtNarrow() throws {
        let now = Date(timeIntervalSince1970: 1_795_400_000)
        let sample = ComposerStatusBarPreviewFixtures.makeSampleSnapshot(now: now)
        try assertWideSplitPreservesAllSevenSegments(sample: sample, now: now)
        try assertNarrowAndMediumSplitsDegradeSafely(sample: sample, now: now)
    }

    private func assertWideSplitPreservesAllSevenSegments(
        sample: TelemetrySnapshot,
        now: Date
    ) throws {
        // 860pt 宽屏左右两翼充足，完整保留全部 7 段且顺序严格不变
        let wideModel = ComposerStatusBarEvaluator.evaluate(
            snapshot: sample,
            preferences: .defaultPreferences,
            availableWidth: 860,
            now: now
        )
        let wideBar = CGRect(x: 1090, y: 142, width: 860, height: 26)
        let wideBall = CGRect(x: 1503, y: 138, width: 34, height: 34)
        let wideGap = try XCTUnwrap(
            ComposerStatusBarSplitPlanner.resolveSplitGap(obstacleRectCocoa: wideBall, barFrameCocoa: wideBar)
        )
        let widePlan = ComposerStatusBarSplitPlanner.planSplit(
            displayModel: wideModel,
            barWidth: 860,
            gap: wideGap
        )
        let wideRow = try XCTUnwrap(widePlan.rows.first)
        XCTAssertEqual(wideRow.leftSegments.first?.id, "context")
        XCTAssertEqual(wideRow.rightSegments.last?.id, "speed")
        XCTAssertEqual(widePlan.leftWingWidth, wideGap.leftWingMaxWidth, accuracy: 0.5)
        XCTAssertEqual(widePlan.rightWingWidth, wideGap.rightWingMaxWidth(totalBarWidth: 860), accuracy: 0.5)

        let originalIDs = wideModel.rows[0].leading.map(\.id) + wideModel.rows[0].trailing.map(\.id)
        let splitIDs = wideRow.leftSegments.map(\.id) + wideRow.rightSegments.map(\.id)
        XCTAssertEqual(splitIDs, originalIDs)
    }

    private func assertNarrowAndMediumSplitsDegradeSafely(
        sample: TelemetrySnapshot,
        now: Date
    ) throws {
        // 540pt / 420pt / 756pt：保底保留 context 与 speed 且绝不溢翼
        for width in [CGFloat(756), CGFloat(540), CGFloat(420)] {
            let model = ComposerStatusBarEvaluator.evaluate(
                snapshot: sample,
                preferences: .defaultPreferences,
                availableWidth: width,
                now: now
            )
            let bar = CGRect(x: 1000, y: 142, width: width, height: 26)
            let ball = CGRect(x: 1000 + width * 0.5 - 17, y: 138, width: 34, height: 34)
            let gap = try XCTUnwrap(
                ComposerStatusBarSplitPlanner.resolveSplitGap(obstacleRectCocoa: ball, barFrameCocoa: bar)
            )
            let plan = ComposerStatusBarSplitPlanner.planSplit(
                displayModel: model,
                barWidth: width,
                gap: gap
            )
            let row = try XCTUnwrap(plan.rows.first)
            XCTAssertEqual(row.leftSegments.first?.id, "context")
            XCTAssertEqual(row.rightSegments.last?.id, "speed")
            XCTAssertLessThanOrEqual(plan.leftWingWidth, gap.leftWingMaxWidth + 0.1)
            XCTAssertLessThanOrEqual(plan.rightWingWidth, gap.rightWingMaxWidth(totalBarWidth: width) + 0.1)
        }
    }

    func testPlanSplitSupportsMultiRowDeclarativeJSONConfig() throws {
        let now = Date(timeIntervalSince1970: 1_795_400_000)
        let sample = ComposerStatusBarPreviewFixtures.makeSampleSnapshot(now: now)
        let twoRowJSON = """
        {
          "version": 1,
          "enabled": true,
          "rows": [
            { "items": [{ "type": "context" }, { "type": "quota_5h" }, { "type": "speed", "align": "right" }] },
            { "items": [{ "type": "cache" }, { "type": "compact" }, { "type": "session", "align": "right" }] }
          ]
        }
        """
        let config = try ComposerStatusBarConfig.decode(from: Data(twoRowJSON.utf8))
        let multiRowModel = ComposerStatusBarDeclarativeRenderer.render(
            config: config,
            snapshot: sample,
            preferences: .defaultPreferences,
            availableWidth: 680,
            now: now
        )
        XCTAssertEqual(multiRowModel.rows.count, 2)

        let bar = CGRect(x: 1000, y: 142, width: 680, height: multiRowModel.computedBarHeight)
        let ball = CGRect(x: 1323, y: 138, width: 34, height: 34)
        let gap = try XCTUnwrap(
            ComposerStatusBarSplitPlanner.resolveSplitGap(obstacleRectCocoa: ball, barFrameCocoa: bar)
        )
        let plan = ComposerStatusBarSplitPlanner.planSplit(
            displayModel: multiRowModel,
            barWidth: 680,
            gap: gap
        )
        XCTAssertEqual(plan.rows.count, 2)
        for row in plan.rows {
            XCTAssertFalse(row.leftSegments.isEmpty)
        }
        XCTAssertLessThanOrEqual(plan.leftWingWidth, gap.leftWingMaxWidth + 0.1)
        XCTAssertLessThanOrEqual(plan.rightWingWidth, gap.rightWingMaxWidth(totalBarWidth: 680) + 0.1)
    }

    func testSolveLayoutSplitsInteractiveRectsForPassthroughAndRaisesOnUltraNarrow() throws {
        let wideComposer = CGRect(x: 1084, y: 54, width: 768, height: 82)
        let centerBallCocoa = CGRect(x: 1451, y: 142, width: 34, height: 34)
        let layout = try XCTUnwrap(
            ComposerStatusBarLayoutCalculator.solveLayout(
                composerFrameCocoa: wideComposer,
                hostFrameCocoa: hostFrame,
                visibleScreenFrame: hostFrame,
                floatingControlFrameCocoa: centerBallCocoa,
                splitWingWidthsProvider: { _, _ in (280, 260) }
            )
        )
        XCTAssertNotNil(layout.splitGap)
        XCTAssertEqual(layout.verticalAvoidanceOffset, 0, accuracy: 0.1)
        XCTAssertEqual(layout.interactiveRectsInPanel.count, 2)

        let ballCenterInPanel = CGPoint(
            x: centerBallCocoa.midX - layout.panelEnvelopeFrame.minX,
            y: centerBallCocoa.midY - layout.panelEnvelopeFrame.minY
        )
        for rect in layout.interactiveRectsInPanel {
            XCTAssertFalse(rect.contains(ballCenterInPanel))
            XCTAssertTrue(layout.barRectInPanel.insetBy(dx: -0.5, dy: -0.5).contains(rect))
        }
        XCTAssertEqual(layout.interactiveRectsInPanel[0].width, 280, accuracy: 0.5)
        XCTAssertEqual(layout.interactiveRectsInPanel[1].width, 260, accuracy: 0.5)

        let ultraNarrowComposer = CGRect(x: 1200, y: 54, width: 242, height: 82)
        let narrowBall = CGRect(x: 1304, y: 142, width: 34, height: 34)
        let raisedLayout = try XCTUnwrap(
            ComposerStatusBarLayoutCalculator.solveLayout(
                composerFrameCocoa: ultraNarrowComposer,
                hostFrameCocoa: hostFrame,
                visibleScreenFrame: hostFrame,
                floatingControlFrameCocoa: narrowBall
            )
        )
        XCTAssertNil(raisedLayout.splitGap)
        XCTAssertGreaterThan(raisedLayout.verticalAvoidanceOffset, 0)
        XCTAssertGreaterThanOrEqual(
            raisedLayout.barFrameCocoa.minY,
            narrowBall.maxY + ComposerStatusBarLayoutCalculator.verticalGap - 0.5
        )
        XCTAssertEqual(raisedLayout.interactiveRectsInPanel, [raisedLayout.barRectInPanel])
    }

    func testFloatingBottomScrollButtonGeometryAndCSSVisibilityPredicates() {
        let composerQuartz = CGRect(x: 1084, y: 1334, width: 768, height: 82)
        let expectedZone = ComposerPopupOverlapGeometry.expectedBarZoneQuartz(
            composerQuartz: composerQuartz,
            barHeight: 26
        )

        let validBall = CGRect(x: 1451, y: 1296, width: 34, height: 34)
        XCTAssertTrue(
            ComposerPopupOverlapGeometry.isFloatingBottomScrollButtonRect(
                validBall,
                expectedBarZone: expectedZone,
                composerQuartz: composerQuartz
            )
        )

        let hugeBanner = CGRect(x: 1200, y: 1296, width: 300, height: 34)
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.isFloatingBottomScrollButtonRect(
                hugeBanner,
                expectedBarZone: expectedZone,
                composerQuartz: composerQuartz
            )
        )

        let edgeButton = CGRect(x: 1088, y: 1296, width: 30, height: 30)
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.isFloatingBottomScrollButtonRect(
                edgeButton,
                expectedBarZone: expectedZone,
                composerQuartz: composerQuartz
            )
        )
    }

    func testFloatingBottomScrollCSSVisibilityPredicates() {
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.isHiddenByCSSClassList(
                ["absolute bottom-0 z-10 pointer-events-none left-4"],
                allowPointerEventsNone: true
            )
        )
        XCTAssertTrue(
            ComposerPopupOverlapGeometry.isHiddenByCSSClassList(
                ["rounded-full pointer-events-none opacity-0 transition"],
                allowPointerEventsNone: false
            )
        )
        XCTAssertTrue(
            ComposerPopupOverlapGeometry.isHiddenByCSSClassList(
                ["rounded-full pointer-events-none"],
                allowPointerEventsNone: false
            )
        )
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.isHiddenByCSSClassList(
                ["rounded-full pointer-events-auto opacity-100"],
                allowPointerEventsNone: false
            )
        )
    }
}

/// 独立验证居中圆球几何与 AXGroup 兜底 CSS 类名判定（控制单测类体长度 ≤ 250 行）
final class ComposerStatusBarSplitGroupClassTests: XCTestCase {
    func testCenteredFloatingScrollBallRectPredicates() {
        let composerQuartz = CGRect(x: 1084, y: 1334, width: 768, height: 82)
        let expectedZone = ComposerPopupOverlapGeometry.expectedBarZoneQuartz(
            composerQuartz: composerQuartz,
            barHeight: 26
        )

        let centeredBall = CGRect(x: 1451, y: 1296, width: 34, height: 34)
        let slightlyRaisedBall = CGRect(x: 1451, y: 1282, width: 34, height: 34)
        XCTAssertTrue(
            ComposerPopupOverlapGeometry.isCenteredFloatingScrollBallRect(
                centeredBall,
                expectedBarZone: expectedZone,
                composerQuartz: composerQuartz
            )
        )
        XCTAssertTrue(
            ComposerPopupOverlapGeometry.isCenteredFloatingScrollBallRect(
                slightlyRaisedBall,
                expectedBarZone: expectedZone,
                composerQuartz: composerQuartz
            )
        )

        let wideReviewBtn = CGRect(x: 1400, y: 1296, width: 120, height: 30)
        let sideButton = CGRect(x: 1120, y: 1296, width: 32, height: 32)
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.isCenteredFloatingScrollBallRect(
                wideReviewBtn,
                expectedBarZone: expectedZone,
                composerQuartz: composerQuartz
            )
        )
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.isCenteredFloatingScrollBallRect(
                sideButton,
                expectedBarZone: expectedZone,
                composerQuartz: composerQuartz
            )
        )
    }

    func testFloatingBallFallbackGroupClassPredicates() {
        XCTAssertTrue(
            ComposerPopupOverlapGeometry.isFloatingBallFallbackGroupClassList(
                ["rounded-full cursor-pointer shadow-md flex items-center justify-center"]
            )
        )
        XCTAssertTrue(
            ComposerPopupOverlapGeometry.isFloatingBallFallbackGroupClassList(
                ["rounded-full z-20 bg-card border"]
            )
        )
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.isFloatingBallFallbackGroupClassList(
                ["rounded-full w-2 h-2 bg-muted"]
            )
        )
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.isFloatingBallFallbackGroupClassList(
                ["flex items-center justify-center cursor-pointer"]
            )
        )
    }

    func testWide756SplitKeepsWeeklyDetailAfterDroppingSession() throws {
        let now = Date(timeIntervalSince1970: 1_795_400_000)
        let sample = ComposerStatusBarPreviewFixtures.makeSampleSnapshot(now: now)
        let model756 = ComposerStatusBarEvaluator.evaluate(
            snapshot: sample,
            preferences: .defaultPreferences,
            availableWidth: 756,
            now: now
        )
        let bar756 = CGRect(x: 1090, y: 142, width: 756, height: 26)
        let ball756 = CGRect(x: 1451, y: 138, width: 34, height: 34)
        let gap756 = try XCTUnwrap(
            ComposerStatusBarSplitPlanner.resolveSplitGap(obstacleRectCocoa: ball756, barFrameCocoa: bar756)
        )
        let plan756 = ComposerStatusBarSplitPlanner.planSplit(
            displayModel: model756,
            barWidth: 756,
            gap: gap756
        )
        let row756 = try XCTUnwrap(plan756.rows.first)
        let weeklySeg = try XCTUnwrap(row756.rightSegments.first(where: { $0.id == "quota_weekly" }))
        XCTAssertEqual(weeklySeg.detail, "4d17h")
        XCTAssertFalse(row756.rightSegments.contains(where: { $0.id == "session" }))

        let style = model756.style.clamped()
        var rightEstimated = style.horizontalPadding * 2
        for (idx, seg) in row756.rightSegments.enumerated() {
            if idx > 0 {
                rightEstimated += style.itemSpacing + (style.showDividers ? (0.5 + style.itemSpacing) : 0)
            }
            rightEstimated += ComposerStatusBarSplitPlanner.estimateSegmentWidth(seg, style: style)
        }
        XCTAssertLessThanOrEqual(rightEstimated, gap756.rightWingMaxWidth(totalBarWidth: 756) + 0.1)
    }
}
