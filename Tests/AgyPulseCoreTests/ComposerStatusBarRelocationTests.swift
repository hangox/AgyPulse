import CoreGraphics
import XCTest
@testable import AgyPulseCore

/// 状态条跨会话输入框大幅跳变「先旧位沉降淡出、再新位渐变浮现」重定位规划单测
final class ComposerStatusBarRelocationTests: XCTestCase {
    private let hostFrame = CGRect(x: 100, y: 100, width: 1200, height: 860)

    private func makeLayout(
        for composerFrame: CGRect,
        floatingControlFrame: CGRect? = nil
    ) -> ComposerStatusBarLayout {
        guard let layout = ComposerStatusBarLayoutCalculator.solveLayout(
            composerFrameCocoa: composerFrame,
            hostFrameCocoa: hostFrame,
            floatingControlFrameCocoa: floatingControlFrame
        ) else {
            fatalError("测试夹具输入框布局求解失败: \(composerFrame)")
        }
        return layout
    }

    private func evaluateRelocation(
        from prevComposer: CGRect?,
        to nextComposer: CGRect,
        prevLayout: ComposerStatusBarLayout?,
        nextLayout: ComposerStatusBarLayout,
        wasVisible: Bool = true,
        isLeftMousePressed: Bool = false,
        isRecoveringOpacity: Bool = false
    ) -> Bool {
        ComposerStatusBarRelocationPlanner.shouldRelocateWithFade(
            ComposerStatusBarRelocationContext(
                previousComposerFrame: prevComposer,
                nextComposerFrame: nextComposer,
                previousLayout: prevLayout,
                nextLayout: nextLayout,
                wasVisible: wasVisible,
                isLeftMousePressed: isLeftMousePressed,
                isRecoveringOpacity: isRecoveringOpacity
            )
        )
    }

    func testSessionSwitchBottomAnchorJumpTriggersRelocationFade() {
        let blankSessionComposer = CGRect(x: 340, y: 420, width: 640, height: 110)
        let activeSessionComposer = CGRect(x: 340, y: 128, width: 640, height: 92)
        XCTAssertTrue(
            evaluateRelocation(
                from: blankSessionComposer,
                to: activeSessionComposer,
                prevLayout: makeLayout(for: blankSessionComposer),
                nextLayout: makeLayout(for: activeSessionComposer)
            )
        )
    }

    func testSplitPaneHorizontalMidXJumpTriggersRelocationFade() {
        let fullWidthComposer = CGRect(x: 300, y: 128, width: 760, height: 90)
        let splitPaneComposer = CGRect(x: 520, y: 128, width: 540, height: 90)
        XCTAssertTrue(
            evaluateRelocation(
                from: fullWidthComposer,
                to: splitPaneComposer,
                prevLayout: makeLayout(for: fullWidthComposer),
                nextLayout: makeLayout(for: splitPaneComposer)
            )
        )
    }

    func testSameBottomSameCenterLargeDraftHeightJumpTriggersRelocationFade() {
        let shortDraftComposer = CGRect(x: 340, y: 128, width: 640, height: 88)
        let tallDraftComposer = CGRect(x: 340, y: 128, width: 640, height: 220)
        XCTAssertTrue(
            evaluateRelocation(
                from: shortDraftComposer,
                to: tallDraftComposer,
                prevLayout: makeLayout(for: shortDraftComposer),
                nextLayout: makeLayout(for: tallDraftComposer)
            )
        )
    }

    func testTypingNewlineAndModeratePasteFollowRealtimeWithoutRelocation() {
        let baseComposer = CGRect(x: 340, y: 128, width: 640, height: 88)
        let newlineComposer = CGRect(x: 340, y: 128, width: 640, height: 108)
        let pasteComposer = CGRect(x: 340, y: 128, width: 640, height: 148)
        let baseLayout = makeLayout(for: baseComposer)

        XCTAssertFalse(
            evaluateRelocation(
                from: baseComposer,
                to: newlineComposer,
                prevLayout: baseLayout,
                nextLayout: makeLayout(for: newlineComposer)
            )
        )
        XCTAssertFalse(
            evaluateRelocation(
                from: baseComposer,
                to: pasteComposer,
                prevLayout: baseLayout,
                nextLayout: makeLayout(for: pasteComposer)
            )
        )
    }

    func testDraggingSidebarDividerWithPressedMouseFollowsRealtimeWithoutRelocation() {
        let beforeDragComposer = CGRect(x: 340, y: 128, width: 640, height: 90)
        let dragStep30 = CGRect(x: 400, y: 128, width: 580, height: 90)
        let dragStep60 = CGRect(x: 460, y: 128, width: 520, height: 90)
        let bottomJitter40 = CGRect(x: 340, y: 168, width: 640, height: 90)
        let baseLayout = makeLayout(for: beforeDragComposer)

        for candidate in [dragStep30, dragStep60, bottomJitter40] {
            XCTAssertFalse(
                evaluateRelocation(
                    from: beforeDragComposer,
                    to: candidate,
                    prevLayout: baseLayout,
                    nextLayout: makeLayout(for: candidate),
                    isLeftMousePressed: true
                )
            )
        }
    }

    func testLargeSessionSwitchJumpWhileMousePressedStillRelocatesWithFade() {
        let blankComposer = CGRect(x: 340, y: 400, width: 640, height: 100)
        let activeComposer = CGRect(x: 340, y: 160, width: 640, height: 90)
        let wideComposer = CGRect(x: 240, y: 160, width: 720, height: 90)
        let shiftedComposer = CGRect(x: 560, y: 160, width: 400, height: 90)

        XCTAssertTrue(
            evaluateRelocation(
                from: blankComposer,
                to: activeComposer,
                prevLayout: makeLayout(for: blankComposer),
                nextLayout: makeLayout(for: activeComposer),
                isLeftMousePressed: true
            )
        )
        XCTAssertTrue(
            evaluateRelocation(
                from: wideComposer,
                to: shiftedComposer,
                prevLayout: makeLayout(for: wideComposer),
                nextLayout: makeLayout(for: shiftedComposer),
                isLeftMousePressed: true
            )
        )
    }

    func testNarrowWindowFloatingControlAvoidanceDoesNotTriggerRelocation() {
        // 窄输入框下居中悬浮球无法切双翼，状态条整条上移避让，输入框本身未动
        let narrowComposer = CGRect(x: 420, y: 128, width: 220, height: 90)
        let normalLayout = makeLayout(for: narrowComposer, floatingControlFrame: nil)
        let obstacle = CGRect(x: 500, y: 220, width: 60, height: 110)
        let liftedLayout = makeLayout(for: narrowComposer, floatingControlFrame: obstacle)

        XCTAssertGreaterThan(liftedLayout.verticalAvoidanceOffset, 96.0)
        XCTAssertFalse(
            evaluateRelocation(
                from: narrowComposer,
                to: narrowComposer,
                prevLayout: normalLayout,
                nextLayout: liftedLayout
            )
        )
    }

    func testHiddenOrRecoveringPanelSkipsRelocationFade() {
        let blankComposer = CGRect(x: 340, y: 420, width: 640, height: 110)
        let activeComposer = CGRect(x: 340, y: 128, width: 640, height: 92)
        let prevLayout = makeLayout(for: blankComposer)
        let nextLayout = makeLayout(for: activeComposer)

        XCTAssertFalse(
            evaluateRelocation(
                from: blankComposer,
                to: activeComposer,
                prevLayout: prevLayout,
                nextLayout: nextLayout,
                wasVisible: false
            )
        )
        XCTAssertFalse(
            evaluateRelocation(
                from: blankComposer,
                to: activeComposer,
                prevLayout: prevLayout,
                nextLayout: nextLayout,
                isRecoveringOpacity: true
            )
        )
    }

    func testRelocationDismissPlanNormalAndReduceMotion() {
        let origin = CGPoint(x: 360, y: 210)
        let normalDismiss = ComposerStatusBarRevealPlanner.planDismiss(
            currentOrigin: origin,
            reason: .composerRelocation,
            reduceMotion: false
        )
        XCTAssertTrue(normalDismiss.shouldSlide)
        XCTAssertEqual(normalDismiss.startOrigin, origin)
        XCTAssertEqual(
            normalDismiss.targetOrigin,
            CGPoint(x: origin.x, y: origin.y - AgyMotion.statusBarDismissDropOffsetPt)
        )
        XCTAssertEqual(
            normalDismiss.fadeDuration,
            AgyMotion.statusBarRelocationDismissFadeOutSec,
            accuracy: 0.0001
        )

        let reduceMotionDismiss = ComposerStatusBarRevealPlanner.planDismiss(
            currentOrigin: origin,
            reason: .composerRelocation,
            reduceMotion: true
        )
        XCTAssertFalse(reduceMotionDismiss.shouldSlide)
        XCTAssertEqual(reduceMotionDismiss.startOrigin, origin)
        XCTAssertEqual(reduceMotionDismiss.targetOrigin, origin)
        XCTAssertEqual(
            reduceMotionDismiss.fadeDuration,
            AgyMotion.statusBarRelocationDismissFadeOutSec,
            accuracy: 0.0001
        )
    }

    func testRelocationRevealPlanNormalAndReduceMotion() {
        let targetOrigin = CGPoint(x: 420, y: 180)
        let normalReveal = ComposerStatusBarRelocationPlanner.planReveal(
            targetOrigin: targetOrigin,
            reduceMotion: false
        )
        XCTAssertTrue(normalReveal.shouldSlide)
        XCTAssertEqual(
            normalReveal.startOrigin,
            CGPoint(x: targetOrigin.x, y: targetOrigin.y - AgyMotion.statusBarRevealRiseOffsetPt)
        )
        XCTAssertEqual(normalReveal.targetOrigin, targetOrigin)
        XCTAssertEqual(
            normalReveal.fadeDuration,
            AgyMotion.statusBarRelocationRevealFadeInSec,
            accuracy: 0.0001
        )

        let reduceMotionReveal = ComposerStatusBarRelocationPlanner.planReveal(
            targetOrigin: targetOrigin,
            reduceMotion: true
        )
        XCTAssertFalse(reduceMotionReveal.shouldSlide)
        XCTAssertEqual(reduceMotionReveal.startOrigin, targetOrigin)
        XCTAssertEqual(reduceMotionReveal.targetOrigin, targetOrigin)
        XCTAssertEqual(
            reduceMotionReveal.fadeDuration,
            AgyMotion.statusBarRelocationReduceRevealSec,
            accuracy: 0.0001
        )
    }
}
