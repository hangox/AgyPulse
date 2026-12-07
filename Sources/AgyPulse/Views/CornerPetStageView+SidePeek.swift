import AgyPulseCore
import AppKit
import QuartzCore

/// CornerPetStageView 侧边专属「斜放歪头 + 活体眼球 + 独立双斜爪拍打」渲染与物理驱动扩展
extension CornerPetStageView {
    func setupSidePeekLayer() {
        layerRig.sidePeekImageLayer.contentsGravity = .resizeAspect
        layerRig.sidePeekImageLayer.contentsScale = 2.0
        layerRig.sidePeekImageLayer.isHidden = true

        for pawLayer in [layerRig.sidePeekPawUpperLayer, layerRig.sidePeekPawLowerLayer] {
            pawLayer.contentsGravity = .resizeAspect
            pawLayer.contentsScale = 2.0
            pawLayer.isHidden = true
            pawLayer.shadowColor = NSColor.black.cgColor
            pawLayer.shadowOpacity = 0.22
            pawLayer.shadowRadius = 2.4
            pawLayer.shadowOffset = CGSize(width: -1.8, height: 1.6)
        }
    }

    func applySidePeekVisualArtwork(_ visual: CornerPetLoadedVisual) {
        layerRig.sidePeekImageLayer.contents = visual.sidePeekBaseImage ?? visual.sidePeekImage
        layerRig.sidePeekPawUpperLayer.contents = visual.sidePeekPawUpperImage
        layerRig.sidePeekPawLowerLayer.contents = visual.sidePeekPawLowerImage
    }

    /// 计算侧边斜探画布在未旋转舞台中的水平位移 X
    ///
    /// - 常态待机（`wallRetractProgress ≈ 0.34`）时，身子右切平线 `wallAnchorNormalizedX` 精准贴紧面板右边缘，
    ///   保证斜伸双爪（`<= 0.840`）100% 完整露在屏幕内不被全屏右沿裁切。
    /// - 敲代码/打字/摸头（`wallRetractProgress < 0.34`）时微微向左再探出；害羞躲藏与两段式切边时向右平滑缩入窗沿。
    func dedicatedSidePeekSlideX(for snapshot: CornerPetRenderSnapshot, width: CGFloat) -> CGFloat {
        guard let sideSpec = visual.spec.sidePeek else { return 0 }
        let wallR = CGFloat(min(max(sideSpec.wallAnchorNormalizedX, 0.5), 0.98))
        let baseSlideX = width * (1.0 - wallR)
        let baseRetract = 1.0 - CornerPetEdgeCalibration.goldenDefault.sideExposedHeadRatio
        let retractDelta = snapshot.wallRetractProgress - baseRetract

        let interactiveShiftX: CGFloat
        if retractDelta >= 0 {
            let startR = CGFloat(sideSpec.contentStartNormalizedX)
            let contentSpan = width * max(0.1, wallR - startR)
            interactiveShiftX = contentSpan * CGFloat(min(1.0, retractDelta / max(0.2, 1.0 - baseRetract)))
        } else {
            // 编码/打字/摸头时向前（向左）小幅热情探出，同时限制绝不碰撞左耳边界
            interactiveShiftX = CGFloat(retractDelta) * width * 0.14
        }

        let transitionPushX = edgeTransitionRetractProgress * width * 0.86
        return baseSlideX + interactiveShiftX + transitionPushX
    }

    func layoutDedicatedSidePeekRig(size: CGSize) {
        guard let sideSpec = visual.spec.sidePeek else { return }
        let activeBaseImage = visual.sidePeekBaseImage ?? visual.sidePeekImage
        guard let activeBaseImage else { return }
        let stageBounds = CGRect(origin: .zero, size: size)

        hideTopEdgeArtworkLayers()
        layerRig.foregroundPawsLayer.isHidden = true
        if layerRig.headClipLayer.mask != nil {
            layerRig.headClipLayer.mask = nil
        }
        lastStageClipMaskFrame = nil
        layerRig.headClipLayer.masksToBounds = true
        layerRig.alphaVideoPlayer.update(clip: .none, token: lastSnapshot.videoPlaybackToken, suspended: true)

        layerRig.sidePeekImageLayer.contents = activeBaseImage
        layerRig.sidePeekImageLayer.frame = stageBounds
        layerRig.sidePeekImageLayer.isHidden = false
        layerRig.sidePeekImageLayer.shadowColor = NSColor.black.cgColor
        layerRig.sidePeekImageLayer.shadowOpacity = 0.20
        layerRig.sidePeekImageLayer.shadowRadius = 6.0
        layerRig.sidePeekImageLayer.shadowOffset = CGSize(width: -3.0, height: 4.0)

        layoutDedicatedSidePeekPaws(sideSpec: sideSpec, stageBounds: stageBounds)

        currentSpriteFrame = stageBounds
        currentLedgeLineY = size.height
        layerRig.bodyTransformLayer.transform = CATransform3DIdentity
        layerRig.bodyTransformLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layerRig.bodyTransformLayer.bounds = stageBounds
        layerRig.bodyTransformLayer.position = CGPoint(x: size.width * 0.5, y: size.height * 0.5)

        let eyeSpec = sideSpec.eyes
        let isCorgi = CornerPetKind(rawValue: visual.spec.id)?.isCorgiStyle ?? false
        let hasCutoutBase = visual.sidePeekBaseImage != nil
        layerRig.leftEye.applyAppearance(eyes: eyeSpec, isCorgi: isCorgi)
        layerRig.rightEye.applyAppearance(eyes: eyeSpec, isCorgi: isCorgi)
        layerRig.leftEye.containerLayer.transform = CATransform3DIdentity
        layerRig.rightEye.containerLayer.transform = CATransform3DIdentity
        layerRig.leftEye.eyelidOuterLayer.transform = CATransform3DIdentity
        layerRig.rightEye.eyelidOuterLayer.transform = CATransform3DIdentity
        layerRig.leftEye.layout(spec: eyeSpec.left, stageSize: size)
        layerRig.rightEye.layout(spec: eyeSpec.right, stageSize: size)

        let eyeRot = CATransform3DMakeRotation(CGFloat(sideSpec.headBaseTiltRadians), 0, 0, 1)
        layerRig.leftEye.containerLayer.transform = eyeRot
        layerRig.rightEye.containerLayer.transform = eyeRot
        layerRig.leftEye.eyelidOuterLayer.transform = eyeRot
        layerRig.rightEye.eyelidOuterLayer.transform = eyeRot

        layerRig.leftEye.containerLayer.isHidden = !hasCutoutBase
        layerRig.rightEye.containerLayer.isHidden = !hasCutoutBase
    }

    func updateDedicatedSidePeekRig(with snapshot: CornerPetRenderSnapshot, size: CGSize) {
        guard let sideSpec = visual.spec.sidePeek else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        layerRig.clipStageLayer.opacity = Float(edgeTransitionOpacity)
        hideTopEdgeArtworkLayers()
        layerRig.foregroundPawsLayer.isHidden = true
        if layerRig.headClipLayer.mask != nil {
            layerRig.headClipLayer.mask = nil
        }
        lastStageClipMaskFrame = nil
        layerRig.headClipLayer.masksToBounds = true
        layerRig.alphaVideoPlayer.update(clip: .none, token: snapshot.videoPlaybackToken, suspended: true)
        layerRig.sidePeekImageLayer.isHidden = false

        let pawPulse = max(abs(snapshot.pawLeftLiftNormalizedY), abs(snapshot.pawRightLiftNormalizedY))
        let typingForwardPeek = -CGFloat(pawPulse) * size.width * 0.18
        let slideX = dedicatedSidePeekSlideX(for: snapshot, width: size.width) + typingForwardPeek
        let lookY = CGFloat(snapshot.headLookOffsetNormalized.y) * size.height * 0.45
        layerRig.bodyTransformLayer.position = CGPoint(
            x: size.width * 0.5 + slideX,
            y: size.height * 0.5 + lookY
        )

        let swayBounce = snapshot.behaviorState == .petted ? 0.032 : 0.0
        let sleepSway = snapshot.behaviorState == .sleeping ? (snapshot.earLeftTiltRadians + 0.14) * 0.14 : 0.0
        let typingBeatTilt = (snapshot.pawLeftLiftNormalizedY - snapshot.pawRightLiftNormalizedY) * 0.55
        let tiltAngle = CornerPetEdgeCalibration.goldenDefault.sideTiltOffsetRadians
            + snapshot.headTiltRadians * 0.65
            + swayBounce
            + sleepSway
            + typingBeatTilt
        var transform = CATransform3DIdentity
        transform = CATransform3DRotate(transform, CGFloat(tiltAngle), 0, 0, 1)
        transform = CATransform3DScale(
            transform,
            CGFloat(snapshot.breathingScaleX) * dragLiftScale,
            CGFloat(snapshot.breathingScaleY) * dragLiftScale,
            1.0
        )
        layerRig.bodyTransformLayer.transform = transform

        updateDedicatedSidePeekPaws(with: snapshot, size: size)
        updateDedicatedSidePeekEyes(with: snapshot, sideSpec: sideSpec, size: size, bodyTiltAngle: tiltAngle)
    }

    func resetSidePeekLayerForTopEdge() {
        layerRig.sidePeekImageLayer.isHidden = true
        layerRig.sidePeekImageLayer.shadowOpacity = 0
        layerRig.sidePeekPawUpperLayer.isHidden = true
        layerRig.sidePeekPawLowerLayer.isHidden = true
        layerRig.sidePeekPawUpperLayer.transform = CATransform3DIdentity
        layerRig.sidePeekPawLowerLayer.transform = CATransform3DIdentity
        layerRig.headClipLayer.masksToBounds = false
        layerRig.leftEye.containerLayer.transform = CATransform3DIdentity
        layerRig.rightEye.containerLayer.transform = CATransform3DIdentity
        layerRig.leftEye.eyelidOuterLayer.transform = CATransform3DIdentity
        layerRig.rightEye.eyelidOuterLayer.transform = CATransform3DIdentity
        layerRig.bodyImageLayer.isHidden = false
    }

    private func layoutDedicatedSidePeekPaws(sideSpec: CornerPetSidePeekSpec, stageBounds: CGRect) {
        let hasLayeredPaws = visual.sidePeekPawUpperImage != nil && visual.sidePeekPawLowerImage != nil
        guard hasLayeredPaws else {
            layerRig.sidePeekPawUpperLayer.isHidden = true
            layerRig.sidePeekPawLowerLayer.isHidden = true
            return
        }
        let upperPivot = sideSpec.pawUpperPivot ?? CornerPetNormalizedPoint(x: 0.8975, y: 0.4414)
        let lowerPivot = sideSpec.pawLowerPivot ?? CornerPetNormalizedPoint(x: 0.8901, y: 0.7159)
        layoutSidePeekPawLayer(layerRig.sidePeekPawUpperLayer, pivot: upperPivot, bounds: stageBounds)
        layoutSidePeekPawLayer(layerRig.sidePeekPawLowerLayer, pivot: lowerPivot, bounds: stageBounds)
        layerRig.sidePeekPawUpperLayer.isHidden = false
        layerRig.sidePeekPawLowerLayer.isHidden = false
    }

    private func layoutSidePeekPawLayer(_ layer: CALayer, pivot: CornerPetNormalizedPoint, bounds: CGRect) {
        layer.transform = CATransform3DIdentity
        layer.anchorPoint = CGPoint(x: pivot.x, y: pivot.y)
        layer.bounds = bounds
        layer.position = CGPoint(
            x: bounds.width * CGFloat(pivot.x),
            y: bounds.height * CGFloat(pivot.y)
        )
    }

    private func updateDedicatedSidePeekPaws(with snapshot: CornerPetRenderSnapshot, size: CGSize) {
        let hasLayeredPaws = visual.sidePeekPawUpperImage != nil && visual.sidePeekPawLowerImage != nil
        guard hasLayeredPaws else {
            layerRig.sidePeekPawUpperLayer.isHidden = true
            layerRig.sidePeekPawLowerLayer.isHidden = true
            return
        }
        let isShyHidden = snapshot.behaviorState == .peeking || snapshot.wallRetractProgress > 0.62
        layerRig.sidePeekPawUpperLayer.isHidden = false
        layerRig.sidePeekPawLowerLayer.isHidden = false
        let pawOpacity: Float = isShyHidden ? 0.15 : 1.0
        layerRig.sidePeekPawUpperLayer.opacity = pawOpacity
        layerRig.sidePeekPawLowerLayer.opacity = pawOpacity

        // 原地庆祝轻拍与打字/编码时的交替斜向拍打动效
        let upperLift = -snapshot.pawLeftLiftNormalizedY
        let lowerLift = -snapshot.pawRightLiftNormalizedY

        layerRig.sidePeekPawUpperLayer.transform = makeSidePeekPawTapTransform(
            lift: CGFloat(upperLift),
            stageSize: size,
            tiltSign: -1.0
        )
        layerRig.sidePeekPawLowerLayer.transform = makeSidePeekPawTapTransform(
            lift: CGFloat(lowerLift),
            stageSize: size,
            tiltSign: 1.0
        )
    }

    private func makeSidePeekPawTapTransform(
        lift: CGFloat,
        stageSize: CGSize,
        tiltSign: CGFloat
    ) -> CATransform3D {
        let clampedLift = max(0.0, lift)
        let liftRatio = min(1.0, clampedLift / 0.036)
        // 以左腕衔接处为支点稳固贴合身体，右端指尖紧绕右窗沿轻抬拍打不脱节
        let dx = -clampedLift * stageSize.width * 0.12
        let dy = -clampedLift * stageSize.height * 0.25 + clampedLift * stageSize.height * 0.12 * tiltSign
        var t = CATransform3DMakeTranslation(dx, dy, 0)
        if liftRatio > 0.005 {
            t = CATransform3DRotate(t, liftRatio * 0.22 * tiltSign, 0, 0, 1)
            let popScale = 1.0 + liftRatio * 0.045
            t = CATransform3DScale(t, popScale, popScale, 1.0)
        }
        return t
    }

    private func updateDedicatedSidePeekEyes(
        with snapshot: CornerPetRenderSnapshot,
        sideSpec: CornerPetSidePeekSpec,
        size: CGSize,
        bodyTiltAngle: Double
    ) {
        let hasCutoutBase = visual.sidePeekBaseImage != nil
        let isCorgi = CornerPetKind(rawValue: visual.spec.id)?.isCorgiStyle ?? false
        guard hasCutoutBase else {
            layerRig.leftEye.containerLayer.isHidden = true
            layerRig.rightEye.containerLayer.isHidden = true
            layerRig.leftEye.updateEyelidOnly(closure: snapshot.eyelidClosure, isHappySquint: snapshot.isHappySquint)
            layerRig.rightEye.updateEyelidOnly(closure: snapshot.eyelidClosure, isHappySquint: snapshot.isHappySquint)
            return
        }

        layerRig.leftEye.containerLayer.isHidden = false
        layerRig.rightEye.containerLayer.isHidden = false
        let totalEyeTilt = sideSpec.headBaseTiltRadians + bodyTiltAngle
        let compensatedLeft = CornerPetRigEngine.compensateTiltedGazeOffset(
            snapshot.leftPupilOffsetNormalized,
            tiltRadians: totalEyeTilt
        )
        let compensatedRight = CornerPetRigEngine.compensateTiltedGazeOffset(
            snapshot.rightPupilOffsetNormalized,
            tiltRadians: totalEyeTilt
        )
        layerRig.leftEye.updateFrame(
            offsetNormalized: compensatedLeft,
            snapshot: snapshot,
            stageSize: size,
            isCorgi: isCorgi
        )
        layerRig.rightEye.updateFrame(
            offsetNormalized: compensatedRight,
            snapshot: snapshot,
            stageSize: size,
            isCorgi: isCorgi
        )
    }

    private func hideTopEdgeArtworkLayers() {
        layerRig.bodyImageLayer.isHidden = true
        layerRig.happyOverlayLayer.opacity = 0
        layerRig.sleepOverlayLayer.opacity = 0
        layerRig.earLeftLayer.isHidden = true
        layerRig.earRightLayer.isHidden = true
        layerRig.baseHeadBodyLayer.isHidden = true
        layerRig.pawLeftLayer.isHidden = true
        layerRig.pawRightLayer.isHidden = true
        layerRig.eyeSparkleLayer.isHidden = true
        layerRig.eyeDrowsyLayer.isHidden = true
        layerRig.mouthFocusLayer.isHidden = true
        layerRig.mouthYawnLayer.isHidden = true
    }
}
