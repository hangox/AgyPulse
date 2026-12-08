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
            CornerPetRigManifest.defaultCorgiRedScarfSpec,
            CornerPetRigManifest.defaultCorgiCaramelBowtieSpec,
            CornerPetRigManifest.defaultHuskyHeterochromiaSpec,
            CornerPetRigManifest.defaultSamoyedSmileSpec,
        ]
        for spec in allSpecs {
            let topLayout = CornerPetGeometryPlanner.solveLayout(
                hostFrameCocoa: host,
                spec: spec,
                scale: 1.0,
                dockOptions: CornerPetDockLayoutOptions(dockPosition: .auto),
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

    func testSimplifiedDockPositionLegacyMigrationAndIndependentLeftRightMemory() throws {
        let suiteName = "com.agypulse.tests.cornerPet.bottomLeft.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertEqual(CornerPetDockPosition.allCases, [.auto, .bottomLeft])
        XCTAssertEqual(CornerPetDockPosition.fromStoredRawValue("top-right"), .auto)
        XCTAssertEqual(CornerPetDockPosition.fromStoredRawValue("right-edge"), .auto)
        XCTAssertEqual(CornerPetDockPosition.fromStoredRawValue("left-edge"), .auto)
        XCTAssertEqual(CornerPetDockPosition.fromStoredRawValue("auto"), .auto)
        XCTAssertEqual(CornerPetDockPosition.fromStoredRawValue("bottom-left"), .bottomLeft)
        XCTAssertEqual(CornerPetDockPosition.fromStoredRawValue("unexpected"), .auto)

        // 旧版仅存 sideEdgeNormalizedY 时，读取后左右初始高度自动兼容同步
        defaults.set(0.62, forKey: CornerPetPreferencesStore.sideEdgeNormalizedYKey)
        let store = CornerPetPreferencesStore(userDefaults: defaults)
        var loaded = store.load()
        XCTAssertEqual(loaded.dockPosition, .auto)
        XCTAssertEqual(loaded.effectiveNormalizedY(for: .leftEdge), 0.62, accuracy: 0.001)
        XCTAssertEqual(loaded.effectiveNormalizedY(for: .rightEdge), 0.62, accuracy: 0.001)

        // 分别修改左右侧边高度与固定底部开关，互不覆盖
        loaded.dockPosition = .bottomLeft
        loaded.setNormalizedY(0.24, for: .leftEdge)
        loaded.setNormalizedY(0.76, for: .rightEdge)
        store.save(loaded)

        let reloaded = store.load()
        XCTAssertEqual(reloaded.dockPosition, .bottomLeft)
        XCTAssertEqual(reloaded.effectiveNormalizedY(for: .leftEdge), 0.24, accuracy: 0.001)
        XCTAssertEqual(reloaded.effectiveNormalizedY(for: .rightEdge), 0.76, accuracy: 0.001)

        // 旧版含停用 rawValue 或缺字段 JSON 解码无损迁移
        for legacyRaw in ["top-right", "right-edge", "left-edge"] {
            let json = #"{"isEnabled":true,"selectedPet":"corgi-red-scarf","dockPosition":"\#(legacyRaw)"}"#
            let decoded = try JSONDecoder().decode(CornerPetPreferences.self, from: Data(json.utf8))
            XCTAssertEqual(decoded.dockPosition, .auto)
        }
        let missingFieldJSON = #"{"isEnabled":true,"selectedPet":"corgi-red-scarf"}"#
        let missingDecoded = try JSONDecoder().decode(CornerPetPreferences.self, from: Data(missingFieldJSON.utf8))
        XCTAssertEqual(missingDecoded.dockPosition, .auto)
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

    func testFourTierAutoEdgePriorityAndOuterEdgeRouting() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 949)
        let redScarf = CornerPetRigManifest.defaultCorgiRedScarfSpec
        var legacyNoSide = CornerPetRigManifest.defaultCorgiRedScarfSpec
        legacyNoSide.sidePeek = nil
        let topLayout = CornerPetGeometryPlanner.solveLayout(
            hostFrameCocoa: CGRect(x: 160, y: 120, width: 1000, height: 700),
            spec: legacyNoSide,
            scale: 1.0,
            dockOptions: CornerPetDockLayoutOptions(dockPosition: .auto),
            visibleScreenFrame: screen
        )
        XCTAssertEqual(topLayout.resolvedEdge, .topRight)

        // 1. 顶沿空间不足，右外侧充足 -> .rightEdge：有 sidePeek 时贴右外沿 (minX == host.maxX)
        let rightHost = CGRect(x: 120, y: 40, width: 1200, height: 909)
        let redRight = CornerPetGeometryPlanner.solveLayout(
            hostFrameCocoa: rightHost, spec: redScarf, scale: 1.0,
            dockOptions: CornerPetDockLayoutOptions(dockPosition: .auto, sideEdgeNormalizedY: 0.45),
            visibleScreenFrame: screen
        )
        XCTAssertEqual(redRight.resolvedEdge, .rightEdge)
        XCTAssertTrue(redRight.usesDedicatedSidePeek)
        XCTAssertEqual(redRight.petFrameCocoa.minX, rightHost.maxX, accuracy: 0.5)
        XCTAssertEqual(redRight.sideWallLineLocalX ?? -1, 0, accuracy: 0.5)

        // 无 sidePeek 资产平滑退化为外侧旋转方案，且 ledgeLineLocalY 不受顶沿钳位污染
        let triRight = CornerPetGeometryPlanner.solveLayout(
            hostFrameCocoa: rightHost, spec: legacyNoSide, scale: 1.0,
            dockOptions: CornerPetDockLayoutOptions(dockPosition: .auto, sideEdgeNormalizedY: 0.45),
            visibleScreenFrame: screen
        )
        XCTAssertFalse(triRight.usesDedicatedSidePeek)
        XCTAssertGreaterThan(triRight.petFrameCocoa.maxX, rightHost.maxX)
        XCTAssertEqual(triRight.ledgeLineLocalY, topLayout.ledgeLineLocalY, accuracy: 0.5)

        // 2. 顶沿和右外侧均不足，左外侧充足 -> .leftEdge：有 sidePeek 时贴左外沿 (maxX == host.minX)
        let leftHost = CGRect(x: 240, y: 40, width: 1260, height: 909)
        let redLeft = CornerPetGeometryPlanner.solveLayout(
            hostFrameCocoa: leftHost, spec: redScarf, scale: 1.0,
            dockOptions: CornerPetDockLayoutOptions(dockPosition: .auto, sideEdgeNormalizedY: 0.45),
            visibleScreenFrame: screen
        )
        XCTAssertEqual(redLeft.resolvedEdge, .leftEdge)
        XCTAssertTrue(redLeft.usesDedicatedSidePeek)
        XCTAssertEqual(redLeft.petFrameCocoa.maxX, leftHost.minX, accuracy: 0.5)
        XCTAssertEqual(redLeft.sideWallLineLocalX ?? -1, redLeft.stageSize.width, accuracy: 0.5)
    }

    func testFourTierAutoEdgeHysteresisAndBottomLeftLock() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 949)
        // 顶、右、左全满 -> .bottomLeft；锁定 .bottomLeft 时即使有四向空间也始终停留左下角
        let fullEdge = CornerPetGeometryPlanner.resolveDockEdge(
            hostFrameCocoa: screen,
            baseHeightPt: 120,
            dockPosition: .auto,
            visibleScreenFrame: screen
        )
        XCTAssertEqual(fullEdge, .bottomLeft)
        let lockedBottom = CornerPetGeometryPlanner.resolveDockEdge(
            hostFrameCocoa: CGRect(x: 200, y: 120, width: 1000, height: 700),
            baseHeightPt: 120,
            dockPosition: .bottomLeft,
            visibleScreenFrame: screen
        )
        XCTAssertEqual(lockedBottom, .bottomLeft)

        // 0.80 迟滞：顶沿在 0.85x 阈值区间时，新判定回退右侧，但此前已在顶沿则稳住不抖动
        let topHysteresisHost = CGRect(x: 120, y: 40, width: 1100, height: 856) // topMargin = 53pt (0.85 * 62.4)
        XCTAssertEqual(
            CornerPetGeometryPlanner.resolveDockEdge(
                hostFrameCocoa: topHysteresisHost,
                baseHeightPt: 120,
                dockPosition: .auto,
                visibleScreenFrame: screen,
                previousResolvedEdge: nil
            ),
            .rightEdge
        )
        XCTAssertEqual(
            CornerPetGeometryPlanner.resolveDockEdge(
                hostFrameCocoa: topHysteresisHost,
                baseHeightPt: 120,
                dockPosition: .auto,
                visibleScreenFrame: screen,
                previousResolvedEdge: .topRight
            ),
            .topRight
        )
    }

    func testSideDragMemoryAndTwoStageEdgeTransitions() {
        let basePrefs = CornerPetPreferences(dockPosition: .auto, leftEdgeNormalizedY: 0.22, rightEdgeNormalizedY: 0.50)
        let afterRightDrag = CornerPetDragPolicy.preferencesAfterSideDrag(
            current: basePrefs,
            edge: .rightEdge,
            snappedNormalizedY: 0.80
        )
        XCTAssertEqual(afterRightDrag.dockPosition, .auto)
        XCTAssertEqual(afterRightDrag.effectiveNormalizedY(for: .rightEdge), 0.80, accuracy: 0.001)
        XCTAssertEqual(afterRightDrag.effectiveNormalizedY(for: .leftEdge), 0.22, accuracy: 0.001)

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

final class CornerPetPureVerticalSideDragTests: XCTestCase {
    func testPureVerticalSideDragPreservesOppositeEdgeHeight() {
        let host = CGRect(x: 120, y: 40, width: 1180, height: 909)
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 949)

        let basePrefs = CornerPetPreferences(dockPosition: .auto, leftEdgeNormalizedY: 0.22, rightEdgeNormalizedY: 0.35)
        let rightTrack = CornerPetGeometryPlanner.sideEdgeVerticalTrack(hostFrameCocoa: host, edge: .rightEdge)
        let snappedRightY = CornerPetDragPolicy.snappedNormalizedY(
            forScreenPointY: rightTrack.centerY(forNormalizedY: 0.80),
            track: rightTrack
        )
        let afterRightDrag = CornerPetDragPolicy.preferencesAfterSideDrag(
            current: basePrefs,
            edge: .rightEdge,
            snappedNormalizedY: snappedRightY
        )
        XCTAssertEqual(afterRightDrag.dockPosition, .auto)
        XCTAssertEqual(afterRightDrag.effectiveNormalizedY(for: .rightEdge), 0.80, accuracy: 0.001)
        XCTAssertEqual(afterRightDrag.effectiveNormalizedY(for: .leftEdge), 0.22, accuracy: 0.001)

        let solvedRight = CornerPetGeometryPlanner.solveLayout(
            hostFrameCocoa: host,
            spec: CornerPetRigManifest.defaultCorgiRedScarfSpec,
            scale: 1.0,
            dockOptions: CornerPetDockLayoutOptions(preferences: afterRightDrag),
            visibleScreenFrame: screen
        )
        XCTAssertEqual(solvedRight.resolvedEdge, .rightEdge)
        XCTAssertEqual(solvedRight.petFrameCocoa.midY, rightTrack.centerY(forNormalizedY: 0.80), accuracy: 1.5)
    }

    func testOuterSideEdgesDisableShyAvoidanceEvenWhenPreferenceEnabled() {
        XCTAssertFalse(CornerPetGeometryPlanner.shouldAllowShyAvoidance(avoidPreference: true, resolvedEdge: .rightEdge))
        XCTAssertFalse(CornerPetGeometryPlanner.shouldAllowShyAvoidance(avoidPreference: true, resolvedEdge: .leftEdge))
        XCTAssertTrue(CornerPetGeometryPlanner.shouldAllowShyAvoidance(avoidPreference: true, resolvedEdge: .topRight))
        XCTAssertTrue(CornerPetGeometryPlanner.shouldAllowShyAvoidance(avoidPreference: true, resolvedEdge: .bottomLeft))
        XCTAssertFalse(CornerPetGeometryPlanner.shouldAllowShyAvoidance(avoidPreference: false, resolvedEdge: .topRight))

        let spec = CornerPetRigManifest.defaultCorgiRedScarfSpec
        let faceCenter = CGPoint(x: 0.50, y: 0.56)
        for edge in [CornerPetResolvedDockEdge.rightEdge, .leftEdge] {
            var engine = CornerPetRigEngine()
            let allowAvoid = CornerPetGeometryPlanner.shouldAllowShyAvoidance(avoidPreference: true, resolvedEdge: edge)
            for _ in 0..<70 {
                let snap = engine.step(input: CornerPetTickInput(
                    dt: 1.0 / 60.0,
                    spec: spec,
                    pointerNormalizedInStage: faceCenter,
                    staticPointerNormalizedInStage: faceCenter,
                    eyeTrackingEnabled: true,
                    avoidWindowCornerControls: allowAvoid,
                    isSideEdgeDock: false,
                    canPatrolHorizontally: false
                ))
                XCTAssertNotEqual(snap.behaviorState, .peeking)
            }
        }
    }
}

final class CornerPetTypingWakeupTests: XCTestCase {
    func testManualSleepWakesImmediatelyOnTypingKeystrokeAndTriggersBeat() {
        let spec = CornerPetRigManifest.defaultCorgiRedScarfSpec
        var engine = CornerPetRigEngine()

        engine.setSleeping(true)
        for _ in 0..<10 {
            engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: spec, aiState: .idle, typingReactionEnabled: true))
        }
        XCTAssertTrue(engine.isSleeping)
        XCTAssertEqual(engine.snapshot.behaviorState, .sleeping)

        engine.recordTypingKeystroke(isReturnKey: false)
        let woken = engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: spec, aiState: .idle, typingReactionEnabled: true))
        XCTAssertFalse(engine.isSleeping)
        XCTAssertNotEqual(woken.behaviorState, .sleeping)
        XCTAssertLessThan(woken.pawLeftLiftNormalizedY, -0.002)
    }
}
