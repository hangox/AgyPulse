import CoreGraphics
import XCTest
@testable import AgyPulseCore

/// 二阶阻尼弹簧动画器与宿主窗口延迟跟随策略单测
final class WindowFollowSpringTests: XCTestCase {
    func testUnderDampedSpringConvergesWithGentleOvershoot() {
        var spring = Spring2DAnimator(
            initialPosition: .zero,
            response: AgyMotion.windowFollowSpringResponse,
            dampingRatio: AgyMotion.windowFollowSpringDampingRatio
        )
        let target = CGPoint(x: 400, y: 200)
        spring.retarget(to: target)
        XCTAssertTrue(spring.isAnimating)

        var maxObservedX: Double = 0
        for _ in 0..<240 {
            let pos = spring.step(dt: 1.0 / 120.0)
            maxObservedX = max(maxObservedX, pos.x)
            if !spring.isAnimating { break }
        }

        XCTAssertFalse(spring.isAnimating)
        XCTAssertEqual(spring.position.x, target.x, accuracy: 0.01)
        XCTAssertEqual(spring.position.y, target.y, accuracy: 0.01)
        XCTAssertEqual(spring.velocity, .zero)
        XCTAssertGreaterThan(maxObservedX, target.x)
    }

    func testCriticallyAndOverDampedSpringsConvergeMonotonically() {
        let target = CGPoint(x: 300, y: 120)
        for damping in [1.0, 1.45] {
            var spring = Spring2DAnimator(
                initialPosition: .zero,
                response: 0.25,
                dampingRatio: damping
            )
            spring.retarget(to: target)
            for _ in 0..<360 {
                let pos = spring.step(dt: 1.0 / 120.0)
                XCTAssertLessThanOrEqual(pos.x, target.x + 0.001)
                XCTAssertLessThanOrEqual(pos.y, target.y + 0.001)
                if !spring.isAnimating { break }
            }
            XCTAssertFalse(spring.isAnimating)
            XCTAssertEqual(spring.position.x, target.x, accuracy: 0.01)
            XCTAssertEqual(spring.position.y, target.y, accuracy: 0.01)
        }
    }

    func testRetargetMidFlightPreservesMomentumAndConverges() {
        var spring = Spring2DAnimator(initialPosition: .zero)
        spring.retarget(to: CGPoint(x: 500, y: 0))

        for _ in 0..<10 {
            _ = spring.step(dt: 1.0 / 120.0)
        }
        let velocityBeforeRetarget = spring.velocity
        let posBeforeRetarget = spring.position
        XCTAssertGreaterThan(velocityBeforeRetarget.dx, 0)

        let secondTarget = CGPoint(x: 120, y: 260)
        spring.retarget(to: secondTarget)
        XCTAssertEqual(spring.velocity, velocityBeforeRetarget)
        XCTAssertEqual(spring.position, posBeforeRetarget)

        for _ in 0..<300 where spring.isAnimating {
            _ = spring.step(dt: 1.0 / 120.0)
        }
        XCTAssertFalse(spring.isAnimating)
        XCTAssertEqual(spring.position.x, secondTarget.x, accuracy: 0.01)
        XCTAssertEqual(spring.position.y, secondTarget.y, accuracy: 0.01)

        spring.snap(to: CGPoint(x: 42, y: 84))
        XCTAssertFalse(spring.isAnimating)
        XCTAssertEqual(spring.velocity, .zero)
        XCTAssertEqual(spring.position, CGPoint(x: 42, y: 84))
    }

    func testWindowFollowPolicyDecisions() {
        XCTAssertEqual(
            WindowFollowPolicy.decide(
                isPanelVisible: false,
                isDraggingAnchor: false,
                isLeftMouseButtonPressed: true,
                forceCommitDeferred: true
            ),
            .snapImmediately
        )
        XCTAssertEqual(
            WindowFollowPolicy.decide(
                isPanelVisible: true,
                isDraggingAnchor: true,
                isLeftMouseButtonPressed: true,
                forceCommitDeferred: false
            ),
            .snapImmediately
        )
        XCTAssertEqual(
            WindowFollowPolicy.decide(
                isPanelVisible: true,
                isDraggingAnchor: false,
                isLeftMouseButtonPressed: true,
                forceCommitDeferred: false
            ),
            .deferUntilMouseRelease
        )
        XCTAssertEqual(
            WindowFollowPolicy.decide(
                isPanelVisible: true,
                isDraggingAnchor: false,
                isLeftMouseButtonPressed: false,
                forceCommitDeferred: true
            ),
            .animateSpringImmediately
        )
        XCTAssertEqual(
            WindowFollowPolicy.decide(
                isPanelVisible: true,
                isDraggingAnchor: false,
                isLeftMouseButtonPressed: false,
                forceCommitDeferred: false
            ),
            .animateSpringDebounced
        )
    }
}

/// 宿主窗口切换过渡与按距离/出框分流的入场规划单测
final class WindowFollowEntryPlannerTests: XCTestCase {
    func testWindowFollowPolicyDuringHostTransition() {
        XCTAssertEqual(
            WindowFollowPolicy.decide(
                isPanelVisible: false,
                isDraggingAnchor: false,
                isLeftMouseButtonPressed: true,
                forceCommitDeferred: false,
                isHostWindowTransitioning: true
            ),
            .deferUntilMouseRelease
        )
        XCTAssertEqual(
            WindowFollowPolicy.decide(
                isPanelVisible: false,
                isDraggingAnchor: false,
                isLeftMouseButtonPressed: false,
                forceCommitDeferred: true,
                isHostWindowTransitioning: true
            ),
            .animateSpringImmediately
        )
        XCTAssertEqual(
            WindowFollowPolicy.decide(
                isPanelVisible: false,
                isDraggingAnchor: false,
                isLeftMouseButtonPressed: false,
                forceCommitDeferred: false,
                isHostWindowTransitioning: true
            ),
            .animateSpringDebounced
        )
        XCTAssertEqual(
            WindowFollowPolicy.decide(
                isPanelVisible: false,
                isDraggingAnchor: true,
                isLeftMouseButtonPressed: true,
                forceCommitDeferred: false,
                isHostWindowTransitioning: true
            ),
            .snapImmediately
        )
    }

    func testEntryPlannerFliesFromPreviousWhenWithinThresholdAndInsideHost() {
        let screen = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        let prevOrigin = CGPoint(x: 600, y: 200)
        let prevCenter = CGPoint(x: 820, y: 310)
        let targetOrigin = CGPoint(x: 720, y: 200)
        let targetCenter = CGPoint(x: 940, y: 310)
        let targetHost = CGRect(x: 120, y: 120, width: 900, height: 700)

        let plan = WindowFollowEntryPlanner.planEntry(
            WindowFollowEntryInput(
                anchorCorner: .bottomRight,
                previousEnvelopeOrigin: prevOrigin,
                previousAnchorCenter: prevCenter,
                previousScreenFrame: screen,
                targetEnvelopeOrigin: targetOrigin,
                targetAnchorCenter: targetCenter,
                targetHostFrame: targetHost,
                targetScreenFrame: screen
            )
        )

        XCTAssertEqual(plan.mode, .flyFromPreviousPosition)
        XCTAssertEqual(plan.startEnvelopeOrigin, prevOrigin)
        XCTAssertEqual(plan.targetEnvelopeOrigin, targetOrigin)

        let boundaryPlan = WindowFollowEntryPlanner.planEntry(
            WindowFollowEntryInput(
                anchorCorner: .bottomRight,
                previousEnvelopeOrigin: prevOrigin,
                previousAnchorCenter: CGPoint(x: 720, y: 310),
                previousScreenFrame: screen,
                targetEnvelopeOrigin: targetOrigin,
                targetAnchorCenter: CGPoint(x: 940, y: 310),
                targetHostFrame: targetHost,
                targetScreenFrame: screen
            )
        )
        XCTAssertEqual(boundaryPlan.mode, .flyFromPreviousPosition)
    }

    func testEntryPlannerSlidesFromRightEdgeWhenDistanceExceedsThreshold() {
        let screen = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        let targetHost = CGRect(x: 120, y: 120, width: 1200, height: 700)
        let targetOrigin = CGPoint(x: 900, y: 200)

        for corner in [AnchorCorner.bottomRight, .topRight] {
            let plan = WindowFollowEntryPlanner.planEntry(
                WindowFollowEntryInput(
                    anchorCorner: corner,
                    previousEnvelopeOrigin: CGPoint(x: 679, y: 200),
                    previousAnchorCenter: CGPoint(x: 700, y: 310),
                    previousScreenFrame: screen,
                    targetEnvelopeOrigin: targetOrigin,
                    targetAnchorCenter: CGPoint(x: 921, y: 310),
                    targetHostFrame: targetHost,
                    targetScreenFrame: screen
                )
            )
            XCTAssertEqual(plan.mode, .slideInFromHostEdge)
            XCTAssertEqual(
                plan.startEnvelopeOrigin,
                CGPoint(x: targetOrigin.x + AgyMotion.windowFollowEdgeSlideOffsetPt, y: targetOrigin.y)
            )
        }
    }

    func testEntryPlannerSlidesFromLeftEdgeWhenLeftHostFrameOrCrossedScreen() {
        let mainScreen = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        let secondaryScreen = CGRect(x: 1728, y: 0, width: 2560, height: 1440)
        let targetOrigin = CGPoint(x: 420, y: 260)

        for corner in [AnchorCorner.bottomLeft, .topLeft] {
            let leftBoxPlan = WindowFollowEntryPlanner.planEntry(
                WindowFollowEntryInput(
                    anchorCorner: corner,
                    previousEnvelopeOrigin: CGPoint(x: 270, y: 260),
                    previousAnchorCenter: CGPoint(x: 290, y: 320),
                    previousScreenFrame: mainScreen,
                    targetEnvelopeOrigin: targetOrigin,
                    targetAnchorCenter: CGPoint(x: 440, y: 320),
                    targetHostFrame: CGRect(x: 380, y: 150, width: 800, height: 600),
                    targetScreenFrame: mainScreen
                )
            )
            XCTAssertEqual(leftBoxPlan.mode, .slideInFromHostEdge)
            XCTAssertEqual(
                leftBoxPlan.startEnvelopeOrigin,
                CGPoint(x: targetOrigin.x - AgyMotion.windowFollowEdgeSlideOffsetPt, y: targetOrigin.y)
            )
        }

        let crossScreenPlan = WindowFollowEntryPlanner.planEntry(
            WindowFollowEntryInput(
                anchorCorner: .bottomLeft,
                previousEnvelopeOrigin: CGPoint(x: 350, y: 260),
                previousAnchorCenter: CGPoint(x: 1760, y: 320),
                previousScreenFrame: mainScreen,
                targetEnvelopeOrigin: targetOrigin,
                targetAnchorCenter: CGPoint(x: 1840, y: 320),
                targetHostFrame: CGRect(x: 1730, y: 150, width: 800, height: 600),
                targetScreenFrame: secondaryScreen
            )
        )
        XCTAssertEqual(crossScreenPlan.mode, .slideInFromHostEdge)
    }

    func testEntryPlannerSnapsDirectlyWhenReduceMotionEnabled() {
        let mainScreen = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        let secondaryScreen = CGRect(x: 1728, y: 0, width: 2560, height: 1440)
        let targetOrigin = CGPoint(x: 1900, y: 300)

        let plan = WindowFollowEntryPlanner.planEntry(
            WindowFollowEntryInput(
                anchorCorner: .bottomRight,
                previousEnvelopeOrigin: CGPoint(x: 200, y: 200),
                previousAnchorCenter: CGPoint(x: 400, y: 300),
                previousScreenFrame: mainScreen,
                targetEnvelopeOrigin: targetOrigin,
                targetAnchorCenter: CGPoint(x: 2100, y: 400),
                targetHostFrame: CGRect(x: 1800, y: 100, width: 900, height: 700),
                targetScreenFrame: secondaryScreen,
                reduceMotion: true
            )
        )

        XCTAssertEqual(plan.mode, .snapWithoutMotion)
        XCTAssertEqual(plan.startEnvelopeOrigin, targetOrigin)
        XCTAssertEqual(plan.targetEnvelopeOrigin, targetOrigin)
    }
}

/// 状态条出现「从下往上渐变浮现」入场轨迹规划单测
final class ComposerStatusBarRevealPlannerTests: XCTestCase {
    func testInitialRevealUsesBottomUpRiseAndRegularFadeDuration() {
        let target = CGPoint(x: 320, y: 180)
        let plan = ComposerStatusBarRevealPlanner.planReveal(
            targetOrigin: target,
            wasVisible: false,
            isRecoveringOpacity: false,
            isPopupRestore: false,
            reduceMotion: false
        )
        XCTAssertTrue(plan.shouldAnimate)
        XCTAssertEqual(plan.startOrigin, CGPoint(x: 320, y: 180 - AgyMotion.statusBarRevealRiseOffsetPt))
        XCTAssertEqual(plan.targetOrigin, target)
        XCTAssertEqual(plan.fadeDuration, AgyMotion.statusBarRevealFadeInSec, accuracy: 0.0001)
    }

    func testPopupRestoreAndMidFadeOutRecoveryUseExpectedFadeDurations() {
        let target = CGPoint(x: 400, y: 220)
        let popupRestore = ComposerStatusBarRevealPlanner.planReveal(
            targetOrigin: target,
            wasVisible: false,
            isRecoveringOpacity: false,
            isPopupRestore: true,
            reduceMotion: false
        )
        XCTAssertTrue(popupRestore.shouldAnimate)
        XCTAssertEqual(popupRestore.startOrigin.y, target.y - AgyMotion.statusBarRevealRiseOffsetPt, accuracy: 0.001)
        XCTAssertEqual(popupRestore.fadeDuration, AgyMotion.statusBarPopupRevealFadeInSec, accuracy: 0.0001)

        let midFadeRecover = ComposerStatusBarRevealPlanner.planReveal(
            targetOrigin: target,
            wasVisible: true,
            isRecoveringOpacity: true,
            isPopupRestore: false,
            reduceMotion: false
        )
        XCTAssertTrue(midFadeRecover.shouldAnimate)
        XCTAssertEqual(midFadeRecover.fadeDuration, AgyMotion.statusBarRevealFadeInSec, accuracy: 0.0001)
    }

    func testSteadyRealtimeUpdateAndReduceMotionSkipRevealAnimation() {
        let target = CGPoint(x: 512, y: 260)
        let steadyPlan = ComposerStatusBarRevealPlanner.planReveal(
            targetOrigin: target,
            wasVisible: true,
            isRecoveringOpacity: false,
            isPopupRestore: false,
            reduceMotion: false
        )
        XCTAssertFalse(steadyPlan.shouldAnimate)
        XCTAssertEqual(steadyPlan.startOrigin, target)
        XCTAssertEqual(steadyPlan.targetOrigin, target)
        XCTAssertEqual(steadyPlan.fadeDuration, 0)

        let reduceMotionPlan = ComposerStatusBarRevealPlanner.planReveal(
            targetOrigin: target,
            wasVisible: false,
            isRecoveringOpacity: true,
            isPopupRestore: false,
            reduceMotion: true
        )
        XCTAssertFalse(reduceMotionPlan.shouldAnimate)
        XCTAssertEqual(reduceMotionPlan.startOrigin, target)
        XCTAssertEqual(reduceMotionPlan.targetOrigin, target)
        XCTAssertEqual(reduceMotionPlan.fadeDuration, 0)
    }
}
