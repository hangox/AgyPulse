import AgyPulseCore
import AppKit
import QuartzCore

/// 船身在屋顶边界内裁切，标牌独立于船身镜像。各层共用同一帧的浮动、跳跃和碰撞参数。
@MainActor
final class SwarmBoatLayers {
    private let clip = CALayer()
    let boatBackHullLayer = CALayer()
    let crew = PetWorldEffectsLayer()
    let boatFrontRimLayer = CALayer()
    let foreground = PetWorldEffectsLayer()
    private var badges: [BoatBadgeLayers] = []

    func install(in stage: CALayer) {
        clip.anchorPoint = .zero
        clip.masksToBounds = true
        clip.zPosition = 40
        clip.isHidden = true
        stage.addSublayer(clip)
        for (index, layer) in [boatBackHullLayer, crew, boatFrontRimLayer, foreground].enumerated() {
            layer.contentsFormat = .RGBA8Uint
            layer.zPosition = CGFloat(index + 1)
            layer.isHidden = true
            clip.addSublayer(layer)
        }
    }

    func update(layout: ComposerStatusBarPetRenderer.DragonBoatStageLayout, context: ComposerStatusBarPetRenderer.SwarmWorldRenderContext) {
        let size = CGSize(width: context.size.width, height: min(context.size.height, context.roofY + 4))
        if clip.bounds.size != size { clip.bounds = CGRect(origin: .zero, size: size) }
        clip.applyHidden(false)
        updateHull(layout, scale: context.backingScale)
        let show = layout.parade.calloutAlpha > 0.05 && layout.parade.boatAlpha > 0.25
        let items = show ? ComposerStatusBarPetRenderer.boatCallouts(
            context: context, boat: layout.boat, baseY: layout.y0 + layout.rimOffset
        ) : []
        guard let stage = clip.superlayer else { return }
        // 仅随可见座位上限增长，成员更替不按姓名累积图层。
        while badges.count < items.count { badges.append(BoatBadgeLayers(stage: stage)) }
        for (index, item) in items.enumerated() {
            badges[index].apply(item, alpha: layout.parade.calloutAlpha, ps: layout.ps, scale: context.backingScale)
        }
        for pair in badges.dropFirst(items.count) { pair.clear() }
    }

    private func updateHull(_ layout: ComposerStatusBarPetRenderer.DragonBoatStageLayout, scale: CGFloat) {
        guard let bundle = layout.scaledBundle, layout.parade.boatAlpha > 0.01 else {
            clearHull()
            return
        }
        let sign: CGFloat = layout.boat.direction < 0 ? -1 : 1
        let margin = bundle.hullMargin
        let center = CGPoint(
            x: layout.cx + sign * ((bundle.hullSize.width - layout.totalW) / 2 - margin),
            y: layout.y0 - margin + bundle.hullSize.height / 2
        )
        func bind(_ layer: CALayer, image: CGImage, opacity: Double) {
            if layer.bounds.size != bundle.hullSize { layer.bounds = CGRect(origin: .zero, size: bundle.hullSize) }
            layer.applyGeometry(position: center, transform: CATransform3DMakeScale(sign, 1, 1), scale: scale)
            layer.applyOpacity(Float(opacity))
            layer.applyImageIfChanged(image)
            layer.applyHidden(false)
        }
        bind(boatBackHullLayer, image: bundle.backHullImage, opacity: layout.parade.boatAlpha * 0.97)
        bind(boatFrontRimLayer, image: bundle.frontRimImage, opacity: layout.parade.boatAlpha)
    }

    private func clearHull() {
        for layer in [boatBackHullLayer, boatFrontRimLayer] {
            layer.applyHidden(true)
            layer.applyImageIfChanged(nil)
        }
    }

    func clear() {
        guard !clip.isHidden else { return }
        clip.isHidden = true
        clearHull()
        for layer in [crew, foreground] {
            layer.isHidden = true
            layer.drawContent = nil
            layer.contents = nil
            layer.lastRenderedFingerprint = nil
        }
        for pair in badges { pair.clear() }
    }
}

@MainActor
private final class BoatBadgeLayers {
    private let sprite = CALayer()
    private let line = CAShapeLayer()
    private var end: CGPoint?

    init(stage: CALayer) {
        line.zPosition = 41
        sprite.zPosition = 42
        for layer in [line, sprite] {
            layer.contentsFormat = .RGBA8Uint
            layer.anchorPoint = .zero
            stage.addSublayer(layer)
        }
    }

    func apply(_ item: ComposerStatusBarPetRenderer.BoatCalloutCandidate, alpha: Double, ps: CGFloat, scale: CGFloat) {
        let rect = item.rect
        let opacity = Float(item.alpha * alpha)
        sprite.applySprite(item.badgeImage, size: rect.size, origin: rect.origin, scale: scale, alpha: opacity)
        let origin = CGPoint(x: rect.midX, y: rect.maxY)
        let delta = CGPoint(x: item.seatX - origin.x, y: max(2, item.seatTopY - origin.y))
        if end != delta {
            let path = CGMutablePath()
            path.move(to: .zero)
            path.addLine(to: delta)
            line.path = path
            end = delta
        }
        if line.lineWidth != 0.85 * ps {
            line.lineWidth = 0.85 * ps
            let dash = NSNumber(value: Double(2 * ps))
            line.lineDashPattern = [dash, dash]
        }
        if line.strokeColor != item.accentColor { line.strokeColor = item.accentColor }
        line.applyGeometry(position: origin, transform: CATransform3DIdentity, scale: scale)
        line.applyOpacity(0.44 * opacity)
        line.applyHidden(false)
    }

    func clear() {
        guard !sprite.isHidden else { return }
        sprite.isHidden = true
        sprite.contents = nil
        line.isHidden = true
        line.contents = nil
        line.path = nil
        end = nil
    }
}

extension PetRoofCALayerView {
    func renderBoatLayers(
        request: ComposerStatusBarPetRenderer.RenderRequest,
        context: ComposerStatusBarPetRenderer.SwarmWorldRenderContext
    ) {
        let layout = ComposerStatusBarPetRenderer.buildDragonBoatStageLayout(boat: context.swarmState.boat, context: context)
        boatLayers.update(layout: layout, context: context)
        let rect = ComposerStatusBarPetSwarmEffectsBounds.frontEffectsRect(context: context)
        let fingerprint = rect.map {
            PetWorldEffectsFingerprint.front(rect: $0, request: request, swarmContext: context, showSwarmFX: true)
        }
        updateWorldEffectsLayer(boatLayers.crew, rect: rect, scale: context.backingScale, fingerprint: fingerprint) { ctx in
            ComposerStatusBarPetRenderer.drawBoatCrew(in: ctx, context: context, layout: layout)
        }
        updateWorldEffectsLayer(boatLayers.foreground, rect: rect, scale: context.backingScale, fingerprint: fingerprint) { ctx in
            ComposerStatusBarPetRenderer.drawSwarmBoatWorld(in: ctx, context: context, layout: layout)
        }
    }
}

extension ComposerStatusBarPetRenderer {
    /// 在设备像素空间对齐，包含图层原点、镜像、缩放与桨的旋转。旋转时保持原始角度。
    static func alignedBoatImageRect(_ rect: CGRect, in ctx: CGContext) -> CGRect {
        let matrix = ctx.userSpaceToDeviceSpaceTransform
        let sx = hypot(matrix.a, matrix.b)
        let sy = hypot(matrix.c, matrix.d)
        guard sx > 0, sy > 0 else { return rect }
        let start = rect.origin.applying(matrix)
        let origin = CGPoint(x: start.x.rounded(), y: start.y.rounded()).applying(matrix.inverted())
        return CGRect(
            origin: origin,
            size: CGSize(width: max(1, (rect.width * sx).rounded()) / sx, height: max(1, (rect.height * sy).rounded()) / sy)
        )
    }
}
