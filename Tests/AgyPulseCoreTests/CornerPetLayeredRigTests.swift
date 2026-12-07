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

        let layeredChecks: [(CornerPetKind, CornerPetRigSpec)] = [
            (.goldenCat, CornerPetRigManifest.defaultGoldenCatSpec),
            (.corgiRedScarf, CornerPetRigManifest.defaultCorgiRedScarfSpec),
            (.corgiTricolorGeek, CornerPetRigManifest.defaultCorgiTricolorGeekSpec),
            (.corgiCaramelBowtie, CornerPetRigManifest.defaultCorgiCaramelBowtieSpec),
        ]

        for (kind, expectedSpec) in layeredChecks {
            let decodedSpec = manifest.spec(for: kind)
            XCTAssertEqual(decodedSpec, expectedSpec)
            let layeredRig = try XCTUnwrap(decodedSpec.layeredRig, "缺少 layeredRig: \(kind.rawValue)")
            XCTAssertNil(layeredRig.eyeSparkleOverlayImage, "已下线亮眼贴片: \(kind.rawValue)")
            XCTAssertNil(layeredRig.eyeDrowsyOverlayImage, "已下线困眼贴片: \(kind.rawValue)")
            XCTAssertNil(layeredRig.mouthFocusOverlayImage, "已下线专注嘴贴片: \(kind.rawValue)")
            XCTAssertNil(layeredRig.mouthYawnOverlayImage, "已下线哈欠嘴贴片: \(kind.rawValue)")
            let assets = [
                layeredRig.baseHeadBodyImage,
                layeredRig.earLeftImage,
                layeredRig.earRightImage,
                layeredRig.pawLeftImage,
                layeredRig.pawRightImage,
                layeredRig.trotLoopVideo,
                layeredRig.greetWaveVideo,
                layeredRig.yawnToSleepVideo,
            ].compactMap { $0 }
            XCTAssertEqual(assets.count, 8, "实景分段与视频资源项不足 8 个: \(kind.rawValue)")
            for asset in assets {
                let assetPath = cornerPetDir.appendingPathComponent(asset, isDirectory: false)
                XCTAssertTrue(FileManager.default.fileExists(atPath: assetPath.path), "缺少 v3 资源: \(asset)")
            }
            if let sidePeek = decodedSpec.sidePeek {
                let sidePath = cornerPetDir.appendingPathComponent(sidePeek.image, isDirectory: false)
                XCTAssertTrue(FileManager.default.fileExists(atPath: sidePath.path), "缺少侧边探头资源: \(sidePeek.image)")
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
        // 1) 不含 outerCover 的旧版 EyeSpec JSON 保持兼容解码
        let legacyJSON = #"{"centerX":0.42,"centerY":0.41,"radiusX":0.04,"radiusY":0.05}"#
        let decodedLegacy = try JSONDecoder().decode(CornerPetEyeSpec.self, from: Data(legacyJSON.utf8))
        XCTAssertNil(decodedLegacy.outerCover)

        // 2) 全 5 品种及侧脸均有外扩物理眼睑参数，且 golden-cat 74% 实心核足以覆盖黄绿虹膜
        for spec in CornerPetRigManifest.defaultFallback.pets {
            XCTAssertNotNil(spec.eyes.left.outerCover, "缺少左眼 outerCover: \(spec.id)")
            XCTAssertNotNil(spec.eyes.right.outerCover, "缺少右眼 outerCover: \(spec.id)")
            if let sideEyes = spec.sidePeek?.eyes {
                XCTAssertNotNil(sideEyes.left.outerCover, "缺少侧脸左眼 outerCover: \(spec.id)")
                XCTAssertNotNil(sideEyes.right.outerCover, "缺少侧脸右眼 outerCover: \(spec.id)")
            }
        }
        let cat = CornerPetRigManifest.defaultGoldenCatSpec.eyes
        let catRightCover = try XCTUnwrap(cat.right.outerCover)
        XCTAssertGreaterThan(cat.right.radiusY * catRightCover.scaleY * 0.74, 0.0713)

        let catSideEyes = try XCTUnwrap(CornerPetRigManifest.defaultGoldenCatSpec.sidePeek?.eyes)
        let sideLeftCover = try XCTUnwrap(catSideEyes.left.outerCover)
        let sideRightCover = try XCTUnwrap(catSideEyes.right.outerCover)
        XCTAssertGreaterThan(catSideEyes.left.radiusY * sideLeftCover.scaleY * 0.74, catSideEyes.left.radiusY)
        XCTAssertGreaterThan(catSideEyes.right.radiusY * sideRightCover.scaleY * 0.74, catSideEyes.right.radiusY)
    }
}
