import AgyPulseCore
import CoreGraphics
import XCTest

final class CornerPetComposerAvoidanceTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1512, height: 949)

    func testExpandedLeftSidebarLeavesBottomLeftPetUnobstructedEvenWithWideEnvelope() {
        let host = screen
        let expandedComposer = CGRect(x: host.minX + 256, y: host.minY + 18, width: 620, height: 96)
        let specs: [CornerPetRigSpec] = [
            CornerPetRigManifest.defaultGoldenCatSpec,
            CornerPetRigManifest.defaultCorgiCaramelBowtieSpec,
            CornerPetRigManifest.defaultCorgiRedScarfSpec,
        ]
        for spec in specs {
            let layout = CornerPetGeometryPlanner.solveLayout(
                hostFrameCocoa: host,
                spec: spec,
                scale: 1.0,
                dockOptions: CornerPetDockLayoutOptions(dockPosition: .auto),
                visibleScreenFrame: screen
            )
            XCTAssertEqual(layout.resolvedEdge, .bottomLeft)
            XCTAssertFalse(
                CornerPetGeometryPlanner.isBottomLeftObstructedByComposer(
                    layout: layout,
                    composerFrameCocoa: expandedComposer,
                    hostFrameCocoa: host
                ),
                "左侧边栏展开时不应误判阻挡: \(spec.id)"
            )
        }
    }

    func testCollapsedLeftSidebarObstructsBottomLeftPetWhenComposerMovesToBottomLeftCorner() {
        let host = screen
        let collapsedComposer = CGRect(x: host.minX + 18, y: host.minY + 16, width: 660, height: 96)
        let specs: [CornerPetRigSpec] = [
            CornerPetRigManifest.defaultGoldenCatSpec,
            CornerPetRigManifest.defaultCorgiCaramelBowtieSpec,
            CornerPetRigManifest.defaultCorgiRedScarfSpec,
        ]
        for spec in specs {
            let layout = CornerPetGeometryPlanner.solveLayout(
                hostFrameCocoa: host,
                spec: spec,
                scale: 1.0,
                dockOptions: CornerPetDockLayoutOptions(dockPosition: .auto),
                visibleScreenFrame: screen
            )
            XCTAssertEqual(layout.resolvedEdge, .bottomLeft)
            XCTAssertTrue(
                CornerPetGeometryPlanner.isBottomLeftObstructedByComposer(
                    layout: layout,
                    composerFrameCocoa: collapsedComposer,
                    hostFrameCocoa: host
                ),
                "左侧边栏折叠后输入框左移到左下角，应检出遮挡: \(spec.id)"
            )
        }
    }

    func testOversizedPetOnNarrowSidebarDetectsCollisionWithComposer() {
        let host = screen
        let narrowSidebarComposer = CGRect(x: host.minX + 188, y: host.minY + 16, width: 640, height: 96)
        let layout = CornerPetGeometryPlanner.solveLayout(
            hostFrameCocoa: host,
            spec: CornerPetRigManifest.defaultCorgiCaramelBowtieSpec,
            scale: 1.5,
            dockOptions: CornerPetDockLayoutOptions(dockPosition: .bottomLeft),
            visibleScreenFrame: screen
        )
        XCTAssertEqual(layout.resolvedEdge, .bottomLeft)
        XCTAssertTrue(
            CornerPetGeometryPlanner.isBottomLeftObstructedByComposer(
                layout: layout,
                composerFrameCocoa: narrowSidebarComposer,
                hostFrameCocoa: host
            )
        )
    }

    func testComposerOnRightSideDoesNotObstructBottomLeftPet() {
        let host = screen
        let rightPaneComposer = CGRect(x: host.minX + 820, y: host.minY + 18, width: 620, height: 96)
        let layout = CornerPetGeometryPlanner.solveLayout(
            hostFrameCocoa: host,
            spec: CornerPetRigManifest.defaultCorgiCaramelBowtieSpec,
            scale: 1.0,
            dockOptions: CornerPetDockLayoutOptions(dockPosition: .bottomLeft),
            visibleScreenFrame: screen
        )
        XCTAssertEqual(layout.resolvedEdge, .bottomLeft)
        XCTAssertFalse(
            CornerPetGeometryPlanner.isBottomLeftObstructedByComposer(
                layout: layout,
                composerFrameCocoa: rightPaneComposer,
                hostFrameCocoa: host
            )
        )
    }

    func testNonBottomLeftEdgesIgnoreComposerObstruction() {
        let spec = CornerPetRigManifest.defaultCorgiCaramelBowtieSpec
        let edgeHosts: [(CGRect, CornerPetResolvedDockEdge)] = [
            (CGRect(x: 160, y: 120, width: 1000, height: 700), .topRight),
            (CGRect(x: 120, y: 40, width: 1200, height: 909), .rightEdge),
            (CGRect(x: 240, y: 40, width: 1260, height: 909), .leftEdge),
        ]
        for (host, expectedEdge) in edgeHosts {
            let layout = CornerPetGeometryPlanner.solveLayout(
                hostFrameCocoa: host,
                spec: spec,
                scale: 1.0,
                dockOptions: CornerPetDockLayoutOptions(dockPosition: .auto),
                visibleScreenFrame: screen
            )
            XCTAssertEqual(layout.resolvedEdge, expectedEdge)
            let leftBottomComposer = CGRect(x: host.minX + 18, y: host.minY + 16, width: 600, height: 96)
            XCTAssertFalse(
                CornerPetGeometryPlanner.isBottomLeftObstructedByComposer(
                    layout: layout,
                    composerFrameCocoa: leftBottomComposer,
                    hostFrameCocoa: host
                )
            )
        }
    }

    func testNilOrOutOfHostComposerFrameReturnsFalse() {
        let host = screen
        let layout = CornerPetGeometryPlanner.solveLayout(
            hostFrameCocoa: host,
            spec: CornerPetRigManifest.defaultCorgiCaramelBowtieSpec,
            scale: 1.0,
            dockOptions: CornerPetDockLayoutOptions(dockPosition: .bottomLeft),
            visibleScreenFrame: screen
        )
        XCTAssertFalse(
            CornerPetGeometryPlanner.isBottomLeftObstructedByComposer(
                layout: layout,
                composerFrameCocoa: nil,
                hostFrameCocoa: host
            )
        )
        let otherDisplayComposer = CGRect(x: host.maxX + 40, y: host.minY + 16, width: 600, height: 96)
        XCTAssertFalse(
            CornerPetGeometryPlanner.isBottomLeftObstructedByComposer(
                layout: layout,
                composerFrameCocoa: otherDisplayComposer,
                hostFrameCocoa: host
            )
        )
    }
}
