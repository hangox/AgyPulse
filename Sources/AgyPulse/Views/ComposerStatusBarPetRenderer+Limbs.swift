import AgyPulseCore
import AppKit
import CoreGraphics

/// 屋顶 3D 精致 Emoji 四肢、尾巴、情绪符号与渐变工具扩展
extension ComposerStatusBarPetRenderer {
    struct LegPairSpec {
        let hip: CGPoint
        let shoulder: CGPoint
        let backAngle: Double
        let frontAngle: Double
        let len: Double
        let isBack: Bool
        let isRagdoll: Bool
    }

    static func drawLegPair(in ctx: CGContext, palette: PetEmoji3DPalette, pair: LegPairSpec) {
        drawLeg(
            in: ctx, palette: palette,
            spec: LegDrawSpec(
                origin: pair.hip, len: pair.len, angle: pair.backAngle,
                isBack: pair.isBack, isRagdoll: pair.isRagdoll
            )
        )
        drawLeg(
            in: ctx, palette: palette,
            spec: LegDrawSpec(
                origin: pair.shoulder, len: pair.len, angle: pair.frontAngle,
                isBack: pair.isBack, isRagdoll: pair.isRagdoll
            )
        )
    }

    struct LegDrawSpec {
        let origin: CGPoint
        let len: Double
        let angle: Double
        let isBack: Bool
        let isRagdoll: Bool
    }

    struct RadialGradientGeom {
        let start: CGPoint
        let startRadius: CGFloat
        let end: CGPoint
        let endRadius: CGFloat
    }

    static func drawLeg(
        in ctx: CGContext,
        palette: PetEmoji3DPalette,
        spec: LegDrawSpec
    ) {
        ctx.saveGState()
        ctx.translateBy(x: spec.origin.x, y: spec.origin.y)
        ctx.rotate(by: spec.angle)
        ctx.setShadow(offset: .zero, blur: 0, color: nil)

        let legRect = CGRect(x: -2.1, y: -0.5, width: 4.3, height: spec.len + 1.3)
        let legPath = CGPath(roundedRect: legRect, cornerWidth: 2.1, cornerHeight: 2.1, transform: nil)
        let legStops: [(CGFloat, CGColor)] = spec.isBack
            ? [(0, palette.dark), (1, palette.backDark)]
            : [(0, palette.light), (0.55, palette.mid), (1, palette.dark)]
        fillLinearGradient(in: ctx, path: legPath, start: CGPoint(x: -2.2, y: 0), end: CGPoint(x: 2.2, y: spec.len), stops: legStops)

        let pawRect = CGRect(x: 0.45 - 2.45, y: spec.len + 0.4 - 1.55, width: 4.9, height: 3.1)
        let pawStops: [(CGFloat, CGColor)] = spec.isRagdoll
            ? [(0, palette.marking), (1, palette.markingDark)]
            : [(0, palette.bellyTop), (1, spec.isBack ? palette.bellyShade : PetEmoji3DPalette.cgColor(0xEADCCB))]
        fillRadialGradient(
            in: ctx, path: CGPath(ellipseIn: pawRect, transform: nil),
            geom: RadialGradientGeom(
                start: CGPoint(x: 0.2, y: spec.len), startRadius: 0.3,
                end: CGPoint(x: 0.4, y: spec.len + 0.3), endRadius: 2.7
            ),
            stops: pawStops
        )
        ctx.restoreGState()
    }

    static func drawTail(
        in ctx: CGContext,
        palette: PetEmoji3DPalette,
        phase: Double,
        origin: CGPoint,
        isSleep: Bool
    ) {
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.setLineCap(.round)

        switch palette.tailStyle {
        case .stubbyCorgi:
            ctx.rotate(by: sin(phase * 2.2) * 0.42)
            let oval = CGPath(ellipseIn: CGRect(x: -5.5, y: -3.7, width: 6.6, height: 5.0), transform: nil)
            fillRadialGradient(
                in: ctx, path: oval,
                geom: RadialGradientGeom(
                    start: CGPoint(x: -2.6, y: -1.8), startRadius: 0.5,
                    end: CGPoint(x: -2.2, y: -1.2), endRadius: 3.6
                ),
                stops: [(0, palette.light), (0.6, palette.mid), (1, palette.dark)]
            )
        case .curlyShiba:
            ctx.rotate(by: sin(phase * 1.6) * 0.16)
            let outer = CGPath(ellipseIn: CGRect(x: -6.5, y: -9.2, width: 9.4, height: 9.4), transform: nil)
            fillRadialGradient(
                in: ctx, path: outer,
                geom: RadialGradientGeom(
                    start: CGPoint(x: -2.8, y: -5.8), startRadius: 0.8,
                    end: CGPoint(x: -1.8, y: -4.5), endRadius: 5.2
                ),
                stops: [(0, palette.light), (0.65, palette.mid), (1, palette.dark)]
            )
            let inner = CGPath(ellipseIn: CGRect(x: -3.7, y: -6.4, width: 3.8, height: 3.8), transform: nil)
            fillRadialGradient(
                in: ctx, path: inner,
                geom: RadialGradientGeom(
                    start: CGPoint(x: -1.8, y: -4.7), startRadius: 0.3,
                    end: CGPoint(x: -1.8, y: -4.5), endRadius: 2.1
                ),
                stops: [(0, palette.bellyTop), (1, palette.bellyShade)]
            )
        case .longCat, .fluffyCat:
            drawCatTail(in: ctx, palette: palette, phase: phase, isSleep: isSleep)
        case .huskyTail, .goldenTail:
            drawDogFlowTail(in: ctx, palette: palette, phase: phase, isSleep: isSleep)
        }
        ctx.restoreGState()
    }

    private static func drawDogFlowTail(
        in ctx: CGContext,
        palette: PetEmoji3DPalette,
        phase: Double,
        isSleep: Bool
    ) {
        let sway = isSleep ? sin(phase) * 1.0 : sin(phase * 1.5) * 3.0
        let tipX = isSleep ? -5.8 : -7.8
        let tipY = isSleep ? 2.4 : (palette.tailStyle == .huskyTail ? -8.5 + sway : -5.2 + sway)
        let strokePath = CGMutablePath()
        strokePath.move(to: CGPoint(x: 1, y: 0))
        strokePath.addQuadCurve(to: CGPoint(x: tipX, y: tipY), control: CGPoint(x: -6.5, y: -1.8))
        let lineWidth: CGFloat = palette.tailStyle == .huskyTail ? 4.6 : 3.8
        let stroked = strokePath.copy(strokingWithWidth: lineWidth, lineCap: .round, lineJoin: .round, miterLimit: 4)
        fillLinearGradient(
            in: ctx, path: stroked, start: CGPoint(x: 1, y: 0), end: CGPoint(x: tipX, y: tipY),
            stops: [(0, palette.dark), (0.5, palette.mid), (1, palette.light)]
        )
    }

    private static func drawCatTail(
        in ctx: CGContext,
        palette: PetEmoji3DPalette,
        phase: Double,
        isSleep: Bool
    ) {
        let sway = isSleep ? sin(phase) * 1.2 : sin(phase) * 3.6
        let tipX = isSleep ? -6.0 : -7.6
        let tipY = isSleep ? 3.5 : -10.2 + sway
        let strokePath = CGMutablePath()
        strokePath.move(to: CGPoint(x: 1, y: 0))
        strokePath.addQuadCurve(to: CGPoint(x: tipX, y: tipY), control: CGPoint(x: -8.2, y: -2))
        let lineWidth: CGFloat = palette.tailStyle == .fluffyCat ? 4.4 : 3.2
        let stroked = strokePath.copy(strokingWithWidth: lineWidth, lineCap: .round, lineJoin: .round, miterLimit: 4)
        let stops: [(CGFloat, CGColor)] = palette.companion == .ragdollCat
            ? [(0, palette.mid), (0.45, palette.marking), (1, palette.markingDark)]
            : [(0, palette.dark), (0.5, palette.mid), (1, palette.light)]
        fillLinearGradient(in: ctx, path: stroked, start: CGPoint(x: 1, y: 0), end: CGPoint(x: tipX, y: tipY), stops: stops)

        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.35))
        ctx.setLineWidth(1.0)
        ctx.move(to: CGPoint(x: 0, y: -0.7))
        ctx.addQuadCurve(to: CGPoint(x: tipX + 0.5, y: tipY - 0.6), control: CGPoint(x: -7.8, y: -2.8))
        ctx.strokePath()
    }

    static func drawSoftStripes(in ctx: CGContext, color: CGColor, origin: CGPoint) {
        ctx.saveGState()
        ctx.setLineCap(.round)
        let fade = color.copy(alpha: 0) ?? color
        for i in -1...1 {
            let sx = origin.x + Double(i) * 3.5
            let path = CGMutablePath()
            path.move(to: CGPoint(x: sx, y: origin.y - 0.5))
            path.addLine(to: CGPoint(x: sx - 1.1, y: origin.y + 3.5))
            let stroked = path.copy(strokingWithWidth: 1.9, lineCap: .round, lineJoin: .round, miterLimit: 2)
            fillLinearGradient(
                in: ctx, path: stroked,
                start: CGPoint(x: sx, y: origin.y - 0.5), end: CGPoint(x: sx - 1.2, y: origin.y + 3.6),
                stops: [(0, color), (1, fade)]
            )
        }
        ctx.restoreGState()
    }

    static func drawFloaters(
        in ctx: CGContext,
        floaters: [ComposerStatusBarPetFloater],
        roofY: CGFloat,
        isDark: Bool
    ) {
        for fl in floaters {
            let alpha = CGFloat(min(1.0, (fl.life / max(0.01, fl.maxLife)) * 1.4))
            let fy = roofY - fl.y
            ctx.saveGState()
            ctx.setAlpha(alpha)
            switch fl.kind {
            case .sweat:
                ctx.setFillColor(PetEmoji3DPalette.cgColor(0x38BDF8))
                ctx.move(to: CGPoint(x: fl.x, y: fy - 4))
                ctx.addQuadCurve(to: CGPoint(x: fl.x, y: fy + 2.5), control: CGPoint(x: fl.x + 2.5, y: fy))
                ctx.addQuadCurve(to: CGPoint(x: fl.x, y: fy - 4), control: CGPoint(x: fl.x - 2.5, y: fy))
                ctx.fillPath()
            case .zzz, .heart, .bang, .dots, .note, .sparkle:
                drawFloaterGlyph(in: ctx, fl: fl, fy: fy, isDark: isDark)
            }
            ctx.restoreGState()
        }
    }

    static func drawFloaterGlyph(
        in ctx: CGContext,
        fl: ComposerStatusBarPetFloater,
        fy: CGFloat,
        isDark: Bool
    ) {
        let style = resolveFloaterStyle(kind: fl.kind, isDark: isDark)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: style.size, weight: style.weight),
            .foregroundColor: style.color,
        ]
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        (style.text as NSString).draw(at: NSPoint(x: fl.x + style.dx, y: fy - style.size), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
    }

    private struct FloaterGlyphStyle {
        let text: String
        let color: NSColor
        let size: CGFloat
        let weight: NSFont.Weight
        let dx: CGFloat
    }

    private static func resolveFloaterStyle(kind: ComposerStatusBarPetFloaterKind, isDark: Bool) -> FloaterGlyphStyle {
        switch kind {
        case .zzz:
            let c = isDark ? NSColor(srgbRed: 0.65, green: 0.70, blue: 0.78, alpha: 1) : .darkGray
            return FloaterGlyphStyle(text: "z", color: c, size: 9, weight: .semibold, dx: 0)
        case .heart:
            let c = NSColor(srgbRed: 0.96, green: 0.45, blue: 0.71, alpha: 1)
            return FloaterGlyphStyle(text: "♥", color: c, size: 10, weight: .bold, dx: -4)
        case .bang:
            let c = NSColor(srgbRed: 0.96, green: 0.62, blue: 0.04, alpha: 1)
            return FloaterGlyphStyle(text: "!", color: c, size: 11, weight: .heavy, dx: -2)
        case .dots, .sweat:
            let c = isDark ? NSColor(srgbRed: 0.98, green: 0.75, blue: 0.14, alpha: 1) : .orange
            return FloaterGlyphStyle(text: "···", color: c, size: 9, weight: .bold, dx: -6)
        case .note:
            let c = NSColor(srgbRed: 0.98, green: 0.55, blue: 0.18, alpha: 1)
            return FloaterGlyphStyle(text: "♪", color: c, size: 10.5, weight: .bold, dx: -3)
        case .sparkle:
            let c = NSColor(srgbRed: 0.98, green: 0.80, blue: 0.15, alpha: 1)
            return FloaterGlyphStyle(text: "✦", color: c, size: 10, weight: .bold, dx: -4)
        }
    }

    static func fillLinearGradient(
        in ctx: CGContext,
        path: CGPath,
        start: CGPoint,
        end: CGPoint,
        stops: [(CGFloat, CGColor)]
    ) {
        guard let gradient = makeGradient(stops) else { return }
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.drawLinearGradient(gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }

    static func fillRadialGradient(
        in ctx: CGContext,
        path: CGPath,
        geom: RadialGradientGeom,
        stops: [(CGFloat, CGColor)]
    ) {
        guard let gradient = makeGradient(stops) else { return }
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.drawRadialGradient(
            gradient,
            startCenter: geom.start, startRadius: geom.startRadius,
            endCenter: geom.end, endRadius: geom.endRadius,
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
        ctx.restoreGState()
    }

    static func makeGradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient? {
        let colors = stops.map(\.1) as CFArray
        var locations = stops.map(\.0)
        return CGGradient(colorsSpace: rgbSpace, colors: colors, locations: &locations)
    }
}
