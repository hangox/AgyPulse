import AgyPulseCore
import AppKit
import QuartzCore

/// 窗口右上角萌宠全部 Core Animation 子图层引用集合（已彻底移除廉价腮红、爱心粒子与 zZ 字符贴纸）
@MainActor
final class CornerPetLayerRig {
    let clipStageLayer = CALayer()
    let headClipLayer = CALayer()
    let foregroundPawsLayer = CALayer()
    let stageClipMaskLayer = CALayer()
    let bodyTransformLayer = CALayer()
    let bodyImageLayer = CALayer()
    let sidePeekImageLayer = CALayer()
    let sidePeekPawUpperLayer = CALayer()
    let sidePeekPawLowerLayer = CALayer()
    let earLeftLayer = CALayer()
    let earRightLayer = CALayer()
    let baseHeadBodyLayer = CALayer()
    let pawLeftLayer = CALayer()
    let pawRightLayer = CALayer()
    let eyeSparkleLayer = CALayer()
    let eyeDrowsyLayer = CALayer()
    let mouthFocusLayer = CALayer()
    let mouthYawnLayer = CALayer()
    let leftEye = CornerPetEyeLayerSet()
    let rightEye = CornerPetEyeLayerSet()
    let happyOverlayLayer = CALayer()
    let sleepOverlayLayer = CALayer()
    let alphaVideoPlayer = CornerPetAlphaVideoPlayer()
}

/// CornerPetStageView 的 Core Animation GPU 图层构建、多态精灵切换与窗沿基线对齐扩展
extension CornerPetStageView {
    func setupLayerHierarchy() {
        guard let rootLayer = layer else { return }
        rootLayer.masksToBounds = false

        layerRig.clipStageLayer.masksToBounds = false
        layerRig.headClipLayer.masksToBounds = false
        layerRig.stageClipMaskLayer.backgroundColor = NSColor.black.cgColor
        layerRig.foregroundPawsLayer.masksToBounds = false
        layerRig.foregroundPawsLayer.isHidden = true
        layerRig.bodyTransformLayer.masksToBounds = false
        layerRig.bodyImageLayer.contentsGravity = .resizeAspect
        layerRig.bodyImageLayer.contentsScale = 2.0

        layerRig.happyOverlayLayer.contentsGravity = .resizeAspect
        layerRig.happyOverlayLayer.contentsScale = 2.0
        layerRig.happyOverlayLayer.opacity = 0

        layerRig.sleepOverlayLayer.contentsGravity = .resizeAspect
        layerRig.sleepOverlayLayer.contentsScale = 2.0
        layerRig.sleepOverlayLayer.opacity = 0

        setupLayeredRigSublayers()
        setupSidePeekLayer()
        assembleStageSublayers(on: rootLayer)

        layerRig.alphaVideoPlayer.onDisplayReadinessChanged = { [weak self] in
            guard let self else { return }
            self.applyRenderSnapshot(self.lastSnapshot)
        }
    }

    private func assembleStageSublayers(on rootLayer: CALayer) {
        layerRig.bodyTransformLayer.addSublayer(layerRig.bodyImageLayer)
        layerRig.bodyTransformLayer.addSublayer(layerRig.earLeftLayer)
        layerRig.bodyTransformLayer.addSublayer(layerRig.earRightLayer)
        // 活眼容器挂在底图之下，透过无瞳眼孔透出 120Hz 球面活眼并完整保留原画外眼线
        layerRig.bodyTransformLayer.addSublayer(layerRig.leftEye.containerLayer)
        layerRig.bodyTransformLayer.addSublayer(layerRig.rightEye.containerLayer)
        layerRig.bodyTransformLayer.addSublayer(layerRig.baseHeadBodyLayer)
        layerRig.bodyTransformLayer.addSublayer(layerRig.sidePeekImageLayer)
        layerRig.bodyTransformLayer.addSublayer(layerRig.sidePeekPawUpperLayer)
        layerRig.bodyTransformLayer.addSublayer(layerRig.sidePeekPawLowerLayer)
        layerRig.bodyTransformLayer.addSublayer(layerRig.eyeSparkleLayer)
        layerRig.bodyTransformLayer.addSublayer(layerRig.eyeDrowsyLayer)
        layerRig.bodyTransformLayer.addSublayer(layerRig.mouthFocusLayer)
        layerRig.bodyTransformLayer.addSublayer(layerRig.mouthYawnLayer)
        layerRig.bodyTransformLayer.addSublayer(layerRig.leftEye.eyelidOuterLayer)
        layerRig.bodyTransformLayer.addSublayer(layerRig.rightEye.eyelidOuterLayer)
        layerRig.bodyTransformLayer.addSublayer(layerRig.happyOverlayLayer)
        layerRig.bodyTransformLayer.addSublayer(layerRig.sleepOverlayLayer)
        layerRig.bodyTransformLayer.addSublayer(layerRig.alphaVideoPlayer.hostLayer)

        layerRig.headClipLayer.addSublayer(layerRig.bodyTransformLayer)
        layerRig.foregroundPawsLayer.addSublayer(layerRig.pawLeftLayer)
        layerRig.foregroundPawsLayer.addSublayer(layerRig.pawRightLayer)
        layerRig.clipStageLayer.addSublayer(layerRig.headClipLayer)
        layerRig.clipStageLayer.addSublayer(layerRig.foregroundPawsLayer)
        rootLayer.addSublayer(layerRig.clipStageLayer)
    }

    func applyVisualArtwork(_ visual: CornerPetLoadedVisual) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        lastLaidOutSpriteFrame = .zero
        currentDisplayedSpriteKey = .peekIdle
        layerRig.bodyImageLayer.contents = visual.cgImage(for: .peekIdle)
        layerRig.bodyImageLayer.isHidden = false
        applySidePeekVisualArtwork(visual)
        layerRig.happyOverlayLayer.contents = visual.happyOverlayImage
        layerRig.sleepOverlayLayer.contents = visual.sleepOverlayImage
        applyLayeredRigVisuals(visual.layeredRig)

        let hideLiveEyes = !visual.spec.isLiveEyesEnabled || (visual.spec.multiState != nil && visual.layeredRig == nil)
        let isCorgi = visual.spec.usesCanineEyeStyle
        for eye in [layerRig.leftEye, layerRig.rightEye] {
            eye.containerLayer.isHidden = hideLiveEyes
            eye.containerLayer.opacity = 1.0
            eye.updateEyelidOnly(closure: 0, isHappySquint: false)
        }
        layerRig.leftEye.applyAppearance(eyes: visual.spec.eyes, isCorgi: isCorgi, eyeOverride: visual.spec.eyes.left)
        layerRig.rightEye.applyAppearance(eyes: visual.spec.eyes, isCorgi: isCorgi, eyeOverride: visual.spec.eyes.right)
    }
    var unrotatedStageSize: CGSize {
        if isUsingDedicatedSidePeek { return bounds.size }
        return resolvedDockEdge.isSideEdge ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
    }

    func unrotatedStagePoint(fromLocalPoint localPoint: CGPoint) -> CGPoint {
        let stageSize = unrotatedStageSize
        guard bounds.width > 1, bounds.height > 1 else { return localPoint }
        if isUsingDedicatedSidePeek {
            // 右外侧做了水平镜像以头朝右探出，点击与悬停坐标需同步反转 X
            return resolvedDockEdge == .rightEdge ? CGPoint(x: bounds.width - localPoint.x, y: localPoint.y) : localPoint
        }
        let px = localPoint.x / bounds.width
        let py = localPoint.y / bounds.height
        switch resolvedDockEdge {
        case .topRight, .bottomLeft:
            return localPoint
        case .rightEdge:
            // 外沿右探头顺时针旋转 +90°（isFlipped=true 下头朝右外侧），逆映射还原为正立舞台坐标
            return CGPoint(x: py * stageSize.width, y: (1.0 - px) * stageSize.height)
        case .leftEdge:
            // 外沿左探头逆时针旋转 -90°（isFlipped=true 下头朝左外侧），逆映射还原为正立舞台坐标
            return CGPoint(x: (1.0 - py) * stageSize.width, y: px * stageSize.height)
        }
    }

    private func applyClipStageTransform(stageSize: CGSize) {
        layerRig.clipStageLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layerRig.clipStageLayer.bounds = CGRect(origin: .zero, size: stageSize)
        layerRig.clipStageLayer.position = CGPoint(x: bounds.width * 0.5, y: bounds.height * 0.5)
        if isUsingDedicatedSidePeek {
            // 右外侧对原生侧向正立图水平镜像，使头部向右探出右边框；左外侧直接朝左探出
            let mirror = CATransform3DMakeScale(-1.0, 1.0, 1.0)
            layerRig.clipStageLayer.transform = resolvedDockEdge == .rightEdge ? mirror : CATransform3DIdentity
            return
        }
        switch resolvedDockEdge {
        case .topRight, .bottomLeft:
            layerRig.clipStageLayer.transform = CATransform3DIdentity
        case .rightEdge:
            // 顺时针旋转 +90°，让原本朝上的头朝向右侧窗口外沿
            layerRig.clipStageLayer.transform = CATransform3DMakeRotation(.pi / 2.0, 0, 0, 1)
        case .leftEdge:
            // 逆时针旋转 -90°，让原本朝上的头朝向左侧窗口外沿
            layerRig.clipStageLayer.transform = CATransform3DMakeRotation(-.pi / 2.0, 0, 0, 1)
        }
    }

    func layoutLayerRig() {
        let size = unrotatedStageSize
        guard size.width > 1, size.height > 1 else { return }
        lastLaidOutSpriteFrame = .zero
        let stageBounds = CGRect(origin: .zero, size: size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let spec = visual.spec
        applyClipStageTransform(stageSize: size)
        layerRig.headClipLayer.frame = stageBounds
        layerRig.foregroundPawsLayer.frame = stageBounds

        if isUsingDedicatedSidePeek {
            layoutDedicatedSidePeekRig(size: size)
            return
        }
        resetSidePeekLayerForTopEdge()

        if let multi = spec.multiState {
            let ledgeY = resolveMultiStateLedgeY(size: size, spec: spec, multi: multi)
            currentLedgeLineY = ledgeY

            let pivotNormY = min(max(ledgeY / size.height, 0.1), 0.98)
            layerRig.bodyTransformLayer.anchorPoint = CGPoint(x: 0.5, y: pivotNormY)
            layerRig.bodyTransformLayer.bounds = stageBounds
            layerRig.bodyTransformLayer.position = CGPoint(x: size.width * 0.5, y: size.height * pivotNormY)
            layoutMultiStateSpriteFrame(for: lastSnapshot, spec: spec, envelopeSize: size, ledgeY: ledgeY)
        } else {
            let pivotY = CGFloat(min(max(spec.breathingPivotNormalizedY, 0.1), 1.0))
            currentLedgeLineY = size.height * CGFloat(min(max(spec.pawAnchorNormalizedY, 0.1), 1.0))
            currentSpriteFrame = stageBounds

            layerRig.bodyTransformLayer.anchorPoint = CGPoint(x: 0.5, y: pivotY)
            layerRig.bodyTransformLayer.bounds = stageBounds
            layerRig.bodyTransformLayer.position = CGPoint(x: size.width * 0.5, y: size.height * pivotY)
            layerRig.bodyImageLayer.frame = stageBounds
            layerRig.happyOverlayLayer.frame = stageBounds
            layerRig.sleepOverlayLayer.frame = stageBounds
            layerRig.leftEye.layout(spec: spec.eyes.left, stageSize: size)
            layerRig.rightEye.layout(spec: spec.eyes.right, stageSize: size)
        }

        updateStageClipMask(forPeekSink: lastSnapshot.peekSinkNormalizedY, spec: spec, size: size)
    }

    func updateLayerRig(with snapshot: CornerPetRenderSnapshot, spec: CornerPetRigSpec) {
        let size = unrotatedStageSize
        guard size.width > 1, size.height > 1 else { return }

        // 写入当前主循环的事务，和同一拍的其他视图一起提交。出作用域时恢复调用者的动画选项。
        let previous = CATransaction.disableActions()
        CATransaction.setDisableActions(true)
        defer { CATransaction.setDisableActions(previous) }

        if isUsingDedicatedSidePeek {
            updateDedicatedSidePeekRig(with: snapshot, size: size)
            return
        }

        let isMultiState = spec.multiState != nil
        if visual.layeredRig == nil && isMultiState && currentDisplayedSpriteKey != snapshot.activeSpriteKey {
            let previousKey = currentDisplayedSpriteKey
            currentDisplayedSpriteKey = snapshot.activeSpriteKey
            applySpriteImageTransition(from: previousKey, to: snapshot.activeSpriteKey, patrolPhase: snapshot.patrolPhase)
        }

        let opacity = Float(edgeTransitionOpacity)
        if layerRig.clipStageLayer.opacity != opacity { layerRig.clipStageLayer.opacity = opacity }

        let position: CGPoint
        if isMultiState {
            let ledgeY = currentLedgeLineY > 1 ? currentLedgeLineY : size.height * 0.85
            layoutMultiStateSpriteFrame(for: snapshot, spec: spec, envelopeSize: size, ledgeY: ledgeY)
            let pivotNormY = min(max(ledgeY / size.height, 0.1), 0.98)
            let lookX = CGFloat(snapshot.headLookOffsetNormalized.x) * size.width
            let lookY = CGFloat(snapshot.headLookOffsetNormalized.y) * size.height
            let deltaY = multiStateVerticalShiftY(for: snapshot, spec: spec, envelopeSize: size)
            position = CGPoint(
                x: size.width * 0.5 + lookX,
                y: size.height * pivotNormY + lookY + deltaY
            )
        } else {
            let pivotY = CGFloat(min(max(spec.breathingPivotNormalizedY, 0.1), 1.0))
            let transitionShift = edgeTransitionRetractProgress * size.height * 0.78
            let shiftY = CGFloat(snapshot.peekSinkNormalizedY + snapshot.bounceOffsetNormalizedY) * size.height
                + transitionShift
            position = CGPoint(x: size.width * 0.5, y: size.height * pivotY + shiftY)
        }

        var transform = CATransform3DIdentity
        transform = CATransform3DRotate(transform, CGFloat(snapshot.headTiltRadians), 0, 0, 1)
        transform = CATransform3DScale(
            transform,
            CGFloat(snapshot.breathingScaleX) * (snapshot.horizontalFlip ? -1.0 : 1.0) * dragLiftScale,
            CGFloat(snapshot.breathingScaleY) * dragLiftScale,
            1.0
        )
        let body = layerRig.bodyTransformLayer
        body.applyGeometry(position: position, transform: transform, scale: body.contentsScale)

        updateStageClipMask(forPeekSink: snapshot.peekSinkNormalizedY, spec: spec, size: size)
        updateEyesPresentation(with: snapshot, spec: spec, envelopeSize: size, isMultiState: isMultiState)
    }
}

private extension CornerPetStageView {
    func applySpriteImageTransition(
        from previousKey: CornerPetSpriteKey,
        to nextKey: CornerPetSpriteKey,
        patrolPhase: CornerPetPatrolPhase
    ) {
        let nextCGImage = visual.cgImage(for: nextKey)
        // 小跑换帧期间关闭淡入确保步态清脆利落；常态切图与入/出招手启用 0.11s 交叉淡化消除跳帧感
        let isTrotSwap = (patrolPhase == .trotOut || patrolPhase == .returnTrot) && isTrotSprite(previousKey) && isTrotSprite(nextKey)
        if !isTrotSwap {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.11
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layerRig.bodyImageLayer.add(fade, forKey: "cornerPetSpriteFade")
        } else {
            layerRig.bodyImageLayer.removeAnimation(forKey: "cornerPetSpriteFade")
        }

        layerRig.bodyImageLayer.applyImageIfChanged(nextCGImage)
    }

    func isTrotSprite(_ key: CornerPetSpriteKey) -> Bool {
        key == .trotStep1 || key == .trotStep2 || key == .trotStep3
    }

    func layoutMultiStateSpriteFrame(for snapshot: CornerPetRenderSnapshot, spec: CornerPetRigSpec, envelopeSize: CGSize, ledgeY: CGFloat) {
        guard let multi = spec.multiState else { return }
        let envScale = CGFloat(max(1.0, multi.envelopeWidthScale))
        let baseW = envelopeSize.width / envScale
        let spriteW = (baseW * CGFloat(max(0.5, snapshot.activeDisplayWidthScale))).rounded()
        let aspect = CGFloat(spec.baseHeightPt / max(1.0, spec.baseWidthPt))
        let spriteH = (spriteW * aspect).rounded()
        let spriteX = ((envelopeSize.width - spriteW) * 0.5).rounded()

        let isHalfHead = usesTopHalfHeadLayeredMode(for: snapshot, spec: spec)
        let cal = CornerPetEdgeCalibration.goldenDefault
        let spriteY: CGFloat
        if isHalfHead {
            spriteY = (ledgeY - spriteH * CGFloat(cal.topExposedHeadRatio)).rounded()
        } else {
            let anchorY = CGFloat(min(max(snapshot.activeLedgeAnchorNormalizedY, 0.2), 1.0))
            spriteY = (ledgeY - spriteH * anchorY).rounded()
        }

        let frame = CGRect(x: spriteX, y: spriteY, width: spriteW, height: spriteH)
        guard frame != lastLaidOutSpriteFrame || isHalfHead != lastLaidOutHalfHeadMode else { return }
        lastLaidOutSpriteFrame = frame
        lastLaidOutHalfHeadMode = isHalfHead
        currentSpriteFrame = frame
        layerRig.bodyImageLayer.frame = frame

        let pawMetrics = foregroundPawMetrics(for: frame, ledgeY: ledgeY)

        // 仅 peekIdle / 拆层模式使用活眼与羽化眼睑，按实时 sprite frame 精确映射位置
        let eyeSize = frame.size
        layerRig.leftEye.layout(spec: spec.eyes.left, stageSize: eyeSize, originOffset: frame.origin)
        layerRig.rightEye.layout(spec: spec.eyes.right, stageSize: eyeSize, originOffset: frame.origin)
        layoutLayeredRigSublayers(
            headSpriteFrame: frame,
            pawBaseFrame: pawMetrics.baseFrame,
            pawSpreadX: pawMetrics.spreadX,
            isHalfHeadMode: isHalfHead,
            assets: visual.layeredRig
        )
    }

    func updateEyesPresentation(
        with snapshot: CornerPetRenderSnapshot,
        spec: CornerPetRigSpec,
        envelopeSize: CGSize,
        isMultiState: Bool
    ) {
        if let layeredRig = visual.layeredRig {
            updateLayeredRigPresentation(snapshot: snapshot, spec: spec, assets: layeredRig)
            return
        }

        layerRig.bodyImageLayer.applyHidden(false)
        layerRig.alphaVideoPlayer.update(clip: .none, token: snapshot.videoPlaybackToken, suspended: isRenderingSuspended)
        let isCorgi = spec.usesCanineEyeStyle
        if isMultiState {
            // v2 电影级多动作模式：100% 展示原画自带绿金圆眼；仅 peekIdle 在眨眼或轻抚时落羽化眼睑
            let allowEyelid = snapshot.activeSpriteKey == .peekIdle && snapshot.eyelidClosure > 0.02
            layerRig.leftEye.containerLayer.applyHidden(true)
            layerRig.rightEye.containerLayer.applyHidden(true)
            if allowEyelid {
                layerRig.leftEye.updateEyelidOnly(snapshot: snapshot)
                layerRig.rightEye.updateEyelidOnly(snapshot: snapshot)
            } else {
                layerRig.leftEye.updateEyelidOnly(closure: 0, isHappySquint: false)
                layerRig.rightEye.updateEyelidOnly(closure: 0, isHappySquint: false)
            }
            layerRig.happyOverlayLayer.applyOpacity(0)
            layerRig.sleepOverlayLayer.applyOpacity(0)
            return
        }

        if !spec.isLiveEyesEnabled {
            applyDisabledLiveEyesPresentation(with: snapshot)
            return
        }

        layerRig.leftEye.containerLayer.applyHidden(false)
        layerRig.rightEye.containerLayer.applyHidden(false)
        layerRig.leftEye.updateFrame(
            offsetNormalized: snapshot.leftPupilOffsetNormalized,
            snapshot: snapshot,
            stageSize: envelopeSize,
            isCorgi: isCorgi
        )
        layerRig.rightEye.updateFrame(
            offsetNormalized: snapshot.rightPupilOffsetNormalized,
            snapshot: snapshot,
            stageSize: envelopeSize,
            isCorgi: isCorgi
        )
        layerRig.happyOverlayLayer.applyOpacity((snapshot.showHappyOverlay && visual.happyOverlayImage != nil) ? 1 : 0)
        layerRig.sleepOverlayLayer.applyOpacity((snapshot.showSleepOverlay && visual.sleepOverlayImage != nil) ? 1 : 0)
    }
}
