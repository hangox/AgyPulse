import AgyPulseCore
import CoreGraphics
import Foundation
import XCTest

final class CornerPetRigEngineTests: XCTestCase {
    func testManifestDecodingAlignsWithV1AndV2SchemaAndResourcesExist() throws {
        let v1Data = makeLegacyV1ManifestJSONData()
        let v1Manifest = try JSONDecoder().decode(CornerPetRigManifest.self, from: v1Data)
        XCTAssertEqual(v1Manifest.schemaVersion, 1)
        XCTAssertNil(v1Manifest.spec(for: .goldenCat).multiState)
        XCTAssertEqual(v1Manifest.spec(for: .corgiRedScarf), CornerPetRigManifest.defaultCorgiRedScarfSpec)

        let cornerPetDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources", isDirectory: true)
            .appendingPathComponent("CornerPet", isDirectory: true)
        let manifestURL = cornerPetDir.appendingPathComponent("rig-manifest.json", isDirectory: false)
        let v3Manifest = try JSONDecoder().decode(CornerPetRigManifest.self, from: Data(contentsOf: manifestURL))

        XCTAssertEqual(v3Manifest.schemaVersion, 3)
        let catSpec = v3Manifest.spec(for: .goldenCat)
        XCTAssertEqual(catSpec, CornerPetRigManifest.defaultGoldenCatSpec)
        let multi = try XCTUnwrap(catSpec.multiState)
        XCTAssertEqual(multi.frames.count, 10)
        for key in CornerPetSpriteKey.allCases {
            let frameSpec = try XCTUnwrap(multi.frames[key], "缺少精灵配置: \(key.rawValue)")
            let imgPath = cornerPetDir.appendingPathComponent(frameSpec.image, isDirectory: false)
            XCTAssertTrue(FileManager.default.fileExists(atPath: imgPath.path), "缺少贴图文件: \(frameSpec.image)")
        }
        let layeredRig = try XCTUnwrap(catSpec.layeredRig)
        XCTAssertEqual(layeredRig.videoCanvasScaleMultiplier, 1.25, accuracy: 0.001)
    }

    private func makeLegacyV1ManifestJSONData() -> Data {
        let v1JSON = """
        {
          "schemaVersion": 1,
          "pets": [
            {
              "id": "golden-cat",
              "displayNameZh": "金渐层大猫",
              "displayNameEn": "Golden Cat",
              "bodyImage": "golden-cat/body.png",
              "happyOverlayImage": null,
              "sleepOverlayImage": null,
              "baseWidthPt": 180,
              "baseHeightPt": 141.75,
              "pawAnchorNormalizedY": 0.8277,
              "rightEdgeInsetPt": 28,
              "eyes": {
                "left": { "centerX": 0.3151, "centerY": 0.2752, "radiusX": 0.0515, "radiusY": 0.0535 },
                "right": { "centerX": 0.4961, "centerY": 0.2752, "radiusX": 0.0515, "radiusY": 0.0535 },
                "maxOffsetRatio": 0.28,
                "pupilColorHex": "#14100E",
                "irisRingColorHex": "#7A6505",
                "highlightColorHex": "#FFFFFF",
                "eyelidColorHex": "#F8CA98"
              },
              "pettingZone": { "minX": 0.2012, "minY": 0.0337, "maxX": 0.6115, "maxY": 0.2079 },
              "avoidancePeekOffsetNormalizedY": 0.54,
              "breathingPivotNormalizedY": 0.85,
              "breathingAmplitude": 0.018
            }
          ]
        }
        """
        return Data(v1JSON.utf8)
    }

    func testPreferencesStoreUsesIsolatedCornerPetPrefix() {
        let suiteName = "com.agypulse.tests.cornerPet.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = CornerPetPreferencesStore(userDefaults: defaults)
        let initial = store.load()
        XCTAssertEqual(initial, CornerPetPreferences.defaultPreferences)
        XCTAssertFalse(initial.avoidWindowCornerControls)

        let updated = CornerPetPreferences(
            isEnabled: false,
            selectedPet: .corgiRedScarf,
            sizePreset: .large,
            avoidWindowCornerControls: true,
            eyeTrackingEnabled: false
        )
        store.save(updated)

        XCTAssertEqual(defaults.object(forKey: "cornerPet.isEnabled") as? Bool, false)
        XCTAssertEqual(defaults.string(forKey: "cornerPet.selectedPet"), "corgi-red-scarf")
        XCTAssertEqual(defaults.string(forKey: "cornerPet.sizePreset"), "large")
        XCTAssertEqual(defaults.object(forKey: "cornerPet.avoidWindowCornerControls") as? Bool, true)
        XCTAssertEqual(defaults.object(forKey: "cornerPet.eyeTrackingEnabled") as? Bool, false)
        XCTAssertEqual(store.load(), updated)

        // 已下线旧品种自动平滑回退到有效默认品种
        for retiredID in ["corgi-dog", "corgi-tricolor-geek"] {
            defaults.set(retiredID, forKey: "cornerPet.selectedPet")
            XCTAssertEqual(store.load().selectedPet, CornerPetPreferences.defaultPreferences.selectedPet)
        }

        let reset = store.resetToDefault()
        XCTAssertEqual(reset, CornerPetPreferences.defaultPreferences)
        XCTAssertEqual(store.load(), CornerPetPreferences.defaultPreferences)
    }

    func testMultiStateNormalModesSwitchSpritesWithoutTailOrBounce() {
        let spec = CornerPetRigManifest.defaultGoldenCatSpec
        var engine = CornerPetRigEngine()

        let idle = engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: spec, aiState: .idle))
        XCTAssertEqual(idle.activeSpriteKey, .peekIdle)
        XCTAssertEqual(idle.patrolPhase, .none)
        XCTAssertEqual(idle.bounceOffsetNormalizedY, 0.0, accuracy: 1e-6)
        XCTAssertEqual(idle.particlePulseCount, 0)

        let thinking = engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: spec, aiState: .thinking))
        XCTAssertEqual(thinking.activeSpriteKey, .peekThinking)
        XCTAssertEqual(thinking.activeLedgeAnchorNormalizedY, 0.9219, accuracy: 1e-4)

        let coding = engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: spec, aiState: .coding))
        XCTAssertEqual(coding.activeSpriteKey, .peekCodingTap)

        let alert = engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: spec, aiState: .alert))
        XCTAssertEqual(alert.activeSpriteKey, .peekAlertEars)
        XCTAssertEqual(alert.bounceOffsetNormalizedY, 0.0, accuracy: 1e-6)

        engine.setSleeping(true)
        let sleeping = engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: spec, aiState: .coding))
        XCTAssertEqual(sleeping.activeSpriteKey, .peekIdle)
        XCTAssertEqual(sleeping.behaviorState, .sleeping)
    }

    func testIdleTimeoutEntersSleepAndWakesOnActivity() {
        var spec = CornerPetRigManifest.defaultGoldenCatSpec
        spec.multiState?.idleSleepAfterSec = 10.0
        var engine = CornerPetRigEngine()

        for _ in 0..<220 {
            engine.step(input: CornerPetTickInput(dt: 1.0 / 20.0, spec: spec, aiState: .idle))
        }
        XCTAssertEqual(engine.snapshot.behaviorState, .sleeping)
        XCTAssertEqual(engine.snapshot.activeSpriteKey, .peekIdle)
        XCTAssertEqual(engine.snapshot.activeVideoClip, .none)

        let woken = engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: spec, aiState: .thinking))
        XCTAssertNotEqual(woken.behaviorState, .sleeping)
        XCTAssertEqual(woken.activeSpriteKey, .peekThinking)
    }

    func testCompletedPatrolFullLifecycleAndRoofPetEcho() throws {
        let spec = CornerPetRigManifest.defaultGoldenCatSpec
        var engine = CornerPetRigEngine()
        var sawGreet = false
        var sawHappySquint = false
        var sawLateOpenEye = false
        var maxExtraPeek = 0.0
        var maxHeadNodAbs = 0.0
        var minPawLift = 0.0
        var lastEchoCount = 0

        for stepIdx in 1...100 {
            let snap = engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: spec, aiState: .completed))
            XCTAssertEqual(snap.patrolTravelProgress, 0.0, accuracy: 1e-6)
            XCTAssertFalse(snap.horizontalFlip)
            XCTAssertEqual(snap.activeSpriteKey, .peekIdle)
            XCTAssertEqual(snap.activeVideoClip, .none)
            if snap.patrolPhase == .greetDown {
                sawGreet = true
                if stepIdx <= 50 && snap.isHappySquint { sawHappySquint = true }
                if stepIdx >= 65 && !snap.isHappySquint { sawLateOpenEye = true }
                maxExtraPeek = max(maxExtraPeek, snap.topEdgeExtraPeekRatio)
                maxHeadNodAbs = max(maxHeadNodAbs, abs(snap.headTiltRadians))
                minPawLift = min(minPawLift, snap.pawLeftLiftNormalizedY, snap.pawRightLiftNormalizedY)
            }
            lastEchoCount = max(lastEchoCount, snap.roofPetEchoPulseCount)
        }

        XCTAssertTrue(sawGreet)
        XCTAssertTrue(sawHappySquint)
        XCTAssertTrue(sawLateOpenEye)
        XCTAssertGreaterThan(maxExtraPeek, 0.04)
        XCTAssertGreaterThan(maxHeadNodAbs, 0.04)
        XCTAssertLessThan(minPawLift, -0.008)
        XCTAssertEqual(lastEchoCount, 1)
        XCTAssertFalse(engine.isCompletedPatrolActive)
        XCTAssertEqual(engine.snapshot.patrolPhase, .none)
        XCTAssertEqual(engine.snapshot.activeSpriteKey, .peekIdle)
        XCTAssertEqual(engine.snapshot.patrolTravelProgress, 0.0, accuracy: 1e-4)
    }

    func testCompletedPatrolGentleInterruptRetractsSmoothly() {
        let spec = CornerPetRigManifest.defaultGoldenCatSpec
        var engine = CornerPetRigEngine()

        for _ in 0..<20 {
            engine.step(input: CornerPetTickInput(dt: 1.0 / 30.0, spec: spec, aiState: .completed))
        }
        XCTAssertTrue(engine.isCompletedPatrolActive)
        XCTAssertEqual(engine.snapshot.patrolTravelProgress, 0.0, accuracy: 1e-6)

        engine.interruptCompletedPatrol()
        let firstRetract = engine.step(input: CornerPetTickInput(dt: 1.0 / 30.0, spec: spec, aiState: .idle))
        XCTAssertEqual(firstRetract.patrolPhase, .none)
        XCTAssertEqual(firstRetract.activeSpriteKey, .peekIdle)
        XCTAssertFalse(firstRetract.horizontalFlip)
        XCTAssertFalse(engine.isCompletedPatrolActive)
        XCTAssertEqual(engine.snapshot.patrolTravelProgress, 0.0, accuracy: 1e-4)
    }
}

final class CornerPetGeometryAndScaleTests: XCTestCase {
    func testEyeTrackingSpringClampsInsideEyeEllipseMaxOffsetRatio() {
        let spec = CornerPetRigManifest.defaultGoldenCatSpec
        let maxRx = spec.eyes.left.radiusX * spec.eyes.maxOffsetRatio
        let maxRy = spec.eyes.left.radiusY * spec.eyes.maxOffsetRatio

        let farTarget = CornerPetRigEngine.targetPupilOffset(
            pointerNormalized: CGPoint(x: 50.0, y: -30.0),
            eye: spec.eyes.left,
            maxOffsetRatio: spec.eyes.maxOffsetRatio
        )
        let targetNorm = hypot(farTarget.x / maxRx, farTarget.y / maxRy)
        XCTAssertLessThanOrEqual(targetNorm, 1.0 + 1e-6)

        var engine = CornerPetRigEngine()
        for _ in 0..<24 {
            let snap = engine.step(input: CornerPetTickInput(
                dt: 1.0 / 60.0,
                spec: spec,
                pointerNormalizedInStage: CGPoint(x: 4.0, y: 0.44),
                isPointerInsideAlphaBody: false
            ))
            let leftNorm = hypot(snap.leftPupilOffsetNormalized.x / maxRx, snap.leftPupilOffsetNormalized.y / maxRy)
            XCTAssertLessThanOrEqual(leftNorm, 1.0 + 1e-6)
        }
        XCTAssertGreaterThan(engine.snapshot.leftPupilOffsetNormalized.x, 0.01)
    }

    func testLegacyCorgiHuntingAndAvoidanceStillWork() {
        var spec = CornerPetRigManifest.defaultCorgiRedScarfSpec
        spec.avoidancePeekOffsetNormalizedY = 0.54
        spec.multiState = nil
        var engine = CornerPetRigEngine()

        for _ in 0..<45 {
            engine.step(input: CornerPetTickInput(
                dt: 1.0 / 60.0,
                spec: spec,
                pointerNormalizedInStage: CGPoint(x: 0.92, y: 0.45),
                isPointerInsideAlphaBody: false
            ))
        }
        XCTAssertEqual(engine.snapshot.behaviorState, .hunting)
        XCTAssertGreaterThan(engine.snapshot.pupilScale, 1.44)

        for _ in 0..<40 {
            engine.step(input: CornerPetTickInput(
                dt: 1.0 / 60.0,
                spec: spec,
                isPointerNearWindowCornerControls: true,
                avoidWindowCornerControls: true
            ))
        }
        XCTAssertEqual(engine.snapshot.behaviorState, .peeking)
        XCTAssertGreaterThan(engine.snapshot.peekSinkNormalizedY, spec.avoidancePeekOffsetNormalizedY * 0.9)
    }

    func testPettingZoneGestureTriggersPettedWithoutParticlesInV2() {
        let spec = CornerPetRigManifest.defaultGoldenCatSpec
        var engine = CornerPetRigEngine()

        let zone = spec.pettingZone
        let midY = (zone.minY + zone.maxY) * 0.5
        let spanX = zone.maxX - zone.minX
        let points: [CGPoint] = [
            CGPoint(x: zone.minX + spanX * 0.2, y: midY),
            CGPoint(x: zone.minX + spanX * 0.55, y: midY + 0.01),
            CGPoint(x: zone.minX + spanX * 0.85, y: midY),
            CGPoint(x: zone.minX + spanX * 0.35, y: midY + 0.01),
        ]
        for pt in points {
            engine.step(input: CornerPetTickInput(
                dt: 1.0 / 30.0,
                spec: spec,
                pointerNormalizedInStage: pt,
                isPointerInsideAlphaBody: true
            ))
        }

        XCTAssertEqual(engine.snapshot.behaviorState, .petted)
        XCTAssertTrue(engine.snapshot.isHappySquint)
        XCTAssertEqual(engine.snapshot.particlePulseCount, 0)

        for _ in 0..<90 {
            engine.step(input: CornerPetTickInput(
                dt: 1.0 / 30.0,
                spec: spec,
                pointerNormalizedInStage: nil,
                isPointerInsideAlphaBody: false
            ))
        }
        XCTAssertEqual(engine.snapshot.behaviorState, .idle)
        XCTAssertFalse(engine.snapshot.isHappySquint)
    }

    func testEnvelopeLayoutAndPatrolOriginXClamping() {
        let spec = CornerPetRigManifest.defaultGoldenCatSpec
        let hostFrame = CGRect(x: 200, y: 120, width: 1000, height: 700)
        let screenFrame = CGRect(x: 0, y: 0, width: 1600, height: 1000)

        let solved = CornerPetGeometryPlanner.solveLayout(
            hostFrameCocoa: hostFrame,
            spec: spec,
            sizePreset: .standard,
            visibleScreenFrame: screenFrame
        )
        XCTAssertEqual(solved.petFrameCocoa.width, 223, accuracy: 1.0)
        XCTAssertEqual(solved.petFrameCocoa.height, 167, accuracy: 1.0)

        let ledgeCocoaY = solved.petFrameCocoa.maxY - solved.ledgeLineLocalY
        XCTAssertEqual(ledgeCocoaY, hostFrame.maxY, accuracy: 1.0)

        let x0 = CornerPetGeometryPlanner.patrolOriginX(
            layout: solved,
            hostFrameCocoa: hostFrame,
            patrolProgress: 0.0,
            greetStopNormalizedX: 0.36,
            visibleScreenFrame: screenFrame
        )
        let x1 = CornerPetGeometryPlanner.patrolOriginX(
            layout: solved,
            hostFrameCocoa: hostFrame,
            patrolProgress: 1.0,
            greetStopNormalizedX: 0.36,
            visibleScreenFrame: screenFrame
        )
        XCTAssertEqual(x0, solved.panelOriginCocoa.x, accuracy: 0.5)
        XCTAssertLessThan(x1, x0)
        XCTAssertGreaterThanOrEqual(x1, screenFrame.minX + CornerPetGeometryPlanner.screenSafetyMarginPt)

        let nearTopRightHost = CGRect(x: 780, y: 200, width: 820, height: 790)
        let clamped = CornerPetGeometryPlanner.solveLayout(
            hostFrameCocoa: nearTopRightHost,
            spec: spec,
            sizePreset: .large,
            visibleScreenFrame: screenFrame
        )
        let baseHeight = (CGFloat(spec.baseHeightPt) * 1.25).rounded()
        let visibleHeadTop = (baseHeight * 0.48).rounded()
        let maxSpriteH = (baseHeight * CGFloat(spec.multiState?.envelopeWidthScale ?? 1.0)).rounded()
        let bottomReserve = (baseHeight * CGFloat(spec.multiState?.bottomOverhangReserveNormalizedY ?? 0)).rounded()
        let basePawFromBottom = (1.0 - CGFloat(spec.pawAnchorNormalizedY)) * baseHeight
        let rawLedgeY = maxSpriteH + bottomReserve - (bottomReserve + basePawFromBottom)
        let topReserveApprox = max(0, rawLedgeY - visibleHeadTop) + 2.0
        XCTAssertLessThanOrEqual(
            clamped.petFrameCocoa.maxY - topReserveApprox,
            screenFrame.maxY - CornerPetGeometryPlanner.screenSafetyMarginPt
        )
        XCTAssertEqual(clamped.petFrameCocoa.maxY - clamped.ledgeLineLocalY, nearTopRightHost.maxY, accuracy: 1.0)
        XCTAssertLessThanOrEqual(clamped.petFrameCocoa.maxX, screenFrame.maxX - CornerPetGeometryPlanner.screenSafetyMarginPt)
    }

    func testContinuousScalePersistenceClampingAndLegacyFallback() throws {
        let suiteName = "com.agypulse.tests.cornerPet.scale.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertEqual(CornerPetPreferences.clampScale(0.2), 0.60, accuracy: 0.001)
        XCTAssertEqual(CornerPetPreferences.clampScale(2.8), 1.60, accuracy: 0.001)
        XCTAssertEqual(CornerPetPreferences.clampScale(.nan), 1.00, accuracy: 0.001)
        XCTAssertEqual(CornerPetPreferences.formatScalePercent(1.424), "142%")
        XCTAssertEqual(CornerPetSizePreset.nearest(forScale: 0.72), .compact)
        XCTAssertEqual(CornerPetSizePreset.nearest(forScale: 1.05), .standard)
        XCTAssertEqual(CornerPetSizePreset.nearest(forScale: 1.48), .large)

        defaults.set("large", forKey: CornerPetPreferencesStore.sizePresetKey)
        let store = CornerPetPreferencesStore(userDefaults: defaults)
        XCTAssertEqual(store.load().effectiveScale, 1.25, accuracy: 0.001)

        var updated = store.load()
        updated.scale = 1.42
        store.save(updated)
        XCTAssertEqual(defaults.double(forKey: CornerPetPreferencesStore.scaleKey), 1.42, accuracy: 0.001)
        XCTAssertEqual(store.load().effectiveScale, 1.42, accuracy: 0.001)

        let legacyJSON = """
        {"isEnabled":true,"selectedPet":"golden-cat","sizePreset":"compact"}
        """
        let decoded = try JSONDecoder().decode(CornerPetPreferences.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.effectiveScale, 0.80, accuracy: 0.001)
    }
}
