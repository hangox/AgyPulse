import AgyPulseCore
import AppKit
import CoreGraphics

/// 1:1 像素对齐的龙舟整壳与微型配件预合成纹理包
struct SwarmDragonBoatScaledBundle {
    let backHullImage: CGImage
    let frontRimImage: CGImage
    let hullSize: CGSize
    let hullMargin: CGFloat
    let drumImage: CGImage
    let drumSize: CGSize
    let oarImage: CGImage
    let oarSize: CGSize
    let lanternOffImage: CGImage
    let lanternOffSize: CGSize
    let lanternLitImage: CGImage
    let lanternLitSize: CGSize
    let lanternGlowMargin: CGFloat
    let sleepZImage: CGImage
    let sleepZSize: CGSize
}

/// 龙舟整壳预合成、小尺寸配件降采样及舱位聚光灯/微光缓存（消除每帧大图重采样、阴影与渐变开销）
@MainActor
final class SwarmDragonBoatRenderCache {
    static let shared = SwarmDragonBoatRenderCache()

    struct SeatGlowEntry {
        let image: CGImage
        let size: CGSize
        let anchorOffset: CGPoint
    }

    struct SeatGlowRequest {
        let workKind: SwarmMemberWorkKind
        let slotWidth: CGFloat
        let rimOffset: CGFloat
        let ps: CGFloat
        let isDark: Bool
        let backingScale: CGFloat
        let colorSpace: CGColorSpace?
    }

    fileprivate struct CacheKey: Hashable {
        let crewCount: Int
        let petScaleQuarter: Int
        let backingScaleQuarter: Int
        let isDark: Bool
        let colorSpaceName: String
    }

    fileprivate struct GlowCacheKey: Hashable {
        let workKind: SwarmMemberWorkKind
        let slotWidthHalf: Int
        let psQuarter: Int
        let isDark: Bool
        let backingScaleQuarter: Int
        let colorSpaceName: String
    }

    fileprivate struct BuildEnv {
        let metrics: SwarmDragonBoatMetrics
        let ps: CGFloat
        let scale: CGFloat
        let isDark: Bool
        let colorSpace: CGColorSpace?
    }

    private let maxEntries = 8
    private let maxGlowEntries = 24
    private var entries: [CacheKey: SwarmDragonBoatScaledBundle] = [:]
    private var lruOrder: [CacheKey] = []
    private var glowEntries: [GlowCacheKey: SeatGlowEntry] = [:]
    private var glowLruOrder: [GlowCacheKey] = []

    private init() {}

    func bundle(
        metrics: SwarmDragonBoatMetrics,
        context: ComposerStatusBarPetRenderer.SwarmWorldRenderContext
    ) -> SwarmDragonBoatScaledBundle? {
        guard let rawAssets = SwarmDragonBoatAssetStore.shared.imageSet() else {
            return nil
        }
        let ps = max(0.5, context.petScale)
        let effScale = max(1.0, context.backingScale)
        let csName = (context.colorSpace?.name as String?) ?? "sRGB"
        let key = CacheKey(
            crewCount: metrics.crewCount,
            petScaleQuarter: Int((ps * 4.0).rounded()),
            backingScaleQuarter: Int((effScale * 4.0).rounded()),
            isDark: context.isDark,
            colorSpaceName: csName
        )
        if let cached = entries[key] {
            promote(key)
            return cached
        }
        let env = BuildEnv(metrics: metrics, ps: ps, scale: effScale, isDark: context.isDark, colorSpace: context.colorSpace)
        guard let built = buildBundle(rawAssets: rawAssets, env: env) else {
            return nil
        }
        insert(built, for: key)
        return built
    }

    func seatGlowImage(for request: SeatGlowRequest) -> SeatGlowEntry? {
        let ps = max(0.5, request.ps)
        let effScale = max(1.0, request.backingScale)
        let csName = (request.colorSpace?.name as String?) ?? "sRGB"
        let key = GlowCacheKey(
            workKind: request.workKind,
            slotWidthHalf: Int((request.slotWidth * 2.0).rounded()),
            psQuarter: Int((ps * 4.0).rounded()),
            isDark: request.isDark,
            backingScaleQuarter: Int((effScale * 4.0).rounded()),
            colorSpaceName: csName
        )
        if let cached = glowEntries[key] {
            promoteGlow(key)
            return cached
        }
        guard let built = renderSeatGlow(for: request, ps: ps, scale: effScale) else {
            return nil
        }
        insertGlow(built, for: key)
        return built
    }
}

private extension SwarmDragonBoatRenderCache {
    func buildBundle(rawAssets: SwarmDragonBoatImageSet, env: BuildEnv) -> SwarmDragonBoatScaledBundle? {
        let hullMargin: CGFloat = env.isDark ? 8.0 * env.ps : 2.0 * env.ps
        let boatH = CGFloat(SwarmDragonBoatMetrics.boatHeight) * env.ps
        let totalW = CGFloat(env.metrics.totalWidth) * env.ps
        let hullSize = CGSize(width: ceil(totalW + hullMargin * 2.0), height: ceil(boatH + hullMargin * 2.0))
        guard let backHull = renderBackHull(rawAssets: rawAssets, hullSize: hullSize, margin: hullMargin, env: env),
              let frontRim = renderFrontRim(rawAssets: rawAssets, hullSize: hullSize, margin: hullMargin, env: env) else {
            return nil
        }
        let drumH = 14.5 * env.ps
        let drumSize = CGSize(width: drumH * aspect(rawAssets.drum), height: drumH)
        let oarH = 22.0 * env.ps
        let oarSize = CGSize(width: oarH * aspect(rawAssets.oar), height: oarH)
        let lanH = 11.2 * env.ps
        let lanOffSize = CGSize(width: lanH * aspect(rawAssets.lantern), height: lanH)
        let glowMargin = 18.0 * env.ps
        let lanLitSize = CGSize(width: ceil(lanOffSize.width + glowMargin * 2.0), height: ceil(lanH + glowMargin * 2.0))
        guard let drumImg = downsampleImage(rawAssets.drum, size: drumSize, env: env),
              let oarImg = downsampleImage(rawAssets.oar, size: oarSize, env: env),
              let lanOffImg = downsampleImage(rawAssets.lantern, size: lanOffSize, env: env),
              let lanLitImg = renderLitLantern(rawAssets.lantern, offSize: lanOffSize, litSize: lanLitSize, margin: glowMargin, env: env),
              let sleepZ = renderSleepZ(env: env) else {
            return nil
        }
        return SwarmDragonBoatScaledBundle(
            backHullImage: backHull, frontRimImage: frontRim, hullSize: hullSize, hullMargin: hullMargin,
            drumImage: drumImg, drumSize: drumSize, oarImage: oarImg, oarSize: oarSize,
            lanternOffImage: lanOffImg, lanternOffSize: lanOffSize,
            lanternLitImage: lanLitImg, lanternLitSize: lanLitSize, lanternGlowMargin: glowMargin,
            sleepZImage: sleepZ.image, sleepZSize: sleepZ.size
        )
    }

    func renderBackHull(rawAssets: SwarmDragonBoatImageSet, hullSize: CGSize, margin: CGFloat, env: BuildEnv) -> CGImage? {
        guard let ctx = NativeBitmapContextFactory.makeFlippedContext(
            size: hullSize, scale: env.scale, colorSpace: env.colorSpace
        ) else { return nil }
        let boatH = CGFloat(SwarmDragonBoatMetrics.boatHeight) * env.ps
        let sternW = CGFloat(env.metrics.sternWidth) * env.ps
        let midW = CGFloat(env.metrics.midWidth) * env.ps
        let bowW = CGFloat(env.metrics.bowWidth) * env.ps
        ctx.interpolationQuality = .high
        ctx.saveGState()
        if env.isDark {
            ctx.setShadow(offset: .zero, blur: 4.5 * env.ps, color: PetEmoji3DPalette.cgColor(0x0EA5E9, alpha: 0.16))
        }
        ComposerStatusBarPetRenderer.drawFlippedCGImage(
            in: ctx, image: rawAssets.stern, rect: CGRect(x: margin, y: margin, width: sternW + 0.8, height: boatH)
        )
        ComposerStatusBarPetRenderer.drawFlippedCGImage(
            in: ctx, image: rawAssets.midBack, rect: CGRect(x: margin + sternW, y: margin, width: midW + 0.8, height: boatH)
        )
        ComposerStatusBarPetRenderer.drawFlippedCGImage(
            in: ctx, image: rawAssets.bow, rect: CGRect(x: margin + sternW + midW, y: margin, width: bowW, height: boatH)
        )
        ctx.restoreGState()
        drawSeatClarityHalos(in: ctx, margin: margin, env: env)
        return ctx.makeImage()
    }

    func drawSeatClarityHalos(in ctx: CGContext, margin: CGFloat, env: BuildEnv) {
        let rgb = NativeBitmapContextFactory.sRGBSpace
        let colors: [CGColor] = env.isDark
            ? [
                PetEmoji3DPalette.cgColor(0xE0F2FE, alpha: 0.22),
                PetEmoji3DPalette.cgColor(0x38BDF8, alpha: 0.09),
                PetEmoji3DPalette.cgColor(0x38BDF8, alpha: 0.0),
            ]
            : [
                PetEmoji3DPalette.cgColor(0xFFFFFF, alpha: 0.72),
                PetEmoji3DPalette.cgColor(0xF0F9FF, alpha: 0.28),
                PetEmoji3DPalette.cgColor(0xFFFFFF, alpha: 0.0),
            ]
        guard let radial = CGGradient(colorsSpace: rgb, colors: colors as CFArray, locations: [0.0, 0.58, 1.0]) else { return }
        let radius = 15.5 * env.ps
        let centerOffsetX = margin + CGFloat(env.metrics.totalWidth) * 0.5 * env.ps
        let centerY = margin + CGFloat(env.metrics.frontRimOffset) * env.ps - 7.5 * env.ps
        for localX in env.metrics.seatLocalXs {
            let center = CGPoint(x: centerOffsetX + CGFloat(localX) * env.ps, y: centerY)
            ctx.drawRadialGradient(radial, startCenter: center, startRadius: 1.0, endCenter: center, endRadius: radius, options: [])
        }
    }

    func renderFrontRim(rawAssets: SwarmDragonBoatImageSet, hullSize: CGSize, margin: CGFloat, env: BuildEnv) -> CGImage? {
        guard let ctx = NativeBitmapContextFactory.makeFlippedContext(
            size: hullSize, scale: env.scale, colorSpace: env.colorSpace
        ) else { return nil }
        let boatH = CGFloat(SwarmDragonBoatMetrics.boatHeight) * env.ps
        let sternW = CGFloat(env.metrics.sternWidth) * env.ps
        let midW = CGFloat(env.metrics.midWidth) * env.ps
        let bowW = CGFloat(env.metrics.bowWidth) * env.ps
        ctx.interpolationQuality = .high
        ctx.saveGState()
        ctx.setAlpha(0.40)
        ComposerStatusBarPetRenderer.drawFlippedCGImage(
            in: ctx, image: rawAssets.sternFront, rect: CGRect(x: margin, y: margin, width: sternW + 0.8, height: boatH)
        )
        ComposerStatusBarPetRenderer.drawFlippedCGImage(
            in: ctx, image: rawAssets.midFront, rect: CGRect(x: margin + sternW, y: margin, width: midW + 0.8, height: boatH)
        )
        ComposerStatusBarPetRenderer.drawFlippedCGImage(
            in: ctx, image: rawAssets.bowFront, rect: CGRect(x: margin + sternW + midW, y: margin, width: bowW, height: boatH)
        )
        ctx.restoreGState()
        let rimY = margin + CGFloat(env.metrics.frontRimOffset) * env.ps + 0.5
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(env.isDark ? 0x38BDF8 : 0xE2E8F0, alpha: env.isDark ? 0.80 : 0.90))
        ctx.setLineWidth(1.15 * env.ps)
        ctx.move(to: CGPoint(x: margin + sternW - 2.0 * env.ps, y: rimY))
        ctx.addLine(to: CGPoint(x: margin + sternW + midW + 2.0 * env.ps, y: rimY))
        ctx.strokePath()
        return ctx.makeImage()
    }

    func downsampleImage(_ image: CGImage, size: CGSize, env: BuildEnv) -> CGImage? {
        guard let ctx = NativeBitmapContextFactory.makeFlippedContext(
            size: size, scale: env.scale, colorSpace: env.colorSpace
        ) else { return nil }
        ctx.interpolationQuality = .high
        ComposerStatusBarPetRenderer.drawFlippedCGImage(in: ctx, image: image, rect: CGRect(origin: .zero, size: size))
        return ctx.makeImage()
    }

    func renderLitLantern(_ rawLantern: CGImage, offSize: CGSize, litSize: CGSize, margin: CGFloat, env: BuildEnv) -> CGImage? {
        guard let ctx = NativeBitmapContextFactory.makeFlippedContext(
            size: litSize, scale: env.scale, colorSpace: env.colorSpace
        ) else { return nil }
        let center = CGPoint(x: margin + offSize.width * 0.5, y: margin + offSize.height * 0.55)
        let rgb = NativeBitmapContextFactory.sRGBSpace
        let c1 = PetEmoji3DPalette.cgColor(0x38BDF8, alpha: 0.52)
        let c2 = PetEmoji3DPalette.cgColor(0x0EA5E9, alpha: 0.20)
        let c3 = PetEmoji3DPalette.cgColor(0x0EA5E9, alpha: 0.0)
        if let radial = CGGradient(colorsSpace: rgb, colors: [c1, c2, c3] as CFArray, locations: [0.0, 0.5, 1.0]) {
            ctx.drawRadialGradient(
                radial, startCenter: center, startRadius: 0.5,
                endCenter: center, endRadius: 17.5 * env.ps, options: []
            )
        }
        ctx.interpolationQuality = .high
        ComposerStatusBarPetRenderer.drawFlippedCGImage(
            in: ctx, image: rawLantern, rect: CGRect(x: margin, y: margin, width: offSize.width, height: offSize.height)
        )
        let coreR = 1.65 * env.ps
        let coreCenterY = margin + offSize.height * 0.56
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFFFFFF, alpha: 0.88))
        ctx.fillEllipse(in: CGRect(x: center.x - coreR, y: coreCenterY - coreR, width: coreR * 2.0, height: coreR * 2.0))
        return ctx.makeImage()
    }

    func renderSleepZ(env: BuildEnv) -> (image: CGImage, size: CGSize)? {
        let fg = NSColor(cgColor: PetEmoji3DPalette.cgColor(env.isDark ? 0x94A3B8 : 0x64748B)) ?? .secondaryLabelColor
        let attr = NSAttributedString(
            string: "z",
            attributes: [.font: NSFont.systemFont(ofSize: 7.0 * env.ps, weight: .bold), .foregroundColor: fg]
        )
        let rawSize = attr.size()
        let canvasSize = CGSize(width: ceil(rawSize.width) + 2.0, height: ceil(rawSize.height) + 2.0)
        guard let ctx = NativeBitmapContextFactory.makeFlippedContext(
            size: canvasSize, scale: env.scale, colorSpace: env.colorSpace
        ) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        attr.draw(at: NSPoint(x: 1.0, y: 1.0))
        NSGraphicsContext.restoreGraphicsState()
        guard let image = ctx.makeImage() else { return nil }
        return (image, canvasSize)
    }

    func renderSeatGlow(for request: SeatGlowRequest, ps: CGFloat, scale: CGFloat) -> SeatGlowEntry? {
        let color = ComposerStatusBarPetRenderer.boatWorkSemanticColor(for: request.workKind, isDark: request.isDark)
        return request.isDark
            ? renderDarkSeatConeGlow(color: color, request: request, ps: ps, scale: scale)
            : renderLightSeatRadialGlow(color: color, request: request, ps: ps, scale: scale)
    }

    func renderDarkSeatConeGlow(
        color: CGColor, request: SeatGlowRequest, ps: CGFloat, scale: CGFloat
    ) -> SeatGlowEntry? {
        let coneW = ceil(request.slotWidth * 1.12)
        let coneH = ceil(request.rimOffset + 10.0 * ps)
        let size = CGSize(width: coneW, height: coneH)
        guard let ctx = NativeBitmapContextFactory.makeFlippedContext(
            size: size, scale: scale, colorSpace: request.colorSpace
        ) else { return nil }
        let midX = coneW * 0.5
        let path = CGMutablePath()
        path.move(to: CGPoint(x: midX - 5.5 * ps, y: 0))
        path.addLine(to: CGPoint(x: midX + 5.5 * ps, y: 0))
        path.addLine(to: CGPoint(x: coneW, y: coneH))
        path.addLine(to: CGPoint(x: 0, y: coneH))
        path.closeSubpath()
        let stops: [(CGFloat, CGColor)] = [
            (0.0, color.copy(alpha: 0.0) ?? color),
            (0.28, color.copy(alpha: 0.38) ?? color),
            (1.0, color.copy(alpha: 0.07) ?? color),
        ]
        if let grad = CGGradient(
            colorsSpace: NativeBitmapContextFactory.sRGBSpace,
            colors: stops.map(\.1) as CFArray,
            locations: stops.map(\.0)
        ) {
            ctx.addPath(path)
            ctx.clip()
            ctx.drawLinearGradient(grad, start: CGPoint(x: midX, y: 0), end: CGPoint(x: midX, y: coneH), options: [])
        }
        guard let image = ctx.makeImage() else { return nil }
        return SeatGlowEntry(image: image, size: size, anchorOffset: CGPoint(x: midX, y: 8.0 * ps))
    }

    func renderLightSeatRadialGlow(
        color: CGColor, request: SeatGlowRequest, ps: CGFloat, scale: CGFloat
    ) -> SeatGlowEntry? {
        let radius = request.slotWidth * 0.55
        let side = ceil(radius * 2.0)
        let size = CGSize(width: side, height: side)
        guard let ctx = NativeBitmapContextFactory.makeFlippedContext(
            size: size, scale: scale, colorSpace: request.colorSpace
        ) else { return nil }
        let center = CGPoint(x: side * 0.5, y: side * 0.5)
        if let radial = CGGradient(
            colorsSpace: NativeBitmapContextFactory.sRGBSpace,
            colors: [color.copy(alpha: 0.22) ?? color, color.copy(alpha: 0.0) ?? color] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawRadialGradient(
                radial, startCenter: center, startRadius: 1.0, endCenter: center, endRadius: radius, options: []
            )
        }
        guard let image = ctx.makeImage() else { return nil }
        return SeatGlowEntry(
            image: image, size: size,
            anchorOffset: CGPoint(x: side * 0.5, y: side * 0.5 - request.rimOffset + 6.0 * ps)
        )
    }

    func aspect(_ image: CGImage) -> CGFloat {
        CGFloat(image.width) / max(1.0, CGFloat(image.height))
    }

    func promote(_ key: CacheKey) {
        if lruOrder.last == key { return }
        if let idx = lruOrder.firstIndex(of: key) { lruOrder.remove(at: idx) }
        lruOrder.append(key)
    }

    func insert(_ bundle: SwarmDragonBoatScaledBundle, for key: CacheKey) {
        entries[key] = bundle
        promote(key)
        while lruOrder.count > maxEntries {
            let evicted = lruOrder.removeFirst()
            entries.removeValue(forKey: evicted)
        }
    }

    func promoteGlow(_ key: GlowCacheKey) {
        if glowLruOrder.last == key { return }
        if let idx = glowLruOrder.firstIndex(of: key) { glowLruOrder.remove(at: idx) }
        glowLruOrder.append(key)
    }

    func insertGlow(_ entry: SeatGlowEntry, for key: GlowCacheKey) {
        glowEntries[key] = entry
        promoteGlow(key)
        while glowLruOrder.count > maxGlowEntries {
            let evicted = glowLruOrder.removeFirst()
            glowEntries.removeValue(forKey: evicted)
        }
    }
}
