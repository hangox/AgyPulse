import AgyPulseCore
import CoreGraphics
import Foundation
import XCTest

final class CornerPetLayeredRigTests: XCTestCase {
    func testV3LayeredRigAssetsExistOnDisk() throws {
        let cornerPetDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources", isDirectory: true)
            .appendingPathComponent("CornerPet", isDirectory: true)
        let manifestURL = cornerPetDir.appendingPathComponent("rig-manifest.json", isDirectory: false)
        let manifest = try JSONDecoder().decode(CornerPetRigManifest.self, from: Data(contentsOf: manifestURL))

        for decodedSpec in manifest.pets {
            if let layeredRig = decodedSpec.layeredRig {
                XCTAssertNil(layeredRig.eyeSparkleOverlayImage, "已下线亮眼贴片: \(decodedSpec.id)")
                XCTAssertNil(layeredRig.eyeDrowsyOverlayImage, "已下线困眼贴片: \(decodedSpec.id)")
                XCTAssertNil(layeredRig.mouthFocusOverlayImage, "已下线专注嘴贴片: \(decodedSpec.id)")
                XCTAssertNil(layeredRig.mouthYawnOverlayImage, "已下线哈欠嘴贴片: \(decodedSpec.id)")
                let coreAssets = [
                    layeredRig.baseHeadBodyImage,
                    layeredRig.earLeftImage,
                    layeredRig.earRightImage,
                    layeredRig.pawLeftImage,
                    layeredRig.pawRightImage,
                ]
                XCTAssertEqual(coreAssets.count, 5, "实景分段核心资源不足 5 个: \(decodedSpec.id)")
                let optionalVideos = [
                    layeredRig.trotLoopVideo,
                    layeredRig.greetWaveVideo,
                    layeredRig.yawnToSleepVideo,
                ].compactMap { $0 }
                for asset in coreAssets + optionalVideos {
                    let assetPath = cornerPetDir.appendingPathComponent(asset, isDirectory: false)
                    XCTAssertTrue(FileManager.default.fileExists(atPath: assetPath.path), "缺少 v3 资源: \(asset)")
                }
            }
            if let sidePeek = decodedSpec.sidePeek {
                XCTAssertLessThanOrEqual(
                    sidePeek.pawOverhangMaxNormalizedX,
                    sidePeek.wallAnchorNormalizedX,
                    "侧探爪子右界超出贴墙线: \(decodedSpec.id)"
                )
                let sidePaths = [
                    sidePeek.image,
                    sidePeek.baseHeadBodyImage,
                    sidePeek.pawUpperImage,
                    sidePeek.pawLowerImage,
                ].compactMap { $0 }
                for rel in sidePaths {
                    let sidePath = cornerPetDir.appendingPathComponent(rel, isDirectory: false)
                    XCTAssertTrue(FileManager.default.fileExists(atPath: sidePath.path), "缺少侧边探头资源: \(rel)")
                }
            }
        }
    }

    func testV2ManifestWithoutLayeredRigRemainsDecodable() throws {
        var v2Spec = CornerPetRigManifest.defaultGoldenCatSpec
        v2Spec.layeredRig = nil
        let v2Manifest = CornerPetRigManifest(schemaVersion: 2, pets: [v2Spec])
        let data = try JSONEncoder().encode(v2Manifest)
        let decoded = try JSONDecoder().decode(CornerPetRigManifest.self, from: data)
        XCTAssertEqual(decoded.schemaVersion, 2)
        XCTAssertNil(decoded.spec(for: .goldenCat).layeredRig)

        var engine = CornerPetRigEngine()
        engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: v2Spec, aiState: .completed))
        for _ in 0..<40 {
            engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: v2Spec, aiState: .idle))
        }
        XCTAssertEqual(engine.snapshot.activeVideoClip, .none)
    }

    func testLayeredRigMicroExpressionsForAlertCodingThinkingAndPetted() {
        let spec = CornerPetRigManifest.defaultGoldenCatSpec
        var engine = CornerPetRigEngine()

        // 1) alert 触发飞机耳 + 双爪节拍轻敲提醒（无嘴部贴片）
        var minAlertLeftLift = 0.0
        var minAlertRightLift = 0.0
        for _ in 0..<45 {
            engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: spec, aiState: .alert))
            minAlertLeftLift = min(minAlertLeftLift, engine.snapshot.pawLeftLiftNormalizedY)
            minAlertRightLift = min(minAlertRightLift, engine.snapshot.pawRightLiftNormalizedY)
        }
        XCTAssertLessThan(engine.snapshot.earLeftTiltRadians, -0.3)
        XCTAssertGreaterThan(engine.snapshot.earRightTiltRadians, 0.3)
        XCTAssertLessThan(minAlertLeftLift, -0.005)
        XCTAssertLessThan(minAlertRightLift, -0.005)
        XCTAssertEqual(engine.snapshot.mouthFocusOpacity, 0.0, accuracy: 1e-6)

        // 2) thinking 触发一高一低歪耳倾听与强化柔和歪头（无嘴部贴片）
        for _ in 0..<45 {
            engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: spec, aiState: .thinking))
        }
        XCTAssertGreaterThan(engine.snapshot.earLeftTiltRadians, 0.05)
        XCTAssertLessThan(engine.snapshot.earRightTiltRadians, -0.02)
        XCTAssertGreaterThan(engine.snapshot.headTiltRadians, 0.07)
        XCTAssertEqual(engine.snapshot.mouthFocusOpacity, 0.0, accuracy: 1e-6)

        // 3) coding 触发双爪交替轻拍
        var minLeftLift = 0.0
        var minRightLift = 0.0
        for _ in 0..<90 {
            engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: spec, aiState: .coding))
            minLeftLift = min(minLeftLift, engine.snapshot.pawLeftLiftNormalizedY)
            minRightLift = min(minRightLift, engine.snapshot.pawRightLiftNormalizedY)
        }
        XCTAssertLessThan(minLeftLift, -0.004)
        XCTAssertLessThan(minRightLift, -0.004)

        // 4) petted 触发完整物理闭眼弯月笑（closure 趋近 1.0）、双耳后贴与零贴片
        let zone = spec.pettingZone
        let midY = (zone.minY + zone.maxY) * 0.5
        let spanX = zone.maxX - zone.minX
        for xRatio in [0.2, 0.55, 0.85, 0.35] {
            let pt = CGPoint(x: zone.minX + spanX * xRatio, y: midY)
            engine.step(input: CornerPetTickInput(
                dt: 1.0 / 30.0,
                spec: spec,
                pointerNormalizedInStage: pt,
                isPointerInsideAlphaBody: true
            ))
        }
        for _ in 0..<30 {
            engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: spec, aiState: .idle))
        }
        XCTAssertTrue(engine.snapshot.isHappySquint)
        XCTAssertGreaterThan(engine.snapshot.eyelidClosure, 0.96)
        XCTAssertLessThan(engine.snapshot.earLeftTiltRadians, -0.15)
        XCTAssertGreaterThan(engine.snapshot.earRightTiltRadians, 0.15)
        XCTAssertEqual(engine.snapshot.eyeSparkleOpacity, 0.0, accuracy: 1e-6)
    }

    func testLayeredRigVideoIntentsDuringCompletedPatrolAndSleepYawn() {
        let spec = CornerPetRigManifest.defaultGoldenCatSpec
        var engine = CornerPetRigEngine()

        // 1) 原地 1.5s 庆祝与睡眠均不播放透明视频，activeVideoClip 恒为 .none
        engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: spec, aiState: .completed))
        XCTAssertEqual(engine.snapshot.activeVideoClip, .none)

        for _ in 0..<120 {
            engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: spec, aiState: .idle))
            XCTAssertEqual(engine.snapshot.activeVideoClip, .none)
            XCTAssertEqual(engine.snapshot.patrolTravelProgress, 0.0, accuracy: 1e-6)
        }

        // 2) setSleeping(true) 保持拆层不播放视频，直接闭眼
        engine.setSleeping(true)
        for _ in 0..<40 {
            engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: spec, aiState: .idle))
            XCTAssertEqual(engine.snapshot.activeVideoClip, .none)
        }
        XCTAssertEqual(engine.snapshot.behaviorState, .sleeping)
        XCTAssertEqual(engine.snapshot.activeSpriteKey, .peekIdle)
        XCTAssertGreaterThan(engine.snapshot.eyelidClosure, 0.96)
        XCTAssertFalse(engine.snapshot.isHappySquint)

        // 3) 久置自动入睡同样保持 .none，并在 coding/打字开始时立刻唤醒
        engine.setSleeping(false)
        var fastSleepSpec = spec
        fastSleepSpec.multiState?.idleSleepAfterSec = 10.0
        for _ in 0..<205 {
            engine.step(input: CornerPetTickInput(dt: 1.0 / 20.0, spec: fastSleepSpec, aiState: .idle))
            XCTAssertEqual(engine.snapshot.activeVideoClip, .none)
        }
        XCTAssertEqual(engine.snapshot.behaviorState, .sleeping)

        engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: fastSleepSpec, aiState: .coding))
        XCTAssertNotEqual(engine.snapshot.behaviorState, .sleeping)
        XCTAssertEqual(engine.snapshot.activeVideoClip, .none)
    }

    func testSideEdgePatrolSkipsTrotAndCorgiSleepsWithClosedEyelids() {
        let corgiSpec = CornerPetRigManifest.defaultCorgiRedScarfSpec
        var engine = CornerPetRigEngine()

        // 1) 侧边探头庆祝保持原地 1.5s 轻欢呼（零视频、零横跑、前 0.9s 微笑弯月眼）
        engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: corgiSpec, aiState: .completed, isSideEdgeDock: true))
        XCTAssertEqual(engine.snapshot.activeVideoClip, .none)
        XCTAssertTrue(engine.snapshot.isHappySquint)

        for _ in 0..<110 {
            let snap = engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: corgiSpec, aiState: .idle, isSideEdgeDock: true))
            XCTAssertEqual(snap.activeVideoClip, .none)
            XCTAssertEqual(snap.patrolTravelProgress, 0.0, accuracy: 1e-6)
        }

        // 2) 睡着保持 .peekIdle 拆层完整闭眼，且持续呈现错相微风摇耳
        engine.setSleeping(true)
        var minLeftEar = 1.0
        var maxLeftEar = -1.0
        var phaseDiffSamples = 0
        for _ in 0..<210 {
            let snap = engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: corgiSpec, aiState: .idle, isSideEdgeDock: true))
            XCTAssertEqual(snap.behaviorState, .sleeping)
            XCTAssertEqual(snap.activeSpriteKey, .peekIdle)
            XCTAssertEqual(snap.activeVideoClip, .none)
            minLeftEar = min(minLeftEar, snap.earLeftTiltRadians)
            maxLeftEar = max(maxLeftEar, snap.earLeftTiltRadians)
            if abs(snap.earLeftTiltRadians + snap.earRightTiltRadians) > 0.01 {
                phaseDiffSamples += 1
            }
        }
        XCTAssertGreaterThan(engine.snapshot.eyelidClosure, 0.96)
        XCTAssertFalse(engine.snapshot.isHappySquint)
        XCTAssertGreaterThan(maxLeftEar - minLeftEar, 0.04, "睡着后应持续出现微风轻摆双耳")
        XCTAssertGreaterThan(phaseDiffSamples, 20, "左右耳微风摆动应保持自然风向相位差")
    }
}

final class CornerPetPureEyelidRigTests: XCTestCase {
    func testDrowsyWindowUsesSmoothPhysicalHalfClosedEyelidsWithZeroOverlay() {
        var spec = CornerPetRigManifest.defaultCorgiRedScarfSpec
        spec.multiState?.idleSleepAfterSec = 30.0
        var engine = CornerPetRigEngine()

        // 推进 18 秒进入睡前 20 秒困倦窗口早期（remaining ≈ 12s -> drowsyBase ≈ 0.192）
        for _ in 0..<(18 * 20) {
            engine.step(input: CornerPetTickInput(dt: 1.0 / 20.0, spec: spec, aiState: .idle))
        }
        var earlyBaseline = 1.0
        for _ in 0..<24 {
            let snap = engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: spec, aiState: .idle))
            earlyBaseline = min(earlyBaseline, snap.eyelidClosure)
            XCTAssertEqual(snap.eyeDrowsyOpacity, 0.0, accuracy: 1e-6)
        }
        XCTAssertGreaterThan(earlyBaseline, 0.14)
        XCTAssertLessThan(earlyBaseline, 0.30)

        // 继续推进到睡前约 2 秒（remaining ≈ 2s -> drowsyBase ≈ 0.432）
        for _ in 0..<(9 * 20) {
            engine.step(input: CornerPetTickInput(dt: 1.0 / 20.0, spec: spec, aiState: .idle))
        }
        var lateBaseline = 1.0
        for _ in 0..<24 {
            let snap = engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: spec, aiState: .idle))
            lateBaseline = min(lateBaseline, snap.eyelidClosure)
            XCTAssertEqual(snap.eyeDrowsyOpacity, 0.0, accuracy: 1e-6)
            XCTAssertEqual(snap.mouthYawnOpacity, 0.0, accuracy: 1e-6)
        }
        XCTAssertGreaterThan(lateBaseline, earlyBaseline + 0.12)
        XCTAssertLessThanOrEqual(lateBaseline, 0.50)

        // 超过 30 秒后平稳入睡并保持零贴片
        for _ in 0..<(5 * 20) {
            engine.step(input: CornerPetTickInput(dt: 1.0 / 20.0, spec: spec, aiState: .idle))
        }
        XCTAssertEqual(engine.snapshot.behaviorState, .sleeping)
        XCTAssertEqual(engine.snapshot.eyeDrowsyOpacity, 0.0, accuracy: 1e-6)
        XCTAssertEqual(engine.snapshot.mouthYawnOpacity, 0.0, accuracy: 1e-6)
    }

    func testOuterEyelidCoverSpecsAndLegacyDecodingCompatibility() throws {
        // 1) 不含 outerCover / irisRingColorHex 的旧版 EyeSpec JSON 保持兼容解码
        let legacyJSON = #"{"centerX":0.42,"centerY":0.41,"radiusX":0.04,"radiusY":0.05}"#
        let decodedLegacy = try JSONDecoder().decode(CornerPetEyeSpec.self, from: Data(legacyJSON.utf8))
        XCTAssertNil(decodedLegacy.outerCover)
        XCTAssertNil(decodedLegacy.irisRingColorHex)

        // 1b) 单眼独立 irisRingColorHex 可选异瞳配置正确编解码
        let heteroJSON = ##"{"centerX":0.42,"centerY":0.41,"radiusX":0.04,"radiusY":0.05,"irisRingColorHex":"#35B5F5"}"##
        let decodedHetero = try JSONDecoder().decode(CornerPetEyeSpec.self, from: Data(heteroJSON.utf8))
        XCTAssertEqual(decodedHetero.irisRingColorHex, "#35B5F5")

        // 2) 全品种及侧脸均有外扩物理眼睑参数，且所有猫科虹膜眼孔均有充足实心核覆盖
        for spec in CornerPetRigManifest.bundled.pets {
            XCTAssertNotNil(spec.eyes.left.outerCover, "缺少左眼 outerCover: \(spec.id)")
            XCTAssertNotNil(spec.eyes.right.outerCover, "缺少右眼 outerCover: \(spec.id)")
            if let sideEyes = spec.sidePeek?.eyes {
                let sideLeft = try XCTUnwrap(sideEyes.left.outerCover, "缺少侧脸左眼 outerCover: \(spec.id)")
                let sideRight = try XCTUnwrap(sideEyes.right.outerCover, "缺少侧脸右眼 outerCover: \(spec.id)")
                if !spec.usesCanineEyeStyle {
                    XCTAssertGreaterThan(sideEyes.left.radiusY * sideLeft.scaleY * 0.74, sideEyes.left.radiusY)
                    XCTAssertGreaterThan(sideEyes.right.radiusY * sideRight.scaleY * 0.74, sideEyes.right.radiusY)
                }
            }
        }
        let cat = CornerPetRigManifest.defaultGoldenCatSpec.eyes
        let catRightCover = try XCTUnwrap(cat.right.outerCover)
        XCTAssertGreaterThan(cat.right.radiusY * catRightCover.scaleY * 0.74, 0.0713)
    }

    func testOpenManifestSupportsNewPetWithoutSwiftCodeChanges() throws {
        let json = """
        {
          "schemaVersion": 3,
          "pets": [{
            "id": "shiba-inu",
            "displayNameZh": "赤柴犬",
            "displayNameEn": "Shiba Inu",
            "symbolName": "dog.fill",
            "eyeStyle": "canine",
            "bodyImage": "shiba-inu/body.png",
            "baseWidthPt": 180,
            "baseHeightPt": 120,
            "pawAnchorNormalizedY": 0.9,
            "rightEdgeInsetPt": 28,
            "eyes": {
              "left": { "centerX": 0.42, "centerY": 0.4, "radiusX": 0.04, "radiusY": 0.05 },
              "right": { "centerX": 0.58, "centerY": 0.4, "radiusX": 0.04, "radiusY": 0.05 },
              "maxOffsetRatio": 0.24,
              "pupilColorHex": "#14100E",
              "irisRingColorHex": "#8A4512",
              "highlightColorHex": "#FFFFFF",
              "eyelidColorHex": "#DE985A"
            },
            "pettingZone": { "minX": 0.3, "minY": 0.08, "maxX": 0.7, "maxY": 0.3 },
            "avoidancePeekOffsetNormalizedY": 0.0,
            "breathingPivotNormalizedY": 0.9,
            "breathingAmplitude": 0.015
          }]
        }
        """
        let manifest = try JSONDecoder().decode(CornerPetRigManifest.self, from: Data(json.utf8))
        let shiba = manifest.spec(forID: "shiba-inu")
        XCTAssertEqual(shiba.id, "shiba-inu")
        XCTAssertTrue(shiba.usesCanineEyeStyle)
        XCTAssertEqual(shiba.resolvedSymbolName, "dog.fill")

        let kind = try XCTUnwrap(CornerPetKind(rawValue: "shiba-inu"))
        let prefs = CornerPetPreferences(selectedPet: kind)
        let encoded = try JSONEncoder().encode(prefs)
        let decoded = try JSONDecoder().decode(CornerPetPreferences.self, from: encoded)
        XCTAssertEqual(decoded.selectedPet, kind)

        let suite = "com.agypulse.tests.openPet.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = CornerPetPreferencesStore(userDefaults: defaults)
        store.save(prefs)
        XCTAssertEqual(store.load().selectedPet, kind)
    }

    func testEyesSpecCustomScleraAndPupilRatioCodableCompatibility() throws {
        let legacyJSON = """
        {
          "left": { "centerX": 0.42, "centerY": 0.40, "radiusX": 0.04, "radiusY": 0.05 },
          "right": { "centerX": 0.58, "centerY": 0.40, "radiusX": 0.04, "radiusY": 0.05 },
          "maxOffsetRatio": 0.24,
          "pupilColorHex": "#14100E",
          "irisRingColorHex": "#8A4512",
          "highlightColorHex": "#FFFFFF",
          "eyelidColorHex": "#DE985A"
        }
        """
        let legacyDecoded = try JSONDecoder().decode(CornerPetEyesSpec.self, from: Data(legacyJSON.utf8))
        XCTAssertNil(legacyDecoded.scleraColorHex)
        XCTAssertNil(legacyDecoded.irisRadiusRatio)
        XCTAssertNil(legacyDecoded.pupilRadiusRatio)

        let customEyes = CornerPetEyesSpec(
            left: CornerPetEyeSpec(centerX: 0.43, centerY: 0.17, radiusX: 0.06, radiusY: 0.08),
            right: CornerPetEyeSpec(centerX: 0.57, centerY: 0.17, radiusX: 0.06, radiusY: 0.08),
            maxOffsetRatio: 0.34,
            pupilColorHex: "#100E0D",
            irisRingColorHex: "#1A1816",
            highlightColorHex: "#FFFFFF",
            eyelidColorHex: "#D5B656",
            scleraColorHex: "#D9BC5A",
            irisRadiusRatio: 0.34,
            pupilRadiusRatio: 0.26
        )
        let encoded = try JSONEncoder().encode(customEyes)
        let decoded = try JSONDecoder().decode(CornerPetEyesSpec.self, from: encoded)
        XCTAssertEqual(decoded, customEyes)
    }
}
