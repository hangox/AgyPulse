import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// 状态条 ⇄ 抽屉 Spatial Morph（方案 1 真搬家零重复）纯逻辑与几何采样单测
final class ComposerStatusBarDrawerMorphTests: XCTestCase {
    func testResolvableMorphSlotsMatchesStandardAndSkipsMissingCustomSlots() {
        let standardDisplay = makeDisplayModel(
            segmentIDs: ["context", "quota_5h", "quota_weekly", "session", "today", "speed"]
        )
        let fullSlots = ComposerStatusBarDrawerMorphPlanner.resolvableMorphSlots(
            displayModel: standardDisplay,
            needsScrollFallback: false
        )
        XCTAssertEqual(fullSlots, Set(DrawerMorphSlot.allCases))

        let scrollBlocked = ComposerStatusBarDrawerMorphPlanner.resolvableMorphSlots(
            displayModel: standardDisplay,
            needsScrollFallback: true
        )
        XCTAssertTrue(scrollBlocked.isEmpty)

        let customDisplay = makeDisplayModel(
            segmentIDs: ["context", "session", "speed"],
            showActivityDot: false
        )
        let partialSlots = ComposerStatusBarDrawerMorphPlanner.resolvableMorphSlots(
            displayModel: customDisplay,
            needsScrollFallback: false
        )
        XCTAssertEqual(partialSlots, [.context, .session, .speed])

        // 4 列模式（隐藏今日列）与 3 列模式（同时隐藏本会话与今日列）下的飞行槽位抑制
        let fourColSlots = ComposerStatusBarDrawerMorphPlanner.resolvableMorphSlots(
            displayModel: standardDisplay,
            needsScrollFallback: false,
            showsSessionInSummary: true,
            showsTodayInSummary: false
        )
        XCTAssertFalse(fourColSlots.contains(.today))
        XCTAssertTrue(fourColSlots.contains(.session))

        let threeColSlots = ComposerStatusBarDrawerMorphPlanner.resolvableMorphSlots(
            displayModel: standardDisplay,
            needsScrollFallback: false,
            showsSessionInSummary: false,
            showsTodayInSummary: false
        )
        XCTAssertFalse(threeColSlots.contains(.session))
        XCTAssertFalse(threeColSlots.contains(.today))

        let weeklyOnlySlots = ComposerStatusBarDrawerMorphPlanner.resolvableMorphSlots(
            displayModel: standardDisplay,
            needsScrollFallback: false,
            shows5hInSummary: false,
            showsSessionInSummary: true,
            showsTodayInSummary: true
        )
        XCTAssertFalse(weeklyOnlySlots.contains(.quota5h))
        XCTAssertTrue(weeklyOnlySlots.contains(.quotaWeekly))
        XCTAssertTrue(weeklyOnlySlots.contains(.session))
        XCTAssertTrue(weeklyOnlySlots.contains(.today))
    }

    func testFlightSampleConvergesAtEndpointsAndStaysInsideDrawerCeiling() {
        let sourceRect = CGRect(x: 90, y: 318, width: 32, height: 14)
        let targetRect = CGRect(x: 18, y: 42, width: 64, height: 30)

        let contextRequest = DrawerMorphFlightRequest(
            slot: .context,
            sourceRect: sourceRect,
            targetRect: targetRect,
            sourceFontSize: 11.5,
            targetFontSize: 27,
            textsEqual: true
        )
        let atStart = ComposerStatusBarDrawerMorphPlanner.flightSample(request: contextRequest, globalProgress: 0.0)
        XCTAssertEqual(atStart.center.x, sourceRect.midX, accuracy: 0.01)
        XCTAssertEqual(atStart.center.y, sourceRect.midY, accuracy: 0.01)
        XCTAssertEqual(atStart.targetScale, 11.5 / 27.0, accuracy: 0.001)

        let atEnd = ComposerStatusBarDrawerMorphPlanner.flightSample(request: contextRequest, globalProgress: 1.0)
        XCTAssertEqual(atEnd.center.x, targetRect.midX, accuracy: 0.01)
        XCTAssertEqual(atEnd.center.y, targetRect.midY, accuracy: 0.01)
        XCTAssertEqual(atEnd.targetScale, 1.0, accuracy: 0.001)

        var prevY = sourceRect.midY
        let speedRequest = DrawerMorphFlightRequest(
            slot: .speed,
            sourceRect: sourceRect,
            targetRect: targetRect,
            sourceFontSize: 11.5,
            targetFontSize: 20,
            textsEqual: false
        )
        for step in 1...10 {
            let p = CGFloat(step) / 10.0
            let sample = ComposerStatusBarDrawerMorphPlanner.flightSample(request: speedRequest, globalProgress: p)
            XCTAssertLessThanOrEqual(sample.center.y, prevY + 0.001)
            XCTAssertGreaterThanOrEqual(sample.center.y, targetRect.midY - 0.001)
            prevY = sample.center.y
        }
    }

    func testFlightSampleCrossfadesDifferingTextsAndPreservesIdenticalTexts() {
        let src = CGRect(x: 120, y: 318, width: 42, height: 14)
        let dst = CGRect(x: 18, y: 120, width: 64, height: 24)

        let identicalRequest = DrawerMorphFlightRequest(
            slot: .context,
            sourceRect: src,
            targetRect: dst,
            sourceFontSize: 11.5,
            targetFontSize: 27,
            textsEqual: true
        )
        let identicalMid = ComposerStatusBarDrawerMorphPlanner.flightSample(request: identicalRequest, globalProgress: 0.25)
        XCTAssertEqual(identicalMid.sourceOpacity, 0.0, accuracy: 0.001)
        XCTAssertEqual(identicalMid.targetOpacity, 1.0, accuracy: 0.001)

        let diffRequest = DrawerMorphFlightRequest(
            slot: .quota5h,
            sourceRect: src,
            targetRect: dst,
            sourceFontSize: 11.5,
            targetFontSize: 20,
            textsEqual: false
        )
        let diffStart = ComposerStatusBarDrawerMorphPlanner.flightSample(request: diffRequest, globalProgress: 0.0)
        XCTAssertEqual(diffStart.sourceOpacity, 1.0, accuracy: 0.001)
        XCTAssertEqual(diffStart.targetOpacity, 0.0, accuracy: 0.001)

        let diffMid = ComposerStatusBarDrawerMorphPlanner.flightSample(request: diffRequest, globalProgress: 0.25)
        XCTAssertGreaterThan(diffMid.sourceOpacity, 0.0)
        XCTAssertGreaterThan(diffMid.targetOpacity, 0.0)

        let diffEnd = ComposerStatusBarDrawerMorphPlanner.flightSample(request: diffRequest, globalProgress: 1.0)
        XCTAssertEqual(diffEnd.sourceOpacity, 0.0, accuracy: 0.001)
        XCTAssertEqual(diffEnd.targetOpacity, 1.0, accuracy: 0.001)
    }

    func testStageOpacitiesAndReduceMotionAndRemainingFooterSegments() {
        let reduced = ComposerStatusBarDrawerMorphPlanner.stageOpacities(
            globalProgress: 0.5,
            isPresented: true,
            reduceMotion: true,
            renderDrawerShell: true
        )
        XCTAssertFalse(reduced.isFlightActive)
        XCTAssertEqual(reduced.drawerShellOpacity, 1.0, accuracy: 0.001)
        XCTAssertEqual(reduced.collapsedBarOpacity, 0.0, accuracy: 0.001)

        let restingStart = ComposerStatusBarDrawerMorphPlanner.stageOpacities(
            globalProgress: 0.0,
            isPresented: false,
            reduceMotion: false,
            renderDrawerShell: false
        )
        XCTAssertFalse(restingStart.isFlightActive)
        XCTAssertEqual(restingStart.collapsedBarOpacity, 1.0, accuracy: 0.001)

        let inFlight = ComposerStatusBarDrawerMorphPlanner.stageOpacities(
            globalProgress: 0.45,
            isPresented: true,
            reduceMotion: false,
            renderDrawerShell: true
        )
        XCTAssertTrue(inFlight.isFlightActive)
        XCTAssertEqual(inFlight.drawerShellOpacity, 1.0, accuracy: 0.001)
        XCTAssertEqual(inFlight.collapsedBarOpacity, 0.0, accuracy: 0.001)

        let restingEnd = ComposerStatusBarDrawerMorphPlanner.stageOpacities(
            globalProgress: 1.0,
            isPresented: true,
            reduceMotion: false,
            renderDrawerShell: true
        )
        XCTAssertFalse(restingEnd.isFlightActive)
        XCTAssertEqual(restingEnd.footerOpacity, 1.0, accuracy: 0.001)

        let fullDisplay = makeDisplayModel(
            segmentIDs: ["context", "quota_5h", "quota_weekly", "cache", "compact", "session", "today", "custom_a", "speed"]
        )
        // 3 列模式：session 与 today 均落底栏
        let threeColFooter = ComposerStatusBarDrawerMorphPlanner.remainingFooterSegments(
            from: fullDisplay, showsSessionInSummary: false, showsTodayInSummary: false, limit: 3
        )
        XCTAssertEqual(threeColFooter.map(\.id), ["session", "today", "custom_a"])
        // 4 列模式：session 上移，仅 today 落底栏
        let fourColFooter = ComposerStatusBarDrawerMorphPlanner.remainingFooterSegments(
            from: fullDisplay, showsSessionInSummary: true, showsTodayInSummary: false, limit: 3
        )
        XCTAssertEqual(fourColFooter.map(\.id), ["today", "custom_a"])
        // 5 列模式：session 与 today 均上移，底栏仅余 custom_a
        let fiveColFooter = ComposerStatusBarDrawerMorphPlanner.remainingFooterSegments(
            from: fullDisplay, showsSessionInSummary: true, showsTodayInSummary: true, limit: 3
        )
        XCTAssertEqual(fiveColFooter.map(\.id), ["custom_a"])
    }

    func testKineticPlannerStartsAtZeroAndReachesFullAtEnd() {
        let zero = ComposerStatusBarDrawerKineticPlanner.resolve(
            revealProgress: 0.0,
            kineticProgress: 0.0,
            reduceMotion: false
        )
        XCTAssertEqual(zero.horizontalDividerScale, 0.0, accuracy: 0.001)
        XCTAssertEqual(zero.verticalDividerScale, 0.0, accuracy: 0.001)
        XCTAssertEqual(zero.contextBarFill, 0.0, accuracy: 0.001)
        XCTAssertEqual(zero.compactLineScale, 0.0, accuracy: 0.001)
        XCTAssertEqual(zero.quota5hBarFill, 0.0, accuracy: 0.001)
        XCTAssertEqual(zero.quotaWeeklyBarFill, 0.0, accuracy: 0.001)
        XCTAssertEqual(zero.trajectoryThresholdDraw, 0.0, accuracy: 0.001)
        XCTAssertEqual(zero.trajectoryLineDraw, 0.0, accuracy: 0.001)
        XCTAssertEqual(zero.trajectoryEndDotScale, 0.0, accuracy: 0.001)
        XCTAssertEqual(zero.footerHandleScale, 0.0, accuracy: 0.001)
        XCTAssertEqual(zero.sparkBarFill(index: 0, count: 6), 0.0, accuracy: 0.001)
        XCTAssertEqual(zero.topDeltaRowReveal(index: 0), 0.0, accuracy: 0.001)
        XCTAssertEqual(zero.topDeltaBarFill(index: 0), 0.0, accuracy: 0.001)

        let full = ComposerStatusBarDrawerKineticPlanner.resolve(
            revealProgress: 1.0,
            kineticProgress: 1.0,
            reduceMotion: false
        )
        XCTAssertEqual(full.horizontalDividerScale, 1.0, accuracy: 0.001)
        XCTAssertEqual(full.verticalDividerScale, 1.0, accuracy: 0.001)
        XCTAssertEqual(full.contextBarFill, 1.0, accuracy: 0.001)
        XCTAssertEqual(full.compactLineScale, 1.0, accuracy: 0.001)
        XCTAssertEqual(full.quota5hBarFill, 1.0, accuracy: 0.001)
        XCTAssertEqual(full.quotaWeeklyBarFill, 1.0, accuracy: 0.001)
        XCTAssertEqual(full.trajectoryThresholdDraw, 1.0, accuracy: 0.001)
        XCTAssertEqual(full.trajectoryLineDraw, 1.0, accuracy: 0.001)
        XCTAssertEqual(full.trajectoryEndDotScale, 1.0, accuracy: 0.001)
        XCTAssertEqual(full.footerHandleScale, 1.0, accuracy: 0.001)
        for idx in 0..<6 {
            XCTAssertEqual(full.sparkBarFill(index: idx, count: 6), 1.0, accuracy: 0.001)
        }
        for idx in 0..<4 {
            XCTAssertEqual(full.topDeltaRowReveal(index: idx), 1.0, accuracy: 0.001)
            XCTAssertEqual(full.topDeltaBarFill(index: idx), 1.0, accuracy: 0.001)
        }
    }

    func testKineticPlannerStaggersSparkBarsAndTrajectoryDotsAndTopDeltas() {
        let mid = ComposerStatusBarDrawerKineticPlanner.resolve(
            revealProgress: 0.65,
            kineticProgress: 0.45,
            reduceMotion: false
        )
        XCTAssertGreaterThan(mid.sparkBarFill(index: 0, count: 6), mid.sparkBarFill(index: 5, count: 6))
        XCTAssertGreaterThan(mid.topDeltaRowReveal(index: 0), mid.topDeltaRowReveal(index: 3))
        XCTAssertGreaterThan(mid.topDeltaBarFill(index: 0), mid.topDeltaBarFill(index: 3))
        XCTAssertGreaterThan(mid.trajectoryLineDraw, 0.0)
        XCTAssertLessThan(mid.trajectoryLineDraw, 0.85)
        XCTAssertEqual(mid.trajectoryPointPopScale(normalizedX: 0.90), 0.0, accuracy: 0.001)
        XCTAssertGreaterThan(mid.trajectoryPointPopScale(normalizedX: 0.15), 0.5)
    }

    func testKineticPlannerHonorsReduceMotionImmediately() {
        let reduced = ComposerStatusBarDrawerKineticPlanner.resolve(
            revealProgress: 0.2,
            kineticProgress: 0.1,
            reduceMotion: true
        )
        XCTAssertEqual(reduced, .full)
        XCTAssertEqual(reduced.trajectoryLineDraw, 1.0, accuracy: 0.001)
        XCTAssertEqual(reduced.sparkBarFill(index: 5, count: 6), 1.0, accuracy: 0.001)
        XCTAssertEqual(reduced.topDeltaBarFill(index: 3), 1.0, accuracy: 0.001)
        XCTAssertEqual(reduced.trajectoryPointPopScale(normalizedX: 0.99), 1.0, accuracy: 0.001)
    }
}

private extension ComposerStatusBarDrawerMorphTests {
    func makeDisplayModel(
        segmentIDs: [String],
        showActivityDot: Bool = true
    ) -> ComposerStatusBarDisplayModel {
        let leading = segmentIDs.dropLast().map {
            ComposerStatusBarSegment(id: $0, label: $0, value: "88%", detail: nil, tone: .healthy)
        }
        let trailing = segmentIDs.last.map {
            [ComposerStatusBarSegment(id: $0, label: "", value: "126 t/s", detail: nil, tone: .accent)]
        } ?? []
        var style = ComposerStatusBarStyleSpec.defaultStyle
        style.showActivityDot = showActivityDot
        return ComposerStatusBarDisplayModel(
            rows: [ComposerStatusBarRow(id: "row-0", leading: leading, trailing: trailing)],
            style: style,
            tooltipText: "",
            activityState: .streaming
        )
    }
}
