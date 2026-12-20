@testable import AgyPulse
import AgyPulseCore
import AppKit
import XCTest

@MainActor
final class OverlayPerformanceTests: XCTestCase {
    func testMovementFanoutPreservesExitAndDragMasks() async {
        let source = OverlayPointerMonitor()
        var points: [CGPoint] = []
        var drags: [CGPoint] = []
        let movement = source.observe(includingDrags: false) { points.append($0) }
        let all = source.observe(includingDrags: true) { drags.append($0) }
        let outside = CGPoint(x: -100, y: 900)
        source.dispatch(.zero, dragging: true)
        source.dispatch(outside, dragging: false)
        source.remove(movement)
        source.dispatch(.zero, dragging: false)
        source.remove(all)
        source.dispatch(outside, dragging: false)
        XCTAssertEqual(points, [outside])
        XCTAssertEqual(drags, [.zero, outside, .zero])
    }

    func testPassiveRoofRespectsInteraction() async {
        let panel = FloatingCompanionPanel(contentRect: CGRect(x: 0, y: 0, width: 300, height: 100))
        defer { panel.close() }
        let view = PetRoofCALayerView(frame: panel.frame)
        panel.contentView = view
        view.petState.triggerHappyReaction()
        let active = view.resolvedSwarmCadence
        XCTAssertNotEqual(active, .lowPower)
        panel.isPassiveComposer = true
        XCTAssertEqual(view.resolvedSwarmCadence, .lowPower)
        view.isDraggingPet = true
        XCTAssertEqual(view.resolvedSwarmCadence, active)
        view.isDraggingPet = false
        view.isPointerInsidePet = true
        XCTAssertEqual(view.resolvedSwarmCadence, active)
    }

    func testPauseChoicesAndStats() async {
        let state = OverlayPerformance()
        state.setPaused(roof: true, corner: false)
        XCTAssertEqual(state.makeItem().submenu?.items.map(\.state), [.off, .on, .off, .off, .off])
        state.setPaused(roof: true, corner: true)
        XCTAssertEqual(state.makeItem().submenu?.items.first?.state, .on)
        var counts = OverlayPerformance.Counts()
        XCTAssertTrue(counts.report(seconds: 1).contains("—"))
        counts.hits = 3
        counts.misses = 1
        XCTAssertTrue(counts.report(seconds: 1).contains("75%"))
    }
}
