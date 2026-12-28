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
    /// - 恒定保留 `1.0pt` 窗框咬边余量（`seamBitePt = 1.0`），并将活跃/摸头态 `retractDelta` 下界钳位至 `0.0`，
    ///   确保身子垂直切平线全程咬进窗框不漏任何蓝天缝隙；害羞躲藏与两段式切边时向右平滑缩入窗沿。
    func dedicatedSidePeekSlideX(for snapshot: CornerPetRenderSnapshot, width: CGFloat) -> CGFloat {
        guard let sideSpec = visual.spec.sidePeek else { return 0 }
        let wallR = CGFloat(min(max(sideSpec.wallAnchorNormalizedX, 0.5), 0.98))
        let baseSlideX = width * (1.0 - wallR)
        let seamBitePt: CGFloat = 1.0
        let baseRetract = 1.0 - CornerPetEdgeCalibration.goldenDefault.sideExposedHeadRatio
        let retractDelta = max(0.0, snapshot.wallRetractProgress - baseRetract)

        let startR = CGFloat(sideSpec.contentStartNormalizedX)
        let contentSpan = width * max(0.1, wallR - startR)
        let interactiveShiftX = contentSpan * CGFloat(min(1.0, retractDelta / max(0.2, 1.0 - baseRetract)))
        let transitionPushX = edgeTransitionRetractProgress * width * 0.86
        return baseSlideX + seamBitePt + interactiveShiftX + transitionPushX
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
        if !layerRig.headClipLayer.masksToBounds { layerRig.headClipLayer.masksToBounds = true }
        layerRig.alphaVideoPlayer.update(clip: .none, token: lastSnapshot.videoPlaybackToken, suspended: true)

        layerRig.sidePeekImageLayer.contents = activeBaseImage
        layerRig.sidePeekImageLayer.frame = stageBounds
        layerRig.sidePeekImageLayer.isHidden = false
        layerRig.sidePeekImageLayer.shadowColor = NSColor.black.cgColor
        layerRig.sidePeekImageLayer.shadowOpacity = 0.20
        layerRig.sidePeekImageLayer.shadowRadius = 6.0
        layerRig.sidePeekImageLayer.shadowOffset = CGSize(width: -3.0, height: 4.0)

        layoutDedicatedSidePeekPaws(sideSpec: sideSpec, stageBounds: stageBounds)

        let wallR = CGFloat(min(max(sideSpec.wallAnchorNormalizedX, 0.5), 0.98))
        currentSpriteFrame = stageBounds
        currentLedgeLineY = size.height
        layerRig.bodyTransformLayer.transform = CATransform3DIdentity
        layerRig.bodyTransformLayer.anchorPoint = CGPoint(x: wallR, y: 0.5)
        layerRig.bodyTransformLayer.bounds = stageBounds
        layerRig.bodyTransformLayer.position = CGPoint(x: size.width + 1.0, y: size.height * 0.5)
        layoutDedicatedSidePeekEyes(sideSpec: sideSpec, size: size)
    }

    private func layoutDedicatedSidePeekEyes(sideSpec: CornerPetSidePeekSpec, size: CGSize) {
        let eyeSpec = sideSpec.eyes
        let isCorgi = visual.spec.usesCanineEyeStyle
        let allowLiveSideEyes = visual.spec.isLiveEyesEnabled
            && sideSpec.isLiveEyesEnabled
            && visual.sidePeekBaseImage != nil
        layerRig.leftEye.applyAppearance(eyes: eyeSpec, isCorgi: isCorgi, eyeOverride: eyeSpec.left)
        layerRig.rightEye.applyAppearance(eyes: eyeSpec, isCorgi: isCorgi, eyeOverride: eyeSpec.right)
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

        layerRig.leftEye.containerLayer.isHidden = !allowLiveSideEyes
        layerRig.rightEye.containerLayer.isHidden = !allowLiveSideEyes
        if !allowLiveSideEyes {
            layerRig.leftEye.updateEyelidOnly(closure: 0, isHappySquint: false)
            layerRig.rightEye.updateEyelidOnly(closure: 0, isHappySquint: false)
        }
    }

    func updateDedicatedSidePeekRig(with snapshot: CornerPetRenderSnapshot, size: CGSize) {
        guard let sideSpec = visual.spec.sidePeek else { return }

        let opacity = Float(edgeTransitionOpacity)
        if layerRig.clipStageLayer.opacity != opacity { layerRig.clipStageLayer.opacity = opacity }
        hideTopEdgeArtworkLayers()
        layerRig.foregroundPawsLayer.applyHidden(true)
        if layerRig.headClipLayer.mask != nil {
            layerRig.headClipLayer.mask = nil
        }
        lastStageClipMaskFrame = nil
        if !layerRig.headClipLayer.masksToBounds { layerRig.headClipLayer.masksToBounds = true }
        layerRig.alphaVideoPlayer.update(clip: .none, token: snapshot.videoPlaybackToken, suspended: true)
        layerRig.sidePeekImageLayer.applyHidden(false)

        let wallR = CGFloat(min(max(sideSpec.wallAnchorNormalizedX, 0.5), 0.98))
        let baseSlideX = size.width * (1.0 - wallR)
        let slideX = dedicatedSidePeekSlideX(for: snapshot, width: size.width)
        let wallPushX = slideX - baseSlideX
        let lookY = CGFloat(snapshot.headLookOffsetNormalized.y) * size.height * 0.45
        let anchor = CGPoint(x: wallR, y: 0.5)
        let body = layerRig.bodyTransformLayer
        if body.anchorPoint != anchor { body.anchorPoint = anchor }
        let position = CGPoint(
            x: size.width + wallPushX,
            y: size.height * 0.5 + lookY
        )

        // 切边锚定墙线并禁用刚体旋转，改以水平前伸表现摸头与打字互动，彻底消除斜缝漏蓝天
        let baseRetract = 1.0 - CornerPetEdgeCalibration.goldenDefault.sideExposedHeadRatio
        let engageRatio = max(0.0, baseRetract - snapshot.wallRetractProgress)
        let pawPulse = max(abs(snapshot.pawLeftLiftNormalizedY), abs(snapshot.pawRightLiftNormalizedY))
        let forwardStretchX = min(
            1.08,
            1.0 + CGFloat(engageRatio) * 0.22 + CGFloat(pawPulse) * 0.45 + (snapshot.behaviorState == .petted ? 0.035 : 0.0)
        )
        if body.position != position { body.position = position }
        body.applyTransform(CATransform3DMakeScale(
            CGFloat(snapshot.breathingScaleX) * forwardStretchX * dragLiftScale,
            CGFloat(snapshot.breathingScaleY) * dragLiftScale,
            1.0
        ))

        updateDedicatedSidePeekPaws(with: snapshot, size: size)
        updateDedicatedSidePeekEyes(with: snapshot, sideSpec: sideSpec, size: size, bodyTiltAngle: 0.0)
    }

    func resetSidePeekLayerForTopEdge() {
        layerRig.sidePeekImageLayer.applyHidden(true)
        layerRig.sidePeekImageLayer.shadowOpacity = 0
        layerRig.sidePeekPawUpperLayer.applyHidden(true)
        layerRig.sidePeekPawLowerLayer.applyHidden(true)
        layerRig.sidePeekPawUpperLayer.applyTransform(CATransform3DIdentity)
        layerRig.sidePeekPawLowerLayer.applyTransform(CATransform3DIdentity)
        layerRig.headClipLayer.masksToBounds = false
        layerRig.leftEye.containerLayer.applyTransform(CATransform3DIdentity)
        layerRig.rightEye.containerLayer.applyTransform(CATransform3DIdentity)
        layerRig.leftEye.eyelidOuterLayer.applyTransform(CATransform3DIdentity)
        layerRig.rightEye.eyelidOuterLayer.applyTransform(CATransform3DIdentity)
        layerRig.bodyImageLayer.applyHidden(false)
    }

    private func layoutDedicatedSidePeekPaws(sideSpec: CornerPetSidePeekSpec, stageBounds: CGRect) {
        let hasLayeredPaws = visual.sidePeekPawUpperImage != nil && visual.sidePeekPawLowerImage != nil
        guard hasLayeredPaws else {
            layerRig.sidePeekPawUpperLayer.applyHidden(true)
            layerRig.sidePeekPawLowerLayer.applyHidden(true)
            return
        }
        let upperPivot = sideSpec.pawUpperPivot ?? CornerPetNormalizedPoint(x: 0.8975, y: 0.4414)
        let lowerPivot = sideSpec.pawLowerPivot ?? CornerPetNormalizedPoint(x: 0.8901, y: 0.7159)
        layerRig.sidePeekPawUpperLayer.shadowOpacity = sideSpec.isPawUpperMouthAction ? 0.12 : 0.22
        layoutSidePeekPawLayer(layerRig.sidePeekPawUpperLayer, pivot: upperPivot, bounds: stageBounds)
        layoutSidePeekPawLayer(layerRig.sidePeekPawLowerLayer, pivot: lowerPivot, bounds: stageBounds)
        layerRig.sidePeekPawUpperLayer.applyHidden(false)
        layerRig.sidePeekPawLowerLayer.applyHidden(false)
    }

    private func layoutSidePeekPawLayer(_ layer: CALayer, pivot: CornerPetNormalizedPoint, bounds: CGRect) {
        layer.applyTransform(CATransform3DIdentity)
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
            layerRig.sidePeekPawUpperLayer.applyHidden(true)
            layerRig.sidePeekPawLowerLayer.applyHidden(true)
            return
        }
        let isShyHidden = snapshot.behaviorState == .peeking || snapshot.wallRetractProgress > 0.62
        layerRig.sidePeekPawUpperLayer.applyHidden(false)
        layerRig.sidePeekPawLowerLayer.applyHidden(false)
        let pawOpacity: Float = isShyHidden ? 0.15 : 1.0
        layerRig.sidePeekPawUpperLayer.applyOpacity(pawOpacity)
        layerRig.sidePeekPawLowerLayer.applyOpacity(pawOpacity)

        // 原地庆祝轻拍与打字/编码时的交替斜向拍打动效
        let upperLift = -snapshot.pawLeftLiftNormalizedY
        let lowerLift = -snapshot.pawRightLiftNormalizedY

        if visual.spec.sidePeek?.isPawUpperMouthAction == true {
            layerRig.sidePeekPawUpperLayer.applyTransform(makeSidePeekMouthSuckTransform(lift: CGFloat(upperLift)))
        } else {
            layerRig.sidePeekPawUpperLayer.applyTransform(makeSidePeekPawTapTransform(
                lift: CGFloat(upperLift),
                stageSize: size,
                tiltSign: -1.0
            ))
        }
        layerRig.sidePeekPawLowerLayer.applyTransform(makeSidePeekPawTapTransform(
            lift: CGFloat(lowerLift),
            stageSize: size,
            tiltSign: 1.0
        ))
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

    private func makeSidePeekMouthSuckTransform(lift: CGFloat) -> CATransform3D {
        let liftRatio = min(1.0, max(0.0, lift) / 0.036)
        guard liftRatio > 0.005 else { return CATransform3DIdentity }
        var t = CATransform3DMakeRotation(liftRatio * 0.065, 0, 0, 1)
        let popScale = 1.0 + liftRatio * 0.016
        t = CATransform3DScale(t, popScale, popScale, 1.0)
        return t
    }

    private func updateDedicatedSidePeekEyes(
        with snapshot: CornerPetRenderSnapshot,
        sideSpec: CornerPetSidePeekSpec,
        size: CGSize,
        bodyTiltAngle: Double
    ) {
        let allowLiveSideEyes = visual.spec.isLiveEyesEnabled && sideSpec.isLiveEyesEnabled
        guard allowLiveSideEyes else {
            layerRig.leftEye.containerLayer.applyHidden(true)
            layerRig.rightEye.containerLayer.applyHidden(true)
            layerRig.leftEye.updateEyelidOnly(closure: 0, isHappySquint: false)
            layerRig.rightEye.updateEyelidOnly(closure: 0, isHappySquint: false)
            return
        }
        let hasCutoutBase = visual.sidePeekBaseImage != nil
        let isCorgi = visual.spec.usesCanineEyeStyle
        guard hasCutoutBase else {
            layerRig.leftEye.containerLayer.applyHidden(true)
            layerRig.rightEye.containerLayer.applyHidden(true)
            layerRig.leftEye.updateEyelidOnly(
                closure: snapshot.eyelidClosure,
                isHappySquint: snapshot.isHappySquint,
                eyelidStyle: snapshot.eyelidStyle
            )
            layerRig.rightEye.updateEyelidOnly(
                closure: snapshot.eyelidClosure,
                isHappySquint: snapshot.isHappySquint,
                eyelidStyle: snapshot.eyelidStyle
            )
            return
        }

        layerRig.leftEye.containerLayer.applyHidden(false)
        layerRig.rightEye.containerLayer.applyHidden(false)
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
        layerRig.bodyImageLayer.applyHidden(true)
        layerRig.happyOverlayLayer.applyOpacity(0)
        layerRig.sleepOverlayLayer.applyOpacity(0)
        layerRig.earLeftLayer.applyHidden(true)
        layerRig.earRightLayer.applyHidden(true)
        layerRig.baseHeadBodyLayer.applyHidden(true)
        layerRig.pawLeftLayer.applyHidden(true)
        layerRig.pawRightLayer.applyHidden(true)
        layerRig.eyeSparkleLayer.applyHidden(true)
        layerRig.eyeDrowsyLayer.applyHidden(true)
        layerRig.mouthFocusLayer.applyHidden(true)
        layerRig.mouthYawnLayer.applyHidden(true)
    }
}
