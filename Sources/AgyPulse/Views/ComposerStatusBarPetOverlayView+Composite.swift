import AgyPulseCore
import AppKit
import QuartzCore

/// 屋顶萌宠四层 GPU 合成渲染更新与窗口可见性/息屏自动停表扩展
extension PetRoofCALayerView {
    func setupCompositeLayers() {
        groundShadowLayer.bounds = CGRect(origin: .zero, size: ComposerStatusBarPetBodyCanvas.groundShadowSize)
        groundShadowLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        bodyLayer.bounds = CGRect(origin: .zero, size: ComposerStatusBarPetBodyCanvas.size)
        bodyLayer.anchorPoint = ComposerStatusBarPetBodyCanvas.anchorPoint
        backEffectsLayer.isHidden = true
        frontEffectsLayer.isHidden = true

        layer?.addSublayer(groundShadowLayer)
        layer?.addSublayer(backEffectsLayer)
        layer?.addSublayer(bodyLayer)
        layer?.addSublayer(frontEffectsLayer)
    }

    func renderCurrentFrame() {
        guard let config, config.isPetEnabled,
              bounds.width > 4, bounds.height > 4 else {
            interactionBridge?.resetHitSurface()
            return
        }
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let colorSpace = NativeBitmapContextFactory.resolveDisplayColorSpace(for: window)
        let request = makeRenderRequest(config: config, scale: scale, colorSpace: colorSpace)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        updateGroundShadowLayer(config: config, scale: scale, colorSpace: colorSpace)
        updateBodyLayer(request: request, scale: scale, colorSpace: colorSpace)
        updateWorldEffectsLayer(
            backEffectsLayer,
            rect: ComposerStatusBarPetEffectsBounds.backEffectsRect(
                state: petState, roofY: config.roofHeight, containerSize: bounds.size
            ),
            scale: scale
        ) { ctx in
            ComposerStatusBarPetRenderer.drawBackWorldEffects(in: ctx, request: request)
        }
        updateWorldEffectsLayer(
            frontEffectsLayer,
            rect: ComposerStatusBarPetEffectsBounds.frontEffectsRect(
                state: petState, roofY: config.roofHeight, containerSize: bounds.size, petScale: config.petScale
            ),
            scale: scale
        ) { ctx in
            ComposerStatusBarPetRenderer.drawFrontWorldEffects(in: ctx, request: request)
        }
        CATransaction.commit()
        reportHitSurface()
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
        colorSpace: CGColorSpace
    ) {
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
        let airFactor = CGFloat(max(0.35, 1.0 - petState.y / 26.0))
        groundShadowLayer.isHidden = false
        groundShadowLayer.contentsScale = scale * ps
        groundShadowLayer.contents = groundShadowCache.image(
            isDark: config.isDarkBackdrop,
            scale: scale * ps,
            colorSpace: colorSpace,
            isWideSleigh: canvas.isWideSleigh
        )
        groundShadowLayer.position = CGPoint(x: petState.x, y: config.roofHeight + 0.5)
        groundShadowLayer.transform = CATransform3DMakeScale(airFactor * ps, airFactor * ps, 1.0)
    }

    private func updateBodyLayer(
        request: ComposerStatusBarPetRenderer.RenderRequest,
        scale: CGFloat,
        colorSpace: CGColorSpace
    ) {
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
        bodyLayer.contentsScale = scale * ps
        bodyLayer.position = CGPoint(x: petState.x, y: request.roofY - petState.y * Double(ps))
        bodyLayer.transform = CATransform3DMakeAffineTransform(
            ComposerStatusBarPetBodyTransform.affineTransform(for: petState, petScale: ps)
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
        draw: @escaping (CGContext) -> Void
    ) {
        guard let rect else {
            if !layer.isHidden {
                layer.isHidden = true
                layer.drawContent = nil
                layer.contents = nil
            }
            return
        }
        layer.isHidden = false
        layer.contentsScale = scale
        layer.frame = rect
        layer.worldOrigin = rect.origin
        layer.drawContent = draw
        layer.setNeedsDisplay()
    }

    func clearAllCompositeLayers() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for sublayer in [groundShadowLayer, bodyLayer] {
            sublayer.isHidden = true
            sublayer.contents = nil
        }
        for fxLayer in [backEffectsLayer, frontEffectsLayer] {
            fxLayer.isHidden = true
            fxLayer.drawContent = nil
            fxLayer.contents = nil
        }
        CATransaction.commit()
        lastRenderedBodyKey = nil
        bodyCache.clear()
        groundShadowCache.clear()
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
        let ws = NSWorkspace.shared.notificationCenter
        workspaceObservers = [
            ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main, using: wakeAction),
            ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main, using: wakeAction),
        ]
    }

    func removeVisibilityObservers() {
        let nc = NotificationCenter.default
        windowObservers.forEach { nc.removeObserver($0) }
        windowObservers.removeAll()
        let ws = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { ws.removeObserver($0) }
        workspaceObservers.removeAll()
    }
}
