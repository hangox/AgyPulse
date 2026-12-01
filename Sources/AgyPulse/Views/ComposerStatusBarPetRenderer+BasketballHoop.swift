import AppKit
import AgyPulseCore
import CoreGraphics

/// 中分篮球鸡投篮世界坐标迷你篮筐、Swish 鼓胀白网兜与飞行篮球 4 画风渲染扩展
extension ComposerStatusBarPetRenderer {
    static func drawBasketballHoopWorld(in ctx: CGContext, request: RenderRequest) {
        guard let shot = request.state.activeShot, shot.hoopAppearProgress > 0.01 else { return }
        let scale = CGFloat(min(1.12, max(0.01, shot.hoopAppearProgress)))
        let alpha = CGFloat(min(1.0, max(0.0, shot.hoopAppearProgress)))
        let dir: CGFloat = shot.hoopX >= shot.shooterStartX ? 1.0 : -1.0
        let swishRatio = shot.swishTimer > 0 ? CGFloat(shot.swishTimer / 0.48) : 0
        let shakeY = swishRatio > 0 ? CGFloat(sin(shot.swishTimer * 48.0)) * 1.4 * swishRatio : 0
        let swishBulge = swishRatio > 0
            ? CGFloat(sin((0.48 - shot.swishTimer) * 24.0)) * 2.6 * swishRatio
            : 0

        ctx.saveGState()
        ctx.setAlpha(alpha)
        ctx.translateBy(x: shot.hoopX, y: request.roofY)
        ctx.scaleBy(x: dir * scale, y: scale)

        if request.renderStyle == .pixel {
            drawPixelBasketballHoop(in: ctx, shot: shot, shakeY: shakeY, isDark: request.isDark)
        } else {
            drawVectorBasketballHoop(
                in: ctx,
                isDark: request.isDark,
                shakeY: shakeY,
                swishBulge: swishBulge
            )
        }
        ctx.restoreGState()
    }

    static func drawBasketballShotBallWorld(in ctx: CGContext, request: RenderRequest) {
        guard let shot = request.state.activeShot, shot.elapsed >= 0.42 else { return }
        drawShotAirTrail(in: ctx, shot: shot, request: request)

        let ballCenterY = request.roofY - shot.ballWorldY
        let state = request.state
        ctx.saveGState()
        ctx.translateBy(x: shot.ballWorldX, y: ballCenterY - 3.6)

        switch request.renderStyle {
        case .pixel:
            drawPixelWorldBall(in: ctx, spinAngle: state.basketballSpinAngle, isDark: request.isDark)
        case .nativeEmoji:
            drawNativeEmojiWorldBall(in: ctx, spinAngle: state.basketballSpinAngle)
        case .emoji3d, .cartoon:
            let outline = request.isDark
                ? PetEmoji3DPalette.cgColor(0xE2E8F0, alpha: 0.72)
                : PetEmoji3DPalette.cgColor(0x1E293B, alpha: 0.85)
            drawVectorBasketball(
                in: ctx,
                spinAngle: state.basketballSpinAngle,
                scaleY: 1.0,
                outline: outline
            )
        }
        ctx.restoreGState()
    }

    private static func drawVectorBasketballHoop(
        in ctx: CGContext,
        isDark: Bool,
        shakeY: CGFloat,
        swishBulge: CGFloat
    ) {
        let poleColor = PetEmoji3DPalette.cgColor(isDark ? 0x94A3B8 : 0x64748B, alpha: 0.88)
        let boardBg = PetEmoji3DPalette.cgColor(isDark ? 0xE2E8F0 : 0xFFFFFF, alpha: isDark ? 0.28 : 0.65)
        let boardStroke = PetEmoji3DPalette.cgColor(isDark ? 0xF8FAFC : 0x334155, alpha: 0.78)

        // 底座与细立柱
        ctx.setFillColor(poleColor)
        ctx.fill(CGRect(x: 2.0, y: -1.6, width: 6.0, height: 1.6))
        ctx.fill(CGRect(x: 5.0, y: -26.5, width: 1.6, height: 25.2))
        ctx.fill(CGRect(x: 2.8, y: -22.2 + shakeY * 0.4, width: 2.6, height: 1.3))

        // 磨砂半透明迷你篮板 + 红内框
        let boardRect = CGRect(x: 2.8, y: -33.8 + shakeY * 0.3, width: 6.2, height: 12.8)
        let boardPath = CGPath(roundedRect: boardRect, cornerWidth: 1.4, cornerHeight: 1.4, transform: nil)
        ctx.setFillColor(boardBg)
        ctx.addPath(boardPath)
        ctx.fillPath()
        ctx.setStrokeColor(boardStroke)
        ctx.setLineWidth(0.85)
        ctx.addPath(boardPath)
        ctx.strokePath()

        let targetRect = CGRect(x: 4.1, y: -28.2 + shakeY * 0.3, width: 3.4, height: 4.4)
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xEF4444, alpha: 0.92))
        ctx.setLineWidth(0.95)
        ctx.stroke(targetRect)

        drawVectorHoopNetAndRim(in: ctx, isDark: isDark, shakeY: shakeY, swishBulge: swishBulge)
    }

    private static func drawVectorHoopNetAndRim(
        in ctx: CGContext,
        isDark: Bool,
        shakeY: CGFloat,
        swishBulge: CGFloat
    ) {
        let rimY: CGFloat = -21.8 + shakeY
        let netBottomY: CGFloat = rimY + 7.8
        let netStroke = PetEmoji3DPalette.cgColor(isDark ? 0xF8FAFC : 0xCBD5E1, alpha: 0.92)

        // Swish 动态白网兜（随 swishBulge 横向鼓胀波动）
        ctx.saveGState()
        ctx.setStrokeColor(netStroke)
        ctx.setLineWidth(0.75)
        let topHalf: CGFloat = 4.5
        let botHalf: CGFloat = 2.6 + abs(swishBulge) * 0.45
        let drift = swishBulge * 0.55

        ctx.move(to: CGPoint(x: -topHalf, y: rimY + 0.6))
        ctx.addQuadCurve(
            to: CGPoint(x: -botHalf + drift, y: netBottomY),
            control: CGPoint(x: -topHalf - swishBulge, y: rimY + 4.2)
        )
        ctx.move(to: CGPoint(x: topHalf, y: rimY + 0.6))
        ctx.addQuadCurve(
            to: CGPoint(x: botHalf + drift, y: netBottomY),
            control: CGPoint(x: topHalf + swishBulge, y: rimY + 4.2)
        )
        ctx.move(to: CGPoint(x: -topHalf * 0.45, y: rimY + 0.6))
        ctx.addLine(to: CGPoint(x: botHalf * 0.35 + drift, y: netBottomY))
        ctx.move(to: CGPoint(x: topHalf * 0.45, y: rimY + 0.6))
        ctx.addLine(to: CGPoint(x: -botHalf * 0.35 + drift, y: netBottomY))
        ctx.strokePath()
        ctx.restoreGState()

        // 橙红篮筐圈
        let rimPath = CGPath(
            roundedRect: CGRect(x: -5.2, y: rimY - 0.9, width: 9.8, height: 1.8),
            cornerWidth: 0.9, cornerHeight: 0.9, transform: nil
        )
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xEA580C))
        ctx.addPath(rimPath)
        ctx.fillPath()
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0x9A3412))
        ctx.setLineWidth(0.6)
        ctx.addPath(rimPath)
        ctx.strokePath()
    }

    private static func drawPixelBasketballHoop(
        in ctx: CGContext,
        shot: ComposerStatusBarBasketballShot,
        shakeY: CGFloat,
        isDark: Bool
    ) {
        ctx.saveGState()
        ctx.interpolationQuality = .none
        let sy = shakeY.rounded()
        let pole = PetEmoji3DPalette.cgColor(isDark ? 0xCBD5E1 : 0x475569)
        let board = PetEmoji3DPalette.cgColor(isDark ? 0xE2E8F0 : 0xF8FAFC, alpha: 0.85)
        let border = PetEmoji3DPalette.cgColor(isDark ? 0x94A3B8 : 0x1E293B)

        ctx.setFillColor(pole)
        ctx.fill(CGRect(x: 2, y: -2, width: 6, height: 2))
        ctx.fill(CGRect(x: 5, y: -28, width: 2, height: 26))

        ctx.setFillColor(border)
        ctx.fill(CGRect(x: 3, y: -34 + sy, width: 6, height: 13))
        ctx.setFillColor(board)
        ctx.fill(CGRect(x: 4, y: -33 + sy, width: 4, height: 11))
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xEF4444))
        ctx.fill(CGRect(x: 5, y: -29 + sy, width: 2, height: 4))

        // 2 帧刷网动态像素网兜
        let rimY = -22 + sy
        let swishSpread: CGFloat = (shot.swishTimer > 0 && Int(shot.swishTimer * 14.0) % 2 == 1) ? 2 : 0
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xF8FAFC, alpha: 0.92))
        ctx.fill(CGRect(x: -4 - swishSpread, y: rimY + 2, width: 1, height: 5))
        ctx.fill(CGRect(x: -2, y: rimY + 2, width: 1, height: 6))
        ctx.fill(CGRect(x: 1, y: rimY + 2, width: 1, height: 6))
        ctx.fill(CGRect(x: 3 + swishSpread, y: rimY + 2, width: 1, height: 5))
        ctx.fill(CGRect(x: -3, y: rimY + 6, width: 6 + swishSpread, height: 1))

        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xEA580C))
        ctx.fill(CGRect(x: -5, y: rimY, width: 9, height: 2))
        ctx.restoreGState()
    }

    private static func drawShotAirTrail(
        in ctx: CGContext,
        shot: ComposerStatusBarBasketballShot,
        request: RenderRequest
    ) {
        guard !shot.trailPoints.isEmpty else { return }
        ctx.saveGState()
        let isPixel = request.renderStyle == .pixel
        if isPixel { ctx.interpolationQuality = .none }
        let color = PetEmoji3DPalette.cgColor(0xFB923C)
        for (idx, pt) in shot.trailPoints.enumerated() {
            let ratio = CGFloat(idx + 1) / CGFloat(shot.trailPoints.count + 1)
            ctx.setAlpha(ratio * 0.42)
            ctx.setFillColor(color)
            let wy = request.roofY - Double(pt.y) - 3.6
            if isPixel {
                ctx.fill(CGRect(x: Double(pt.x).rounded(), y: wy.rounded(), width: 2, height: 2))
            } else {
                let r = 1.0 + ratio * 0.9
                ctx.fillEllipse(in: CGRect(x: Double(pt.x) - r, y: wy - r, width: r * 2, height: r * 2))
            }
        }
        ctx.restoreGState()
    }

    private static func drawPixelWorldBall(in ctx: CGContext, spinAngle: Double, isDark: Bool) {
        ctx.saveGState()
        ctx.interpolationQuality = .none
        let border = isDark ? PetEmoji3DPalette.cgColor(0xCBD5E1) : PetEmoji3DPalette.cgColor(0x1E293B)
        let orange = PetEmoji3DPalette.cgColor(0xEA580C)
        let seam = PetEmoji3DPalette.cgColor(0x431407)
        ctx.setFillColor(border)
        ctx.fill(CGRect(x: -2, y: -2, width: 5, height: 5))
        ctx.setFillColor(orange)
        ctx.fill(CGRect(x: -1, y: -1, width: 3, height: 3))
        ctx.setFillColor(seam)
        if Int(abs(spinAngle * 2.0)) % 2 == 0 {
            ctx.fill(CGRect(x: 0, y: -1, width: 1, height: 3))
        } else {
            ctx.fill(CGRect(x: -1, y: 0, width: 3, height: 1))
        }
        ctx.restoreGState()
    }

    private static func drawNativeEmojiWorldBall(in ctx: CGContext, spinAngle: Double) {
        ctx.saveGState()
        ctx.rotate(by: spinAngle)
        let font = NSFont(name: "Apple Color Emoji", size: 11.5) ?? NSFont.systemFont(ofSize: 11.5)
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let ball = "🏀" as NSString
        let size = ball.size(withAttributes: attrs)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        ball.draw(at: NSPoint(x: -size.width * 0.5, y: -size.height * 0.5), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
    }
}
