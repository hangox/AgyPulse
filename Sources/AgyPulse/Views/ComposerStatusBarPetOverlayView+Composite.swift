import AgyPulseCore
import AppKit
import QuartzCore

/// 屋顶萌宠四层 GPU 合成渲染更新与窗口可见性/息屏自动停表扩展
extension PetRoofCALayerView {
    func setupCompositeLayers() {
        groundShadowLayer.bounds = CGRect(origin: .zero, size: ComposerStatusBarPetBodyCanvas.groundShadowSize)
        groundShadowLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        stageContainerLayer.anchorPoint = .zero
        stageContainerLayer.position = .zero
        swarmGuestClipLayer.position = CGPoint(x: -40.0, y: -120.0)
        stageContainerLayer.masksToBounds = false
        swarmGuestClipLayer.anchorPoint = .zero
        swarmGuestClipLayer.masksToBounds = true
        swarmGuestClipLayer.zPosition = 10
        bodyLayer.bounds = CGRect(origin: .zero, size: ComposerStatusBarPetBodyCanvas.size)
        bodyLayer.anchorPoint = ComposerStatusBarPetBodyCanvas.anchorPoint
        backEffectsLayer.isHidden = true
        frontEffectsLayer.isHidden = true
        speechBubbleLayer.anchorPoint = .zero
        speechBubbleLayer.zPosition = 52
        speechBubbleLayer.isHidden = true
        swarmOverflowBadgeLayer.anchorPoint = .zero
        swarmOverflowBadgeLayer.zPosition = 55
        swarmOverflowBadgeLayer.isHidden = true

        layer?.addSublayer(groundShadowLayer)
        layer?.addSublayer(stageContainerLayer)
        stageContainerLayer.addSublayer(backEffectsLayer)
        stageContainerLayer.addSublayer(swarmGuestClipLayer)
        stageContainerLayer.addSublayer(bodyLayer)
        stageContainerLayer.addSublayer(frontEffectsLayer)
        stageContainerLayer.addSublayer(speechBubbleLayer)
        stageContainerLayer.addSublayer(swarmOverflowBadgeLayer)
    }

    func renderCurrentFrame() {
        guard let config, config.isPetEnabled,
              bounds.width > 4, bounds.height > 4 else {
            interactionBridge?.resetHitSurface()
            return
        }
        guard isEffectivelyVisible, !OverlayPerformance.shared.roofPaused else { return }
        OverlayPerformance.shared.record(\.roof)
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let colorSpace = NativeBitmapContextFactory.resolveDisplayColorSpace(for: window)
        let request = makeRenderRequest(config: config, scale: scale, colorSpace: colorSpace)
        let ps = max(0.5, config.petScale)
        let bounceLift = CGFloat(petState.drawerBounceOffsetY) * ps

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        syncStageGeometry(roofHeight: config.roofHeight, bounce: bounceLift)
        let boatActive = swarmState.boat.isVisible
        updateGroundShadowLayer(config: config, scale: scale, colorSpace: colorSpace, hiddenByBoat: boatActive)
        updateBodyLayer(request: request, scale: scale, colorSpace: colorSpace, hiddenByBoat: boatActive)
        renderSwarmGuestLayers(config: config, scale: scale, colorSpace: colorSpace)
        renderWorldEffectsLayers(request: request, config: config, scale: scale)
        updateSpeechBubbleLayer(config: config, scale: scale, colorSpace: colorSpace, hiddenByBoat: boatActive)
        updateSwarmOverflowBadgeLayer(config: config, scale: scale, colorSpace: colorSpace)
        CATransaction.commit()
        reportHitSurface()
    }

    func syncStageGeometry(roofHeight: CGFloat, bounce: CGFloat) {
        let size = bounds.size
        if stageContainerLayer.bounds.size != size { stageContainerLayer.bounds = CGRect(origin: .zero, size: size) }
        let transform = bounce > 0.001 ? CATransform3DMakeTranslation(0, -bounce, 0) : CATransform3DIdentity
        if !CATransform3DEqualToTransform(stageContainerLayer.transform, transform) {
            stageContainerLayer.transform = transform
        }
        let clip = CGRect(x: -40, y: -120, width: size.width + 80, height: roofHeight + 121)
        if swarmGuestClipLayer.bounds != clip { swarmGuestClipLayer.bounds = clip }
    }

    private func updateSwarmOverflowBadgeLayer(
        config: PetOverlayConfig, scale: CGFloat, colorSpace: CGColorSpace
    ) {
        let count = swarmState.overflowCount
        guard swarmState.boat.isVisible, count > 0,
              let badge = SwarmBoatCalloutBadgeCache.shared.overflowBadge(
                  count: count, petScale: config.petScale, isDark: config.isDarkBackdrop,
                  backingScale: scale, colorSpace: colorSpace
              ) else {
            if !swarmOverflowBadgeLayer.isHidden {
                swarmOverflowBadgeLayer.isHidden = true
                swarmOverflowBadgeLayer.contents = nil
            }
            return
        }
        let ps = max(0.5, config.petScale)
        let origin = CGPoint(
            x: max(4.0, bounds.width - badge.size.width - 6.0),
            y: max(2.0, config.roofHeight - 22.0 * ps)
        )
        swarmOverflowBadgeLayer.isHidden = false
        swarmOverflowBadgeLayer.contentsScale = scale
        swarmOverflowBadgeLayer.bounds = CGRect(origin: .zero, size: badge.size)
        swarmOverflowBadgeLayer.position = origin
        swarmOverflowBadgeLayer.applyImageIfChanged(badge.image)
    }

    private func renderWorldEffectsLayers(
        request: ComposerStatusBarPetRenderer.RenderRequest,
        config: PetOverlayConfig,
        scale: CGFloat
    ) {
        let swarmContext = makeSwarmRenderContext(config: config)
        let showSwarmFX = config.isSwarmActive || hasActiveSwarmRenderables
        let boatActive = swarmState.boat.isVisible
        let backRect = combineEffectsRect(
            boatActive
                ? nil
                : ComposerStatusBarPetEffectsBounds.backEffectsRect(
                    state: petState, roofY: config.roofHeight, containerSize: bounds.size, petScale: config.petScale
                ),
            showSwarmFX ? ComposerStatusBarPetSwarmEffectsBounds.backEffectsRect(context: swarmContext) : nil
        )
        let backFp = backRect.map {
            PetWorldEffectsFingerprint.back(rect: $0, request: request, swarmContext: swarmContext, showSwarmFX: showSwarmFX)
        }
        updateWorldEffectsLayer(backEffectsLayer, rect: backRect, scale: scale, fingerprint: backFp) { ctx in
            if !boatActive {
                ComposerStatusBarPetRenderer.drawBackWorldEffects(in: ctx, request: request)
            }
            if showSwarmFX {
                ComposerStatusBarPetRenderer.drawSwarmBackWorldEffects(in: ctx, context: swarmContext)
            }
        }
        let frontRect = combineEffectsRect(
            boatActive
                ? nil
                : ComposerStatusBarPetEffectsBounds.frontEffectsRect(
                    state: petState, roofY: config.roofHeight, containerSize: bounds.size,
                    petScale: config.petScale, includeSpeechBubble: false
                ),
            showSwarmFX ? ComposerStatusBarPetSwarmEffectsBounds.frontEffectsRect(context: swarmContext) : nil
        )
        let frontFp = frontRect.map {
            PetWorldEffectsFingerprint.front(rect: $0, request: request, swarmContext: swarmContext, showSwarmFX: showSwarmFX)
        }
        updateWorldEffectsLayer(frontEffectsLayer, rect: frontRect, scale: scale, fingerprint: frontFp) { ctx in
            if !boatActive {
                ComposerStatusBarPetRenderer.drawFrontWorldEffects(
                    in: ctx, request: request, includeSpeechBubble: false
                )
            }
            if showSwarmFX {
                ComposerStatusBarPetRenderer.drawSwarmFrontWorldEffects(in: ctx, context: swarmContext)
            }
        }
    }

    private func updateSpeechBubbleLayer(
        config: PetOverlayConfig, scale: CGFloat, colorSpace: CGColorSpace, hiddenByBoat: Bool
    ) {
        guard !hiddenByBoat,
              let bubble = petState.speechBubble,
              !bubble.text.isEmpty,
              let sprite = speechBubbleCache.sprite(
                  text: bubble.text, isDark: config.isDarkBackdrop,
                  petScale: config.petScale, backingScale: scale, colorSpace: colorSpace
              ) else {
            if !speechBubbleLayer.isHidden {
                speechBubbleLayer.isHidden = true
                speechBubbleLayer.contents = nil
            }
            return
        }
        let ps = max(0.5, config.petScale)
        let fadeAlpha = Float(min(1.0, max(0.0, bubble.life / 0.35)))
        let floatUp = CGFloat(max(0.0, 1.0 - bubble.life / max(0.01, bubble.maxLife))) * 3.0 * ps
        let bubbleW = sprite.size.width - sprite.bleed * 2.0
        let minX: CGFloat = 8.0
        let maxX = max(minX, bounds.width - bubbleW - 8.0)
        let bx = min(maxX, max(minX, CGFloat(petState.x) - bubbleW * 0.5))
        let by = max(2.0, config.roofHeight - CGFloat(petState.y) * ps - 43.0 * ps - floatUp)

        speechBubbleLayer.isHidden = false
        speechBubbleLayer.contentsScale = scale
        speechBubbleLayer.bounds = CGRect(origin: .zero, size: sprite.size)
        speechBubbleLayer.position = CGPoint(x: bx - sprite.bleed, y: by - sprite.bleed)
        speechBubbleLayer.opacity = fadeAlpha
        speechBubbleLayer.applyImageIfChanged(sprite.image)
    }

    private func combineEffectsRect(_ lhs: CGRect?, _ rhs: CGRect?) -> CGRect? {
        switch (lhs, rhs) {
        case let (a?, b?): return a.union(b)
        case let (a?, nil): return a
        case let (nil, b?): return b
        case (nil, nil): return nil
        }
    }

    private func makeRenderRequest(
        config: PetOverlayConfig,
        scale: CGFloat,
        colorSpace: CGColorSpace
    ) -> ComposerStatusBarPetRenderer.RenderRequest {
        let semanticColor = config.isCriticalContext
            ? SemanticTokens.dangerSpec.color(isDark: config.isDarkBackdrop)
            : ComposerStatusBarOpticalPalette.color(for: config.activityState, isDark: config.isDarkBackdrop)
        return ComposerStatusBarPetRenderer.RenderRequest(
            size: bounds.size, roofY: config.roofHeight, scale: scale, state: petState,
            companion: config.petCompanion, customPet: config.customPet, renderStyle: config.petRenderStyle,
            activityColor: ComposerStatusBarOpticalPalette.resolveCGColor(semanticColor),
            splitGap: config.splitGap, isDark: config.isDarkBackdrop, isCritical: config.isCriticalContext,
            petScale: config.petScale, colorSpace: colorSpace, aobaiPullMode: config.aobaiPullMode
        )
    }

    private func updateGroundShadowLayer(
        config: PetOverlayConfig,
        scale: CGFloat,
        colorSpace: CGColorSpace,
        hiddenByBoat: Bool
    ) {
        if hiddenByBoat {
            groundShadowLayer.isHidden = true
            return
        }
        let isOverSplitGap = config.splitGap.map {
            petState.x >= Double($0.gapMinXInBar) - 4.0 && petState.x <= Double($0.gapMaxXInBar) + 4.0
        } ?? false
        if isOverSplitGap {
            groundShadowLayer.isHidden = true
            return
        }
        let canvas = ComposerStatusBarPetBodyCanvas.spec(for: config.petCompanion, customPet: config.customPet)
        let targetShadowBounds = CGRect(origin: .zero, size: canvas.groundShadowSize)
        if groundShadowLayer.bounds != targetShadowBounds {
            groundShadowLayer.bounds = targetShadowBounds
        }
        let ps = max(0.5, config.petScale)
        let airFactor = CGFloat(max(0.35, 1.0 - petState.totalElevationY / 26.0))
        groundShadowLayer.isHidden = false
        groundShadowLayer.applyImageIfChanged(groundShadowCache.image(
            isDark: config.isDarkBackdrop, scale: scale * ps, colorSpace: colorSpace, isWideSleigh: canvas.isWideSleigh
        ))
        groundShadowLayer.applyGeometry(
            position: CGPoint(x: petState.x, y: config.roofHeight + 0.5),
            transform: CATransform3DMakeScale(airFactor * ps, airFactor * ps, 1.0), scale: scale * ps
        )
    }

    private func updateBodyLayer(
        request: ComposerStatusBarPetRenderer.RenderRequest,
        scale: CGFloat,
        colorSpace: CGColorSpace,
        hiddenByBoat: Bool
    ) {
        if hiddenByBoat {
            bodyLayer.isHidden = true
            return
        }
        let canvas = ComposerStatusBarPetBodyCanvas.spec(for: request.companion, customPet: request.customPet)
        let targetBounds = CGRect(origin: .zero, size: canvas.size)
        if bodyLayer.bounds != targetBounds {
            bodyLayer.bounds = targetBounds
        }
        if bodyLayer.anchorPoint != canvas.anchorPoint {
            bodyLayer.anchorPoint = canvas.anchorPoint
        }
        let ps = max(0.5, request.petScale)
        bodyLayer.isHidden = false
        let transform = ComposerStatusBarPetBodyTransform.affineTransform(for: petState, petScale: ps)
        bodyLayer.applyGeometry(
            position: CGPoint(x: petState.x, y: request.roofY - petState.y * Double(ps)),
            transform: CATransform3DMakeAffineTransform(transform), scale: scale * ps
        )

        let key = PetBodySpriteCacheKey(
            companion: request.companion,
            customPetFingerprint: request.customPet?.contentFingerprint ?? "",
            renderStyle: request.renderStyle,
            isDark: request.isDark,
            isCritical: request.isCritical,
            scaleQuarter: Int((scale * ps * 4.0).rounded()),
            colorSpaceName: (colorSpace.name as String?) ?? "sRGB",
            poseKey: ComposerStatusBarPetBodyPoseKey.make(from: petState)
        )
        if key == lastRenderedBodyKey, bodyLayer.contents != nil {
            return
        }
        bodyLayer.contents = bodyCache.image(for: key) {
            ComposerStatusBarPetRenderer.renderBodySprite(request)
        }
        lastRenderedBodyKey = key
    }

    private func updateWorldEffectsLayer(
        _ layer: PetWorldEffectsLayer,
        rect: CGRect?,
        scale: CGFloat,
        fingerprint: Int?,
        draw: @escaping (CGContext) -> Void
    ) {
        guard let rect else {
            if !layer.isHidden {
                layer.isHidden = true
                layer.drawContent = nil
                layer.contents = nil
            }
            layer.lastRenderedFingerprint = nil
            return
        }
        let samePixels = !layer.isHidden
            && fingerprint != nil && layer.drawContent != nil
            && layer.bounds.size == rect.size
            && abs(layer.contentsScale - scale) < 0.01
            && layer.lastRenderedFingerprint == fingerprint
        if samePixels {
            if layer.frame.origin != rect.origin {
                layer.position = rect.origin
                layer.worldOrigin = rect.origin
            }
            return
        }
        layer.isHidden = false
        layer.contentsScale = scale
        layer.frame = rect
        layer.worldOrigin = rect.origin
        layer.drawContent = draw
        layer.lastRenderedFingerprint = fingerprint
        layer.setNeedsDisplay()
    }

    func clearAllCompositeLayers() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stageContainerLayer.transform = CATransform3DIdentity
        for sublayer in [groundShadowLayer, bodyLayer, speechBubbleLayer, swarmOverflowBadgeLayer] {
            sublayer.isHidden = true
            sublayer.contents = nil
        }
        for fxLayer in [backEffectsLayer, frontEffectsLayer] {
            fxLayer.isHidden = true
            fxLayer.drawContent = nil
            fxLayer.contents = nil
            fxLayer.lastRenderedFingerprint = nil
        }
        clearAllSwarmLayers()
        CATransaction.commit()
        lastRenderedBodyKey = nil
        bodyCache.clear()
        groundShadowCache.clear()
        speechBubbleCache.clear()
    }

    func installVisibilityObservers(for win: NSWindow) {
        let nc = NotificationCenter.default
        let wakeAction: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.lastTickUptime = ProcessInfo.processInfo.systemUptime
                self?.updateTimerAndRenderIfNeeded()
            }
        }
        windowObservers = [
            nc.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: win, queue: .main, using: wakeAction),
            nc.addObserver(forName: NSWindow.didChangeScreenNotification, object: win, queue: .main, using: wakeAction),
        ]
    }

    func removeVisibilityObservers() {
        let nc = NotificationCenter.default
        windowObservers.forEach { nc.removeObserver($0) }
        windowObservers.removeAll()
    }
}
