import AgyPulseCore
import AppKit
import CoreGraphics

/// 屋顶萌宠专属小零食道具（小鱼干 / 小骨头）与状态联动短气泡渲染扩展
extension ComposerStatusBarPetRenderer {
    static func drawActiveTreat(in ctx: CGContext, request: RenderRequest) {
        guard let treat = request.state.activeTreat else { return }
        let shrink = max(0.18, 1.0 - treat.eatProgress * 0.82)
        let tx = CGFloat(treat.x)
        let ty = request.roofY - CGFloat(treat.y) - 3.5

        ctx.saveGState()
        ctx.translateBy(x: tx, y: ty)
        ctx.scaleBy(x: shrink, y: shrink)
        let shadowColor = request.isDark
            ? CGColor(red: 0, green: 0, blue: 0, alpha: 0.45)
            : CGColor(red: 0.15, green: 0.10, blue: 0.05, alpha: 0.18)
        ctx.setShadow(offset: CGSize(width: 0, height: 0.8), blur: 1.8, color: shadowColor)

        if let emoji = treat.customEmoji, !emoji.isEmpty {
            let font = NSFont(name: "Apple Color Emoji", size: 13.5) ?? NSFont.systemFont(ofSize: 13.5)
            let str = NSAttributedString(string: emoji, attributes: [.font: font])
            let strSize = str.size()
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            str.draw(at: NSPoint(x: -strSize.width * 0.5, y: -strSize.height * 0.55))
            NSGraphicsContext.restoreGraphicsState()
        } else {
            switch treat.kind {
            case .fish:
                drawFishTreat(in: ctx)
            case .bone:
                drawBoneTreat(in: ctx)
            }
        }
        ctx.restoreGState()
    }

    static func drawCelebrationParticles(in ctx: CGContext, request: RenderRequest) {
        let isPixelStyle = request.customPet?.appearance.mode == .pixelMatrix
        for pt in request.state.celebrationParticles {
            let alpha = CGFloat(min(1.0, max(0.0, pt.life / max(0.01, pt.maxLife))))
            let px = CGFloat(pt.x)
            let py = request.roofY - CGFloat(pt.y)
            let color = PetEmoji3DPalette.cgColor(pt.colorHex, alpha: alpha)

            ctx.saveGState()
            ctx.translateBy(x: px, y: py)
            ctx.setAlpha(alpha)
            if isPixelStyle {
                ctx.setFillColor(color)
                let s = CGFloat(max(2.0, pt.size * 0.7))
                ctx.fill(CGRect(x: (-s * 0.5).rounded(), y: (-s * 0.5).rounded(), width: s.rounded(), height: s.rounded()))
            } else {
                drawVectorCelebrationParticle(in: ctx, pt: pt, color: color, isDark: request.isDark)
            }
            ctx.restoreGState()
        }
    }

    private static func drawVectorCelebrationParticle(
        in ctx: CGContext,
        pt: ComposerStatusBarPetCelebrationParticle,
        color: CGColor,
        isDark: Bool
    ) {
        let spin = CGFloat((pt.maxLife - pt.life) * 4.5)
        switch pt.kind {
        case .star:
            drawSparkleStar(in: ctx, radius: CGFloat(pt.size), color: color)
        case .snowflake:
            ctx.rotate(by: spin * 0.6)
            drawSleighSnowflake(in: ctx, radius: CGFloat(max(2.8, pt.size)), color: color)
        case .giftBox:
            ctx.rotate(by: spin * 0.35)
            let w = CGFloat(max(5.0, pt.size * 1.2))
            drawSleighGiftBox(
                in: ctx,
                spec: GiftBoxSpec(
                    x: 0, y: w * 0.45, width: w, height: w * 0.85,
                    topHex: pt.colorHex, bottomHex: 0x1E3A8A, ribbonHex: 0xFDE047
                ),
                isDark: isDark
            )
        case .candyCane:
            drawSleighCandyCane(in: ctx, x: 0, y: 0, angle: spin * 0.5, scale: CGFloat(max(0.65, pt.size / 6.0)))
        case .goldIngot:
            ctx.rotate(by: spin * 0.3)
            drawSleighGoldIngot(in: ctx, x: 0, y: 0, scale: CGFloat(max(0.65, pt.size / 7.5)), isDark: isDark)
        case .redPacket:
            ctx.rotate(by: spin * 0.35)
            drawSleighRedPacket(in: ctx, scale: CGFloat(max(0.68, pt.size / 7.0)), isDark: isDark)
        case .sparkDot:
            ctx.setFillColor(color)
            let r = CGFloat(max(1.2, pt.size * 0.55))
            ctx.fillEllipse(in: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
        case .confetti, .heart:
            ctx.setFillColor(color)
            ctx.rotate(by: spin)
            ctx.fillEllipse(in: CGRect(x: -2.2, y: -1.1, width: 4.4, height: 2.2))
        }
    }

    private static func drawSparkleStar(in ctx: CGContext, radius r: CGFloat, color: CGColor) {
        let star = CGMutablePath()
        star.move(to: CGPoint(x: 0, y: -r))
        star.addQuadCurve(to: CGPoint(x: r, y: 0), control: CGPoint(x: r * 0.22, y: -r * 0.22))
        star.addQuadCurve(to: CGPoint(x: 0, y: r), control: CGPoint(x: r * 0.22, y: r * 0.22))
        star.addQuadCurve(to: CGPoint(x: -r, y: 0), control: CGPoint(x: -r * 0.22, y: r * 0.22))
        star.addQuadCurve(to: CGPoint(x: 0, y: -r), control: CGPoint(x: -r * 0.22, y: -r * 0.22))
        star.closeSubpath()
        ctx.setFillColor(color)
        ctx.addPath(star)
        ctx.fillPath()
    }

    static func drawSpeechBubble(in ctx: CGContext, request: RenderRequest) {
        guard let bubble = request.state.speechBubble, !bubble.text.isEmpty else { return }
        let ps = max(0.5, request.petScale)
        let fadeAlpha = CGFloat(min(1.0, max(0.0, bubble.life / 0.35)))
        let floatUp = CGFloat(max(0.0, 1.0 - bubble.life / max(0.01, bubble.maxLife))) * 3.0 * ps

        let textColor = request.isDark
            ? NSColor(srgbRed: 0.96, green: 0.97, blue: 0.99, alpha: 1.0)
            : NSColor(srgbRed: 0.11, green: 0.13, blue: 0.17, alpha: 1.0)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.0 * ps, weight: .medium),
            .foregroundColor: textColor,
        ]
        let attrStr = NSAttributedString(string: bubble.text, attributes: attrs)
        let textSize = attrStr.size()
        let bubbleW = ceil(textSize.width) + 14.0 * ps
        let bubbleH: CGFloat = 19.0 * ps
        let minX: CGFloat = 8.0
        let maxX = max(minX, request.size.width - bubbleW - 8.0)
        let bx = min(maxX, max(minX, CGFloat(request.state.x) - bubbleW * 0.5))
        let by = max(2.0, request.roofY - CGFloat(request.state.y) * ps - 43.0 * ps - floatUp)
        let rect = CGRect(x: bx, y: by, width: bubbleW, height: bubbleH)
        let path = CGPath(roundedRect: rect, cornerWidth: 9.5 * ps, cornerHeight: 9.5 * ps, transform: nil)

        ctx.saveGState()
        ctx.setAlpha(fadeAlpha)
        let fill = request.isDark
            ? CGColor(red: 0.13, green: 0.16, blue: 0.22, alpha: 0.94)
            : CGColor(red: 0.99, green: 0.99, blue: 1.0, alpha: 0.96)
        let stroke = request.isDark
            ? CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.18)
            : CGColor(red: 0.08, green: 0.10, blue: 0.16, alpha: 0.12)
        let shadow = request.isDark
            ? CGColor(red: 0, green: 0, blue: 0, alpha: 0.42)
            : CGColor(red: 0.08, green: 0.10, blue: 0.16, alpha: 0.14)

        ctx.setShadow(offset: CGSize(width: 0, height: 1.2 * ps), blur: 3.5 * ps, color: shadow)
        ctx.setFillColor(fill)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.setStrokeColor(stroke)
        ctx.setLineWidth(0.75 * ps)
        ctx.addPath(path)
        ctx.strokePath()

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        let textPoint = NSPoint(x: rect.minX + 7.0 * ps, y: rect.minY + (bubbleH - textSize.height) * 0.5 - 0.5)
        attrStr.draw(at: textPoint)
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
    }

    private static func drawFishTreat(in ctx: CGContext) {
        let tail = CGMutablePath()
        tail.move(to: CGPoint(x: 4.5, y: 0))
        tail.addLine(to: CGPoint(x: 8.8, y: -3.2))
        tail.addLine(to: CGPoint(x: 8.8, y: 3.2))
        tail.closeSubpath()
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0x60A5FA))
        ctx.addPath(tail)
        ctx.fillPath()

        let bodyRect = CGRect(x: -6.5, y: -3.4, width: 12.2, height: 6.8)
        fillLinearGradient(
            in: ctx,
            path: CGPath(ellipseIn: bodyRect, transform: nil),
            start: CGPoint(x: 0, y: -3.4),
            end: CGPoint(x: 0, y: 3.4),
            stops: [
                (0, PetEmoji3DPalette.cgColor(0xE0F2FE)),
                (0.55, PetEmoji3DPalette.cgColor(0x60A5FA)),
                (1, PetEmoji3DPalette.cgColor(0x2563EB)),
            ]
        )
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0x0F172A))
        ctx.fillEllipse(in: CGRect(x: -4.2, y: -1.1, width: 1.5, height: 1.5))
    }

    private static func drawBoneTreat(in ctx: CGContext) {
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xF8FAFC))
        let knurls: [CGPoint] = [
            CGPoint(x: -5.5, y: -2.0), CGPoint(x: -5.5, y: 2.0),
            CGPoint(x: 5.5, y: -2.0), CGPoint(x: 5.5, y: 2.0),
        ]
        for pt in knurls {
            ctx.fillEllipse(in: CGRect(x: pt.x - 2.2, y: pt.y - 2.2, width: 4.4, height: 4.4))
        }
        let shaft = CGPath(
            roundedRect: CGRect(x: -5.2, y: -1.7, width: 10.4, height: 3.4),
            cornerWidth: 1.2, cornerHeight: 1.2, transform: nil
        )
        ctx.addPath(shaft)
        ctx.fillPath()
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xCBD5E1))
        ctx.setLineWidth(0.75)
        ctx.addPath(shaft)
        ctx.strokePath()
    }
}
