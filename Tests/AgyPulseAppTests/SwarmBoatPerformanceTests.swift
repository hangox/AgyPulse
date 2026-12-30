@testable import AgyPulse
import AgyPulseCore
import AppKit
import XCTest

@MainActor
final class SwarmBoatPerformanceTests: XCTestCase {
    private let bounds = CGRect(x: 0, y: 0, width: 400, height: 100)

    private func context(_ boat: SwarmBoatState) -> ComposerStatusBarPetRenderer.SwarmWorldRenderContext {
        var state = ComposerStatusBarPetSwarmState()
        state.boat = boat
        return .init(
            size: bounds.size, roofY: 90, isDark: false, petScale: 1, hostState: .init(initialX: 200),
            swarmState: state, hoveredMemberName: nil, customPet: nil
        )
    }

    private func fingerprint(_ boat: SwarmBoatState, time: Double, front: Bool) -> Int {
        var frame = boat
        frame.clockSec = time
        let world = context(frame)
        let request = ComposerStatusBarPetRenderer.RenderRequest(
            size: bounds.size, roofY: 90, scale: 2, state: world.hostState, companion: .basketballChick,
            activityColor: NSColor.blue.cgColor, isDark: false, isCritical: false
        )
        if front {
            return PetWorldEffectsFingerprint.front(rect: bounds, request: request, swarmContext: world, showSwarmFX: true)
        }
        return PetWorldEffectsFingerprint.back(rect: bounds, request: request, swarmContext: world, showSwarmFX: true)
    }

    func testBoatClockBuckets() {
        var boat = SwarmBoatState()
        boat.isVisible = true
        boat.transitionPhase = .cruising
        boat.seats = [SwarmBoatSeat(
            memberName: "队长", role: "", conversationId: "a", companion: .basketballChick, activity: .working
        )]
        func check(_ hz: Double, front: Bool) {
            let initial = fingerprint(boat, time: 0, front: front)
            XCTAssertEqual(initial, fingerprint(boat, time: 0.99 / hz, front: front))
            XCTAssertNotEqual(initial, fingerprint(boat, time: 1.01 / hz, front: front))
        }
        check(12, front: true)
        check(10, front: false)
        boat.seats[0].activity = .waiting
        check(6, front: true)
        for phase in [SwarmBoatTransitionPhase.entering, .exiting] {
            boat.transitionPhase = phase
            check(30, front: true)
            check(24, front: false)
        }
    }

    func testCruiseHoverCannotStartHardwareLinkButDragAndJumpCan() {
        let view = PetRoofCALayerView(frame: bounds)
        view.swarmState.boat.isVisible = true
        view.swarmState.boat.transitionPhase = .cruising
        view.isPointerInsidePet = true
        view.hoveredSwarmMemberName = "队长"
        XCTAssertEqual(view.resolvedSwarmCadence, .lowPower)
        XCTAssertFalse(view.needsHardwareVSyncLink(for: .high))
        view.mouseDownLocalPoint = .zero
        XCTAssertTrue(view.needsHardwareVSyncLink(for: view.resolvedSwarmCadence))
        view.mouseDownLocalPoint = nil
        view.isDraggingPet = true
        XCTAssertTrue(view.needsHardwareVSyncLink(for: view.resolvedSwarmCadence))
        view.isDraggingPet = false
        view.swarmState.boat.isJumpingGap = true
        XCTAssertTrue(view.needsHardwareVSyncLink(for: view.resolvedSwarmCadence))
    }

    func testCompositeLayersKeepBoatDepthAndReleaseTextures() throws {
        let view = PetRoofCALayerView(frame: bounds)
        let layers = view.boatLayers
        var boat = SwarmBoatState()
        boat.isVisible = true
        boat.visibility = 1
        boat.transitionPhase = .cruising
        boat.seats = [SwarmBoatSeat(
            memberName: "成员", role: "", conversationId: "a", companion: .basketballChick, activity: .working, worldX: 160
        )]
        let world = context(boat)
        let layout = ComposerStatusBarPetRenderer.buildDragonBoatStageLayout(boat: boat, context: world)
        layers.update(layout: layout, context: world)
        XCTAssertLessThan(layers.boatBackHullLayer.zPosition, layers.crew.zPosition)
        XCTAssertLessThan(layers.crew.zPosition, layers.boatFrontRimLayer.zPosition)
        XCTAssertLessThan(layers.boatFrontRimLayer.zPosition, layers.foreground.zPosition)
        let all = [layers.boatBackHullLayer, layers.crew, layers.boatFrontRimLayer, layers.foreground]
        let bundle = try XCTUnwrap(layout.scaledBundle)
        XCTAssertTrue(layers.boatBackHullLayer.contents as AnyObject? === bundle.backHullImage)
        XCTAssertTrue(layers.boatFrontRimLayer.contents as AnyObject? === bundle.frontRimImage)
        let badge = try XCTUnwrap(view.stageContainerLayer.sublayers?.first { $0.zPosition == 42 })
        let badgeImage = try XCTUnwrap(badge.contents)
        boat.direction = -1
        boat.centerX += 32
        boat.seats[0].worldX += 32
        let moved = context(boat)
        layers.update(layout: ComposerStatusBarPetRenderer.buildDragonBoatStageLayout(boat: boat, context: moved), context: moved)
        XCTAssertEqual(layers.boatBackHullLayer.transform.m11, -1)
        XCTAssertEqual(layers.boatFrontRimLayer.position, layers.boatBackHullLayer.position)
        XCTAssertTrue(layers.boatBackHullLayer.contents as AnyObject? === bundle.backHullImage)
        XCTAssertTrue(badge.contents as AnyObject? === badgeImage as AnyObject)
        layers.crew.contents = bundle.backHullImage
        layers.foreground.contents = bundle.frontRimImage
        view.clearAllCompositeLayers()
        for layer in all + [badge] {
            XCTAssertTrue(layer.isHidden)
            XCTAssertNil(layer.contents)
        }
    }
}
