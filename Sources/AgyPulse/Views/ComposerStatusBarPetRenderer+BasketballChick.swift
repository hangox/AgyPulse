import AgyPulseCore
import AppKit
import CoreGraphics

/// 中分篮球鸡全画风主路由 + 3D Emoji / 描边卡通双足与独立物理小篮球绘制扩展
extension ComposerStatusBarPetRenderer {
    private struct ChickDrawCtx {
        let ctx: CGContext
        let request: RenderRequest
        let palette: PetEmoji3DPalette
        let isCartoon: Bool
        var state: ComposerStatusBarPetState { request.state }
        var outline: CGColor { request.isDark ? palette.outlineDark : palette.outlineLight }
    }

    static func applySpecialBipedalRenderStyle(
        in ctx: CGContext,
        request: RenderRequest,
        palette: PetEmoji3DPalette
    ) {
        let isBasketball = (request.companion == .basketballChick && request.customPet == nil)
            || request.customPet?.behavior.gaitProfile == .dribbleBounce
        if isBasketball {
            applyBasketballChickStyle(in: ctx, request: request, palette: palette)
            return
        }
        applyBipedalZombieStyle(in: ctx, request: request, palette: palette)
    }

    private static func applyBipedalZombieStyle(
        in ctx: CGContext,
        request: RenderRequest,
        palette: PetEmoji3DPalette
    ) {
        switch request.renderStyle {
        case .emoji3d:
            let shadowColor = request.isDark
                ? CGColor(red: 0, green: 0, blue: 0, alpha: 0.48)
                : CGColor(red: 0.18, green: 0.10, blue: 0.04, alpha: 0.18)
            ctx.setShadow(offset: CGSize(width: 0, height: 0.8), blur: 2.6, color: shadowColor)
            drawBipedalZombie(in: ctx, request: request, palette: palette, isCartoon: false)
        case .nativeEmoji:
            drawNativeEmojiPet(in: ctx, state: request.state, companion: request.companion)
        case .cartoon:
            drawBipedalZombie(in: ctx, request: request, palette: palette, isCartoon: true)
        case .pixel:
            let zombieKind: ComposerStatusBarPetCompanion = (
                request.companion == .westernZombie || request.customPet?.behavior.gaitProfile == .zombieShuffle
            ) ? .westernZombie : .chineseZombie
            drawZombiePixelPet(
                in: ctx, state: request.state, companion: zombieKind,
                palette: palette, isDark: request.isDark
            )
        }
    }

    private static func applyBasketballChickStyle(
        in ctx: CGContext,
        request: RenderRequest,
        palette: PetEmoji3DPalette
    ) {
        switch request.renderStyle {
        case .emoji3d:
            let shadowColor = request.isDark
                ? CGColor(red: 0, green: 0, blue: 0, alpha: 0.48)
                : CGColor(red: 0.18, green: 0.10, blue: 0.04, alpha: 0.18)
            ctx.setShadow(offset: CGSize(width: 0, height: 0.8), blur: 2.6, color: shadowColor)
            drawBasketballChick(ChickDrawCtx(ctx: ctx, request: request, palette: palette, isCartoon: false))
        case .nativeEmoji:
            drawNativeEmojiPet(in: ctx, state: request.state, companion: .basketballChick)
        case .cartoon:
            drawBasketballChick(ChickDrawCtx(ctx: ctx, request: request, palette: palette, isCartoon: true))
        case .pixel:
            drawBasketballPixelPet(in: ctx, state: request.state, palette: palette, isDark: request.isDark)
        }
    }

    // MARK: - 中分篮球鸡（银灰蓬松中分头 + 奶白鹅黄圆身 + 黑背带裤双白扣 + 独立小篮球）

    private static func drawBasketballChick(_ c: ChickDrawCtx) {
        let isCompact = c.state.pose == .compact
        let isSleep = c.state.pose == .sleep
        let shot = c.state.activeShot
        let isPrepCrouch = (shot?.elapsed ?? 99) < 0.28
        let crouchY: CGFloat = isCompact ? 1.8 : (isSleep ? 2.8 : (isPrepCrouch ? 1.6 : 0))

        c.ctx.saveGState()
        c.ctx.translateBy(x: 0, y: crouchY)
        if let shot, abs(shot.shotPitch) > 0.001 {
            c.ctx.translateBy(x: 0, y: -8.0)
            c.ctx.rotate(by: shot.shotPitch)
            c.ctx.translateBy(x: 0, y: 8.0)
        }
        drawChickLegs(c, isSleep: isSleep)
        drawChickTorsoWithOveralls(c)
        drawChickHeadAndHair(c, isSleep: isSleep)
        drawChickWings(c)
        c.ctx.restoreGState()

        drawFloatingBasketball(c)
    }

    private static func drawChickLegs(_ c: ChickDrawCtx, isSleep: Bool) {
        let ctx = c.ctx
        let p = c.state.gaitPhase
        let isMoving = c.state.pose == .walk || c.state.pose == .run || c.state.pose == .dragged
        let angleA = isMoving ? sin(p) * (c.state.pose == .run ? 0.65 : 0.45) : (isSleep ? 0.65 : 0)
        let angleB = isMoving ? -angleA : (isSleep ? 0.55 : 0)

        for (xPos, angle, footColor) in [(-1.8, angleB, c.palette.nose), (1.8, angleA, c.palette.nose)] {
            ctx.saveGState()
            ctx.translateBy(x: xPos, y: -4.2)
            ctx.rotate(by: angle)
            let path = CGPath(
                roundedRect: CGRect(x: -1.1, y: 0, width: 2.2, height: 4.2),
                cornerWidth: 1.0, cornerHeight: 1.0, transform: nil
            )
            ctx.setFillColor(footColor)
            ctx.addPath(path)
            ctx.fillPath()
            if c.isCartoon {
                ctx.setStrokeColor(c.outline)
                ctx.setLineWidth(0.9)
                ctx.addPath(path)
                ctx.strokePath()
            }
            ctx.restoreGState()
        }
    }

    private static func drawChickTorsoWithOveralls(_ c: ChickDrawCtx) {
        let ctx = c.ctx
        let bodyRect = CGRect(x: -5.6, y: -13.2, width: 11.2, height: 10.2)
        let bodyPath = CGPath(ellipseIn: bodyRect, transform: nil)
        fillChickShape(in: ctx, path: bodyPath, top: c.palette.light, bottom: c.palette.dark, c: c)

        // 黑色背带裤下身与双肩背带 + 两颗白色背带扣
        ctx.saveGState()
        ctx.addPath(bodyPath)
        ctx.clip()
        ctx.setFillColor(c.palette.marking)
        ctx.fill(CGRect(x: -6.0, y: -8.0, width: 12.0, height: 5.5))
        ctx.fill(CGRect(x: -3.4, y: -12.8, width: 1.6, height: 5.2))
        ctx.fill(CGRect(x: 1.8, y: -12.8, width: 1.6, height: 5.2))
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFFFFFF))
        ctx.fillEllipse(in: CGRect(x: -3.25, y: -8.6, width: 1.35, height: 1.35))
        ctx.fillEllipse(in: CGRect(x: 1.95, y: -8.6, width: 1.35, height: 1.35))
        ctx.restoreGState()

        if c.isCartoon {
            ctx.setStrokeColor(c.outline)
            ctx.setLineWidth(1.25)
            ctx.addPath(bodyPath)
            ctx.strokePath()
        }
    }

    private static func drawChickHeadAndHair(_ c: ChickDrawCtx, isSleep: Bool) {
        let ctx = c.ctx
        let isCelebrate = c.state.pose == .celebrate
        let headNod = isCelebrate ? sin(c.state.gaitPhase * 1.5) * 0.14 : 0

        ctx.saveGState()
        ctx.translateBy(x: 0.4, y: -17.6)
        ctx.rotate(by: headNod)

        let headPath = CGPath(ellipseIn: CGRect(x: -6.2, y: -5.8, width: 12.4, height: 11.4), transform: nil)
        fillChickShape(in: ctx, path: headPath, top: c.palette.light, bottom: c.palette.mid, c: c)

        // 银灰蓬松中分头（随跑跳惯性微晃）
        ctx.saveGState()
        ctx.translateBy(x: 0, y: -4.4)
        ctx.rotate(by: c.state.partHairSwingAngle)
        let leftHair = CGPath(ellipseIn: CGRect(x: -6.6, y: -2.4, width: 6.8, height: 4.5), transform: nil)
        let rightHair = CGPath(ellipseIn: CGRect(x: -0.2, y: -2.4, width: 6.8, height: 4.5), transform: nil)
        fillChickShape(in: ctx, path: leftHair, top: c.palette.bellyTop, bottom: c.palette.bellyShade, c: c)
        fillChickShape(in: ctx, path: rightHair, top: c.palette.bellyTop, bottom: c.palette.bellyShade, c: c)
        ctx.restoreGState()

        // 小红腮红与圆黑大眼
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFB7185, alpha: 0.65))
        ctx.fillEllipse(in: CGRect(x: 1.2, y: 0.8, width: 2.4, height: 1.4))
        drawChickEyesAndBeak(ctx, isSleep: isSleep, isCelebrate: isCelebrate, c: c)
        ctx.restoreGState()
    }

    private static func drawChickEyesAndBeak(
        _ ctx: CGContext, isSleep: Bool, isCelebrate: Bool, c: ChickDrawCtx
    ) {
        if isSleep || c.state.isBlinking {
            ctx.setStrokeColor(c.palette.irisCore)
            ctx.setLineWidth(1.2)
            ctx.move(to: CGPoint(x: 0.6, y: -0.6)); ctx.addLine(to: CGPoint(x: 2.3, y: -0.6))
            ctx.move(to: CGPoint(x: 3.4, y: -0.6)); ctx.addLine(to: CGPoint(x: 5.1, y: -0.6))
            ctx.strokePath()
        } else if isCelebrate || c.state.fingerSpinTimer > 0 {
            ctx.setStrokeColor(c.palette.irisCore)
            ctx.setLineWidth(1.3)
            ctx.addArc(center: CGPoint(x: 1.4, y: -0.2), radius: 1.1, startAngle: .pi * 1.1, endAngle: .pi * 1.9, clockwise: false)
            ctx.strokePath()
            ctx.addArc(center: CGPoint(x: 4.2, y: -0.2), radius: 1.1, startAngle: .pi * 1.1, endAngle: .pi * 1.9, clockwise: false)
            ctx.strokePath()
        } else {
            ctx.setFillColor(c.palette.irisCore)
            ctx.fillEllipse(in: CGRect(x: 0.4, y: -1.8, width: 2.2, height: 2.2))
            ctx.fillEllipse(in: CGRect(x: 3.4, y: -1.8, width: 2.2, height: 2.2))
            ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFFFFFF, alpha: 0.92))
            ctx.fillEllipse(in: CGRect(x: 0.8, y: -1.5, width: 0.8, height: 0.8))
            ctx.fillEllipse(in: CGRect(x: 3.8, y: -1.5, width: 0.8, height: 0.8))
        }

        // 暖橘尖尖小嘴（与深黄身体拉开层次）
        let beak = CGMutablePath()
        beak.move(to: CGPoint(x: 5.4, y: -0.8))
        beak.addLine(to: CGPoint(x: 8.6, y: 0.2))
        beak.addLine(to: CGPoint(x: 5.4, y: 1.4))
        beak.closeSubpath()
        ctx.setFillColor(c.palette.nose)
        ctx.addPath(beak)
        ctx.fillPath()
        if c.isCartoon {
            ctx.setStrokeColor(c.outline)
            ctx.setLineWidth(0.7)
            ctx.addPath(beak)
            ctx.strokePath()
        }
    }

    private static func drawChickWings(_ c: ChickDrawCtx) {
        let ctx = c.ctx
        let isFollowThrough = c.state.activeShot?.isFollowThroughPose == true
        let isSpinning = c.state.fingerSpinTimer > 0 || c.state.pose == .paw
            || (c.state.pose == .celebrate && c.state.celebrationTier == .light)
        let isHugging = c.state.pose == .dragged || c.state.pose == .falling
            || c.state.pose == .compact || c.state.pose == .sleep || c.state.isJumpingGap
        let angle: Double
        if isFollowThrough {
            angle = -1.25
        } else if isSpinning {
            angle = -1.15
        } else if isHugging {
            angle = -0.18
        } else {
            angle = 0.25 + sin(c.state.gaitPhase) * 0.35
        }

        ctx.saveGState()
        ctx.translateBy(x: 1.5, y: -10.8)
        ctx.rotate(by: angle)
        let wingPath = CGPath(
            roundedRect: CGRect(x: 0, y: -1.4, width: 5.6, height: 2.8),
            cornerWidth: 1.4, cornerHeight: 1.4, transform: nil
        )
        fillChickShape(in: ctx, path: wingPath, top: c.palette.light, bottom: c.palette.dark, c: c)
        ctx.restoreGState()
    }

    private static func drawFloatingBasketball(_ c: ChickDrawCtx) {
        if let shot = c.state.activeShot, shot.elapsed >= 0.42 {
            return
        }
        let ctx = c.ctx
        let r: CGFloat = 3.8
        let bx = CGFloat(c.state.basketballXOffset)
        let by = -CGFloat(c.state.basketballY) - r
        ctx.saveGState()
        ctx.translateBy(x: bx, y: by)
        drawVectorBasketball(
            in: ctx,
            spinAngle: c.state.basketballSpinAngle,
            scaleY: CGFloat(c.state.basketballScale),
            outline: c.outline
        )
        ctx.restoreGState()
    }

    static func drawVectorBasketball(
        in ctx: CGContext,
        spinAngle: Double,
        scaleY: CGFloat,
        outline: CGColor
    ) {
        let r: CGFloat = 3.8
        let sx = scaleY < 1.0 ? (2.0 - scaleY) : 1.0
        ctx.saveGState()
        ctx.scaleBy(x: sx, y: scaleY)
        ctx.rotate(by: spinAngle)

        let ballRect = CGRect(x: -r, y: -r, width: r * 2, height: r * 2)
        let ballPath = CGPath(ellipseIn: ballRect, transform: nil)
        fillRadialGradient(
            in: ctx, path: ballPath,
            geom: RadialGradientGeom(start: CGPoint(x: -1.2, y: -1.2), startRadius: 0.4, end: .zero, endRadius: r),
            stops: [
                (0, PetEmoji3DPalette.cgColor(0xFB923C)),
                (0.65, PetEmoji3DPalette.cgColor(0xEA580C)),
                (1, PetEmoji3DPalette.cgColor(0x9A3412)),
            ]
        )
        ctx.saveGState()
        ctx.addPath(ballPath)
        ctx.clip()
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0x271306, alpha: 0.78))
        ctx.setLineWidth(0.75)
        ctx.move(to: CGPoint(x: -r, y: 0)); ctx.addLine(to: CGPoint(x: r, y: 0))
        ctx.move(to: CGPoint(x: 0, y: -r)); ctx.addLine(to: CGPoint(x: 0, y: r))
        ctx.strokePath()
        ctx.restoreGState()

        ctx.setStrokeColor(outline)
        ctx.setLineWidth(0.65)
        ctx.addPath(ballPath)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func fillChickShape(in ctx: CGContext, path: CGPath, top: CGColor, bottom: CGColor, c: ChickDrawCtx) {
        if c.isCartoon {
            ctx.setFillColor(top)
            ctx.addPath(path)
            ctx.fillPath()
            ctx.setStrokeColor(c.outline)
            ctx.setLineWidth(1.2)
            ctx.addPath(path)
            ctx.strokePath()
        } else {
            fillLinearGradient(in: ctx, path: path, start: CGPoint(x: 0, y: -6), end: CGPoint(x: 0, y: 6),
                               stops: [(0, top), (1, bottom)])
            if !c.request.isDark {
                ctx.setStrokeColor(c.outline.copy(alpha: 0.32) ?? c.outline)
                ctx.setLineWidth(0.65)
                ctx.addPath(path)
                ctx.strokePath()
            }
        }
    }
}
