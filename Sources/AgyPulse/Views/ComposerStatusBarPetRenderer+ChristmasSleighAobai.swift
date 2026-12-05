import AgyPulseCore
import CoreGraphics
import Foundation

/// 中国鳌拜拉雪橇 · 方案 A（红围巾 Q 版小白瑞狮拉车 + 鳌拜威风坐于朱红金檐雪橇）纯 3D 精致绘制扩展
extension ComposerStatusBarPetRenderer {
    static func drawAobaiBeastSleigh(_ s: SleighDrawCtx) {
        let ctx = s.ctx
        let p = s.phase
        let bodyBob = s.isSleep
            ? sin(p * 0.5) * 0.4
            : (s.isSit ? sin(p * 0.8) * 0.3 : sin(p * 2.0) * 0.65)

        ctx.saveGState()
        ctx.translateBy(x: 0, y: bodyBob * 0.6)
        drawSleighChineseLantern(
            in: ctx,
            spec: SleighLanternSpec(
                pivot: CGPoint(x: -44.2, y: -16.8),
                swingAngle: s.state.sleighLanternAngle,
                isSleep: s.isSleep,
                isFast: s.isFast
            ),
            isDark: s.isDark
        )
        drawChineseSleighBaseRunners(in: ctx, frontX: -8.5, strutFrontX: -13.0)
        drawSleighTanghulu(in: ctx, spec: TanghuluSpec(x: -37.2, y: -14.8, angle: -0.32, scale: 0.92), isDark: s.isDark)
        drawSleighGiftBox(
            in: ctx,
            spec: GiftBoxSpec(
                x: -31.8, y: -13.2, width: 7.6, height: 6.8,
                topHex: 0xEF4444, bottomHex: 0x991B1B, ribbonHex: 0xFDE047
            ),
            isDark: s.isDark
        )
        drawSleighGoldIngot(in: ctx, x: -34.2, y: -19.8, scale: 0.85, isDark: s.isDark)
        drawSleighGoldIngot(in: ctx, x: -28.0, y: -19.5, scale: 0.88, isDark: s.isDark)
        drawSittingAobaiRider(s)
        drawChineseSleighCarriagePanel(in: ctx, frontRightX: -9.5, diamondCenterX: -22.5, isDark: s.isDark)
        ctx.restoreGState()

        drawAobaiSilkReins(s, bodyBob: bodyBob)
        drawAuspiciousBeast(s)

        if s.isCompact {
            drawSleighBrakeSnowMound(in: ctx, x: 2.0, y: 0, isDark: s.isDark)
        }
    }

    private static func drawSittingAobaiRider(_ s: SleighDrawCtx) {
        let ctx = s.ctx
        let p = s.phase
        let lean = s.isCompact ? -0.18 : (s.isSleep ? -0.25 : (s.isRun ? 0.08 : 0))
        ctx.saveGState()
        ctx.translateBy(x: -18.2, y: -12.6)
        ctx.rotate(by: lean)

        let capeFly: CGFloat = s.isFast ? 1.0 : (s.isRun ? 0.55 : 0.08)
        let cape = CGMutablePath()
        cape.move(to: CGPoint(x: -3.2, y: -7.2))
        cape.addQuadCurve(
            to: CGPoint(x: -15.5 - capeFly * 10.0, y: 0.8 - capeFly * 2.8),
            control: CGPoint(x: -11.5 - capeFly * 7.5, y: -5.2 - capeFly * 2.5)
        )
        cape.addQuadCurve(to: CGPoint(x: -3.5, y: 1.8), control: CGPoint(x: -8.8 - capeFly * 4.5, y: 2.5))
        cape.closeSubpath()
        fillSleighStyled(
            in: ctx, path: cape,
            style: SleighGradientStyle(top: 0xDC2626, mid: 0x991B1B, bottom: 0x7F1D1D, gy0: -8, gy1: 3),
            isDark: s.isDark
        )

        let torso = CGPath(ellipseIn: CGRect(x: -7.2, y: -8.2, width: 14.4, height: 13.2), transform: nil)
        fillSleighStyled(
            in: ctx, path: torso,
            style: SleighGradientStyle(top: 0xEF4444, mid: 0xB91C1C, bottom: 0x7F1D1D, gy0: -9, gy1: 5),
            isDark: s.isDark
        )
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFFFFFF))
        ctx.fillEllipse(in: CGRect(x: -5.3, y: -8.6, width: 11.6, height: 4.2))
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFBBF24))
        ctx.fillEllipse(in: CGRect(x: -1.2, y: -4.4, width: 4.8, height: 4.8))
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xB45309))
        ctx.setLineWidth(0.85)
        ctx.strokeEllipse(in: CGRect(x: -1.2, y: -4.4, width: 4.8, height: 4.8))

        drawSleighAobaiHead(
            in: ctx,
            spec: AobaiHeadSpec(
                x: 0.4,
                y: s.isSleep ? -10.5 : -12.0,
                eyeMode: s.eyeMode,
                ribbonTrail: capeFly,
                headTilt: s.isSleep ? -0.22 : ((s.isSit || s.isPaw) ? sin(p * 1.1) * 0.06 : 0),
                strokeBeardPhase: (s.isSit || s.isPaw) ? p * 3.0 : 0
            ),
            isDark: s.isDark
        )
        drawSittingAobaiArm(s)
        ctx.restoreGState()
    }

    private static func drawSittingAobaiArm(_ s: SleighDrawCtx) {
        let ctx = s.ctx
        let p = s.phase
        ctx.saveGState()
        ctx.setLineCap(.round)
        if s.isSit || s.isPaw {
            let strokeY = CGFloat(-7.2 + sin(p * 3.0) * 0.6)
            ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0x991B1B))
            ctx.setLineWidth(3.2)
            ctx.move(to: CGPoint(x: 4.6, y: -4.6))
            ctx.addQuadCurve(to: CGPoint(x: 3.0, y: strokeY), control: CGPoint(x: 6.4, y: -5.8))
            ctx.strokePath()
            ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFDBA74))
            ctx.fillEllipse(in: CGRect(x: 1.1, y: strokeY - 1.5, width: 3.0, height: 3.0))
        } else if s.isCelebrate {
            let wave = CGFloat(sin(p * 5.2) * 1.3)
            ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xB91C1C))
            ctx.setLineWidth(3.3)
            ctx.move(to: CGPoint(x: 4.0, y: -5.0)); ctx.addLine(to: CGPoint(x: 8.5, y: -12.8 + wave))
            ctx.strokePath()
            ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFDBA74))
            ctx.fillEllipse(in: CGRect(x: 7.0, y: -14.7 + wave, width: 3.4, height: 3.4))
        } else if !s.isSleep {
            let endX: CGFloat = s.isCompact ? 5.5 : 8.5
            let endY: CGFloat = s.isCompact ? -5.8 : -3.4
            ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xB91C1C))
            ctx.setLineWidth(3.1)
            ctx.move(to: CGPoint(x: 4.0, y: -4.6)); ctx.addLine(to: CGPoint(x: endX, y: endY))
            ctx.strokePath()
            ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFDBA74))
            ctx.fillEllipse(in: CGRect(x: endX - 1.45, y: endY - 1.55, width: 3.1, height: 3.1))
        }
        ctx.restoreGState()
    }

    private static func drawAobaiSilkReins(_ s: SleighDrawCtx, bodyBob: Double) {
        let ctx = s.ctx
        let rX0: CGFloat = s.isCompact ? -12.6 : -9.8
        let rY0: CGFloat = (s.isCompact ? -18.2 : -15.8) + CGFloat(bodyBob * 0.6)
        let rX1: CGFloat = 27.5
        let rY1: CGFloat = s.isSleep ? -6.2 : -12.2 + CGFloat(sin(s.phase * 2.0 + 0.4) * 0.6)
        let sag: CGFloat = s.isCompact ? -1.4 : (s.isFast ? 0.8 : (s.isSleep ? 5.2 : 3.8))
        let rein = CGMutablePath()
        rein.move(to: CGPoint(x: rX0, y: rY0))
        rein.addQuadCurve(to: CGPoint(x: rX1, y: rY1), control: CGPoint(x: (rX0 + rX1) * 0.5, y: max(rY0, rY1) + sag))
        ctx.saveGState()
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xDC2626))
        ctx.setLineWidth(2.1); ctx.addPath(rein); ctx.strokePath()
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xFDE047))
        ctx.setLineWidth(0.7); ctx.setLineDash(phase: 0, lengths: [2.5, 2.5])
        ctx.addPath(rein); ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
        ctx.restoreGState()
    }

    // MARK: - Q 版红围巾小白瑞狮

    private static func drawAuspiciousBeast(_ s: SleighDrawCtx) {
        let ctx = s.ctx
        let p = s.phase
        let beastY: CGFloat = s.isSleep
            ? -4.8
            : (s.isSit ? -9.5 : -9.8 + CGFloat(cos(p * 2.0) * (s.isRun ? 1.1 : 0.5)))
        let beastPitch = s.isCompact ? -0.16 : (s.isJump ? -0.20 : (s.isRun ? sin(p * 2.0) * 0.08 : 0))

        ctx.saveGState()
        ctx.translateBy(x: 25.2, y: beastY)
        ctx.rotate(by: beastPitch)

        let legs = resolveQuadrupedSleighLegs(s, runAmp: 0.78)
        if !s.isSleep {
            drawBeastPaw(in: ctx, origin: CGPoint(x: -5.4, y: 1.6), angle: legs.bB, isBack: true)
            drawBeastPaw(in: ctx, origin: CGPoint(x: 4.5, y: 1.6), angle: legs.fB, isBack: true)
        }
        drawBeastBodyAndScarf(s, legs: legs)
        drawBeastHead(s)
        ctx.restoreGState()
    }

    private static func drawBeastPaw(in ctx: CGContext, origin: CGPoint, angle: Double, isBack: Bool) {
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.rotate(by: angle)
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(isBack ? 0xD6D3D1 : 0xF5F5F4))
        ctx.setLineWidth(3.5); ctx.setLineCap(.round)
        ctx.move(to: .zero); ctx.addLine(to: CGPoint(x: 0, y: 7.2))
        ctx.strokePath()
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xF59E0B))
        ctx.fillEllipse(in: CGRect(x: -1.1, y: 6.1, width: 3.0, height: 3.0))
        ctx.restoreGState()
    }

    private static func drawBeastBodyAndScarf(_ s: SleighDrawCtx, legs: QuadrupedSleighLegs) {
        let ctx = s.ctx
        ctx.saveGState()
        ctx.translateBy(x: -8.2, y: -1.5)
        ctx.rotate(by: sin(s.phase * 3.5) * 0.28)
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xFEF3C7))
        ctx.setLineWidth(2.2); ctx.setLineCap(.round)
        ctx.move(to: .zero); ctx.addQuadCurve(to: CGPoint(x: -2.5, y: -7.2), control: CGPoint(x: -3.6, y: -3.5))
        ctx.strokePath()
        let tuft = CGPath(ellipseIn: CGRect(x: -4.9, y: -10.2, width: 4.8, height: 4.8), transform: nil)
        fillSleighStyled(
            in: ctx, path: tuft,
            style: SleighGradientStyle(top: 0xF87171, bottom: 0xDC2626, gy0: -10, gy1: -5),
            isDark: s.isDark
        )
        ctx.restoreGState()

        let body = CGPath(ellipseIn: CGRect(x: -8.8, y: -5.8, width: 17.6, height: 11.6), transform: nil)
        fillSleighStyled(
            in: ctx, path: body,
            style: SleighGradientStyle(top: 0xFFFFFF, mid: 0xFEF3C7, bottom: 0xE7D7BD, gy0: -6, gy1: 6),
            isDark: s.isDark
        )
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xD97706, alpha: 0.55))
        ctx.setLineWidth(1.4); ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: -2.5, y: -4.4)); ctx.addLine(to: CGPoint(x: -1.8, y: -1.5))
        ctx.move(to: CGPoint(x: 0.4, y: -4.8)); ctx.addLine(to: CGPoint(x: 1.0, y: -1.4))
        ctx.strokePath()

        if !s.isSleep {
            drawBeastPaw(in: ctx, origin: CGPoint(x: -4.2, y: 1.8), angle: legs.bA, isBack: false)
            drawBeastPaw(in: ctx, origin: CGPoint(x: 5.4, y: 1.8), angle: legs.fA, isBack: false)
        } else {
            ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFDE68A))
            ctx.fillEllipse(in: CGRect(x: 2.8, y: 2.3, width: 6.4, height: 3.0))
            ctx.fillEllipse(in: CGRect(x: -8.7, y: 2.3, width: 6.4, height: 3.0))
        }
        drawBeastScarfAndBell(s)
    }

    private static func drawBeastScarfAndBell(_ s: SleighDrawCtx) {
        let ctx = s.ctx
        let scarfFly: CGFloat = s.isFast ? 5.5 : (s.isRun ? 3.2 : 0.8)
        let scarf = CGMutablePath()
        scarf.move(to: CGPoint(x: 4.2, y: -3.5))
        scarf.addQuadCurve(
            to: CGPoint(x: -6.8 - scarfFly * 1.3, y: -2.8 - scarfFly * 0.25),
            control: CGPoint(x: -2.0 - scarfFly, y: -5.5 - scarfFly * 0.3)
        )
        scarf.addQuadCurve(to: CGPoint(x: 4.5, y: -1.0), control: CGPoint(x: -2.0 - scarfFly * 0.7, y: -1.2))
        scarf.closeSubpath()
        fillSleighStyled(
            in: ctx, path: scarf,
            style: SleighGradientStyle(top: 0xF87171, bottom: 0xB91C1C, gy0: -6, gy1: 0),
            isDark: s.isDark
        )

        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xDC2626))
        ctx.setLineWidth(3.0); ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: 3.8, y: -3.4))
        ctx.addQuadCurve(to: CGPoint(x: 7.6, y: 2.2), control: CGPoint(x: 6.8, y: -0.4))
        ctx.strokePath()
        let bell = CGPath(ellipseIn: CGRect(x: 6.0, y: 0.2, width: 4.4, height: 4.4), transform: nil)
        fillSleighStyled(
            in: ctx, path: bell,
            style: SleighGradientStyle(top: 0xFEF08A, mid: 0xF59E0B, bottom: 0xB45309, gy0: 0, gy1: 5),
            isDark: s.isDark
        )
    }

    private static func drawBeastHead(_ s: SleighDrawCtx) {
        let ctx = s.ctx
        ctx.saveGState()
        ctx.translateBy(x: 7.4, y: s.isSleep ? -2.2 : -6.0)
        ctx.rotate(by: s.isSleep ? 0.3 : (s.isSit ? sin(s.phase * 1.4) * 0.1 : 0))
        drawBeastMane(s)

        let ear = CGPath(ellipseIn: CGRect(x: -4.8, y: -6.8, width: 4.4, height: 4.4), transform: nil)
        fillSleighStyled(
            in: ctx, path: ear,
            style: SleighGradientStyle(top: 0xFFFFFF, bottom: 0xFDE68A, gy0: -7, gy1: -2),
            isDark: s.isDark
        )
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFB7185))
        ctx.fillEllipse(in: CGRect(x: -3.65, y: -5.65, width: 2.1, height: 2.1))

        let head = CGPath(ellipseIn: CGRect(x: -4.4, y: -5.1, width: 11.2, height: 10.2), transform: nil)
        fillSleighStyled(
            in: ctx, path: head,
            style: SleighGradientStyle(top: 0xFFFFFF, mid: 0xFEF9E7, bottom: 0xE7D5B6, gy0: -5.5, gy1: 5.5),
            isDark: s.isDark
        )

        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xD97706))
        ctx.setLineWidth(1.05); ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: 0.8, y: -3.6)); ctx.addLine(to: CGPoint(x: 3.6, y: -3.6))
        ctx.move(to: CGPoint(x: 1.2, y: -2.5)); ctx.addLine(to: CGPoint(x: 3.2, y: -2.5))
        ctx.move(to: CGPoint(x: 2.2, y: -3.8)); ctx.addLine(to: CGPoint(x: 2.2, y: -2.1))
        ctx.strokePath()

        drawSleighEye(in: ctx, x: 2.9, y: -0.6, radius: 1.4, mode: s.eyeMode)
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xF43F5E, alpha: 0.34))
        ctx.fillEllipse(in: CGRect(x: 3.05, y: 0.55, width: 2.7, height: 1.7))
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xF43F5E))
        ctx.fillEllipse(in: CGRect(x: 4.65, y: -0.5, width: 2.5, height: 1.8))
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0x7C2D12))
        ctx.setLineWidth(0.95)
        ctx.addArc(center: CGPoint(x: 5.1, y: 1.8), radius: 1.05, startAngle: 0.1 * .pi, endAngle: 0.85 * .pi, clockwise: false)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func drawBeastMane(_ s: SleighDrawCtx) {
        let mane = CGMutablePath()
        let lobes = 9
        for i in 0..<lobes {
            let a0 = (Double(i) / Double(lobes)) * .pi * 2.0
            let aMid = ((Double(i) + 0.5) / Double(lobes)) * .pi * 2.0
            let a1 = ((Double(i) + 1.0) / Double(lobes)) * .pi * 2.0
            let p0 = CGPoint(x: -0.4 + cos(a0) * 5.8, y: -0.2 + sin(a0) * 5.4)
            let ctrl = CGPoint(x: -0.4 + cos(aMid) * 8.1, y: -0.2 + sin(aMid) * 7.5)
            let p1 = CGPoint(x: -0.4 + cos(a1) * 5.8, y: -0.2 + sin(a1) * 5.4)
            if i == 0 { mane.move(to: p0) }
            mane.addQuadCurve(to: p1, control: ctrl)
        }
        mane.closeSubpath()
        fillSleighStyled(
            in: s.ctx, path: mane,
            style: SleighGradientStyle(top: 0xF87171, mid: 0xDC2626, bottom: 0x991B1B, gy0: -8, gy1: 7),
            isDark: s.isDark
        )
    }
}
