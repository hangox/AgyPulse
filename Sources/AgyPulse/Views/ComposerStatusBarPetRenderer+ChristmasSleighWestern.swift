import AgyPulseCore
import CoreGraphics
import Foundation

/// 西方圣诞老人雪橇主体（烫金冰刀雪橇 + 礼盒拐杖糖 + 圣诞老人铜铃摇手 + 金色缰绳）纯 3D 精致绘制扩展
extension ComposerStatusBarPetRenderer {
    static func drawWesternSantaSleigh(_ s: SleighDrawCtx) {
        let ctx = s.ctx
        let p = s.phase
        let bodyBob = s.isSleep
            ? sin(p * 0.5) * 0.45
            : (s.isSit ? sin(p * 0.8) * 0.35 : sin(p * 2.0) * 0.65)

        ctx.saveGState()
        ctx.translateBy(x: 0, y: bodyBob * 0.6)
        drawWesternSleighRunnersAndBag(s)
        drawWesternSantaRider(s)
        drawWesternSleighBodyPanel(s)
        ctx.restoreGState()

        drawWesternGoldenReins(s, bodyBob: bodyBob)
        drawReindeerRudolph(s)

        if s.isCompact {
            drawSleighBrakeSnowMound(in: ctx, x: 2.0, y: 0, isDark: s.isDark)
        }
    }

    private static func drawWesternSleighRunnersAndBag(_ s: SleighDrawCtx) {
        let ctx = s.ctx
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xD97706))
        ctx.setLineWidth(2.0)
        ctx.move(to: CGPoint(x: -34, y: -2)); ctx.addLine(to: CGPoint(x: -34, y: -8))
        ctx.move(to: CGPoint(x: -14, y: -2)); ctx.addLine(to: CGPoint(x: -14, y: -8))
        ctx.strokePath()

        let runner = CGMutablePath()
        runner.move(to: CGPoint(x: -43, y: -4.8))
        runner.addQuadCurve(to: CGPoint(x: -34, y: -1.2), control: CGPoint(x: -40, y: -1.0))
        runner.addLine(to: CGPoint(x: -9, y: -1.2))
        runner.addQuadCurve(to: CGPoint(x: -1.2, y: -6.2), control: CGPoint(x: -2.5, y: -1.2))
        runner.addQuadCurve(to: CGPoint(x: -4.0, y: -8.8), control: CGPoint(x: -0.4, y: -9.2))
        ctx.setLineCap(.round)
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xB45309))
        ctx.setLineWidth(3.2)
        ctx.addPath(runner); ctx.strokePath()
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xFBBF24))
        ctx.setLineWidth(1.9)
        ctx.addPath(runner); ctx.strokePath()

        ctx.saveGState()
        ctx.translateBy(x: -32.5, y: -14.5)
        ctx.rotate(by: -0.18)
        let sackPath = CGPath(ellipseIn: CGRect(x: -7.2, y: -7.6, width: 14.4, height: 15.2), transform: nil)
        fillSleighStyled(
            in: ctx, path: sackPath,
            style: SleighGradientStyle(top: 0x22C55E, mid: 0x15803D, bottom: 0x14532D, gy0: -8, gy1: 8),
            isDark: s.isDark
        )
        ctx.restoreGState()

        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xFACC15))
        ctx.setLineWidth(1.5)
        ctx.move(to: CGPoint(x: -36.5, y: -19.5)); ctx.addLine(to: CGPoint(x: -31.2, y: -18.5))
        ctx.strokePath()

        drawSleighCandyCane(in: ctx, x: -36.5, y: -20.5, angle: -0.4)
        drawSleighGiftBox(
            in: ctx,
            spec: GiftBoxSpec(
                x: -28.8, y: -19.2, width: 6.4, height: 5.4,
                topHex: 0x38BDF8, bottomHex: 0x0284C7, ribbonHex: 0xFDE047
            ),
            isDark: s.isDark
        )
    }

    private static func drawWesternSantaRider(_ s: SleighDrawCtx) {
        let ctx = s.ctx
        let santaLean = s.isCompact ? -0.22 : (s.isSleep ? -0.26 : (s.isRun ? 0.12 : 0))
        ctx.saveGState()
        ctx.translateBy(x: -18.5, y: -12.5)
        ctx.rotate(by: santaLean)

        let torso = CGPath(ellipseIn: CGRect(x: -6.8, y: -7.7, width: 13.6, height: 12.4), transform: nil)
        fillSleighStyled(
            in: ctx, path: torso,
            style: SleighGradientStyle(top: 0xF87171, mid: 0xDC2626, bottom: 0x991B1B, gy0: -8, gy1: 5),
            isDark: s.isDark
        )
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFFFFFF))
        ctx.fillEllipse(in: CGRect(x: -4.9, y: -8.2, width: 11.0, height: 4.0))
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0x1F2937))
        ctx.fill(CGRect(x: -5.8, y: -1.8, width: 11.6, height: 2.3))
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xFBBF24))
        ctx.setLineWidth(1.1)
        ctx.stroke(CGRect(x: -0.8, y: -2.0, width: 2.8, height: 2.7))

        drawWesternSantaHead(s)
        drawWesternSantaRightArm(s)
        ctx.restoreGState()
    }

    private static func drawWesternSantaHead(_ s: SleighDrawCtx) {
        let ctx = s.ctx
        let p = s.phase
        let headY: CGFloat = s.isSleep ? -9.8 : -11.4
        let headRot = s.isSleep ? -0.25 : ((s.isSit || s.isPaw) ? sin(p * 1.3) * 0.08 : 0)

        ctx.saveGState()
        ctx.translateBy(x: 0.5, y: headY)
        ctx.rotate(by: headRot)

        let face = CGPath(ellipseIn: CGRect(x: -5.6, y: -5.2, width: 11.2, height: 10.4), transform: nil)
        fillSleighStyled(
            in: ctx, path: face,
            style: SleighGradientStyle(top: 0xFFEDD5, mid: 0xFED7AA, bottom: 0xFDBA74, gy0: -5, gy1: 5),
            isDark: s.isDark
        )

        let bWag = CGFloat((s.isSit || s.isPaw) ? sin(p * 2.6) * 0.5 : 0)
        let beard = CGMutablePath()
        beard.move(to: CGPoint(x: -5.2, y: 0.2))
        beard.addQuadCurve(to: CGPoint(x: -3.4, y: 5.4 + bWag * 0.5), control: CGPoint(x: -6.4, y: 3.8))
        beard.addQuadCurve(to: CGPoint(x: 0.6, y: 7.4 + bWag), control: CGPoint(x: -1.8, y: 7.6 + bWag))
        beard.addQuadCurve(to: CGPoint(x: 4.4, y: 5.2 + bWag * 0.5), control: CGPoint(x: 3.2, y: 7.5 + bWag))
        beard.addQuadCurve(to: CGPoint(x: 5.6, y: 0), control: CGPoint(x: 6.6, y: 3.4))
        beard.addQuadCurve(to: CGPoint(x: 0.6, y: 1.1), control: CGPoint(x: 3.2, y: 1.4))
        beard.addQuadCurve(to: CGPoint(x: -5.2, y: 0.2), control: CGPoint(x: -2.4, y: 1.4))
        beard.closeSubpath()
        fillSleighStyled(
            in: ctx, path: beard,
            style: SleighGradientStyle(top: 0xFFFFFF, mid: 0xF8FAFC, bottom: 0xCBD5E1, gy0: -1, gy1: 8),
            isDark: s.isDark
        )

        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0x94A3B8, alpha: 0.45))
        ctx.setLineWidth(0.85); ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: -2.2, y: 2.2)); ctx.addQuadCurve(to: CGPoint(x: 0.6, y: 2.2), control: CGPoint(x: -0.5, y: 3.2))
        ctx.move(to: CGPoint(x: 0.6, y: 2.2)); ctx.addQuadCurve(to: CGPoint(x: 3.4, y: 2.1), control: CGPoint(x: 1.9, y: 3.2))
        ctx.strokePath()

        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFB7185, alpha: 0.36))
        ctx.fillEllipse(in: CGRect(x: -3.8, y: -0.9, width: 2.6, height: 2.6))
        ctx.fillEllipse(in: CGRect(x: 2.0, y: -0.9, width: 2.6, height: 2.6))
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xF43F5E))
        ctx.fillEllipse(in: CGRect(x: -0.55, y: -0.95, width: 2.7, height: 2.7))

        drawSleighEye(in: ctx, x: -1.6, y: -1.4, radius: 1.2, mode: s.eyeMode)
        drawSleighEye(in: ctx, x: 3.0, y: -1.4, radius: 1.2, mode: s.eyeMode)
        drawWesternSantaHat(s)
        ctx.restoreGState()
    }

    private static func drawWesternSantaHat(_ s: SleighDrawCtx) {
        let ctx = s.ctx
        let hatDrop: CGFloat = s.isSleep ? 1.5 : 0
        let pomLag: CGFloat = s.isFast ? 3.5 : (s.isRun ? 1.8 : CGFloat(sin(s.phase * 1.8) * 0.9))

        let hat = CGMutablePath()
        hat.move(to: CGPoint(x: -5.8, y: -3.5 + hatDrop))
        hat.addQuadCurve(to: CGPoint(x: 3.5, y: -9.2 + hatDrop), control: CGPoint(x: -2.5, y: -11.5 + hatDrop))
        hat.addQuadCurve(to: CGPoint(x: -7.8 - pomLag, y: -4.6 + hatDrop), control: CGPoint(x: -3.8 - pomLag, y: -10.8 + hatDrop))
        hat.addLine(to: CGPoint(x: 5.6, y: -3.5 + hatDrop))
        hat.closeSubpath()
        fillSleighStyled(
            in: ctx, path: hat,
            style: SleighGradientStyle(top: 0xF87171, mid: 0xEF4444, bottom: 0xB91C1C, gy0: -12, gy1: -3),
            isDark: s.isDark
        )

        let brim = CGPath(
            roundedRect: CGRect(x: -6.4, y: -4.9 + hatDrop, width: 12.8, height: 3.1),
            cornerWidth: 1.6, cornerHeight: 1.6, transform: nil
        )
        fillSleighStyled(
            in: ctx, path: brim,
            style: SleighGradientStyle(top: 0xFFFFFF, bottom: 0xDBEAFE, gy0: -5, gy1: -1),
            isDark: s.isDark
        )
        let pom = CGPath(ellipseIn: CGRect(x: -10.3 - pomLag, y: -6.3 + hatDrop, width: 4.2, height: 4.2), transform: nil)
        fillSleighStyled(
            in: ctx, path: pom,
            style: SleighGradientStyle(top: 0xFFFFFF, bottom: 0xCBD5E1, gy0: -7, gy1: -2),
            isDark: s.isDark
        )
    }

    private static func drawWesternSantaRightArm(_ s: SleighDrawCtx) {
        let ctx = s.ctx
        let p = s.phase
        ctx.saveGState()
        ctx.setLineCap(.round)
        if s.isSit || s.isPaw {
            let bellSwing = sin(p * (s.isPaw ? 6.5 : 4.5)) * 0.45
            ctx.translateBy(x: 4.8, y: -5.2)
            ctx.rotate(by: -0.45 + bellSwing)
            ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xDC2626))
            ctx.setLineWidth(3.2)
            ctx.move(to: .zero); ctx.addLine(to: CGPoint(x: 5.2, y: -3.6))
            ctx.strokePath()
            ctx.translateBy(x: 6.2, y: -4.8)
            let bell = CGMutablePath()
            bell.move(to: CGPoint(x: -2.5, y: 2.2))
            bell.addQuadCurve(to: CGPoint(x: 0, y: -2.6), control: CGPoint(x: -2.2, y: -2.4))
            bell.addQuadCurve(to: CGPoint(x: 2.5, y: 2.2), control: CGPoint(x: 2.2, y: -2.4))
            bell.closeSubpath()
            fillSleighStyled(
                in: ctx, path: bell,
                style: SleighGradientStyle(top: 0xFEF08A, bottom: 0xD97706, gy0: -3, gy1: 3),
                isDark: s.isDark
            )
            if abs(bellSwing) > 0.25 {
                ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xF59E0B, alpha: 0.72))
                ctx.setLineWidth(1.0)
                ctx.addArc(center: CGPoint(x: 0, y: -1), radius: 4.4, startAngle: -0.7, endAngle: 0.5, clockwise: false)
                ctx.strokePath()
            }
        } else if s.isCelebrate {
            let wave = CGFloat(sin(p * 5.0) * 1.4)
            ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xDC2626))
            ctx.setLineWidth(3.2)
            ctx.move(to: CGPoint(x: 3.5, y: -4.8)); ctx.addLine(to: CGPoint(x: 7.5, y: -11.8 + wave))
            ctx.strokePath()
            ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFFFFFF))
            ctx.fillEllipse(in: CGRect(x: 6.0, y: -14.0 + wave, width: 3.6, height: 3.6))
        } else if !s.isSleep {
            let endX: CGFloat = s.isCompact ? 5.2 : 8.2
            let endY: CGFloat = s.isCompact ? -5.8 : -3.4
            ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xDC2626))
            ctx.setLineWidth(3.0)
            ctx.move(to: CGPoint(x: 3.5, y: -4.5)); ctx.addLine(to: CGPoint(x: endX, y: endY))
            ctx.strokePath()
            ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFFFFFF))
            ctx.fillEllipse(in: CGRect(x: endX - 1.45, y: endY - 1.65, width: 3.3, height: 3.3))
        }
        ctx.restoreGState()
    }

    private static func drawWesternSleighBodyPanel(_ s: SleighDrawCtx) {
        let ctx = s.ctx
        let body = CGMutablePath()
        body.move(to: CGPoint(x: -40.5, y: -14.8))
        body.addQuadCurve(to: CGPoint(x: -32.0, y: -12.2), control: CGPoint(x: -37.5, y: -16.8))
        body.addQuadCurve(to: CGPoint(x: -10.5, y: -12.8), control: CGPoint(x: -21.5, y: -10.5))
        body.addQuadCurve(to: CGPoint(x: -5.8, y: -9.2), control: CGPoint(x: -5.0, y: -14.8))
        body.addQuadCurve(to: CGPoint(x: -13.5, y: -4.2), control: CGPoint(x: -6.8, y: -4.2))
        body.addLine(to: CGPoint(x: -34.5, y: -4.2))
        body.addQuadCurve(to: CGPoint(x: -40.5, y: -14.8), control: CGPoint(x: -40.5, y: -4.8))
        body.closeSubpath()
        fillSleighStyled(
            in: ctx, path: body,
            style: SleighGradientStyle(top: 0xEF4444, mid: 0xDC2626, bottom: 0x7F1D1D, gy0: -16, gy1: -4),
            isDark: s.isDark
        )
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xFDE047))
        ctx.setLineWidth(1.45); ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: -39.2, y: -13.5))
        ctx.addQuadCurve(to: CGPoint(x: -31.0, y: -11.0), control: CGPoint(x: -35.5, y: -14.5))
        ctx.addQuadCurve(to: CGPoint(x: -7.2, y: -11.6), control: CGPoint(x: -20.0, y: -9.4))
        ctx.strokePath()
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFEF08A))
        ctx.fillEllipse(in: CGRect(x: -23.6, y: -9.2, width: 3.2, height: 3.2))
    }

    private static func drawWesternGoldenReins(_ s: SleighDrawCtx, bodyBob: Double) {
        let ctx = s.ctx
        let startX: CGFloat = s.isCompact ? -13.0 : -10.2
        let startY: CGFloat = (s.isCompact ? -18.2 : -15.6) + CGFloat(bodyBob * 0.6)
        let endX: CGFloat = 28.5
        let endY: CGFloat = s.isSleep ? -6.5 : -13.2 + CGFloat(sin(s.phase * 2.0 + 0.5) * 0.7)
        let sag: CGFloat = s.isCompact ? -1.5 : (s.isFast ? 1.0 : (s.isSleep ? 5.5 : 4.2))
        ctx.saveGState()
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(s.isFast ? 0xFEF08A : 0xF59E0B))
        ctx.setLineWidth(1.45)
        ctx.move(to: CGPoint(x: startX, y: startY))
        ctx.addQuadCurve(
            to: CGPoint(x: endX, y: endY),
            control: CGPoint(x: (startX + endX) * 0.5, y: max(startY, endY) + sag)
        )
        ctx.strokePath()
        ctx.restoreGState()
    }
}
