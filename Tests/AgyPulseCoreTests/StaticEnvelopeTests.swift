import AgyPulseCore
import XCTest

final class StaticEnvelopeTests: XCTestCase {
    func testBothTiersKeepAnchorInAllCornersOnOffsetDisplay() {
        let compact = DockAnchorCalculator.compactPanelEnvelopeSize
        XCTAssertEqual(compact, CGSize(width: 296, height: 140))
        let full = CGSize(width: 429, height: 848)
        XCTAssertLessThan(compact.width * compact.height, full.width * full.height * 0.15)
        for corner in AnchorCorner.allCases {
            let small = DockAnchorCalculator.solvePanelAndAnchorLayout(
                hostFrame: CGRect(x: -1700.5, y: -400, width: 1440, height: 920),
                anchorSize: DockAnchorCalculator.miniDotSize, panelSize: compact,
                anchor: DockAnchorPosition(corner: corner, dx: 0, dy: 9.5)
            )
            let large = DockAnchorCalculator.envelope(around: small.anchorFrame, direction: small.expandDirection, size: full)
            let timeline = DockAnchorCalculator.envelope(
                around: small.anchorFrame, direction: small.expandDirection, size: DockAnchorCalculator.timelinePanelEnvelopeSize
            )
            for layout in [small, timeline, large] {
                let origin = layout.panelEnvelopeFrame.origin
                XCTAssertEqual(layout.anchorFrameInPanel.offsetBy(dx: origin.x, dy: origin.y), small.anchorFrame)
                XCTAssertTrue(layout.panelEnvelopeFrame.contains(small.anchorFrame.insetBy(dx: -28, dy: -28)))
            }
        }
    }

    func testDrawerReserveMatchesFreshSolveWithOrWithoutRoof() throws {
        for roof: CGFloat in [0, 70] {
            func solve(_ config: ComposerStatusBarDrawerEnvelopeConfig?) throws -> ComposerStatusBarLayout {
                try XCTUnwrap(ComposerStatusBarLayoutCalculator.solveLayout(
                    composerFrameCocoa: CGRect(x: 200, y: 70, width: 720, height: 100),
                    hostFrameCocoa: CGRect(x: 0, y: 0, width: 1200, height: 950),
                    extraTopBleed: roof, drawerEnvelope: config
                ))
            }
            let small = try solve(nil)
            let large = try solve(.init(petRoofHeight: roof))
            XCTAssertEqual(small.panelEnvelopeFrame.height, 54 + roof)
            XCTAssertGreaterThan(large.drawerEnvelopeTopReserve, 300)
            XCTAssertEqual(small.replacingDrawerReserve(large.drawerEnvelopeTopReserve), large)
            XCTAssertEqual(large.replacingDrawerReserve(0), small)
        }
    }

    func testRebasingMovingSpringDoesNotRestartIt() {
        var spring = Spring2DAnimator()
        spring.retarget(to: CGPoint(x: 70, y: 100))
        _ = spring.step(dt: 1 / 120)
        let before = spring
        spring.translate(dx: 133, dy: -708)
        XCTAssertEqual(spring.velocity, before.velocity)
        XCTAssertTrue(spring.isAnimating)
        XCTAssertEqual(spring.position.x, before.position.x + 133)
        XCTAssertEqual(spring.target.y, before.target.y - 708)
    }
}

extension StaticEnvelopeTests {
    func testModelActivityUsesTimelineInsteadOfRecapLayout() throws {
        for state in [LiveActivityState.thinking, .streaming, .compacting] {
            let activity = LiveActivity(state: state, stepIdx: 8, title: "工作中", elapsedSec: 1)
            let hint = try XCTUnwrap(DropletTaskHintEvaluator.evaluate(
                activity: activity, isEnabled: true, isExpanded: false, isDragging: false
            ))
            XCTAssertNotNil(hint.metaLine)
            XCTAssertTrue(hint.isTimelineCard)
        }
        XCTAssertFalse(DropletTaskHint(symbolName: "bolt", text: "提示", semanticKey: "1").isTimelineCard)
        let size = DockAnchorCalculator.timelinePanelEnvelopeSize
        XCTAssertEqual(size.width, DropletTaskHintLayoutPlanner.defaultCardWidth + DockAnchorCalculator.panelShadowBleed * 2)
        XCTAssertLessThan(size.height, 300)
    }
}
