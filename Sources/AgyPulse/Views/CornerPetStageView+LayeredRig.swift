import AgyPulseCore
import AppKit
import QuartzCore

/// CornerPetStageView 的 v3 120Hz 拆层微表情与 24fps 透明视频播放联动扩展
extension CornerPetStageView {
    func usesTopHalfHeadLayeredMode(for snapshot: CornerPetRenderSnapshot, spec: CornerPetRigSpec) -> Bool {
        _ = (snapshot, spec)
        guard !isUsingDedicatedSidePeek, visual.layeredRig != nil else {
            return false
        }
        if layerRig.alphaVideoPlayer.isDisplayingActiveClip {
            return false
        }
        return true
    }

    func halfHeadVerticalDeltaY(for snapshot: CornerPetRenderSnapshot, spec: CornerPetRigSpec) -> CGFloat {
        guard usesTopHalfHeadLayeredMode(for: snapshot, spec: spec) else {
            return 0
        }
        let cal = CornerPetEdgeCalibration.goldenDefault
        let effectiveExpose = max(
            0.22,
            (cal.topExposedHeadRatio + snapshot.topEdgeExtraPeekRatio) * (1.0 - snapshot.peekSinkNormalizedY)
        )
        let transitionShift = edgeTransitionRetractProgress * currentSpriteFrame.height * 0.78
        return CGFloat(cal.topExposedHeadRatio - effectiveExpose) * currentSpriteFrame.height + transitionShift
    }

    func multiStateVerticalShiftY(
        for snapshot: CornerPetRenderSnapshot,
        spec: CornerPetRigSpec,
        envelopeSize: CGSize
    ) -> CGFloat {
        if usesTopHalfHeadLayeredMode(for: snapshot, spec: spec) {
            return halfHeadVerticalDeltaY(for: snapshot, spec: spec)
        }
        let transitionShift = edgeTransitionRetractProgress * envelopeSize.height * 0.78
        return CGFloat(snapshot.peekSinkNormalizedY) * (envelopeSize.height * 0.82) + transitionShift
    }

    func updateStageClipMask(forPeekSink sinkNormalizedY: Double, spec: CornerPetRigSpec, size: CGSize) {
        let isExtendedPatrol = lastSnapshot.patrolPhase == .trotOut || lastSnapshot.patrolPhase == .returnTrot
        let isHalfHead = usesTopHalfHeadLayeredMode(for: lastSnapshot, spec: spec)
        let shouldClipTopEdge = !isExtendedPatrol && (isHalfHead || sinkNormalizedY > 0.02 || spec.multiState != nil)
        if shouldClipTopEdge {
            let pawLineY = currentLedgeLineY > 1
                ? currentLedgeLineY
                : size.height * CGFloat(min(max(spec.pawAnchorNormalizedY, 0.1), 1.0))
            let overhangBottom: CGFloat = (isHalfHead || sinkNormalizedY > 0.05) ? 0.0 : 8.0
            let targetRect = CGRect(
                x: -size.width * 0.25,
                y: -size.height * 0.25,
                width: size.width * 1.5,
                height: pawLineY + overhangBottom + size.height * 0.25
            )
            let needsFrameUpdate = lastStageClipMaskFrame.map { prev in
                abs(prev.minX - targetRect.minX) > 0.25
                    || abs(prev.minY - targetRect.minY) > 0.25
                    || abs(prev.width - targetRect.width) > 0.25
                    || abs(prev.height - targetRect.height) > 0.25
            } ?? true
            if needsFrameUpdate {
                layerRig.stageClipMaskLayer.frame = targetRect
                lastStageClipMaskFrame = targetRect
            }
            if layerRig.headClipLayer.mask !== layerRig.stageClipMaskLayer {
                layerRig.headClipLayer.mask = layerRig.stageClipMaskLayer
            }
        } else if layerRig.headClipLayer.mask != nil {
            layerRig.headClipLayer.mask = nil
            lastStageClipMaskFrame = nil
        }
    }

    func resolveMultiStateLedgeY(size: CGSize, spec: CornerPetRigSpec, multi: CornerPetMultiStateSpec) -> CGFloat {
        if let overrideY = layoutLedgeLineOverrideY, overrideY > 1 {
            return overrideY
        }
        let envScale = CGFloat(max(1.0, multi.envelopeWidthScale))
        let baseW = size.width / envScale
        let baseH = baseW * CGFloat(spec.baseHeightPt / max(1.0, spec.baseWidthPt))
        let bottomReserve = (baseH * CGFloat(max(0, multi.bottomOverhangReserveNormalizedY))).rounded()
        let basePawFromBottom = (1.0 - CGFloat(min(max(spec.pawAnchorNormalizedY, 0.1), 1.0))) * baseH
        return size.height - bottomReserve - basePawFromBottom
    }

    func foregroundPawMetrics(for headFrame: CGRect, ledgeY: CGFloat) -> (baseFrame: CGRect, spreadX: CGFloat) {
        let cal = CornerPetEdgeCalibration.goldenDefault
        let pawDrop = headFrame.height * CGFloat(cal.topForegroundPawDropPt / 120.0)
        let pawSpriteY = (ledgeY - headFrame.height * 0.935 + pawDrop).rounded()
        let pawSpread = headFrame.width * CGFloat(cal.topForegroundPawSpreadPt / 180.0)
        lastForegroundPawDropPt = pawDrop
        let base = CGRect(x: headFrame.minX, y: pawSpriteY, width: headFrame.width, height: headFrame.height)
        return (base, pawSpread)
    }

    func setupLayeredRigSublayers() {
        let spriteLayers = [
            layerRig.earLeftLayer,
            layerRig.earRightLayer,
            layerRig.baseHeadBodyLayer,
            layerRig.pawLeftLayer,
            layerRig.pawRightLayer,
            layerRig.eyeSparkleLayer,
            layerRig.eyeDrowsyLayer,
            layerRig.mouthFocusLayer,
            layerRig.mouthYawnLayer,
        ]
        for layer in spriteLayers {
            layer.contentsGravity = .resizeAspect
            layer.contentsScale = 2.0
            layer.isHidden = true
        }
        configurePawContactShadow(layerRig.pawLeftLayer)
        configurePawContactShadow(layerRig.pawRightLayer)
    }

    private func configurePawContactShadow(_ layer: CALayer) {
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowOpacity = 0.18
        layer.shadowRadius = 2.0
        layer.shadowOffset = CGSize(width: 0, height: 1.8)
    }

    func applyLayeredRigVisuals(_ assets: CornerPetLayeredRigAssets?) {
        guard let assets else {
            let clearLayers = [
                layerRig.earLeftLayer, layerRig.earRightLayer, layerRig.baseHeadBodyLayer,
                layerRig.pawLeftLayer, layerRig.pawRightLayer, layerRig.eyeSparkleLayer,
                layerRig.eyeDrowsyLayer, layerRig.mouthFocusLayer, layerRig.mouthYawnLayer,
            ]
            for layer in clearLayers {
                layer.contents = nil
                layer.isHidden = true
            }
            layerRig.foregroundPawsLayer.isHidden = true
            layerRig.alphaVideoPlayer.configure(clipURLs: [:])
            return
        }

        syncRightPawAttachment(attachedToHead: assets.spec.isPawRightAttachedToHead)
        layerRig.baseHeadBodyLayer.contents = assets.baseHeadBody
        layerRig.earLeftLayer.contents = assets.earLeft
        layerRig.earRightLayer.contents = assets.earRight
        layerRig.pawLeftLayer.contents = assets.pawLeft
        layerRig.pawRightLayer.contents = assets.pawRight
        hideDeprecatedExpressionOverlays(clearContents: true)
        layerRig.alphaVideoPlayer.configure(clipURLs: assets.videoClipURLs)
    }

    private func syncRightPawAttachment(attachedToHead: Bool) {
        let targetParent = attachedToHead ? layerRig.bodyTransformLayer : layerRig.foregroundPawsLayer
        if layerRig.pawRightLayer.superlayer !== targetParent {
            layerRig.pawRightLayer.removeFromSuperlayer()
            if attachedToHead {
                layerRig.bodyTransformLayer.insertSublayer(layerRig.pawRightLayer, above: layerRig.baseHeadBodyLayer)
            } else {
                layerRig.foregroundPawsLayer.addSublayer(layerRig.pawRightLayer)
            }
        }
        if attachedToHead {
            layerRig.pawRightLayer.shadowOpacity = 0
            layerRig.pawRightLayer.shadowPath = nil
        } else {
            configurePawContactShadow(layerRig.pawRightLayer)
        }
    }

    func layoutLayeredRigSublayers(
        headSpriteFrame: CGRect,
        pawBaseFrame: CGRect,
        pawSpreadX: CGFloat,
        isHalfHeadMode: Bool,
        assets: CornerPetLayeredRigAssets?
    ) {
        guard let assets else { return }
        layerRig.baseHeadBodyLayer.frame = headSpriteFrame
        layerRig.eyeSparkleLayer.frame = headSpriteFrame
        layerRig.eyeDrowsyLayer.frame = headSpriteFrame
        layerRig.mouthFocusLayer.frame = headSpriteFrame
        layerRig.mouthYawnLayer.frame = headSpriteFrame

        layoutPivotLayer(layerRig.earLeftLayer, pivot: assets.spec.earLeftPivot, in: headSpriteFrame)
        layoutPivotLayer(layerRig.earRightLayer, pivot: assets.spec.earRightPivot, in: headSpriteFrame)

        let attachRightToHead = assets.spec.isPawRightAttachedToHead
        let leftPawRect = isHalfHeadMode
            ? pawBaseFrame.offsetBy(dx: -pawSpreadX, dy: 0)
            : headSpriteFrame
        let rightPawRect = (isHalfHeadMode && !attachRightToHead)
            ? pawBaseFrame.offsetBy(dx: pawSpreadX, dy: 0)
            : headSpriteFrame
        layoutPivotLayer(layerRig.pawLeftLayer, pivot: assets.spec.pawLeftPivot, in: leftPawRect)
        layoutPivotLayer(layerRig.pawRightLayer, pivot: assets.spec.pawRightPivot, in: rightPawRect)
        updatePawStaticShadowPath(layerRig.pawLeftLayer, minX: 0.25, maxX: 0.39)
        if attachRightToHead {
            layerRig.pawRightLayer.shadowPath = nil
        } else {
            updatePawStaticShadowPath(layerRig.pawRightLayer, minX: 0.61, maxX: 0.75)
        }

        layerRig.alphaVideoPlayer.layout(
            baseSpriteFrame: headSpriteFrame,
            videoScaleMultiplier: assets.spec.videoCanvasScaleMultiplier
        )
    }

    private func updatePawStaticShadowPath(_ layer: CALayer, minX: CGFloat, maxX: CGFloat) {
        let b = layer.bounds
        guard b.width > 1, b.height > 1 else {
            layer.shadowPath = nil
            return
        }
        let shadowRect = CGRect(
            x: b.width * minX,
            y: b.height * 0.82,
            width: b.width * (maxX - minX),
            height: b.height * 0.12
        )
        let corner = min(shadowRect.width, shadowRect.height) * 0.45
        layer.shadowPath = CGPath(roundedRect: shadowRect, cornerWidth: corner, cornerHeight: corner, transform: nil)
    }

    func updateLayeredRigPresentation(
        snapshot: CornerPetRenderSnapshot,
        spec: CornerPetRigSpec,
        assets: CornerPetLayeredRigAssets
    ) {
        let canPlayVideo = canRenderFrames
            && snapshot.activeVideoClip != .none
            && layerRig.alphaVideoPlayer.hasClip(snapshot.activeVideoClip)
        if canPlayVideo {
            layerRig.alphaVideoPlayer.update(
                clip: snapshot.activeVideoClip,
                token: snapshot.videoPlaybackToken,
                suspended: false
            )
            // 首帧真正就绪后再切换隐藏拆层，解码预热期间继续由 120Hz 拆层托底避免闪灭空白
            if layerRig.alphaVideoPlayer.isDisplayingActiveClip {
                layerRig.foregroundPawsLayer.applyHidden(true)
                setLayeredSpriteVisibility(false)
                hideBodyAndResetEyes(hideBody: true)
                return
            }
        } else {
            layerRig.alphaVideoPlayer.update(clip: .none, token: snapshot.videoPlaybackToken, suspended: isRenderingSuspended)
        }

        // 120Hz 常态拆层活眼 / 活耳 / 活爪 + 物理眼睑（含睡眠微风轻摇双耳）
        layerRig.bodyImageLayer.applyHidden(true)
        let showForegroundPaws = usesTopHalfHeadLayeredMode(for: snapshot, spec: spec)
        layerRig.foregroundPawsLayer.applyHidden(!showForegroundPaws)
        setLayeredSpriteVisibility(true)
        applyLayeredTransformsAndEyes(snapshot: snapshot)
    }

    /// 禁用程序化活眼时的统一隐藏与叠图回退（用于极简自定义皮肤保留原画眼睛）
    func applyDisabledLiveEyesPresentation(with snapshot: CornerPetRenderSnapshot) {
        layerRig.leftEye.containerLayer.applyHidden(true)
        layerRig.rightEye.containerLayer.applyHidden(true)
        layerRig.leftEye.updateEyelidOnly(closure: 0, isHappySquint: false)
        layerRig.rightEye.updateEyelidOnly(closure: 0, isHappySquint: false)
        layerRig.happyOverlayLayer.applyOpacity((snapshot.showHappyOverlay && visual.happyOverlayImage != nil) ? 1 : 0)
        layerRig.sleepOverlayLayer.applyOpacity((snapshot.showSleepOverlay && visual.sleepOverlayImage != nil) ? 1 : 0)
    }

    private func hideBodyAndResetEyes(hideBody: Bool) {
        layerRig.bodyImageLayer.applyHidden(hideBody)
        layerRig.leftEye.containerLayer.applyHidden(true)
        layerRig.rightEye.containerLayer.applyHidden(true)
        layerRig.leftEye.updateEyelidOnly(closure: 0, isHappySquint: false)
        layerRig.rightEye.updateEyelidOnly(closure: 0, isHappySquint: false)
    }

    private func applyLayeredTransformsAndEyes(snapshot: CornerPetRenderSnapshot) {
        layerRig.earLeftLayer.applyTransform(CATransform3DMakeRotation(CGFloat(snapshot.earLeftTiltRadians), 0, 0, 1))
        layerRig.earRightLayer.applyTransform(CATransform3DMakeRotation(CGFloat(snapshot.earRightTiltRadians), 0, 0, 1))

        let frameHeight = max(1.0, currentSpriteFrame.height)
        let retractFactor = min(1.0, snapshot.peekSinkNormalizedY + Double(edgeTransitionRetractProgress))
        let hideDuringPeeking = snapshot.behaviorState == .peeking && retractFactor > 0.12
        layerRig.foregroundPawsLayer.applyOpacity(hideDuringPeeking
            ? 0.0
            : Float(max(0.0, 1.0 - retractFactor * 2.2)))
        let pawDownShift = CGFloat(retractFactor) * 28.0 * (frameHeight / 120.0)
        let sideTapScale: CGFloat = 1.0

        layerRig.pawLeftLayer.applyTransform(makePawTapTransform(
            liftNormalizedY: CGFloat(snapshot.pawLeftLiftNormalizedY) * sideTapScale,
            frameHeight: frameHeight,
            downShift: pawDownShift,
            tiltSign: 1.0
        ))
        if visual.layeredRig?.spec.isPawRightAttachedToHead == true {
            layerRig.pawRightLayer.applyTransform(makeHeadAttachedSuckingTransform(
                liftNormalizedY: CGFloat(snapshot.pawRightLiftNormalizedY)
            ))
        } else {
            layerRig.pawRightLayer.applyTransform(makePawTapTransform(
                liftNormalizedY: CGFloat(snapshot.pawRightLiftNormalizedY) * sideTapScale,
                frameHeight: frameHeight,
                downShift: pawDownShift,
                tiltSign: -1.0
            ))
        }

        hideDeprecatedExpressionOverlays()
        applyLayeredLiveEyes(snapshot: snapshot)
    }

    private func applyLayeredLiveEyes(snapshot: CornerPetRenderSnapshot) {
        guard visual.spec.isLiveEyesEnabled else {
            layerRig.leftEye.containerLayer.applyHidden(true)
            layerRig.rightEye.containerLayer.applyHidden(true)
            layerRig.leftEye.updateEyelidOnly(closure: 0, isHappySquint: false)
            layerRig.rightEye.updateEyelidOnly(closure: 0, isHappySquint: false)
            layerRig.happyOverlayLayer.applyOpacity(0)
            layerRig.sleepOverlayLayer.applyOpacity(0)
            return
        }
        layerRig.leftEye.containerLayer.applyHidden(false)
        layerRig.rightEye.containerLayer.applyHidden(false)
        let isCorgi = visual.spec.usesCanineEyeStyle
        let eyeStageSize = currentSpriteFrame.width > 1 ? currentSpriteFrame.size : unrotatedStageSize
        layerRig.leftEye.updateFrame(
            offsetNormalized: snapshot.leftPupilOffsetNormalized, snapshot: snapshot, stageSize: eyeStageSize, isCorgi: isCorgi
        )
        layerRig.rightEye.updateFrame(
            offsetNormalized: snapshot.rightPupilOffsetNormalized, snapshot: snapshot, stageSize: eyeStageSize, isCorgi: isCorgi
        )
        layerRig.happyOverlayLayer.applyOpacity(0)
        layerRig.sleepOverlayLayer.applyOpacity(0)
    }

    private func layoutPivotLayer(_ layer: CALayer, pivot: CornerPetNormalizedPoint, in spriteFrame: CGRect) {
        layer.applyTransform(CATransform3DIdentity)
        layer.anchorPoint = CGPoint(x: pivot.x, y: pivot.y)
        layer.bounds = CGRect(origin: .zero, size: spriteFrame.size)
        layer.position = CGPoint(
            x: spriteFrame.minX + spriteFrame.width * CGFloat(pivot.x),
            y: spriteFrame.minY + spriteFrame.height * CGFloat(pivot.y)
        )
    }

    private func setLayeredSpriteVisibility(_ visible: Bool) {
        let hide = !visible
        layerRig.earLeftLayer.applyHidden(hide)
        layerRig.earRightLayer.applyHidden(hide)
        layerRig.baseHeadBodyLayer.applyHidden(hide)
        layerRig.pawLeftLayer.applyHidden(hide)
        layerRig.pawRightLayer.applyHidden(hide)
        hideDeprecatedExpressionOverlays()
    }

    private func hideDeprecatedExpressionOverlays(clearContents: Bool = false) {
        let overlayLayers = [
            layerRig.eyeSparkleLayer, layerRig.eyeDrowsyLayer, layerRig.mouthFocusLayer, layerRig.mouthYawnLayer,
        ]
        for layer in overlayLayers {
            if clearContents { layer.contents = nil }
            layer.applyOpacity(0)
            layer.applyHidden(true)
        }
    }

    private func makePawTapTransform(
        liftNormalizedY: CGFloat, frameHeight: CGFloat, downShift: CGFloat, tiltSign: CGFloat
    ) -> CATransform3D {
        let liftRatio = min(1.0, abs(liftNormalizedY) / 0.036)
        var t = CATransform3DMakeTranslation(0, liftNormalizedY * frameHeight + downShift, 0)
        if liftRatio > 0.005 {
            t = CATransform3DRotate(t, liftRatio * 0.09 * tiltSign, 0, 0, 1)
            let popScale = 1.0 + liftRatio * 0.035
            t = CATransform3DScale(t, popScale, popScale, 1.0)
        }
        return t
    }

    private func makeHeadAttachedSuckingTransform(liftNormalizedY: CGFloat) -> CATransform3D {
        let liftRatio = min(1.0, abs(liftNormalizedY) / 0.036)
        guard liftRatio > 0.005 else { return CATransform3DIdentity }
        let popScale = 1.0 + liftRatio * 0.018
        return CATransform3DScale(CATransform3DMakeRotation(liftRatio * 0.068, 0, 0, 1), popScale, popScale, 1.0)
    }
}
