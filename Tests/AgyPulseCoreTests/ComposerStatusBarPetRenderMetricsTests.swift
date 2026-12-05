import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// 屋顶萌宠 Core Animation GPU 图层变换、三档刷新率、姿态缓存键与紧致世界特效包围盒单测
final class ComposerStatusBarPetRenderMetricsTests: XCTestCase {
    func testPreferredCadenceThreeTiers() {
        var state = ComposerStatusBarPetState(initialX: 120)
        state.pose = .sit
        XCTAssertEqual(state.preferredCadence, .lowPower)

        state.pose = .sleep
        XCTAssertEqual(state.preferredCadence, .lowPower)

        state.pose = .walk
        XCTAssertEqual(state.preferredCadence, .standard)

        state.pose = .paw
        XCTAssertEqual(state.preferredCadence, .standard)

        state.pose = .run
        XCTAssertEqual(state.preferredCadence, .high)

        state.pose = .shooting
        XCTAssertEqual(state.preferredCadence, .high)

        state.pose = .dragged
        XCTAssertEqual(state.preferredCadence, .high)

        state.pose = .celebrate
        XCTAssertEqual(state.preferredCadence, .high)

        state.pose = .walk
        state.isJumpingGap = true
        XCTAssertEqual(state.preferredCadence, .high)
    }

    func testBodyTransformMatchesMirrorSquashAndFlipPivot() {
        var state = ComposerStatusBarPetState(initialX: 100)
        state.direction = -1
        state.squashX = 1.2
        state.squashY = 0.85
        state.flipAngle = 0
        let mirrored = ComposerStatusBarPetBodyTransform.affineTransform(for: state)
        let originTransformed = CGPoint.zero.applying(mirrored)
        XCTAssertEqual(originTransformed.x, 0, accuracy: 0.001)
        XCTAssertEqual(originTransformed.y, 0, accuracy: 0.001)
        let sample = CGPoint(x: 10, y: 10).applying(mirrored)
        XCTAssertEqual(sample.x, -12.0, accuracy: 0.001)
        XCTAssertEqual(sample.y, 8.5, accuracy: 0.001)

        // 旋转中心为 (0, -10)，当 flipAngle = π 且无缩放镜像时，(0, -10) 经变换后应保持不动
        state.direction = 1
        state.squashX = 1
        state.squashY = 1
        state.flipAngle = .pi
        let flipped = ComposerStatusBarPetBodyTransform.affineTransform(for: state)
        let pivotPoint = CGPoint(x: 0, y: -10.0).applying(flipped)
        XCTAssertEqual(pivotPoint.x, 0, accuracy: 0.001)
        XCTAssertEqual(pivotPoint.y, -10.0, accuracy: 0.001)
    }

    func testBodyPoseKeyIgnoresWorldPositionAndGpuTransformFields() {
        var a = ComposerStatusBarPetState(initialX: 80)
        a.pose = .walk
        a.gaitPhase = 1.0
        a.gaitProfile = .quadruped
        let keyA = ComposerStatusBarPetBodyPoseKey.make(from: a)

        var b = a
        b.x = 340
        b.y = 14
        b.direction = -1
        b.squashX = 1.18
        b.squashY = 0.84
        b.turnTimer = 0.08
        b.flipAngle = 1.2
        b.dragSwing = 0.4
        let keyB = ComposerStatusBarPetBodyPoseKey.make(from: b)
        XCTAssertEqual(keyA, keyB)

        b.pose = .run
        XCTAssertNotEqual(keyA, ComposerStatusBarPetBodyPoseKey.make(from: b))

        var blink = a
        blink.isBlinking = true
        XCTAssertNotEqual(keyA, ComposerStatusBarPetBodyPoseKey.make(from: blink))

        var phaseShifted = a
        phaseShifted.gaitPhase = 2.0
        XCTAssertNotEqual(keyA, ComposerStatusBarPetBodyPoseKey.make(from: phaseShifted))

        var chickA = ComposerStatusBarPetState(initialX: 120)
        chickA.gaitProfile = .dribbleBounce
        chickA.basketballY = 2.0
        var chickB = chickA
        chickB.basketballY = 9.0
        XCTAssertNotEqual(
            ComposerStatusBarPetBodyPoseKey.make(from: chickA),
            ComposerStatusBarPetBodyPoseKey.make(from: chickB)
        )
    }

    func testSleighBodyPoseKeyDistinguishesLanternModeFlightAndBrake() {
        var aobaiBase = ComposerStatusBarPetState(initialX: 200)
        aobaiBase.activeCompanion = .aobaiSleigh
        aobaiBase.gaitProfile = .sleighGlide
        aobaiBase.pose = .run
        aobaiBase.aobaiPullMode = .beast
        aobaiBase.sleighLanternAngle = 0.0
        aobaiBase.isSleighLowFlying = false
        let aobaiKeyBase = ComposerStatusBarPetBodyPoseKey.make(from: aobaiBase)

        var aobaiWarrior = aobaiBase
        aobaiWarrior.aobaiPullMode = .warrior
        XCTAssertNotEqual(aobaiKeyBase, ComposerStatusBarPetBodyPoseKey.make(from: aobaiWarrior))

        var aobaiLanternSwung = aobaiBase
        aobaiLanternSwung.sleighLanternAngle = -0.42
        XCTAssertNotEqual(aobaiKeyBase, ComposerStatusBarPetBodyPoseKey.make(from: aobaiLanternSwung))

        var aobaiFlying = aobaiBase
        aobaiFlying.isSleighLowFlying = true
        XCTAssertNotEqual(aobaiKeyBase, ComposerStatusBarPetBodyPoseKey.make(from: aobaiFlying))

        var aobaiBraking = aobaiBase
        aobaiBraking.pose = .compact
        XCTAssertNotEqual(aobaiKeyBase, ComposerStatusBarPetBodyPoseKey.make(from: aobaiBraking))
    }

    func testWideSleighCanvasSpecAndPitchTransform() {
        let std = ComposerStatusBarPetBodyCanvas.spec(for: .husky)
        XCTAssertEqual(std.size, CGSize(width: 76, height: 68))
        XCTAssertEqual(std.footOrigin, CGPoint(x: 38, y: 52))
        XCTAssertEqual(std.groundShadowSize, CGSize(width: 28, height: 8))
        XCTAssertFalse(std.isWideSleigh)

        let santa = ComposerStatusBarPetBodyCanvas.spec(for: .westernSantaSleigh)
        XCTAssertEqual(santa.size, CGSize(width: 118, height: 68))
        XCTAssertEqual(santa.footOrigin, CGPoint(x: 59, y: 52))
        XCTAssertEqual(santa.groundShadowSize, CGSize(width: 64, height: 8))
        XCTAssertTrue(santa.isWideSleigh)

        let aobai = ComposerStatusBarPetBodyCanvas.spec(for: .aobaiSleigh)
        XCTAssertEqual(aobai, santa)

        // 雪橇俯仰角 sleighPitch 应绕 (0, -10) 生效于 GPU 变换矩阵
        var state = ComposerStatusBarPetState(initialX: 200)
        state.sleighPitch = -0.30
        let tx = ComposerStatusBarPetBodyTransform.affineTransform(for: state)
        let pivot = CGPoint(x: 0, y: -10.0).applying(tx)
        XCTAssertEqual(pivot.x, 0, accuracy: 0.001)
        XCTAssertEqual(pivot.y, -10.0, accuracy: 0.001)
        let nose = CGPoint(x: 30, y: -10.0).applying(tx)
        XCTAssertLessThan(nose.y, -10.0)
    }

    func testEffectsBoundsCompactAndNilWhenEmpty() {
        let state = ComposerStatusBarPetState(initialX: 200)
        let containerSize = CGSize(width: 720, height: 74)
        XCTAssertNil(ComposerStatusBarPetEffectsBounds.backEffectsRect(
            state: state, roofY: 46, containerSize: containerSize
        ))
        XCTAssertNil(ComposerStatusBarEffectsBoundsHelper.frontRect(state: state, containerSize: containerSize))

        var withBack = state
        withBack.footprints = [ComposerStatusBarPetFootprint(x: 210, life: 0.4, maxLife: 0.5)]
        withBack.activeTreat = ComposerStatusBarPetTreat(kind: .fish, x: 250, y: 0, landed: true)
        let backRect = ComposerStatusBarPetEffectsBounds.backEffectsRect(
            state: withBack, roofY: 46, containerSize: containerSize
        )
        XCTAssertNotNil(backRect)
        XCTAssertLessThan(backRect?.width ?? 999, 120)

        var withFront = state
        withFront.celebrationParticles = [
            ComposerStatusBarPetCelebrationParticle(
                kind: .star, x: 220, y: 12, vx: 0, vy: 20, colorHex: 0xFACC15, size: 3.5, life: 0.8, maxLife: 1.0
            ),
        ]
        withFront.speechBubble = ComposerStatusBarPetSpeechBubble(text: "三连击 🎉")
        let frontRect = ComposerStatusBarPetEffectsBounds.frontEffectsRect(
            state: withFront, roofY: 46, containerSize: containerSize
        )
        XCTAssertNotNil(frontRect)
        XCTAssertTrue(CGRect(origin: .zero, size: containerSize).contains(frontRect ?? .zero))
        XCTAssertLessThan(frontRect?.width ?? 999, 300)
    }

    func testEffectsBoundsCoverHoopZzzAndLongSpeechBubble() {
        let state = ComposerStatusBarPetState(initialX: 200)
        let containerSize = CGSize(width: 720, height: 74)

        var withHoop = state
        withHoop.activeShot = ComposerStatusBarBasketballShot(
            isLongRange: true,
            spawnConfettiOnSwish: false,
            isCompletionCelebration: false,
            swishBubbleText: nil,
            totalDuration: 1.5,
            hoopX: 310,
            shooterStartX: 200,
            releaseX: 204,
            ballWorldX: 204
        )
        withHoop.activeShot?.hoopAppearProgress = 1.12
        let hoopRect = ComposerStatusBarPetEffectsBounds.backEffectsRect(
            state: withHoop, roofY: 46, containerSize: containerSize
        )
        XCTAssertNotNil(hoopRect)
        XCTAssertTrue(hoopRect?.contains(CGPoint(x: 310, y: 12)) == true)
        XCTAssertLessThanOrEqual(hoopRect?.width ?? 999, 42)

        var withZzz = state
        withZzz.floaters = [
            ComposerStatusBarPetFloater(kind: .zzz, x: 205, y: 20, vx: 0, vy: 10, life: 0.8, maxLife: 1.0),
        ]
        let zzzRect = ComposerStatusBarEffectsBoundsHelper.frontRect(state: withZzz, containerSize: containerSize)
        XCTAssertNotNil(zzzRect)
        XCTAssertGreaterThanOrEqual(zzzRect?.width ?? 0, 42)

        var withLongBubble = state
        withLongBubble.speechBubble = ComposerStatusBarPetSpeechBubble(text: "鸡你太美 练习时长两年半 🏀")
        let bubbleRect = ComposerStatusBarEffectsBoundsHelper.frontRect(state: withLongBubble, containerSize: containerSize)
        XCTAssertNotNil(bubbleRect)
        XCTAssertGreaterThan(bubbleRect?.width ?? 0, 220)
        XCTAssertTrue(CGRect(origin: .zero, size: containerSize).contains(bubbleRect ?? .zero))
    }
}

private enum ComposerStatusBarEffectsBoundsHelper {
    static func frontRect(state: ComposerStatusBarPetState, containerSize: CGSize) -> CGRect? {
        ComposerStatusBarPetEffectsBounds.frontEffectsRect(state: state, roofY: 46, containerSize: containerSize)
    }
}
