import CoreGraphics
import XCTest
@testable import AgyPulseCore

/// 输入框同应用最大化覆盖穿透检测与迷你悬浮胶囊过滤单元测试
final class ComposerExposureEvaluatorTests: XCTestCase {
    private let hostFrame = CGRect(x: 0, y: 0, width: 1512, height: 949)
    private let standardComposerRect = CGRect(x: 240, y: 780, width: 420, height: 96)

    func testSampleHitTestPointsCoverLeftMidRightInsideComposerBody() {
        let points = ComposerExposureEvaluator.sampleHitTestPointsQuartz(
            for: standardComposerRect,
            hostFrameQuartz: hostFrame
        )
        XCTAssertEqual(points.count, 3)
        XCTAssertEqual(points[0].x, 240 + 420 * 0.25, accuracy: 0.5)
        XCTAssertEqual(points[1].x, standardComposerRect.midX, accuracy: 0.5)
        XCTAssertEqual(points[2].x, 240 + 420 * 0.75, accuracy: 0.5)
        for pt in points {
            XCTAssertEqual(pt.y, 780 + 24, accuracy: 0.5)
            XCTAssertTrue(standardComposerRect.contains(pt))
        }
    }

    func testAllThreePointsCoveredByMaximizedSameAppOverlayReturnsHidden() {
        let outcomes: [ComposerPointHitOutcome] = [
            .coveredBySameAppOverlay,
            .coveredBySameAppOverlay,
            .coveredBySameAppOverlay,
        ]
        XCTAssertFalse(ComposerExposureEvaluator.isComposerExposed(hitOutcomes: outcomes))
    }

    func testSinglePointBlockedBySmallButtonStillKeepsComposerVisible() {
        let outcomes: [ComposerPointHitOutcome] = [
            .coveredBySameAppOverlay,
            .exposedOrSelfCompanion,
            .exposedOrSelfCompanion,
        ]
        XCTAssertTrue(ComposerExposureEvaluator.isComposerExposed(hitOutcomes: outcomes))
    }

    func testSamplePointHittingOwnAppAgyPulseDoesNotFalseHide() {
        let outcomes: [ComposerPointHitOutcome] = [
            .coveredBySameAppOverlay,
            .exposedOrSelfCompanion,
            .coveredBySameAppOverlay,
        ]
        XCTAssertTrue(ComposerExposureEvaluator.isComposerExposed(hitOutcomes: outcomes))
        XCTAssertTrue(
            ComposerExposureEvaluator.isComposerExposed(
                hitOutcomes: [.coveredBySameAppOverlay, .inconclusive, .coveredBySameAppOverlay]
            )
        )
    }

    func testCollapsedMiniAskCapsuleIsFilteredWhileStandardNarrowComposerPasses() {
        // 底部居中 200x42 迷你悬浮 `[ Ask anything ]` 胶囊（无完整工具栏）
        let miniCapsule = ComposerCandidateDescriptor(
            id: 0,
            tier: .textAreaFallback,
            frameQuartz: CGRect(x: 656, y: 890, width: 200, height: 42),
            isFocused: true,
            signals: ComposerSemanticSignals(hasMainPlaceholder: true)
        )
        // 标准 320x88 窄聊天框（高度 >= 52 且通常带有模型/权限选择栏）
        let narrowStandardBox = ComposerCandidateDescriptor(
            id: 1,
            tier: .primaryDOMId,
            frameQuartz: CGRect(x: 240, y: 800, width: 320, height: 88),
            isFocused: false,
            signals: ComposerSemanticSignals(hasModelSelector: true, hasMainPlaceholder: true)
        )

        XCTAssertTrue(
            ComposerExposureEvaluator.isCollapsedFloatingAskCapsule(
                frameQuartz: miniCapsule.frameQuartz,
                signals: miniCapsule.signals,
                hostFrameQuartz: hostFrame
            )
        )
        XCTAssertNil(
            ComposerCandidateEvaluator.selectBestCandidateIndex(
                from: [miniCapsule],
                hostFrameQuartz: hostFrame
            )
        )

        XCTAssertFalse(
            ComposerExposureEvaluator.isCollapsedFloatingAskCapsule(
                frameQuartz: narrowStandardBox.frameQuartz,
                signals: narrowStandardBox.signals,
                hostFrameQuartz: hostFrame
            )
        )
        XCTAssertEqual(
            ComposerCandidateEvaluator.selectBestCandidateIndex(
                from: [miniCapsule, narrowStandardBox],
                hostFrameQuartz: hostFrame
            ),
            1
        )
    }

    func testRestoringFromMaximizedOverlayRecoversExposureVisibility() {
        let coveredOutcomes: [ComposerPointHitOutcome] = [
            .coveredBySameAppOverlay,
            .coveredBySameAppOverlay,
            .coveredBySameAppOverlay,
        ]
        XCTAssertFalse(ComposerExposureEvaluator.isComposerExposed(hitOutcomes: coveredOutcomes))

        let restoredOutcomes: [ComposerPointHitOutcome] = [
            .exposedOrSelfCompanion,
            .exposedOrSelfCompanion,
            .exposedOrSelfCompanion,
        ]
        XCTAssertTrue(ComposerExposureEvaluator.isComposerExposed(hitOutcomes: restoredOutcomes))
    }
}
