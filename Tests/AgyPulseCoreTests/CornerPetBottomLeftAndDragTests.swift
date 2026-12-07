import AgyPulseCore
import CoreGraphics
import Foundation
import XCTest

final class CornerPetBottomLeftAndDragTests: XCTestCase {
    func testBottomLeftLayoutReusesHorizontalLedgeArtworkAndPinsToSettingsLedge() {
        let host = CGRect(x: 40, y: 30, width: 1440, height: 900)
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 949)
        let allSpecs: [CornerPetRigSpec] = [
            CornerPetRigManifest.defaultGoldenCatSpec,
            CornerPetRigManifest.defaultCorgiDogSpec,
            CornerPetRigManifest.defaultCorgiRedScarfSpec,
            CornerPetRigManifest.defaultCorgiTricolorGeekSpec,
            CornerPetRigManifest.defaultCorgiCaramelBowtieSpec,
        ]
        for spec in allSpecs {
            let topLayout = CornerPetGeometryPlanner.solveLayout(
                hostFrameCocoa: host,
                spec: spec,
                scale: 1.0,
                dockOptions: CornerPetDockLayoutOptions(dockPosition: .topRight),
                visibleScreenFrame: screen
            )
            let bottomLeft = CornerPetGeometryPlanner.solveLayout(
                hostFrameCocoa: host,
                spec: spec,
                scale: 1.0,
                dockOptions: CornerPetDockLayoutOptions(dockPosition: .bottomLeft),
                visibleScreenFrame: screen
            )
            XCTAssertEqual(bottomLeft.resolvedEdge, .bottomLeft)
            XCTAssertTrue(bottomLeft.resolvedEdge.usesHorizontalLedgeArtwork)
            XCTAssertFalse(bottomLeft.resolvedEdge.isSideEdge)
            XCTAssertFalse(bottomLeft.usesDedicatedSidePeek)
            XCTAssertEqual(bottomLeft.stageSize, topLayout.stageSize)
            // 双爪底部基线须准确锚定到宿主左下角 Settings 栏顶边 (host.minY + 46)
            let ledgeScreenY = bottomLeft.petFrameCocoa.maxY - bottomLeft.ledgeLineLocalY
            XCTAssertEqual(ledgeScreenY, host.minY + 46.0, accuracy: 1.0)
            // 水平居中落于左侧边栏内部
            XCTAssertLessThanOrEqual(bottomLeft.petFrameCocoa.midX, host.minX + 190.0)
        }
    }

    func testBottomLeftCompletedPatrolGreetsInPlaceWithoutHorizontalTravel() {
        let spec = CornerPetRigManifest.defaultCorgiRedScarfSpec
        var engine = CornerPetRigEngine()
        engine.triggerCompletedPatrol()
        var sawGreetDown = false
        for _ in 0..<60 {
            let snap = engine.step(input: CornerPetTickInput(
                dt: 1.0 / 30.0,
                spec: spec,
                isSideEdgeDock: false,
                canPatrolHorizontally: false
            ))
            XCTAssertEqual(snap.patrolTravelProgress, 0.0, accuracy: 1e-6)
            if snap.patrolPhase == .greetDown {
                sawGreetDown = true
            }
        }
        XCTAssertTrue(sawGreetDown)
    }

    func testAutoFallbackDefaultIndependentLeftRightMemoryAndLegacyCompatibility() throws {
        let suiteName = "com.agypulse.tests.cornerPet.bottomLeft.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // 旧版仅存 sideEdgeNormalizedY 时，读取后左右初始高度自动兼容同步
        defaults.set(0.62, forKey: CornerPetPreferencesStore.sideEdgeNormalizedYKey)
        let store = CornerPetPreferencesStore(userDefaults: defaults)
        var loaded = store.load()
        XCTAssertEqual(loaded.autoFallbackEdge, .bottomLeft)
        XCTAssertEqual(loaded.effectiveNormalizedY(for: .leftEdge), 0.62, accuracy: 0.001)
        XCTAssertEqual(loaded.effectiveNormalizedY(for: .rightEdge), 0.62, accuracy: 0.001)

        // 分别修改左右侧边高度与回退位，互不覆盖
        loaded.autoFallbackEdge = .leftEdge
        loaded.setNormalizedY(0.24, for: .leftEdge)
        loaded.setNormalizedY(0.76, for: .rightEdge)
        store.save(loaded)

        let reloaded = store.load()
        XCTAssertEqual(reloaded.autoFallbackEdge, .leftEdge)
        XCTAssertEqual(reloaded.effectiveNormalizedY(for: .leftEdge), 0.24, accuracy: 0.001)
        XCTAssertEqual(reloaded.effectiveNormalizedY(for: .rightEdge), 0.76, accuracy: 0.001)

        // 旧版缺字段 JSON 解码默认回退 .bottomLeft
        let legacyJSON = #"{"isEnabled":true,"selectedPet":"corgi-red-scarf"}"#
        let decoded = try JSONDecoder().decode(CornerPetPreferences.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.autoFallbackEdge, .bottomLeft)
        XCTAssertEqual(CornerPetDockPosition.allCases.count, 5)
    }

    func testVerticalTrackDragFollowAndSoftSnapAnchors() {
        let host = CGRect(x: 100, y: 40, width: 1200, height: 800)
        let leftTrack = CornerPetGeometryPlanner.sideEdgeVerticalTrack(hostFrameCocoa: host, edge: .leftEdge)
        let rightTrack = CornerPetGeometryPlanner.sideEdgeVerticalTrack(hostFrameCocoa: host, edge: .rightEdge)
        XCTAssertEqual(leftTrack.bottomLimitY, host.minY + 64.0, accuracy: 0.5)
        XCTAssertEqual(rightTrack.bottomLimitY, host.minY + 48.0, accuracy: 0.5)
        XCTAssertEqual(leftTrack.topLimitY, host.maxY - 56.0, accuracy: 0.5)

        // 1:1 垂直拖动精确互逆
        let startRaw = 0.50
        let dragUpPt: CGFloat = 100.0
        let nextRaw = CornerPetDragPolicy.nextRawNormalizedY(
            currentRawNormalizedY: startRaw,
            deltaScreenY: dragUpPt,
            track: rightTrack
        )
        let deltaCenterY = rightTrack.centerY(forNormalizedY: nextRaw) - rightTrack.centerY(forNormalizedY: startRaw)
        XCTAssertEqual(deltaCenterY, dragUpPt, accuracy: 0.5)

        // 常用高度 (0.22 / 0.50 / 0.80) 柔和磁吸与滑出脱离
        XCTAssertEqual(CornerPetDragPolicy.snappedSideNormalizedY(forRaw: 0.235), 0.22, accuracy: 0.001)
        XCTAssertEqual(CornerPetDragPolicy.snappedSideNormalizedY(forRaw: 0.485), 0.50, accuracy: 0.001)
        XCTAssertEqual(CornerPetDragPolicy.snappedSideNormalizedY(forRaw: 0.788), 0.80, accuracy: 0.001)
        XCTAssertEqual(CornerPetDragPolicy.snappedSideNormalizedY(forRaw: 0.34), 0.34, accuracy: 0.001)
    }

    func testCrossEdgeDropTargetResolution() {
        struct DropCase {
            let point: CGPoint
            let current: CornerPetResolvedDockEdge
            let topOK: Bool
            let expected: CornerPetResolvedDockEdge
        }
        let host = CGRect(x: 0, y: 0, width: 1400, height: 900)
        let cases = [
            DropCase(point: CGPoint(x: 900, y: 450), current: .leftEdge, topOK: true, expected: .rightEdge),
            DropCase(point: CGPoint(x: 500, y: 450), current: .rightEdge, topOK: true, expected: .leftEdge),
            DropCase(point: CGPoint(x: 1100, y: 870), current: .rightEdge, topOK: true, expected: .topRight),
            DropCase(point: CGPoint(x: 1100, y: 870), current: .rightEdge, topOK: false, expected: .rightEdge),
            DropCase(point: CGPoint(x: 120, y: 50), current: .leftEdge, topOK: false, expected: .bottomLeft),
            DropCase(point: CGPoint(x: 120, y: 320), current: .bottomLeft, topOK: false, expected: .leftEdge),
        ]
        for item in cases {
            let actual = CornerPetDragPolicy.resolveDropTarget(CornerPetDragDropContext(
                dropPointCocoa: item.point,
                hostFrameCocoa: host,
                currentEdge: item.current,
                topEdgeAvailable: item.topOK
            ))
            XCTAssertEqual(actual, item.expected)
        }
    }

    func testDropPreferencesAndTwoStageEdgeTransitions() {
        let autoPrefs = CornerPetPreferences(dockPosition: .auto, autoFallbackEdge: .bottomLeft)
        let afterDrop = CornerPetDragPolicy.preferencesAfterDrop(
            current: autoPrefs,
            fromEdge: .bottomLeft,
            targetEdge: .rightEdge,
            snappedSideNormalizedY: nil,
            topEdgeAvailable: false
        )
        XCTAssertEqual(afterDrop.dockPosition, .auto)
        XCTAssertEqual(afterDrop.autoFallbackEdge, .rightEdge)

        var machine = CornerPetEdgeTransitionStateMachine()
        _ = machine.beginTransition(from: .topRight, to: .bottomLeft)
        XCTAssertEqual(machine.phase, .retracting)
        var committed = false
        for _ in 0..<40 {
            let res = machine.step(dt: 1.0 / 60.0)
            if res.shouldCommitTargetLayout { committed = true }
            if res.isCompleted { break }
        }
        XCTAssertTrue(committed)
        XCTAssertEqual(machine.phase, .idle)
    }

    func testShyAvoidanceLocksWithoutOscillationForFiveSecondsUnderStationaryPointer() {
        let spec = CornerPetRigManifest.defaultCorgiRedScarfSpec
        for isSide in [false, true] {
            var engine = CornerPetRigEngine()
            // 静止鼠标停在宠物中部避让区（远离头顶抚摸区）：使用静态基准坐标
            let staticCenter = CGPoint(x: 0.50, y: 0.56)
            var enteredPeeking = false
            var exitedUnexpectedly = false
            for frame in 0..<300 {
                let snap = engine.step(input: CornerPetTickInput(
                    dt: 1.0 / 60.0,
                    spec: spec,
                    pointerNormalizedInStage: staticCenter,
                    staticPointerNormalizedInStage: staticCenter,
                    avoidWindowCornerControls: true,
                    isSideEdgeDock: isSide,
                    canPatrolHorizontally: false
                ))
                if snap.behaviorState == .peeking {
                    enteredPeeking = true
                } else if enteredPeeking && frame >= 1 {
                    exitedUnexpectedly = true
                }
            }
            XCTAssertTrue(enteredPeeking, "isSide=\(isSide) 应触发害羞避让")
            XCTAssertFalse(exitedUnexpectedly, "isSide=\(isSide) 静止悬停 5 秒内不应反跳震荡")

            // 将指针明确移出外扩迟滞包络 (0.98 > 0.90 + 0.06)，超过 0.42s 后应平滑探回
            for _ in 0..<45 {
                _ = engine.step(input: CornerPetTickInput(
                    dt: 1.0 / 60.0,
                    spec: spec,
                    pointerNormalizedInStage: CGPoint(x: 0.99, y: 0.56),
                    staticPointerNormalizedInStage: CGPoint(x: 0.99, y: 0.56),
                    avoidWindowCornerControls: true,
                    isSideEdgeDock: isSide,
                    canPatrolHorizontally: false
                ))
            }
            XCTAssertNotEqual(engine.snapshot.behaviorState, .peeking)
        }
    }
}

final class CornerPetCrossEdgeDragTests: XCTestCase {
    func testCrossEdgeDropBetweenLeftAndRightEdgesPreservesOriginHeight() {
        let host = CGRect(x: 200, y: 120, width: 1000, height: 700)
        let screen = CGRect(x: 0, y: 0, width: 1600, height: 1000)

        // 1. .leftEdge (0.22) -> .rightEdge (~0.80)，途中模拟垂直移动污染 leftEdgeNormalizedY
        var pollutedLeft = CornerPetPreferences(dockPosition: .leftEdge, leftEdgeNormalizedY: 0.22, rightEdgeNormalizedY: 0.50)
        let originLeftY = pollutedLeft.effectiveNormalizedY(for: .leftEdge)
        pollutedLeft.setNormalizedY(0.80, for: .leftEdge)

        let rightTrack = CornerPetGeometryPlanner.sideEdgeVerticalTrack(hostFrameCocoa: host, edge: .rightEdge)
        let dropRightY = rightTrack.centerY(forNormalizedY: 0.80)
        let targetRight = CornerPetDragPolicy.resolveDropTarget(CornerPetDragDropContext(
            dropPointCocoa: CGPoint(x: host.maxX - 40, y: dropRightY),
            hostFrameCocoa: host,
            currentEdge: .leftEdge,
            topEdgeAvailable: true
        ))
        XCTAssertEqual(targetRight, .rightEdge)
        let snappedRightY = CornerPetDragPolicy.snappedNormalizedY(forScreenPointY: dropRightY, track: rightTrack)
        let afterLeftToRight = CornerPetDragPolicy.preferencesAfterDrop(
            current: pollutedLeft,
            origin: CornerPetDragOriginState(edge: .leftEdge, sideNormalizedY: originLeftY),
            target: CornerPetDragDropTargetState(edge: targetRight, sideNormalizedY: snappedRightY, topEdgeAvailable: true)
        )
        XCTAssertEqual(afterLeftToRight.dockPosition, .rightEdge)
        XCTAssertEqual(afterLeftToRight.effectiveNormalizedY(for: .rightEdge), 0.80, accuracy: 0.001)
        XCTAssertEqual(afterLeftToRight.effectiveNormalizedY(for: .leftEdge), 0.22, accuracy: 0.001)
        let solvedRight = CornerPetGeometryPlanner.solveLayout(
            hostFrameCocoa: host,
            spec: CornerPetRigManifest.defaultCorgiRedScarfSpec,
            scale: 1.0,
            dockOptions: CornerPetDockLayoutOptions(preferences: afterLeftToRight),
            visibleScreenFrame: screen
        )
        XCTAssertEqual(solvedRight.resolvedEdge, .rightEdge)
        XCTAssertEqual(solvedRight.petFrameCocoa.midY, dropRightY, accuracy: 1.0)

        // 2. .rightEdge (0.80) -> .leftEdge (~0.22)，途中模拟污染 rightEdgeNormalizedY，松手后右沿还原 0.80 且左沿落于 0.22
        var pollutedRight = afterLeftToRight
        let originRightY = pollutedRight.effectiveNormalizedY(for: .rightEdge)
        pollutedRight.setNormalizedY(0.22, for: .rightEdge)
        let leftTrack = CornerPetGeometryPlanner.sideEdgeVerticalTrack(hostFrameCocoa: host, edge: .leftEdge)
        let dropLeftY = leftTrack.centerY(forNormalizedY: 0.22)
        let snappedLeftY = CornerPetDragPolicy.snappedNormalizedY(forScreenPointY: dropLeftY, track: leftTrack)
        let afterRightToLeft = CornerPetDragPolicy.preferencesAfterDrop(
            current: pollutedRight,
            origin: CornerPetDragOriginState(edge: .rightEdge, sideNormalizedY: originRightY),
            target: CornerPetDragDropTargetState(edge: .leftEdge, sideNormalizedY: snappedLeftY, topEdgeAvailable: true)
        )
        XCTAssertEqual(afterRightToLeft.dockPosition, .leftEdge)
        XCTAssertEqual(afterRightToLeft.effectiveNormalizedY(for: .leftEdge), 0.22, accuracy: 0.001)
        XCTAssertEqual(afterRightToLeft.effectiveNormalizedY(for: .rightEdge), 0.80, accuracy: 0.001)
    }

    func testBottomLeftDropToRightEdgeUpdatesRightHeightWithoutPollutingLeft() {
        let host = CGRect(x: 200, y: 120, width: 1000, height: 700)
        let rightTrack = CornerPetGeometryPlanner.sideEdgeVerticalTrack(hostFrameCocoa: host, edge: .rightEdge)
        let snappedRightY = CornerPetDragPolicy.snappedNormalizedY(
            forScreenPointY: rightTrack.centerY(forNormalizedY: 0.80),
            track: rightTrack
        )
        let bottomPrefs = CornerPetPreferences(dockPosition: .bottomLeft, leftEdgeNormalizedY: 0.22, rightEdgeNormalizedY: 0.35)
        let afterBottomToRight = CornerPetDragPolicy.preferencesAfterDrop(
            current: bottomPrefs,
            origin: CornerPetDragOriginState(edge: .bottomLeft, sideNormalizedY: nil),
            target: CornerPetDragDropTargetState(edge: .rightEdge, sideNormalizedY: snappedRightY, topEdgeAvailable: true)
        )
        XCTAssertEqual(afterBottomToRight.dockPosition, .rightEdge)
        XCTAssertEqual(afterBottomToRight.effectiveNormalizedY(for: .rightEdge), 0.80, accuracy: 0.001)
        XCTAssertEqual(afterBottomToRight.effectiveNormalizedY(for: .leftEdge), 0.22, accuracy: 0.001)
    }
}
