import AgyPulseCore
import CoreGraphics

/// 3D 精致 Emoji 萌宠躯干、花纹与项圈铃铛绘制扩展
extension ComposerStatusBarPetRenderer {
    static func drawTorso(
        in ctx: CGContext,
        metrics: ComposerStatusBarPetBodyMetrics,
        palette: PetEmoji3DPalette,
        bodyY: Double,
        bodyPitch: Double
    ) {
        ctx.saveGState()
        ctx.translateBy(x: 0, y: bodyY)
        ctx.rotate(by: bodyPitch)

        let torsoPath = makeOrganicTorsoPath(len: metrics.bodyLen, h: metrics.bodyH)
        fillLinearGradient(
            in: ctx, path: torsoPath,
            start: CGPoint(x: 0, y: -metrics.bodyH * 0.65), end: CGPoint(x: 0, y: metrics.bodyH * 0.65),
            stops: [(0, palette.light), (0.52, palette.mid), (1, palette.dark)]
        )

        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.addPath(torsoPath)
        ctx.clip()

        let bellyRect = CGRect(
            x: 2.2 - metrics.bodyLen * 0.44, y: metrics.bodyH * 0.30 - metrics.bodyH * 0.35,
            width: metrics.bodyLen * 0.88, height: metrics.bodyH * 0.70
        )
        fillLinearGradient(
            in: ctx, path: CGPath(ellipseIn: bellyRect, transform: nil),
            start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: metrics.bodyH * 0.62),
            stops: [(0, palette.bellyTop), (1, palette.bellyShade)]
        )
        drawTorsoMarkings(in: ctx, metrics: metrics, palette: palette)
        ctx.restoreGState()

        let bellX = metrics.bodyLen * 0.33
        let bellY = metrics.bodyH * 0.32
        let bellPath = CGPath(ellipseIn: CGRect(x: bellX - 1.85, y: bellY - 1.85, width: 3.7, height: 3.7), transform: nil)
        fillRadialGradient(
            in: ctx, path: bellPath,
            geom: RadialGradientGeom(
                start: CGPoint(x: bellX - 0.5, y: bellY - 0.6), startRadius: 0.3,
                end: CGPoint(x: bellX, y: bellY), endRadius: 2.0
            ),
            stops: [
                (0, PetEmoji3DPalette.cgColor(0xFEF08A)),
                (0.55, PetEmoji3DPalette.cgColor(0xF59E0B)),
                (1, PetEmoji3DPalette.cgColor(0xB45309)),
            ]
        )
        ctx.restoreGState()
    }

    static func drawTorsoMarkings(
        in ctx: CGContext,
        metrics: ComposerStatusBarPetBodyMetrics,
        palette: PetEmoji3DPalette
    ) {
        let pattern = resolveTorsoPattern(for: palette)
        if pattern == .corgiButt {
            let buttRect = CGRect(x: -metrics.bodyLen * 0.43 - 5.4, y: 0.4 - 5.2, width: 10.8, height: 10.4)
            fillRadialGradient(
                in: ctx, path: CGPath(ellipseIn: buttRect, transform: nil),
                geom: RadialGradientGeom(
                    start: CGPoint(x: -metrics.bodyLen * 0.44, y: -0.5), startRadius: 1,
                    end: CGPoint(x: -metrics.bodyLen * 0.42, y: 0.5), endRadius: 6
                ),
                stops: [(0, palette.bellyTop), (1, palette.bellyShade)]
            )
        } else if pattern == .tabby {
            drawSoftStripes(in: ctx, color: palette.marking, origin: CGPoint(x: -2, y: -metrics.bodyH * 0.44))
        } else if pattern == .calico {
            let orangePatch = CGRect(x: -metrics.bodyLen * 0.36, y: -metrics.bodyH * 0.52, width: 9.2, height: 6.4)
            ctx.setFillColor(palette.marking)
            ctx.fillEllipse(in: orangePatch)
            let darkPatch = CGRect(x: 0.8, y: -metrics.bodyH * 0.48, width: 6.2, height: 4.8)
            ctx.setFillColor(palette.markingDark)
            ctx.fillEllipse(in: darkPatch)
        } else if pattern == .mask {
            let saddleRect = CGRect(x: -1.5 - 8.2, y: -2.2 - 4.2, width: 16.4, height: 8.4)
            let saddleColor = palette.marking
            let peakAlpha: CGFloat = palette.companion == .husky ? 0.45 : 0.32
            fillRadialGradient(
                in: ctx, path: CGPath(ellipseIn: saddleRect, transform: nil),
                geom: RadialGradientGeom(start: CGPoint(x: -1, y: -2.5), startRadius: 1, end: CGPoint(x: -1, y: -2), endRadius: 8),
                stops: [(0, saddleColor.copy(alpha: peakAlpha) ?? saddleColor), (1, saddleColor.copy(alpha: 0) ?? saddleColor)]
            )
        }

        let glossRect = CGRect(
            x: 0.5 - metrics.bodyLen * 0.34, y: -metrics.bodyH * 0.28 - metrics.bodyH * 0.16,
            width: metrics.bodyLen * 0.68, height: metrics.bodyH * 0.32
        )
        fillLinearGradient(
            in: ctx, path: CGPath(ellipseIn: glossRect, transform: nil),
            start: CGPoint(x: 0, y: -metrics.bodyH * 0.55), end: CGPoint(x: 0, y: -1),
            stops: [(0, CGColor(red: 1, green: 1, blue: 1, alpha: 0.42)), (1, CGColor(red: 1, green: 1, blue: 1, alpha: 0))]
        )

        ctx.setStrokeColor(palette.collar)
        ctx.setLineWidth(2.1)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: metrics.bodyLen * 0.25, y: -metrics.bodyH * 0.40))
        ctx.addQuadCurve(
            to: CGPoint(x: metrics.bodyLen * 0.29, y: metrics.bodyH * 0.36),
            control: CGPoint(x: metrics.bodyLen * 0.36, y: 0)
        )
        ctx.strokePath()
    }

    private static func resolveTorsoPattern(for palette: PetEmoji3DPalette) -> CustomPetPattern {
        if let customPattern = palette.customPattern {
            return customPattern
        }
        switch palette.companion {
        case .corgi: return .corgiButt
        case .orangeCat: return .tabby
        case .calicoCat: return .calico
        case .ragdollCat, .husky: return .mask
        default: return .solid
        }
    }

    static func makeOrganicTorsoPath(len: Double, h: Double) -> CGPath {
        let hw = len * 0.52
        let hh = h * 0.52
        let path = CGMutablePath()
        path.move(to: CGPoint(x: -hw * 0.94, y: 0.2))
        path.addCurve(
            to: CGPoint(x: hw * 0.32, y: -hh * 0.98),
            control1: CGPoint(x: -hw * 0.85, y: -hh * 1.08),
            control2: CGPoint(x: -hw * 0.15, y: -hh * 0.92)
        )
        path.addCurve(
            to: CGPoint(x: hw * 0.98, y: 0.4),
            control1: CGPoint(x: hw * 0.78, y: -hh * 1.04),
            control2: CGPoint(x: hw * 1.02, y: -hh * 0.45)
        )
        path.addCurve(
            to: CGPoint(x: -hw * 0.22, y: hh * 0.88),
            control1: CGPoint(x: hw * 0.92, y: hh * 0.95),
            control2: CGPoint(x: hw * 0.25, y: hh * 1.08)
        )
        path.addCurve(
            to: CGPoint(x: -hw * 0.94, y: 0.2),
            control1: CGPoint(x: -hw * 0.68, y: hh * 1.04),
            control2: CGPoint(x: -hw * 0.98, y: hh * 0.62)
        )
        path.closeSubpath()
        return path
    }
}
