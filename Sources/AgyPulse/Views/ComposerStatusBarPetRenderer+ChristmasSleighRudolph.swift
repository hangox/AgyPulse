import AgyPulseCore
import CoreGraphics
import Foundation

/// Q 版红鼻驯鹿鲁道夫（含高速发光红鼻光晕与共享雪橇四足步态求解）纯 3D 精致绘制扩展
extension ComposerStatusBarPetRenderer {
    struct QuadrupedSleighLegs {
        let fA: Double
        let fB: Double
        let bA: Double
        let bB: Double
    }

    static func resolveQuadrupedSleighLegs(_ s: SleighDrawCtx, runAmp: Double) -> QuadrupedSleighLegs {
        let p = s.phase
        if s.isSleep { return QuadrupedSleighLegs(fA: 0, fB: 0, bA: 0, bB: 0) }
        if s.isSit || s.isPaw {
            return QuadrupedSleighLegs(fA: sin(p * 2.0) * 0.14, fB: -0.05, bA: 0.06, bB: -0.06)
        }
        if s.isCompact { return QuadrupedSleighLegs(fA: -0.60, fB: -0.44, bA: -0.42, bB: -0.28) }
        if s.isJump { return QuadrupedSleighLegs(fA: -0.78, fB: -0.58, bA: 0.78, bB: 0.62) }
        if s.isDragged {
            let swing = sin(p * 6.0) * 0.72
            return QuadrupedSleighLegs(fA: swing, fB: -swing, bA: swing * 0.88, bB: -swing * 0.88)
        }
        if s.isRun {
            return QuadrupedSleighLegs(
                fA: sin(p * 2.0) * runAmp,
                fB: sin(p * 2.0 + 0.55) * (runAmp - 0.06),
                bA: -sin(p * 2.0) * (runAmp + 0.02),
                bB: -sin(p * 2.0 + 0.55) * (runAmp - 0.04)
            )
        }
        let walkA = sin(p * 1.5) * 0.45
        return QuadrupedSleighLegs(fA: walkA, fB: -walkA, bA: -walkA * 0.85, bB: walkA * 0.85)
    }

    static func drawReindeerRudolph(_ s: SleighDrawCtx) {
        let ctx = s.ctx
        let p = s.phase
        let deerY: CGFloat = s.isSleep
            ? -4.2
            : (s.isSit ? -10.5 : -10.8 + CGFloat(cos(p * 2.0) * (s.isRun ? 1.15 : 0.55)))
        let deerPitch = s.isCompact ? -0.18 : (s.isJump ? -0.18 : (s.isRun ? sin(p * 2.0) * 0.08 : 0))

        ctx.saveGState()
        ctx.translateBy(x: 25.5, y: deerY)
        ctx.rotate(by: deerPitch)

        let legs = resolveQuadrupedSleighLegs(s, runAmp: 0.82)
        if !s.isSleep {
            drawReindeerLeg(in: ctx, origin: CGPoint(x: -5.2, y: 1.5), angle: legs.bB, isBack: true)
            drawReindeerLeg(in: ctx, origin: CGPoint(x: 4.6, y: 1.5), angle: legs.fB, isBack: true)
        }
        drawReindeerTorsoAndCollar(s, legs: legs)
        drawReindeerHeadAndGlowingNose(s)
        ctx.restoreGState()
    }

    private static func drawReindeerLeg(in ctx: CGContext, origin: CGPoint, angle: Double, isBack: Bool) {
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.rotate(by: angle)
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(isBack ? 0x7C3F18 : 0xA65E2A))
        ctx.setLineWidth(2.6); ctx.setLineCap(.round)
        ctx.move(to: .zero); ctx.addLine(to: CGPoint(x: 0, y: 8.6))
        ctx.strokePath()
        let hoof = CGPath(
            roundedRect: CGRect(x: -1.5, y: 7.6, width: 3.2, height: 2.2),
            cornerWidth: 0.8, cornerHeight: 0.8, transform: nil
        )
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0x3B1D0D))
        ctx.addPath(hoof); ctx.fillPath()
        ctx.restoreGState()
    }

    private static func drawReindeerTorsoAndCollar(_ s: SleighDrawCtx, legs: QuadrupedSleighLegs) {
        let ctx = s.ctx
        ctx.saveGState()
        ctx.translateBy(x: -8.6, y: -2.5 + CGFloat(sin(s.phase * 4.0) * 0.4))
        ctx.rotate(by: -0.5)
        let tailPath = CGPath(ellipseIn: CGRect(x: -2.3, y: -1.7, width: 4.6, height: 3.4), transform: nil)
        fillSleighStyled(
            in: ctx, path: tailPath,
            style: SleighGradientStyle(top: 0xFEF3C7, bottom: 0xD97706, gy0: -2, gy1: 2),
            isDark: s.isDark
        )
        ctx.restoreGState()

        let torso = CGPath(ellipseIn: CGRect(x: -8.6, y: -5.2, width: 17.2, height: 10.4), transform: nil)
        fillSleighStyled(
            in: ctx, path: torso,
            style: SleighGradientStyle(top: 0xE29E60, mid: 0xB86B35, bottom: 0x7C3F18, gy0: -6, gy1: 6),
            isDark: s.isDark
        )
        ctx.saveGState()
        ctx.translateBy(x: 3.6, y: 1.6); ctx.rotate(by: -0.25)
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFFF7ED, alpha: 0.85))
        ctx.fillEllipse(in: CGRect(x: -4.4, y: -2.5, width: 8.8, height: 5.0))
        ctx.restoreGState()

        if !s.isSleep {
            drawReindeerLeg(in: ctx, origin: CGPoint(x: -4.2, y: 1.8), angle: legs.bA, isBack: false)
            drawReindeerLeg(in: ctx, origin: CGPoint(x: 5.4, y: 1.8), angle: legs.fA, isBack: false)
        } else {
            ctx.setFillColor(PetEmoji3DPalette.cgColor(0x5C2D16))
            ctx.fillEllipse(in: CGRect(x: 3.5, y: 2.3, width: 6.0, height: 2.6))
            ctx.fillEllipse(in: CGRect(x: -8.5, y: 2.3, width: 6.0, height: 2.6))
        }

        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xDC2626))
        ctx.setLineWidth(2.6); ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: 4.2, y: -3.5))
        ctx.addQuadCurve(to: CGPoint(x: 7.6, y: 1.8), control: CGPoint(x: 6.8, y: -0.5))
        ctx.strokePath()
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFACC15))
        ctx.fillEllipse(in: CGRect(x: 6.3, y: 0.2, width: 3.8, height: 3.8))
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xB45309))
        ctx.setLineWidth(0.8)
        ctx.strokeEllipse(in: CGRect(x: 6.3, y: 0.2, width: 3.8, height: 3.8))
    }

    private static func drawReindeerHeadAndGlowingNose(_ s: SleighDrawCtx) {
        let ctx = s.ctx
        ctx.saveGState()
        let headTilt = s.isSleep ? 0.35 : (s.isSit ? sin(s.phase * 1.4) * 0.12 : 0)
        ctx.translateBy(x: 7.8, y: s.isSleep ? -2.2 : -6.2)
        ctx.rotate(by: headTilt)

        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0x5C2D16))
        ctx.setLineWidth(1.65); ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: -2.0, y: -4.0)); ctx.addLine(to: CGPoint(x: -4.8, y: -9.8))
        ctx.move(to: CGPoint(x: -3.4, y: -7.0)); ctx.addLine(to: CGPoint(x: -1.4, y: -8.5))
        ctx.move(to: CGPoint(x: 0.8, y: -4.4)); ctx.addLine(to: CGPoint(x: 1.2, y: -10.8))
        ctx.move(to: CGPoint(x: 1.0, y: -7.8)); ctx.addLine(to: CGPoint(x: 3.6, y: -9.4))
        ctx.move(to: CGPoint(x: 1.0, y: -6.5)); ctx.addLine(to: CGPoint(x: -1.0, y: -8.2))
        ctx.strokePath()

        ctx.saveGState()
        ctx.translateBy(x: -3.5, y: -2.5); ctx.rotate(by: -0.45)
        let ear = CGPath(ellipseIn: CGRect(x: -3.1, y: -1.6, width: 6.2, height: 3.2), transform: nil)
        fillSleighStyled(
            in: ctx, path: ear,
            style: SleighGradientStyle(top: 0xD98C4D, bottom: 0x8C4A1E, gy0: -2, gy1: 2),
            isDark: s.isDark
        )
        ctx.restoreGState()

        let head = CGPath(ellipseIn: CGRect(x: -4.6, y: -4.5, width: 10.8, height: 9.0), transform: nil)
        fillSleighStyled(
            in: ctx, path: head,
            style: SleighGradientStyle(top: 0xE6A468, mid: 0xBC6F38, bottom: 0x84441B, gy0: -5, gy1: 5),
            isDark: s.isDark
        )
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFEF3C7))
        ctx.fillEllipse(in: CGRect(x: 2.1, y: -1.3, width: 5.4, height: 4.4))
        drawSleighEye(in: ctx, x: 2.2, y: -1.2, radius: 1.35, mode: s.eyeMode)
        drawRudolphGlowingNose(s)
        ctx.restoreGState()
    }

    private static func drawRudolphGlowingNose(_ s: SleighDrawCtx) {
        let ctx = s.ctx
        let nosePulse: CGFloat = s.isFast ? CGFloat(1.0 + sin(s.phase * 6.0) * 0.18) : 1.0
        let glowR: CGFloat = s.isFast ? 12.5 * nosePulse : 5.5
        let glowA: CGFloat = s.isFast ? 0.72 : 0.26
        let glowPath = CGPath(
            ellipseIn: CGRect(x: 7.4 - glowR, y: 0.2 - glowR, width: glowR * 2, height: glowR * 2),
            transform: nil
        )
        fillRadialGradient(
            in: ctx, path: glowPath,
            geom: RadialGradientGeom(start: CGPoint(x: 7.4, y: 0.2), startRadius: 0.5, end: CGPoint(x: 7.4, y: 0.2), endRadius: glowR),
            stops: [
                (0.0, PetEmoji3DPalette.cgColor(0xFF324B, alpha: glowA)),
                (0.5, PetEmoji3DPalette.cgColor(0xFF5064, alpha: glowA * 0.45)),
                (1.0, PetEmoji3DPalette.cgColor(0xFF324B, alpha: 0)),
            ]
        )
        let nr: CGFloat = s.isFast ? 2.4 : 2.1
        let nosePath = CGPath(ellipseIn: CGRect(x: 7.3 - nr, y: 0.2 - nr, width: nr * 2, height: nr * 2), transform: nil)
        fillSleighStyled(
            in: ctx, path: nosePath,
            style: SleighGradientStyle(top: 0xFF8FA3, mid: 0xFF1E38, bottom: 0x9F1239, gy0: -2.4, gy1: 2.6),
            isDark: s.isDark
        )
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFFFFFF))
        ctx.fillEllipse(in: CGRect(x: 5.9, y: -1.2, width: 1.4, height: 1.4))
    }
}
