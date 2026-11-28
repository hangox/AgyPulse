import CoreGraphics
import XCTest
@testable import AgyPulseCore

/// 状态条「向下沉降淡出」离场轨迹规划单测（与向上浮现互为镜像）
final class ComposerStatusBarDismissTests: XCTestCase {
    func testPopupAvoidanceDismissSlidesDownwardWithPopupFadeDuration() {
        let current = CGPoint(x: 320, y: 180)
        let plan = ComposerStatusBarRevealPlanner.planDismiss(
            currentOrigin: current,
            isPopupAvoidance: true,
            reduceMotion: false
        )

        XCTAssertTrue(plan.shouldSlide)
        XCTAssertEqual(plan.startOrigin, current)
        XCTAssertEqual(
            plan.targetOrigin,
            CGPoint(x: current.x, y: current.y - AgyMotion.statusBarDismissDropOffsetPt)
        )
        XCTAssertEqual(plan.fadeDuration, AgyMotion.statusBarPopupDismissFadeOutSec, accuracy: 0.0001)
    }

    func testHostTransitionDismissSlidesDownwardWithHostFadeDuration() {
        let current = CGPoint(x: 440, y: 240)
        let plan = ComposerStatusBarRevealPlanner.planDismiss(
            currentOrigin: current,
            isPopupAvoidance: false,
            reduceMotion: false
        )

        XCTAssertTrue(plan.shouldSlide)
        XCTAssertEqual(plan.startOrigin, current)
        XCTAssertEqual(plan.targetOrigin, CGPoint(x: current.x, y: current.y - 10.0))
        XCTAssertEqual(plan.fadeDuration, AgyMotion.statusBarHostDismissFadeOutSec, accuracy: 0.0001)
    }

    func testReduceMotionDismissStaysInPlaceWithFadeOnly() {
        let current = CGPoint(x: 512, y: 260)
        let plan = ComposerStatusBarRevealPlanner.planDismiss(
            currentOrigin: current,
            isPopupAvoidance: true,
            reduceMotion: true
        )

        XCTAssertFalse(plan.shouldSlide)
        XCTAssertEqual(plan.startOrigin, current)
        XCTAssertEqual(plan.targetOrigin, current)
        XCTAssertEqual(plan.fadeDuration, AgyMotion.statusBarPopupDismissFadeOutSec, accuracy: 0.0001)
    }
}
