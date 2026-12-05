import AgyPulseCore
import CoreGraphics
import Foundation

/// 中国鳌拜拉雪橇 · 方案 B（满洲第一勇士亲自套红绸粗绳拉满车金元宝礼盒狂奔）纯 3D 精致绘制扩展
extension ComposerStatusBarPetRenderer {
    static func drawAobaiWarriorSleigh(_ s: SleighDrawCtx) {
        let ctx = s.ctx
        let p = s.phase
        let sledBob = (s.isSleep || s.isSit) ? 0.0 : sin(p * 2.0) * (s.isRun ? 0.85 : 0.45)

        drawAobaiTreasureCarriage(s, sledBob: sledBob)

        let warriorX: CGFloat = s.isSleep ? 6.5 : 29.0
        let warriorY: CGFloat = s.isSleep
            ? -7.2
            : (s.isSit ? -10.8 : -11.2 + CGFloat(abs(sin(p * 2.0)) * (s.isRun ? -2.2 : -1.0)))
        let warriorLean = s.isSleep
            ? -0.32
            : (s.isCompact ? -0.30 : (s.isSit ? -0.02 : (s.isRun ? 0.24 : 0.14)))

        if !s.isSleep {
            drawWarriorPullRopes(s, warriorX: warriorX, warriorY: warriorY, sledBob: sledBob)
        }
        drawWarriorAobaiPuller(s, pos: CGPoint(x: warriorX, y: warriorY), lean: warriorLean)

        if s.isCompact {
            drawSleighBrakeSnowMound(in: ctx, x: 34.0, y: 0, isDark: s.isDark)
        }
    }

    private static func drawAobaiTreasureCarriage(_ s: SleighDrawCtx, sledBob: Double) {
        let ctx = s.ctx
        ctx.saveGState()
        ctx.translateBy(x: -3.5, y: sledBob * 0.7)

        drawSleighChineseLantern(
            in: ctx,
            spec: SleighLanternSpec(
                pivot: CGPoint(x: -43.5, y: -16.8),
                swingAngle: s.state.sleighLanternAngle,
                isSleep: s.isSleep,
                isFast: s.isFast
            ),
            isDark: s.isDark
        )
        drawChineseSleighBaseRunners(in: ctx, frontX: -4.5, strutFrontX: -11.0)
        drawWarriorCarriageCargo(s)
        drawChineseSleighCarriagePanel(in: ctx, frontRightX: -5.8, diamondCenterX: -21.0, isDark: s.isDark)
        ctx.restoreGState()
    }

    private static func drawWarriorCarriageCargo(_ s: SleighDrawCtx) {
        let ctx = s.ctx
        ctx.saveGState()
        ctx.translateBy(x: -36.5, y: -13.0)
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xB45309))
        ctx.setLineWidth(1.4)
        ctx.move(to: .zero); ctx.addLine(to: CGPoint(x: -1.0, y: -15.5)); ctx.strokePath()
        let flagWave = CGFloat(sin(s.phase * 4.5) * (s.isRun ? 2.2 : 0.7))
        let flag = CGMutablePath()
        flag.move(to: CGPoint(x: -1.0, y: -15.2))
        flag.addQuadCurve(to: CGPoint(x: -9.6, y: -13.4 + flagWave), control: CGPoint(x: -5.8, y: -16.2 + flagWave))
        flag.addLine(to: CGPoint(x: -7.2, y: -11.2 + flagWave * 0.6))
        flag.addLine(to: CGPoint(x: -0.8, y: -10.2))
        flag.closeSubpath()
        fillSleighStyled(
            in: ctx, path: flag,
            style: SleighGradientStyle(top: 0xF87171, bottom: 0xB91C1C, gy0: -17, gy1: -10),
            isDark: s.isDark
        )
        ctx.restoreGState()

        drawSleighTanghulu(in: ctx, spec: TanghuluSpec(x: -32.6, y: -16.5, angle: -0.35, scale: 0.92), isDark: s.isDark)
        drawSleighTanghulu(in: ctx, spec: TanghuluSpec(x: -11.2, y: -16.0, angle: 0.36, scale: 0.88), isDark: s.isDark)
        drawSleighGiftBox(
            in: ctx,
            spec: GiftBoxSpec(
                x: -27.2, y: -13.0, width: 9.2, height: 8.4,
                topHex: 0xEF4444, bottomHex: 0x991B1B, ribbonHex: 0xFDE047
            ),
            isDark: s.isDark
        )
        drawSleighGiftBox(
            in: ctx,
            spec: GiftBoxSpec(
                x: -14.8, y: -13.0, width: 8.2, height: 7.2,
                topHex: 0xF97316, bottomHex: 0xC2410C, ribbonHex: 0xFEF08A
            ),
            isDark: s.isDark
        )
        drawSleighGoldIngot(in: ctx, x: -21.8, y: -15.4, scale: 1.02, isDark: s.isDark)
        drawSleighGoldIngot(in: ctx, x: -30.5, y: -21.6, scale: 0.85, isDark: s.isDark)
        drawSleighGoldIngot(in: ctx, x: -21.8, y: -23.0, scale: 0.98, isDark: s.isDark)
        drawSleighGoldIngot(in: ctx, x: -13.6, y: -20.6, scale: 0.86, isDark: s.isDark)
    }

    private static func drawWarriorPullRopes(
        _ s: SleighDrawCtx,
        warriorX: CGFloat,
        warriorY: CGFloat,
        sledBob: Double
    ) {
        let ctx = s.ctx
        let startX: CGFloat = -4.5
        let endX = warriorX - (s.isCompact ? 3.5 : 1.0)
        let endY = warriorY - 4.0
        let sag: CGFloat = s.isSit ? 5.0 : (s.isCompact ? -1.4 : (s.isFast ? 0.5 : 1.6))

        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0x991B1B))
        ctx.setLineWidth(2.4)
        ctx.move(to: CGPoint(x: startX, y: -11.4 + CGFloat(sledBob * 0.7)))
        ctx.addQuadCurve(
            to: CGPoint(x: endX + 2.0, y: endY - 1.2),
            control: CGPoint(x: (startX + endX) * 0.5, y: max(-11.4, endY) + sag)
        )
        ctx.strokePath()

        let frontRope = CGMutablePath()
        frontRope.move(to: CGPoint(x: startX + 0.5, y: -8.2 + CGFloat(sledBob * 0.7)))
        frontRope.addQuadCurve(
            to: CGPoint(x: endX, y: endY + 1.4),
            control: CGPoint(x: (startX + endX) * 0.5, y: max(-8.2, endY) + sag + 1.2)
        )
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xEF4444))
        ctx.setLineWidth(2.6); ctx.addPath(frontRope); ctx.strokePath()
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xFEF08A))
        ctx.setLineWidth(0.95); ctx.setLineDash(phase: 0, lengths: [3.2, 2.8])
        ctx.addPath(frontRope); ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
        ctx.restoreGState()
    }

    private static func drawWarriorAobaiPuller(_ s: SleighDrawCtx, pos: CGPoint, lean: Double) {
        let ctx = s.ctx
        let p = s.phase
        let (legA, legB) = resolveWarriorLegs(s)

        ctx.saveGState()
        ctx.translateBy(x: pos.x, y: pos.y)
        ctx.rotate(by: lean)

        drawWarriorBootLeg(in: ctx, ox: -1.8, angle: legB, isBack: true)

        let capeWave: CGFloat = s.isFast ? 0.72 : (s.isRun ? 0.45 : (s.isSit ? 0.08 : 0.24))
        let cape = CGMutablePath()
        cape.move(to: CGPoint(x: -2.4, y: -6.2))
        cape.addQuadCurve(
            to: CGPoint(x: -10.8 - capeWave * 6.2, y: 3.0 - capeWave * 2.0),
            control: CGPoint(x: -8.2 - capeWave * 5.2, y: -4.4 - capeWave * 2.2)
        )
        cape.addQuadCurve(to: CGPoint(x: -2.5, y: 3.6), control: CGPoint(x: -6.5 - capeWave * 2.5, y: 4.4))
        cape.closeSubpath()
        fillSleighStyled(
            in: ctx, path: cape,
            style: SleighGradientStyle(top: 0xDC2626, mid: 0x991B1B, bottom: 0x7F1D1D, gy0: -7, gy1: 5),
            isDark: s.isDark
        )

        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xFFFFFF))
        ctx.setLineWidth(2.0); ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: -10.2 - capeWave * 5.8, y: 2.7 - capeWave * 1.9))
        ctx.addQuadCurve(to: CGPoint(x: -2.8, y: 3.4), control: CGPoint(x: -6.5 - capeWave * 2.5, y: 4.1))
        ctx.strokePath()

        let torso = CGPath(
            roundedRect: CGRect(x: -5.8, y: -6.8, width: 12.2, height: 11.4),
            cornerWidth: 4.6, cornerHeight: 4.6, transform: nil
        )
        fillSleighStyled(
            in: ctx, path: torso,
            style: SleighGradientStyle(top: 0xEF4444, mid: 0xB91C1C, bottom: 0x7F1D1D, gy0: -7, gy1: 5),
            isDark: s.isDark
        )

        drawWarriorBootLeg(in: ctx, ox: 2.0, angle: legA, isBack: false)
        drawWarriorChestDetails(s)

        drawSleighAobaiHead(
            in: ctx,
            spec: AobaiHeadSpec(
                x: 1.2, y: -12.2, eyeMode: s.eyeMode, ribbonTrail: capeWave * 0.75,
                headTilt: s.isSleep ? 0.22 : ((s.isSit || s.isPaw) ? sin(p * 1.2) * 0.06 : -lean * 0.35),
                strokeBeardPhase: (s.isSit || s.isPaw) ? p * 3.0 : 0
            ),
            isDark: s.isDark
        )
        drawWarriorAobaiArms(s)
        ctx.restoreGState()
    }

    private static func drawWarriorChestDetails(_ s: SleighDrawCtx) {
        let ctx = s.ctx
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFFFFFF))
        ctx.fillEllipse(in: CGRect(x: -4.9, y: -8.3, width: 11.0, height: 3.8))
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFBBF24))
        ctx.fillEllipse(in: CGRect(x: -0.7, y: -4.1, width: 5.0, height: 5.0))
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xB45309)); ctx.setLineWidth(0.85)
        ctx.strokeEllipse(in: CGRect(x: -0.7, y: -4.1, width: 5.0, height: 5.0))
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFACC15))
        ctx.fill(CGRect(x: -5.2, y: 1.4, width: 11.0, height: 2.0))

        if !s.isSleep {
            ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xFEF08A)); ctx.setLineWidth(2.8)
            ctx.move(to: CGPoint(x: -3.2, y: -5.2)); ctx.addLine(to: CGPoint(x: 4.2, y: 1.2)); ctx.strokePath()
            ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xDC2626)); ctx.setLineWidth(1.6)
            ctx.move(to: CGPoint(x: -3.2, y: -5.2)); ctx.addLine(to: CGPoint(x: 4.2, y: 1.2)); ctx.strokePath()
        }
    }

    private static func resolveWarriorLegs(_ s: SleighDrawCtx) -> (Double, Double) {
        let p = s.phase
        if s.isSleep { return (1.15, 0.95) }
        if s.isSit || s.isPaw { return (0.12, -0.12) }
        if s.isCompact { return (-0.52, 0.25) }
        if s.isJump { return (-0.68, 0.72) }
        if s.isDragged { let a = sin(p * 6.5) * 0.75; return (a, -a) }
        if s.isRun { let a = sin(p * 2.0) * 0.85; return (a, -a) }
        let a = sin(p * 1.5) * 0.52
        return (a, -a)
    }

    private static func drawWarriorBootLeg(in ctx: CGContext, ox: CGFloat, angle: Double, isBack: Bool) {
        ctx.saveGState()
        ctx.translateBy(x: ox, y: 3.2)
        ctx.rotate(by: angle)
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(isBack ? 0x1E293B : 0x1E3A5F))
        ctx.setLineWidth(3.9); ctx.setLineCap(.round)
        ctx.move(to: .zero); ctx.addLine(to: CGPoint(x: 0, y: 6.2)); ctx.strokePath()
        let boot = CGPath(
            roundedRect: CGRect(x: -2.0, y: 4.6, width: 5.4, height: 3.4),
            cornerWidth: 1.3, cornerHeight: 1.3, transform: nil
        )
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0x0F172A))
        ctx.addPath(boot); ctx.fillPath()
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFFFFFF))
        ctx.fill(CGRect(x: -1.8, y: 7.2, width: 5.2, height: 1.25))
        ctx.restoreGState()
    }

    private static func drawWarriorAobaiArms(_ s: SleighDrawCtx) {
        let ctx = s.ctx
        let p = s.phase
        ctx.saveGState()
        ctx.setLineCap(.round)
        if s.isCelebrate {
            let w = CGFloat(sin(p * 5.2) * 3.2)
            ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xB91C1C)); ctx.setLineWidth(3.4)
            ctx.move(to: CGPoint(x: -1.0, y: -4.5)); ctx.addLine(to: CGPoint(x: -4.8, y: -13.2 - w))
            ctx.move(to: CGPoint(x: 3.2, y: -4.5)); ctx.addLine(to: CGPoint(x: 7.8, y: -13.6 + w))
            ctx.strokePath()
            ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFDBA74))
            ctx.fillEllipse(in: CGRect(x: -6.7, y: -15.2 - w, width: 3.4, height: 3.4))
            ctx.fillEllipse(in: CGRect(x: 6.3, y: -15.5 + w, width: 3.4, height: 3.4))
        } else if s.isSit || s.isPaw {
            let strokeY = CGFloat(-7.2 + sin(p * 3.0) * 0.6)
            ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xB91C1C)); ctx.setLineWidth(3.2)
            ctx.move(to: CGPoint(x: 3.8, y: -4.0))
            ctx.addQuadCurve(to: CGPoint(x: 3.6, y: strokeY), control: CGPoint(x: 7.0, y: -5.5))
            ctx.strokePath()
            ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFDBA74))
            ctx.fillEllipse(in: CGRect(x: 1.9, y: strokeY - 1.5, width: 3.0, height: 3.0))
        } else if s.isSleep {
            ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0x991B1B)); ctx.setLineWidth(3.2)
            ctx.move(to: CGPoint(x: 2.0, y: -3.5)); ctx.addLine(to: CGPoint(x: 4.2, y: 0.5)); ctx.strokePath()
        } else {
            ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xB91C1C)); ctx.setLineWidth(3.4)
            ctx.move(to: CGPoint(x: -0.5, y: -4.2)); ctx.addLine(to: CGPoint(x: 4.8, y: -2.5)); ctx.strokePath()
            ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFDBA74))
            ctx.fillEllipse(in: CGRect(x: 3.5, y: -4.1, width: 3.4, height: 3.4))
        }
        ctx.restoreGState()
    }
}
