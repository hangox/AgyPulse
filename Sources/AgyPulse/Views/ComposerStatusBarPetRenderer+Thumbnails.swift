import AgyPulseCore
import AppKit
import CoreGraphics

/// 屋顶萌宠渲染调度器缩略图生成、画风路由与分层特效辅助扩展
extension ComposerStatusBarPetRenderer {
    /// 为设置页图文选择器渲染指定自定义宠物的高清静态缩略图
    static func renderThumbnail(
        customPet: CustomPetDefinition,
        renderStyle: ComposerStatusBarPetRenderStyle,
        isDark: Bool,
        size: CGSize,
        scale: CGFloat
    ) -> NSImage? {
        renderSampleThumbnail(ThumbnailSpec(
            companion: customPet.species == .dog ? .husky : .orangeCat,
            customPet: customPet,
            renderStyle: renderStyle,
            isDark: isDark,
            size: size,
            scale: scale
        ))
    }

    /// 为设置页图文选择器渲染指定内置宠物与画风的高清静态缩略图
    static func renderThumbnail(
        companion: ComposerStatusBarPetCompanion,
        renderStyle: ComposerStatusBarPetRenderStyle,
        isDark: Bool,
        size: CGSize,
        scale: CGFloat,
        aobaiPullMode: AobaiSleighPullMode = .defaultMode
    ) -> NSImage? {
        guard companion.isEnabled else { return nil }
        return renderSampleThumbnail(ThumbnailSpec(
            companion: companion,
            customPet: nil,
            renderStyle: renderStyle,
            isDark: isDark,
            size: size,
            scale: scale,
            aobaiPullMode: aobaiPullMode
        ))
    }

    private struct ThumbnailSpec {
        let companion: ComposerStatusBarPetCompanion
        let customPet: CustomPetDefinition?
        let renderStyle: ComposerStatusBarPetRenderStyle
        let isDark: Bool
        let size: CGSize
        let scale: CGFloat
        var aobaiPullMode: AobaiSleighPullMode = .defaultMode
    }

    private static func renderSampleThumbnail(_ spec: ThumbnailSpec) -> NSImage? {
        let isSleigh = spec.customPet == nil && spec.companion.isSleigh
        var sampleState = ComposerStatusBarPetState(initialX: spec.size.width * 0.5)
        sampleState.activeCompanion = spec.companion
        sampleState.aobaiPullMode = spec.aobaiPullMode
        sampleState.pose = .run
        sampleState.gaitPhase = 0.55
        sampleState.direction = 1
        if isSleigh {
            sampleState.isSleighLowFlying = true
            sampleState.sleighLanternAngle = -0.18
            sampleState.x = spec.size.width * 0.5 + (spec.companion == .aobaiSleigh ? 3.5 : 1.0)
        }
        if spec.companion == .basketballChick || spec.customPet?.behavior.gaitProfile == .dribbleBounce {
            sampleState.basketballXOffset = 7.5
            sampleState.basketballY = 7.2
        }
        let cgColor = SemanticTokens.accentSpec.color(isDark: spec.isDark)
        let activityCG = ComposerStatusBarOpticalPalette.resolveCGColor(cgColor)
        let request = RenderRequest(
            size: spec.size,
            roofY: spec.size.height * (isSleigh ? 0.80 : 0.78),
            scale: spec.scale,
            state: sampleState,
            companion: spec.companion,
            customPet: spec.customPet,
            renderStyle: spec.renderStyle,
            activityColor: activityCG,
            isDark: spec.isDark,
            isCritical: false,
            petScale: isSleigh ? 1.02 : 1.55,
            aobaiPullMode: spec.aobaiPullMode
        )
        guard let cgImage = render(request) else { return nil }
        return NSImage(cgImage: cgImage, size: spec.size)
    }

    static func resolvePalette(for request: RenderRequest) -> PetEmoji3DPalette {
        request.customPet.map { PetEmoji3DPalette.resolve(for: $0) }
            ?? PetEmoji3DPalette.resolve(for: request.companion)
    }

    static func resolveMetrics(for request: RenderRequest) -> ComposerStatusBarPetBodyMetrics {
        request.customPet?.effectiveMetrics
            ?? ComposerStatusBarPetBodyMetrics.metrics(for: request.companion)
    }

    static func drawGroundSurfaceParticles(in ctx: CGContext, request: RenderRequest) {
        let state = request.state
        let roofY = request.roofY
        let activityColor = request.activityColor
        let isDark = request.isDark
        for ripple in state.ripples {
            let alpha = CGFloat((ripple.life / max(0.01, ripple.maxLife)) * 0.65)
            ctx.saveGState()
            ctx.setStrokeColor(activityColor.copy(alpha: alpha) ?? activityColor)
            ctx.setLineWidth(1.2)
            let ry = max(1.2, ripple.radius * 0.22)
            ctx.strokeEllipse(in: CGRect(
                x: ripple.x - ripple.radius, y: roofY + 1.0 - ry,
                width: ripple.radius * 2.0, height: ry * 2.0
            ))
            ctx.restoreGState()
        }

        for fp in state.footprints {
            let alpha = CGFloat((fp.life / max(0.01, fp.maxLife)) * 0.55)
            ctx.saveGState()
            ctx.setFillColor(activityColor.copy(alpha: alpha) ?? activityColor)
            ctx.fillEllipse(in: CGRect(x: fp.x - 2.2, y: roofY + 0.6, width: 4.4, height: 1.8))
            ctx.restoreGState()
        }

        for dust in state.landingDust {
            let alpha = CGFloat(dust.life / max(0.01, dust.maxLife))
            ctx.saveGState()
            let base = isDark
                ? CGColor(red: 0.82, green: 0.88, blue: 0.97, alpha: alpha * 0.55)
                : CGColor(red: 0.58, green: 0.64, blue: 0.72, alpha: alpha * 0.65)
            ctx.setFillColor(base)
            let r = dust.radius
            ctx.fillEllipse(in: CGRect(x: dust.x - r, y: roofY - dust.y - r, width: r * 2.0, height: r * 2.0))
            ctx.restoreGState()
        }
    }

    static func drawPetGroundShadow(in ctx: CGContext, request: RenderRequest) {
        let state = request.state
        let roofY = request.roofY
        let isDark = request.isDark
        let isOverSplitGap = request.splitGap.map {
            state.x >= Double($0.gapMinXInBar) - 4.0 && state.x <= Double($0.gapMaxXInBar) + 4.0
        } ?? false
        guard !isOverSplitGap else { return }
        let airFactor = max(0.35, 1.0 - state.totalElevationY / 26.0)
        ctx.saveGState()
        let shadowAlpha: CGFloat = isDark ? 0.52 : 0.17
        let shade: CGFloat = isDark ? 0 : 0.08
        ctx.setFillColor(CGColor(red: shade, green: shade, blue: isDark ? 0 : 0.14, alpha: shadowAlpha))
        let isWide = request.customPet == nil && request.companion.isSleigh
        let rx = (isWide ? 27.0 : 11.0) * airFactor
        let ry = (isWide ? 2.2 : 2.0) * airFactor
        ctx.fillEllipse(in: CGRect(x: state.x - rx, y: roofY + 0.5 - ry, width: rx * 2.0, height: ry * 2.0))
        ctx.restoreGState()
    }
}
