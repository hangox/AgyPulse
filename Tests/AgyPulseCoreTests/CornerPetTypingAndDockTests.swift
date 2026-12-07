import AgyPulseCore
import CoreGraphics
import Foundation
import XCTest

final class CornerPetTypingAndDockTests: XCTestCase {
    func testTypingKeystrokesAlternatePawsAndTriggerReturnPulse() {
        let spec = CornerPetRigManifest.defaultCorgiRedScarfSpec
        var engine = CornerPetRigEngine()

        // 第 1 次敲击触发左爪脉冲
        engine.recordTypingKeystroke(isReturnKey: false)
        engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: spec, typingReactionEnabled: true))
        let firstLeft = engine.snapshot.pawLeftLiftNormalizedY
        let firstRight = engine.snapshot.pawRightLiftNormalizedY
        XCTAssertLessThan(firstLeft, -0.002)
        XCTAssertGreaterThan(firstRight, firstLeft)

        // 停手衰减 1 秒后应完全归零回落
        for _ in 0..<60 {
            engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: spec, typingReactionEnabled: true))
        }
        XCTAssertEqual(engine.snapshot.pawLeftLiftNormalizedY, 0.0, accuracy: 0.0005)
        XCTAssertEqual(engine.snapshot.pawRightLiftNormalizedY, 0.0, accuracy: 0.0005)

        // 第 2 次敲击交替触发右爪，同时回车键触发双耳轻竖、轻快点头与微微前探（零亮眼贴片）
        engine.recordTypingKeystroke(isReturnKey: true)
        for _ in 0..<6 {
            engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: spec, typingReactionEnabled: true))
        }
        XCTAssertLessThan(engine.snapshot.pawRightLiftNormalizedY, -0.002)
        XCTAssertEqual(engine.snapshot.eyeSparkleOpacity, 0.0, accuracy: 1e-6)
        XCTAssertGreaterThan(engine.snapshot.headTiltRadians, 0.01)
        XCTAssertGreaterThan(engine.snapshot.earLeftTiltRadians, 0.01)
        XCTAssertLessThan(engine.snapshot.earRightTiltRadians, -0.01)
        XCTAssertGreaterThan(engine.snapshot.topEdgeExtraPeekRatio, 0.01)

        // 关闭 typingReactionEnabled 后应立即静默，不触发打字抬爪
        engine.recordTypingKeystroke(isReturnKey: true)
        for _ in 0..<15 {
            engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: spec, typingReactionEnabled: false))
        }
        XCTAssertEqual(engine.snapshot.pawLeftLiftNormalizedY, 0.0, accuracy: 0.0005)
        XCTAssertEqual(engine.snapshot.pawRightLiftNormalizedY, 0.0, accuracy: 0.0005)
    }

    func testAutoDockSwitchesToRightEdgeWhenFullscreenOrFlushTop() {
        let spec = CornerPetRigManifest.defaultCorgiTricolorGeekSpec
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

        // 非全屏、顶部余白充足时，.auto 解析为 .topRight
        let windowedHost = CGRect(x: 200, y: 80, width: 1000, height: 700)
        let topLayout = CornerPetGeometryPlanner.solveLayout(
            hostFrameCocoa: windowedHost,
            spec: spec,
            scale: 1.0,
            dockOptions: CornerPetDockLayoutOptions(dockPosition: .auto, sideEdgeNormalizedY: 0.60),
            visibleScreenFrame: screen
        )
        XCTAssertEqual(topLayout.resolvedEdge, .topRight)

        // 全屏贴顶（host.maxY == screen.maxY）时，.auto 默认回退至 .bottomLeft（设置上方）
        let fullscreenHost = screen
        let defaultFallbackLayout = CornerPetGeometryPlanner.solveLayout(
            hostFrameCocoa: fullscreenHost,
            spec: spec,
            scale: 1.0,
            dockOptions: CornerPetDockLayoutOptions(dockPosition: .auto, sideEdgeNormalizedY: 0.55),
            visibleScreenFrame: screen
        )
        XCTAssertEqual(defaultFallbackLayout.resolvedEdge, .bottomLeft)
        XCTAssertEqual(defaultFallbackLayout.stageSize, topLayout.stageSize)

        // 当用户配置 autoFallbackEdge = .rightEdge 时，全屏贴顶切换为 .rightEdge 并交换包络宽高
        let sideLayout = CornerPetGeometryPlanner.solveLayout(
            hostFrameCocoa: fullscreenHost,
            spec: spec,
            scale: 1.0,
            dockOptions: CornerPetDockLayoutOptions(
                dockPosition: .auto,
                autoFallbackEdge: .rightEdge,
                sideEdgeNormalizedY: 0.55
            ),
            visibleScreenFrame: screen
        )
        XCTAssertEqual(sideLayout.resolvedEdge, .rightEdge)
        XCTAssertEqual(sideLayout.stageSize.width, topLayout.stageSize.height, accuracy: 0.5)
        XCTAssertEqual(sideLayout.stageSize.height, topLayout.stageSize.width, accuracy: 0.5)
        XCTAssertGreaterThan(sideLayout.petFrameCocoa.maxX, fullscreenHost.maxX - 10)
        XCTAssertLessThan(sideLayout.petFrameCocoa.maxY, topLayout.cornerControlsHotzoneCocoa.minY + 10)

        // 校验侧边逆旋转坐标映射：右侧边面板左上附近对应原舞台右上（右耳附近）
        let rect = CGRect(x: 1000, y: 300, width: 160, height: 220)
        let mappedRight = CornerPetGeometryPlanner.normalizedPointInStage(
            screenPointCocoa: CGPoint(x: rect.minX + 16, y: rect.maxY - 22),
            petFrameCocoa: rect,
            resolvedEdge: .rightEdge
        )
        XCTAssertEqual(mappedRight?.x ?? -1, 0.9, accuracy: 0.01)
        XCTAssertEqual(mappedRight?.y ?? -1, 0.1, accuracy: 0.01)
    }

    func testNewCorgiPreferencesPersistenceAndLegacyCompatibility() throws {
        let suiteName = "com.agypulse.tests.cornerPet.typingDock.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = CornerPetPreferencesStore(userDefaults: defaults)
        var prefs = store.load()
        XCTAssertTrue(prefs.typingReactionEnabled)
        XCTAssertEqual(prefs.dockPosition, .auto)
        XCTAssertEqual(prefs.effectiveSideEdgeNormalizedY, 0.38, accuracy: 0.001)

        prefs.selectedPet = .corgiCaramelBowtie
        prefs.typingReactionEnabled = false
        prefs.dockPosition = .leftEdge
        prefs.sideEdgeNormalizedY = 1.9 // 应被钳位至 0.85
        store.save(prefs)

        let reloaded = store.load()
        XCTAssertEqual(reloaded.selectedPet, .corgiCaramelBowtie)
        XCTAssertFalse(reloaded.typingReactionEnabled)
        XCTAssertEqual(reloaded.dockPosition, .leftEdge)
        XCTAssertEqual(reloaded.effectiveSideEdgeNormalizedY, 0.85, accuracy: 0.001)
        XCTAssertEqual(CornerPetPreferences.clampSideEdgeNormalizedY(0.02), 0.14, accuracy: 0.001)

        // 验证旧版缺新字段的 JSON 可无损解码默认开启打字互动与 .auto
        let legacyJSON = #"{"isEnabled":true,"selectedPet":"golden-cat","sizePreset":"standard"}"#
        let decoded = try JSONDecoder().decode(CornerPetPreferences.self, from: Data(legacyJSON.utf8))
        XCTAssertTrue(decoded.typingReactionEnabled)
        XCTAssertEqual(decoded.dockPosition, .auto)
        XCTAssertEqual(decoded.effectiveSideEdgeNormalizedY, 0.38, accuracy: 0.001)
    }

    func testDedicatedSidePeekLayoutAndShyWallRetractionStateMachine() throws {
        let spec = CornerPetRigManifest.defaultCorgiRedScarfSpec
        let sideSpec = try XCTUnwrap(spec.sidePeek)
        let cal = CornerPetEdgeCalibration.goldenDefault
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let expectedWidth = (CGFloat(sideSpec.baseWidthPt) * CGFloat(cal.sideScaleMultiplier)).rounded()
        let expectedHeight = (CGFloat(sideSpec.baseHeightPt) * CGFloat(cal.sideScaleMultiplier)).rounded()

        let rightSide = CornerPetGeometryPlanner.solveLayout(
            hostFrameCocoa: screen, spec: spec, scale: 1.0,
            dockOptions: CornerPetDockLayoutOptions(dockPosition: .rightEdge, sideEdgeNormalizedY: 0.38),
            visibleScreenFrame: screen
        )
        XCTAssertTrue(rightSide.usesDedicatedSidePeek)
        XCTAssertEqual(rightSide.stageSize.width, expectedWidth, accuracy: 0.5)
        XCTAssertEqual(rightSide.stageSize.height, expectedHeight, accuracy: 0.5)
        XCTAssertEqual(rightSide.petFrameCocoa.maxX, screen.maxX, accuracy: 0.5)
        XCTAssertEqual(rightSide.sideWallLineLocalX ?? -1, expectedWidth, accuracy: 0.5)

        let leftSide = CornerPetGeometryPlanner.solveLayout(
            hostFrameCocoa: screen, spec: spec, scale: 1.0,
            dockOptions: CornerPetDockLayoutOptions(dockPosition: .leftEdge, sideEdgeNormalizedY: 0.38),
            visibleScreenFrame: screen
        )
        XCTAssertTrue(leftSide.usesDedicatedSidePeek)
        XCTAssertEqual(leftSide.petFrameCocoa.minX, screen.minX, accuracy: 0.5)
        XCTAssertEqual(leftSide.sideWallLineLocalX ?? -1, 0, accuracy: 0.5)
    }

    func testDedicatedSidePeekShyWallRetractionStateMachine() {
        let spec = CornerPetRigManifest.defaultCorgiRedScarfSpec
        var engine = CornerPetRigEngine()
        for _ in 0..<60 {
            engine.step(input: CornerPetTickInput(
                dt: 1.0 / 60.0, spec: spec, avoidWindowCornerControls: true,
                aiState: .idle, isSideEdgeDock: true, isPointerNearPetAvoidanceZone: false
            ))
        }
        XCTAssertEqual(engine.snapshot.wallRetractProgress, 0.34, accuracy: 0.02)

        for _ in 0..<60 {
            engine.step(input: CornerPetTickInput(
                dt: 1.0 / 60.0, spec: spec, avoidWindowCornerControls: true,
                aiState: .coding, isSideEdgeDock: true, isPointerNearPetAvoidanceZone: false
            ))
        }
        XCTAssertEqual(engine.snapshot.wallRetractProgress, 0.26, accuracy: 0.02)

        for _ in 0..<60 {
            engine.step(input: CornerPetTickInput(
                dt: 1.0 / 60.0, spec: spec, avoidWindowCornerControls: true,
                aiState: .idle, isSideEdgeDock: true, isPointerNearPetAvoidanceZone: true
            ))
        }
        XCTAssertEqual(engine.snapshot.behaviorState, .peeking)
        XCTAssertGreaterThan(engine.snapshot.wallRetractProgress, 0.72)

        engine.triggerPetting()
        for _ in 0..<60 {
            engine.step(input: CornerPetTickInput(
                dt: 1.0 / 60.0, spec: spec, avoidWindowCornerControls: true,
                aiState: .idle, isSideEdgeDock: true, isPointerNearPetAvoidanceZone: false
            ))
        }
        XCTAssertEqual(engine.snapshot.behaviorState, .petted)
        XCTAssertEqual(engine.snapshot.wallRetractProgress, 0.20, accuracy: 0.02)
    }

    func testGoldenEdgeCalibrationAndTopEdgeExtraPeekCurves() {
        let cal = CornerPetEdgeCalibration.goldenDefault
        XCTAssertEqual(cal.topExposedHeadRatio, 0.56, accuracy: 0.001)
        XCTAssertEqual(cal.topForegroundPawDropPt, 14.0, accuracy: 0.001)
        XCTAssertEqual(cal.topForegroundPawSpreadPt, 4.0, accuracy: 0.001)
        XCTAssertEqual(cal.topShySinkRatio, 0.58, accuracy: 0.001)
        XCTAssertEqual(cal.sideExposedHeadRatio, 0.66, accuracy: 0.001)
        XCTAssertEqual(cal.sideScaleMultiplier, 0.95, accuracy: 0.001)
        XCTAssertEqual(cal.sideDefaultNormalizedY, 0.38, accuracy: 0.001)
        XCTAssertEqual(cal.sideShyHideRatio, 0.68, accuracy: 0.001)

        let spec = CornerPetRigManifest.defaultCorgiRedScarfSpec
        var engine = CornerPetRigEngine()
        for _ in 0..<45 {
            engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: spec, aiState: .idle))
        }
        XCTAssertEqual(engine.snapshot.topEdgeExtraPeekRatio, 0.0, accuracy: 0.005)

        for _ in 0..<45 {
            engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: spec, aiState: .coding))
        }
        XCTAssertEqual(engine.snapshot.topEdgeExtraPeekRatio, 0.05, accuracy: 0.005)

        engine.triggerPetting()
        for _ in 0..<45 {
            engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: spec, aiState: .idle))
        }
        XCTAssertEqual(engine.snapshot.topEdgeExtraPeekRatio, 0.08, accuracy: 0.005)

        var shyEngine = CornerPetRigEngine()
        for _ in 0..<45 {
            shyEngine.step(input: CornerPetTickInput(
                dt: 1.0 / 60.0, spec: spec,
                isPointerNearWindowCornerControls: true,
                avoidWindowCornerControls: true
            ))
        }
        XCTAssertEqual(shyEngine.snapshot.behaviorState, .peeking)
        XCTAssertEqual(shyEngine.snapshot.peekSinkNormalizedY, 0.58, accuracy: 0.02)
    }

    func testCornerPetSettingsSectionExistsAndPersistsSelection() {
        XCTAssertTrue(SettingsNavigationSection.allCases.contains(.cornerPet))
        XCTAssertFalse(SettingsNavigationSection.cornerPet.displayTitle.isEmpty)
        XCTAssertEqual(SettingsNavigationSection.cornerPet.symbolName, "pawprint.fill")

        let suiteName = "com.agypulse.tests.cornerPet.nav.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SettingsNavigationStore(userDefaults: defaults)
        store.save(.cornerPet)
        XCTAssertEqual(store.load(), .cornerPet)
    }

    func testTopEdgeHalfHeadWindowedNoTitlebarIntrusion() {
        let corgi = CornerPetRigManifest.defaultCorgiRedScarfSpec
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        // 模拟窗口顶部距屏幕可见顶部留白 104pt：不应被压进白色标题栏内部
        let windowedHost = CGRect(x: 120, y: 80, width: 1120, height: 716)

        for scale in [1.0, 1.25] {
            let layout = CornerPetGeometryPlanner.solveLayout(
                hostFrameCocoa: windowedHost,
                spec: corgi,
                scale: scale,
                dockOptions: CornerPetDockLayoutOptions(dockPosition: .auto),
                visibleScreenFrame: screen
            )
            XCTAssertEqual(layout.resolvedEdge, .topRight)
            XCTAssertEqual(layout.petFrameCocoa.maxY - layout.ledgeLineLocalY, windowedHost.maxY, accuracy: 1.0)
        }

        // 顶部留白不足 50pt 时 .auto 默认回退至 .bottomLeft，若指定 autoFallbackEdge = .rightEdge 则切向右沿探头
        let tightHost = CGRect(x: 120, y: 80, width: 1120, height: 770)
        let defaultSwitched = CornerPetGeometryPlanner.solveLayout(
            hostFrameCocoa: tightHost,
            spec: corgi,
            scale: 1.0,
            dockOptions: CornerPetDockLayoutOptions(dockPosition: .auto),
            visibleScreenFrame: screen
        )
        XCTAssertEqual(defaultSwitched.resolvedEdge, .bottomLeft)

        let switched = CornerPetGeometryPlanner.solveLayout(
            hostFrameCocoa: tightHost,
            spec: corgi,
            scale: 1.0,
            dockOptions: CornerPetDockLayoutOptions(dockPosition: .auto, autoFallbackEdge: .rightEdge),
            visibleScreenFrame: screen
        )
        XCTAssertEqual(switched.resolvedEdge, .rightEdge)
    }
}

final class CornerPetBlinkAndPatrolSmoothingTests: XCTestCase {
    func testTypingFocusesEyeDownwardWhenPointerIdleAndEnhancesTapAmplitude() {
        let spec = CornerPetRigManifest.defaultCorgiRedScarfSpec
        var engine = CornerPetRigEngine()

        // 连续敲击且指针静止时，拍击幅度应明显高于旧阈值且眼神看向下方输入区
        for _ in 0..<4 {
            engine.recordTypingKeystroke(isReturnKey: false)
            for _ in 0..<3 {
                engine.step(input: CornerPetTickInput(
                    dt: 1.0 / 60.0,
                    spec: spec,
                    pointerNormalizedInStage: CGPoint(x: 0.5, y: 0.05),
                    typingReactionEnabled: true,
                    isPointerRecentlyMoved: false
                ))
            }
        }
        let peakTap = min(engine.snapshot.pawLeftLiftNormalizedY, engine.snapshot.pawRightLiftNormalizedY)
        XCTAssertLessThan(peakTap, -0.012)
        XCTAssertGreaterThan(peakTap, -0.045, "打字抬爪不应大幅腾空脱离窗沿")
        XCTAssertGreaterThan(engine.snapshot.leftPupilOffsetNormalized.y, 0.002)

        // 当鼠标实际移动后，眼神立即恢复追踪指针方向（看向舞台上方）
        for _ in 0..<25 {
            engine.step(input: CornerPetTickInput(
                dt: 1.0 / 60.0,
                spec: spec,
                pointerNormalizedInStage: CGPoint(x: 0.5, y: -1.0),
                typingReactionEnabled: true,
                isPointerRecentlyMoved: true
            ))
        }
        XCTAssertLessThan(engine.snapshot.leftPupilOffsetNormalized.y, -0.001)
    }

    func testNaturalBlinkReachesFullClosureWithNonUniformCadence() {
        let spec = CornerPetRigManifest.defaultCorgiRedScarfSpec
        var engine = CornerPetRigEngine()

        var maxClosure = 0.0
        var blinkIntervals: [Double] = []
        var elapsed = 0.0
        var wasBlinking = false
        var lastBlinkStart = 0.0

        for _ in 0..<1200 {
            let snap = engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: spec, aiState: .idle))
            elapsed += 1.0 / 60.0
            maxClosure = max(maxClosure, snap.eyelidClosure)
            let isBlinking = snap.eyelidClosure > 0.25
            if isBlinking && !wasBlinking {
                if lastBlinkStart > 0 {
                    blinkIntervals.append(elapsed - lastBlinkStart)
                }
                lastBlinkStart = elapsed
            }
            wasBlinking = isBlinking
        }

        XCTAssertGreaterThanOrEqual(maxClosure, 0.98)
        XCTAssertGreaterThanOrEqual(blinkIntervals.count, 4)
        XCTAssertTrue(blinkIntervals.contains(where: { $0 < 0.8 }), "应周期性触发连贯双眨眼")
    }

    func testCompletedCelebrationStaysInPlaceAcrossAllEdgesWithoutHorizontalTravel() {
        let spec = CornerPetRigManifest.defaultCorgiRedScarfSpec
        for isSide in [false, true] {
            var engine = CornerPetRigEngine()
            engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: spec, aiState: .completed, isSideEdgeDock: isSide))
            for _ in 0..<100 {
                let snap = engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: spec, aiState: .idle, isSideEdgeDock: isSide))
                XCTAssertEqual(snap.patrolTravelProgress, 0.0, accuracy: 1e-6)
                XCTAssertFalse(snap.horizontalFlip)
                XCTAssertEqual(snap.activeSpriteKey, .peekIdle)
            }
            XCTAssertEqual(engine.snapshot.patrolPhase, .none)
            XCTAssertFalse(engine.isCompletedPatrolActive)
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
