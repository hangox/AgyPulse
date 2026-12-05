import AgyPulseCore
import CoreGraphics
import Foundation

/// 圣诞中式雪橇共享组件：车尾摆动红灯笼、鳌拜霸气头雕与朱红金檐雪橇车厢
extension ComposerStatusBarPetRenderer {
    struct SleighLanternSpec {
        let pivot: CGPoint
        let swingAngle: Double
        let isSleep: Bool
        let isFast: Bool
    }

    struct AobaiHeadSpec {
        let x: CGFloat
        let y: CGFloat
        let eyeMode: SleighEyeMode
        let ribbonTrail: CGFloat
        let headTilt: Double
        let strokeBeardPhase: Double
    }

    /// 绘制车尾物理摆动迷你红灯笼（含暖光晕与二阶流苏）
    static func drawSleighChineseLantern(in ctx: CGContext, spec: SleighLanternSpec, isDark: Bool) {
        ctx.saveGState()
        ctx.translateBy(x: spec.pivot.x, y: spec.pivot.y)

        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xD97706))
        ctx.setLineWidth(1.4); ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: 4.5, y: 1.2))
        ctx.addQuadCurve(to: .zero, control: CGPoint(x: 1.5, y: -2.5))
        ctx.strokePath()

        ctx.rotate(by: spec.swingAngle)

        let glowR: CGFloat = spec.isSleep ? 11.0 : (spec.isFast ? 17.0 : 13.5)
        let glowA: CGFloat = spec.isSleep ? 0.24 : (spec.isFast ? 0.56 : 0.38)
        let glowPath = CGPath(ellipseIn: CGRect(x: -glowR, y: 6.5 - glowR, width: glowR * 2, height: glowR * 2), transform: nil)
        fillRadialGradient(
            in: ctx, path: glowPath,
            geom: RadialGradientGeom(start: CGPoint(x: 0, y: 6.5), startRadius: 1.0, end: CGPoint(x: 0, y: 6.5), endRadius: glowR),
            stops: [
                (0.0, PetEmoji3DPalette.cgColor(0xFED766, alpha: glowA)),
                (0.55, PetEmoji3DPalette.cgColor(0xEF4444, alpha: glowA * 0.45)),
                (1.0, PetEmoji3DPalette.cgColor(0xEF4444, alpha: 0)),
            ]
        )

        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xF59E0B)); ctx.setLineWidth(1.1)
        ctx.move(to: .zero); ctx.addLine(to: CGPoint(x: 0, y: 2.4)); ctx.strokePath()

        let lanternBody = CGPath(ellipseIn: CGRect(x: -4.3, y: 2.5, width: 8.6, height: 8.0), transform: nil)
        fillSleighStyled(
            in: ctx, path: lanternBody,
            style: SleighGradientStyle(top: spec.isSleep ? 0xF87171 : 0xFF6B4A, mid: 0xDC2626, bottom: 0x991B1B, gy0: 2.5, gy1: 10.5),
            isDark: isDark
        )
        ctx.setFillColor(PetEmoji3DPalette.cgColor(spec.isSleep ? 0xFEF08A : 0xFEF9C3, alpha: spec.isSleep ? 0.45 : 0.72))
        ctx.fillEllipse(in: CGRect(x: -1.9, y: 3.8, width: 3.8, height: 5.2))

        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xF59E0B))
        ctx.fill(CGRect(x: -2.1, y: 2.0, width: 4.2, height: 1.2))
        ctx.fill(CGRect(x: -1.9, y: 9.9, width: 3.8, height: 1.2))

        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xF59E0B)); ctx.setLineWidth(1.1)
        ctx.move(to: CGPoint(x: 0, y: 11.1))
        ctx.addQuadCurve(
            to: CGPoint(x: CGFloat(spec.swingAngle) * 3.5, y: 15.2),
            control: CGPoint(x: CGFloat(spec.swingAngle) * 2.2, y: 13.5)
        )
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// 绘制中国鳌拜通用 3D 头雕（绯红顶戴暖帽 + 金顶珠 + 厚雪白貂毛檐 + 飘飞红缨 + 剑眉 + 炸裂大白胡）
    static func drawSleighAobaiHead(in ctx: CGContext, spec: AobaiHeadSpec, isDark: Bool) {
        ctx.saveGState()
        ctx.translateBy(x: spec.x, y: spec.y)
        ctx.rotate(by: spec.headTilt)

        drawAobaiHatRibbon(in: ctx, trail: spec.ribbonTrail)
        drawAobaiFaceAndBeard(in: ctx, spec: spec, isDark: isDark)
        drawAobaiWarmHat(in: ctx, isDark: isDark)
        ctx.restoreGState()
    }

    private static func drawAobaiHatRibbon(in ctx: CGContext, trail: CGFloat) {
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xDC2626))
        ctx.setLineWidth(2.1)
        ctx.move(to: CGPoint(x: -4.8, y: -6.2))
        ctx.addQuadCurve(
            to: CGPoint(x: -14.5 - trail * 7.5, y: -2.5 - trail * 3.0),
            control: CGPoint(x: -10.5 - trail * 4.5, y: -6.8 - trail * 2.4)
        )
        ctx.strokePath()
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xFBBF24))
        ctx.setLineWidth(0.85)
        ctx.move(to: CGPoint(x: -12.5 - trail * 6.5, y: -3.5 - trail * 2.6))
        ctx.addLine(to: CGPoint(x: -15.2 - trail * 8.0, y: -2.0 - trail * 3.1))
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func drawAobaiFaceAndBeard(in ctx: CGContext, spec: AobaiHeadSpec, isDark: Bool) {
        let facePath = CGPath(ellipseIn: CGRect(x: -5.8, y: -5.6, width: 12.4, height: 11.6), transform: nil)
        fillSleighStyled(
            in: ctx, path: facePath,
            style: SleighGradientStyle(top: 0xFED7AA, mid: 0xFDBA74, bottom: 0xEA9A60, gy0: -5.5, gy1: 6),
            isDark: isDark
        )
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xF43F5E, alpha: 0.28))
        ctx.fillEllipse(in: CGRect(x: -3.8, y: -0.05, width: 3.0, height: 1.9))
        ctx.fillEllipse(in: CGRect(x: 2.1, y: -0.05, width: 3.0, height: 1.9))

        let jitter = CGFloat(sin(spec.strokeBeardPhase) * 0.45)
        let beard = CGMutablePath()
        beard.move(to: CGPoint(x: -5.8, y: -0.5))
        beard.addQuadCurve(to: CGPoint(x: -4.2, y: 7.6 + jitter), control: CGPoint(x: -7.8, y: 4.2))
        beard.addQuadCurve(to: CGPoint(x: 1.4, y: 9.4 + jitter), control: CGPoint(x: -1.2, y: 9.6 + jitter))
        beard.addQuadCurve(to: CGPoint(x: 7.1, y: 6.4), control: CGPoint(x: 4.8, y: 9.2 + jitter))
        beard.addQuadCurve(to: CGPoint(x: 6.6, y: -0.3), control: CGPoint(x: 8.5, y: 2.8))
        beard.addQuadCurve(to: CGPoint(x: 0.6, y: 1.3), control: CGPoint(x: 3.2, y: 1.4))
        beard.addQuadCurve(to: CGPoint(x: -5.8, y: -0.5), control: CGPoint(x: -2.6, y: 1.4))
        beard.closeSubpath()
        fillSleighStyled(
            in: ctx, path: beard,
            style: SleighGradientStyle(top: 0xFFFFFF, mid: 0xF1F5F9, bottom: 0xCBD5E1, gy0: -1, gy1: 10),
            isDark: isDark
        )

        let mustache = CGMutablePath()
        mustache.move(to: CGPoint(x: -4.2, y: 2.4))
        mustache.addQuadCurve(to: CGPoint(x: 0.8, y: 1.8), control: CGPoint(x: -1.8, y: 0.6))
        mustache.addQuadCurve(to: CGPoint(x: 5.8, y: 2.3), control: CGPoint(x: 3.4, y: 0.6))
        mustache.addQuadCurve(to: CGPoint(x: 0.8, y: 3.1), control: CGPoint(x: 3.6, y: 4.2))
        mustache.addQuadCurve(to: CGPoint(x: -4.2, y: 2.4), control: CGPoint(x: -1.8, y: 4.2))
        mustache.closeSubpath()
        fillSleighStyled(
            in: ctx, path: mustache,
            style: SleighGradientStyle(top: 0xFFFFFF, bottom: 0xE2E8F0, gy0: 0.5, gy1: 4),
            isDark: isDark
        )

        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xF97316))
        ctx.fillEllipse(in: CGRect(x: -0.35, y: -0.4, width: 2.7, height: 2.0))
        drawSleighEye(in: ctx, x: -1.6, y: -1.3, radius: 1.35, mode: spec.eyeMode)
        drawSleighEye(in: ctx, x: 3.5, y: -1.3, radius: 1.35, mode: spec.eyeMode)

        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0x1E1B18))
        ctx.setLineWidth(1.65); ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: -3.4, y: -3.2)); ctx.addLine(to: CGPoint(x: -0.2, y: -2.5))
        ctx.move(to: CGPoint(x: 2.1, y: -2.5)); ctx.addLine(to: CGPoint(x: 5.2, y: -3.4))
        ctx.strokePath()
    }

    private static func drawAobaiWarmHat(in ctx: CGContext, isDark: Bool) {
        let crown = CGMutablePath()
        crown.move(to: CGPoint(x: -6.2, y: -4.6))
        crown.addQuadCurve(to: CGPoint(x: 0.4, y: -11.8), control: CGPoint(x: -4.8, y: -11.4))
        crown.addQuadCurve(to: CGPoint(x: 6.8, y: -4.6), control: CGPoint(x: 5.6, y: -11.4))
        crown.closeSubpath()
        fillSleighStyled(
            in: ctx, path: crown,
            style: SleighGradientStyle(top: 0xF87171, mid: 0xDC2626, bottom: 0x991B1B, gy0: -12, gy1: -4),
            isDark: isDark
        )

        let finial = CGPath(ellipseIn: CGRect(x: -1.6, y: -14.6, width: 4.0, height: 4.0), transform: nil)
        fillSleighStyled(
            in: ctx, path: finial,
            style: SleighGradientStyle(top: 0xFEF08A, mid: 0xF59E0B, bottom: 0xB45309, gy0: -14.8, gy1: -10.5),
            isDark: isDark
        )
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFFFFFF))
        ctx.fillEllipse(in: CGRect(x: -0.85, y: -13.85, width: 1.3, height: 1.3))

        let brim = CGPath(
            roundedRect: CGRect(x: -7.5, y: -5.8, width: 15.8, height: 3.6),
            cornerWidth: 1.8, cornerHeight: 1.8, transform: nil
        )
        fillSleighStyled(
            in: ctx, path: brim,
            style: SleighGradientStyle(top: 0xFFFFFF, mid: 0xF8FAFC, bottom: 0xCBD5E1, gy0: -6, gy1: -2),
            isDark: isDark
        )
    }

    /// 中式朱红金檐雪橇双滑橇（方案 A/B 共用）
    static func drawChineseSleighBaseRunners(in ctx: CGContext, frontX: CGFloat, strutFrontX: CGFloat) {
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xD97706))
        ctx.setLineWidth(2.0)
        ctx.move(to: CGPoint(x: -34, y: -2)); ctx.addLine(to: CGPoint(x: -34, y: -7.5))
        ctx.move(to: CGPoint(x: strutFrontX, y: -2)); ctx.addLine(to: CGPoint(x: strutFrontX, y: -7.5))
        ctx.strokePath()

        let runner = CGMutablePath()
        runner.move(to: CGPoint(x: -42.5, y: -5.2))
        runner.addQuadCurve(to: CGPoint(x: -33.5, y: -1.1), control: CGPoint(x: -39.5, y: -1.1))
        runner.addLine(to: CGPoint(x: frontX, y: -1.1))
        runner.addQuadCurve(to: CGPoint(x: frontX + 7.5, y: -6.4), control: CGPoint(x: frontX + 6.4, y: -1.1))
        runner.addQuadCurve(to: CGPoint(x: frontX + 4.2, y: -9.2), control: CGPoint(x: frontX + 8.2, y: -9.8))
        ctx.setLineCap(.round)
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0x92400E)); ctx.setLineWidth(3.3)
        ctx.addPath(runner); ctx.strokePath()
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xFACC15)); ctx.setLineWidth(2.0)
        ctx.addPath(runner); ctx.strokePath()
    }

    /// 中式朱红金檐雕花车帮与金福菱纹（方案 A/B 共用）
    static func drawChineseSleighCarriagePanel(
        in ctx: CGContext,
        frontRightX: CGFloat,
        diamondCenterX: CGFloat,
        isDark: Bool
    ) {
        let carriage = CGMutablePath()
        carriage.move(to: CGPoint(x: -41.2, y: -16.2))
        carriage.addQuadCurve(to: CGPoint(x: -33.0, y: -12.6), control: CGPoint(x: -37.0, y: -14.0))
        carriage.addLine(to: CGPoint(x: frontRightX, y: -12.6))
        carriage.addQuadCurve(to: CGPoint(x: frontRightX + 4.8, y: -9.8), control: CGPoint(x: frontRightX + 4.8, y: -15.5))
        carriage.addQuadCurve(to: CGPoint(x: frontRightX - 3.6, y: -4.2), control: CGPoint(x: frontRightX + 3.6, y: -4.2))
        carriage.addLine(to: CGPoint(x: -34.6, y: -4.2))
        carriage.addQuadCurve(to: CGPoint(x: -41.2, y: -16.2), control: CGPoint(x: -40.6, y: -5.0))
        carriage.closeSubpath()
        fillSleighStyled(
            in: ctx, path: carriage,
            style: SleighGradientStyle(top: 0xDC2626, mid: 0xB91C1C, bottom: 0x7F1D1D, gy0: -16, gy1: -4),
            isDark: isDark
        )
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xFACC15))
        ctx.setLineWidth(1.6)
        ctx.move(to: CGPoint(x: -40.0, y: -14.8))
        ctx.addLine(to: CGPoint(x: -32.6, y: -11.8))
        ctx.addLine(to: CGPoint(x: frontRightX + 0.7, y: -11.8))
        ctx.addQuadCurve(to: CGPoint(x: frontRightX + 4.2, y: -11.0), control: CGPoint(x: frontRightX + 4.0, y: -12.7))
        ctx.strokePath()

        let diamond = CGMutablePath()
        diamond.move(to: CGPoint(x: diamondCenterX, y: -10.1))
        diamond.addLine(to: CGPoint(x: diamondCenterX + 3.3, y: -7.8))
        diamond.addLine(to: CGPoint(x: diamondCenterX, y: -5.5))
        diamond.addLine(to: CGPoint(x: diamondCenterX - 3.3, y: -7.8))
        diamond.closeSubpath()
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFDE047))
        ctx.addPath(diamond); ctx.fillPath()
    }
}
