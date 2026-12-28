@testable import AgyPulse
import AgyPulseCore
import AppKit
import SwiftUI
import XCTest

@MainActor
final class CompanionRenderTests: XCTestCase {
    private let body = CALayer()
    private let sprite = PetBodyPresentation()
    private let cache = PetBodySpriteCache()

    private func present(
        _ state: ComposerStatusBarPetState, companion: ComposerStatusBarPetCompanion = .basketballChick,
        dark: Bool = false, scale: CGFloat = 2
    ) {
        let request = ComposerStatusBarPetRenderer.RenderRequest(
            size: CGSize(width: 440, height: 68), roofY: 34, scale: scale, state: state,
            companion: companion, activityColor: NSColor.red.cgColor, isDark: dark, isCritical: false
        )
        sprite.apply(to: body, request: request, cache: cache)
    }

    func testDribblingReusesBodyAndBallTextures() async throws {
        var state = ComposerStatusBarPetState()
        state.activeCompanion = .basketballChick
        state.gaitProfile = .dribbleBounce
        present(state)
        let layer = try XCTUnwrap(sprite.ballLayer)
        let bodyImage = try XCTUnwrap(body.contents as AnyObject?)
        let ballImage = try XCTUnwrap(layer.contents as AnyObject?)
        let original = layer.transform
        XCTAssertTrue(layer.superlayer === body)
        for index in 1...120 {
            state.basketballY = Double(index % 14)
            state.basketballXOffset = Double(index % 9)
            state.basketballScale = index.isMultiple(of: 2) ? 0.8 : 1
            state.basketballSpinAngle = Double(index) / 10
            present(state)
            XCTAssertTrue(body.contents as AnyObject? === bodyImage)
            XCTAssertTrue(layer.contents as AnyObject? === ballImage)
            XCTAssertEqual(layer.position.y, ComposerStatusBarPetBodyCanvas.footOrigin.y - state.basketballY - 3.8, accuracy: 0.001)
            XCTAssertEqual(layer.position.x, ComposerStatusBarPetBodyCanvas.footOrigin.x + state.basketballXOffset, accuracy: 0.001)
        }
        XCTAssertFalse(CATransform3DEqualToTransform(layer.transform, original))
        XCTAssertEqual(body.sublayers?.count, 1)
        state.isJumpingGap = true
        present(state)
        XCTAssertFalse(body.contents as AnyObject? === bodyImage)
    }

    func testBallHandoffForShotSkinChangeAndTeardown() async throws {
        var state = ComposerStatusBarPetState()
        state.activeCompanion = .basketballChick
        state.gaitProfile = .dribbleBounce
        present(state)
        let layer = try XCTUnwrap(sprite.ballLayer)
        _ = state.triggerThreePointShot(companion: .basketballChick, barWidth: 420)
        XCTAssertNotNil(state.activeShot)
        present(state)
        XCTAssertTrue(layer.isHidden)
        state.activeShot = nil
        present(state)
        XCTAssertFalse(layer.isHidden)
        present(state, companion: .husky)
        XCTAssertTrue(layer.isHidden)
        sprite.reset()
        XCTAssertNil(layer.superlayer)
        XCTAssertNil(sprite.ballLayer)
    }

    func testBallTextureTracksAppearanceAndBackingScale() async throws {
        var state = ComposerStatusBarPetState()
        state.gaitProfile = .dribbleBounce
        present(state)
        let ball = try XCTUnwrap(sprite.ballLayer)
        let light = try XCTUnwrap(ball.contents as AnyObject?)
        present(state, dark: true)
        let dark = try XCTUnwrap(ball.contents as AnyObject?)
        XCTAssertFalse(light === dark)
        present(state, dark: true, scale: 1)
        XCTAssertFalse(ball.contents as AnyObject? === dark)
        XCTAssertEqual(ball.contentsScale, 1)
        XCTAssertEqual(body.sublayers?.count, 1)
    }

    func testCornerPetThresholdAccumulatesMotionAndPreservesExpressions() async {
        let old = CornerPetRenderSnapshot.initial
        var next = old
        next.breathingScaleX += 0.0005
        XCTAssertTrue(CornerPetStageView.matchesRenderedPose(next, previous: old, pixels: 300))
        XCTAssertFalse(CornerPetStageView.matchesRenderedPose(next, previous: old, pixels: 600))
        next.breathingScaleX += 0.0005
        XCTAssertFalse(CornerPetStageView.matchesRenderedPose(next, previous: old, pixels: 300))
        next = old
        next.eyelidClosure = 0.1
        XCTAssertFalse(CornerPetStageView.matchesRenderedPose(next, previous: old, pixels: 300))
        next = old
        next.leftPupilOffsetNormalized.x = 0.0001
        XCTAssertFalse(CornerPetStageView.matchesRenderedPose(next, previous: old, pixels: 300))
    }

    func testSplitMetricsOnlyRefreshHitSurface() async throws {
        let controller = ComposerStatusBarController { EmptyView() }
        defer { controller.tearDown(destroyPanel: true) }
        let rect = CGRect(x: 14, y: 14, width: 400, height: 26)
        let envelope = CGRect(x: 230, y: 500, width: 428, height: 480)
        let gap = ComposerStatusBarSplitGap(gapMinXInBar: 180, gapMaxXInBar: 220)
        let layout = ComposerStatusBarLayout(
            barFrameCocoa: rect.offsetBy(dx: 230, dy: 500), panelEnvelopeFrame: envelope,
            barRectInPanel: rect, availableWidth: 400, splitGap: gap, drawerEnvelopeTopReserve: 426
        )
        controller.currentLayout = layout
        controller.splitWingWidthsProvider = { _, _ in (90, 120) }
        for _ in 0..<20 { controller.refreshSplitInteractiveRectsIfNeeded() }
        let updated = try XCTUnwrap(controller.currentLayout)
        XCTAssertFalse(controller.reprobeQueued)
        XCTAssertEqual(controller.lastLayoutRequestUptime, 0)
        XCTAssertEqual(updated.panelEnvelopeFrame, envelope)
        XCTAssertEqual(updated.drawerEnvelopeTopReserve, 426)
        XCTAssertEqual(updated.splitGap, gap)
        XCTAssertEqual(updated.interactiveRectsInPanel, [
            CGRect(x: 14, y: 14, width: 90, height: 26), CGRect(x: 294, y: 14, width: 120, height: 26)
        ])
        XCTAssertFalse(updated.interactiveRectsInPanel.contains { $0.contains(CGPoint(x: rect.midX, y: rect.midY)) })
        controller.isHostWindowTransitioning = true
        controller.splitWingWidthsProvider = { _, _ in (110, 150) }
        controller.refreshSplitInteractiveRectsIfNeeded()
        XCTAssertEqual(controller.currentLayout, updated)
    }

    func testRouteBatchDecodesBothURLAndStringValues() async {
        let url = "https://example.org/main"
        XCTAssertEqual(WindowGeometryProbe.urlString(URL(string: url) as NSURL?), url)
        XCTAssertEqual(WindowGeometryProbe.urlString(url as NSString), url)
        XCTAssertNil(WindowGeometryProbe.urlString(nil))
        XCTAssertNil(WindowGeometryProbe.urlString(NSNumber(value: 9)))
    }
}

extension CompanionRenderTests {
    func testCornerRigPreservesOuterTransactionForBothEdges() async {
        let visual = CornerPetAssetLoader.shared.loadVisual(for: .corgiRedScarf)
        let stage = CornerPetStageView(frame: CGRect(x: 0, y: 0, width: 180, height: 120), visual: visual)
        defer { stage.tearDown() }
        CATransaction.begin()
        defer { CATransaction.commit() }
        for edge in [CornerPetResolvedDockEdge.topRight, .rightEdge] {
            stage.setResolvedDockEdge(edge)
            for disabled in [false, true] {
                CATransaction.setDisableActions(disabled)
                var snapshot = CornerPetRenderSnapshot.initial
                snapshot.breathingScaleX = 1.02
                stage.updateLayerRig(with: snapshot, spec: visual.spec)
                XCTAssertEqual(CATransaction.disableActions(), disabled)
            }
        }
    }
}
