import AgyPulseCore
import CoreGraphics
import Foundation
import XCTest

/// 鱼人性格化微表情与动作风格单元测试（`.cheerful` / `.deadpan` / `.stunned` / `.dopey`）
final class CornerPetPersonalityTests: XCTestCase {
    func testManifestDecodesDefaultCheerfulAndFishPersonalities() throws {
        let legacyJSON = """
        {
          "id": "legacy-dog",
          "displayNameZh": "旧犬",
          "displayNameEn": "Legacy Dog",
          "eyeStyle": "canine",
          "bodyImage": "legacy-dog/body.png",
          "baseWidthPt": 180,
          "baseHeightPt": 120,
          "pawAnchorNormalizedY": 0.9,
          "rightEdgeInsetPt": 28,
          "eyes": {
            "left": { "centerX": 0.42, "centerY": 0.40, "radiusX": 0.04, "radiusY": 0.05 },
            "right": { "centerX": 0.58, "centerY": 0.40, "radiusX": 0.04, "radiusY": 0.05 },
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
        }
        """
        let legacySpec = try JSONDecoder().decode(CornerPetRigSpec.self, from: Data(legacyJSON.utf8))
        XCTAssertNil(legacySpec.personality)
        XCTAssertEqual(legacySpec.resolvedPersonality, .cheerful)

        let manifest = CornerPetRigManifest.bundled
        let redFish = manifest.spec(forID: "fish-red-sweater")
        let brownFish = manifest.spec(forID: "fish-brown-polo")
        let dopeyFish = manifest.spec(forID: "fish-dopey")
        let goldenCat = manifest.spec(forID: "golden-cat")
        XCTAssertEqual(redFish.resolvedPersonality, .deadpan)
        XCTAssertEqual(brownFish.resolvedPersonality, .stunned)
        XCTAssertEqual(dopeyFish.resolvedPersonality, .dopey)
        XCTAssertEqual(dopeyFish.layeredRig?.isPawRightAttachedToHead, true)
        XCTAssertEqual(dopeyFish.sidePeek?.isPawUpperMouthAction, true)
        XCTAssertEqual(goldenCat.resolvedPersonality, .cheerful)
    }

    func testDeadpanRedFishRollsEyesHalfLiddedOnPettingAndFlatClosesOnCompletion() {
        let redFish = CornerPetRigManifest.bundled.spec(forID: "fish-red-sweater")
        var engine = CornerPetRigEngine()
        engine.triggerPetting()
        for _ in 0..<24 {
            engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: redFish, eyeTrackingEnabled: true))
        }
        let petSnap = engine.snapshot
        XCTAssertEqual(petSnap.behaviorState, .petted)
        XCTAssertFalse(petSnap.isHappySquint)
        XCTAssertEqual(petSnap.eyelidStyle, .flatDeadpan)
        XCTAssertGreaterThanOrEqual(petSnap.eyelidClosure, 0.42)
        XCTAssertLessThanOrEqual(petSnap.eyelidClosure, 0.58)
        XCTAssertLessThan(petSnap.leftPupilOffsetNormalized.y, -0.004, "嫌弃摸头时应翻白眼望向正上方")
        XCTAssertLessThan(petSnap.topEdgeExtraPeekRatio, 0.0, "嫌弃摸头时应微微沉头叹气")

        var completeEngine = CornerPetRigEngine()
        completeEngine.triggerCompletedPatrol()
        for _ in 0..<20 {
            completeEngine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: redFish, aiState: .completed))
        }
        XCTAssertFalse(completeEngine.snapshot.isHappySquint)
        XCTAssertEqual(completeEngine.snapshot.eyelidStyle, .flatDeadpan)
        XCTAssertGreaterThan(completeEngine.snapshot.eyelidClosure, 0.90)
    }

    func testStunnedBrownFishWidensEyesWithShrinkingPupilShockAndRaisedFinsOnPetting() {
        let brownFish = CornerPetRigManifest.bundled.spec(forID: "fish-brown-polo")
        var engine = CornerPetRigEngine()
        engine.triggerPetting()
        var minHeadTilt = 0.0
        var maxHeadTilt = 0.0
        for _ in 0..<30 {
            let snap = engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: brownFish, eyeTrackingEnabled: true))
            minHeadTilt = min(minHeadTilt, snap.headTiltRadians)
            maxHeadTilt = max(maxHeadTilt, snap.headTiltRadians)
        }
        let petSnap = engine.snapshot
        XCTAssertEqual(petSnap.behaviorState, .petted)
        XCTAssertFalse(petSnap.isHappySquint)
        XCTAssertLessThan(petSnap.eyelidClosure, 0.05)
        XCTAssertLessThan(petSnap.pupilScale, 0.72, "老板拍肩惊恐时瞳孔应骤缩")
        XCTAssertLessThan(petSnap.pawLeftLiftNormalizedY, -0.015, "惊恐时双鱼鳍应抬起")
        XCTAssertGreaterThan(maxHeadTilt - minHeadTilt, 0.015, "惊恐时头部应出现高频微颤")

        engine.setSleeping(true)
        for _ in 0..<30 {
            engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: brownFish))
        }
        XCTAssertEqual(engine.snapshot.eyelidStyle, .flatDeadpan)
        XCTAssertGreaterThan(engine.snapshot.eyelidClosure, 0.96)
    }

    func testCheerfulGoldenCatKeepsHappySquintArcOnPetting() {
        let goldenCat = CornerPetRigManifest.bundled.spec(forID: "golden-cat")
        var engine = CornerPetRigEngine()
        engine.triggerPetting()
        for _ in 0..<24 {
            engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: goldenCat))
        }
        XCTAssertTrue(engine.snapshot.isHappySquint)
        XCTAssertEqual(engine.snapshot.eyelidStyle, .happyArc)
        XCTAssertGreaterThan(engine.snapshot.eyelidClosure, 0.96)
    }

    func testDopeyFishPersonalityCoversSuckingPettingAlertAndSleepBehaviors() {
        let dopeyFish = CornerPetRigManifest.bundled.spec(forID: "fish-dopey")
        var engine = CornerPetRigEngine()

        // 1) 常态待机：嘴不离手，吸手手右臂轻微呼吸微摆，左爪稳趴窗沿
        var minRightLift = 0.0
        for _ in 0..<45 {
            let snap = engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: dopeyFish, aiState: .idle))
            minRightLift = min(minRightLift, snap.pawRightLiftNormalizedY)
        }
        XCTAssertLessThan(minRightLift, -0.002, "呆呆鱼常态待机应有轻柔吮指微动")
        XCTAssertEqual(engine.snapshot.pawLeftLiftNormalizedY, 0.0, accuracy: 1e-4)

        // 2) 编码状态：嘴不离手，左爪单爪抬拍敲键盘
        var minCodingLeftLift = 0.0
        for _ in 0..<60 {
            let snap = engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: dopeyFish, aiState: .coding))
            minCodingLeftLift = min(minCodingLeftLift, snap.pawLeftLiftNormalizedY)
        }
        XCTAssertLessThan(minCodingLeftLift, -0.015, "呆呆鱼编码时左爪应明显单手拍打")

        // 3) 摸头状态：社恐缩头、半眯贪恋嘬手、暖橘背鳍向内微夹
        engine.triggerPetting()
        for _ in 0..<30 {
            engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: dopeyFish, eyeTrackingEnabled: true))
        }
        let petSnap = engine.snapshot
        XCTAssertEqual(petSnap.behaviorState, .petted)
        XCTAssertEqual(petSnap.eyelidStyle, .flatDeadpan)
        XCTAssertGreaterThanOrEqual(petSnap.eyelidClosure, 0.48)
        XCTAssertLessThanOrEqual(petSnap.eyelidClosure, 0.64)
        XCTAssertLessThan(petSnap.topEdgeExtraPeekRatio, 0.0)
        XCTAssertGreaterThan(petSnap.earLeftTiltRadians, 0.06)

        // 4) 警觉状态：吸手手石化、瞳孔骤缩、双侧背鳍紧张炸开
        var alertEngine = CornerPetRigEngine()
        for _ in 0..<40 {
            alertEngine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: dopeyFish, aiState: .alert))
        }
        XCTAssertLessThan(alertEngine.snapshot.pupilScale, 0.72)
        XCTAssertLessThan(alertEngine.snapshot.earLeftTiltRadians, -0.30)
        XCTAssertGreaterThan(alertEngine.snapshot.earRightTiltRadians, 0.30)

        // 5) 睡眠状态：柔和自然闭眼、向右歪头靠手打盹
        engine.setSleeping(true)
        for _ in 0..<40 {
            engine.step(input: CornerPetTickInput(dt: 1.0 / 60.0, spec: dopeyFish))
        }
        XCTAssertEqual(engine.snapshot.eyelidStyle, .naturalBlink)
        XCTAssertGreaterThan(engine.snapshot.eyelidClosure, 0.96)
        XCTAssertGreaterThan(engine.snapshot.headTiltRadians, 0.04)
    }
}
