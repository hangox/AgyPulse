import AgyPulseCore
import CoreGraphics
import Foundation

/// 双足萌系僵尸（西方丧尸 × 中国僵尸）在 3D Emoji 与描边卡通画风下的全身绘制扩展
extension ComposerStatusBarPetRenderer {
    private struct BipedalCtx {
        let ctx: CGContext
        let request: RenderRequest
        let palette: PetEmoji3DPalette
        let isCartoon: Bool
        var state: ComposerStatusBarPetState { request.state }
        var outline: CGColor { request.isDark ? palette.outlineDark : palette.outlineLight }
    }

    static func drawBipedalZombie(
        in ctx: CGContext,
        request: RenderRequest,
        palette: PetEmoji3DPalette,
        isCartoon: Bool
    ) {
        let context = BipedalCtx(ctx: ctx, request: request, palette: palette, isCartoon: isCartoon)
        if request.companion == .westernZombie || request.customPet?.behavior.gaitProfile == .zombieShuffle {
            drawWesternZombie(context)
        } else {
            drawChineseZombie(context)
        }
    }

    // MARK: - 西方丧尸（薄荷灰绿呆萌脸 + 大小豆豆眼 + 创可贴呆毛 + 破洞夹克 + 装死）

    private static func drawWesternZombie(_ b: BipedalCtx) {
        let ctx = b.ctx
        ctx.saveGState()
        if b.state.pose == .sleep {
            // 啪叽躺平装死
            ctx.translateBy(x: 2.0, y: -4.6)
            ctx.rotate(by: -CGFloat.pi * 0.48)
        }
        drawWesternZombieLegs(b)
        drawWesternZombieTorsoAndArms(b)
        drawWesternZombieHead(b)
        ctx.restoreGState()
    }

    private static func drawWesternZombieLegs(_ b: BipedalCtx) {
        let p = b.state.gaitPhase
        let isIdle = b.state.pose == .sit || b.state.pose == .sleep || b.state.pose == .frozen
        let strideA: Double
        let strideB: Double
        if isIdle {
            strideA = 0; strideB = 0
        } else if b.state.pose == .walk {
            strideA = sin(p) * 0.50
            strideB = -sin(p) * 0.28
        } else {
            strideA = sin(p) * 0.62
            strideB = -sin(p) * 0.60
        }
        drawBipedalLeg(origin: CGPoint(x: -1.6, y: -5.8), angle: strideB,
                       color: b.palette.markingDark, isBack: true, b: b)
        drawBipedalLeg(origin: CGPoint(x: 1.8, y: -5.8), angle: strideA,
                       color: b.palette.marking, isBack: false, b: b)
    }

    private static func drawWesternZombieTorsoAndArms(_ b: BipedalCtx) {
        let ctx = b.ctx
        let p = b.state.gaitPhase
        let isCelebrate = b.state.pose == .celebrate
        let torsoTilt = (b.state.pose == .walk || b.state.pose == .run) ? (0.14 + sin(p) * 0.06) : 0.04

        // 后手微垂前探
        let backArmAngle: Double = isCelebrate ? -2.2 : (b.state.pose == .paw ? (-0.7 + sin(p) * 0.6) : -0.35 + sin(p) * 0.15)
        drawZombieArm(ArmSpec(origin: CGPoint(x: 3.5, y: -11.5), length: 6.2,
                              angle: backArmAngle, sleeve: b.palette.markingDark, hand: b.palette.mid), b: b)

        ctx.saveGState()
        ctx.translateBy(x: 0, y: -9.5)
        ctx.rotate(by: torsoTilt)
        let torsoRect = CGRect(x: -4.8, y: -4.0, width: 9.6, height: 8.2)
        let torsoPath = CGPath(roundedRect: torsoRect, cornerWidth: 3.6, cornerHeight: 3.6, transform: nil)
        fillStyledShape(in: ctx, path: torsoPath, top: b.palette.marking, bottom: b.palette.markingDark, b: b)

        // 破洞牛仔补丁与斜内衬
        ctx.setFillColor(b.palette.bellyTop)
        ctx.fill(CGRect(x: 1.0, y: -2.2, width: 2.2, height: 3.2))
        ctx.setFillColor(b.palette.collar)
        ctx.fill(CGRect(x: -2.5, y: 0.4, width: 2.8, height: 2.0))
        ctx.restoreGState()

        // 前手（轻庆祝单手比耶，重庆祝高举，平时前垂）
        let frontArmAngle: Double
        if isCelebrate {
            frontArmAngle = b.state.celebrationTier == .light ? -1.95 : -2.45 + sin(p * 1.4) * 0.25
        } else if b.state.pose == .paw {
            frontArmAngle = -0.65 - sin(p) * 0.65
        } else {
            frontArmAngle = -0.22 - sin(p) * 0.12
        }
        drawZombieArm(ArmSpec(origin: CGPoint(x: 1.0, y: -11.2), length: 6.5,
                              angle: frontArmAngle, sleeve: b.palette.marking, hand: b.palette.light), b: b)
    }

    private static func drawWesternZombieHead(_ b: BipedalCtx) {
        let ctx = b.ctx
        let p = b.state.gaitPhase
        let isCelebrate = b.state.pose == .celebrate
        let isSleep = b.state.pose == .sleep
        var headTilt = 0.0
        if isCelebrate {
            headTilt = b.state.celebrationTier == .light ? -0.34 : sin(p * 2.0) * 0.12
        } else if b.state.pose == .walk {
            headTilt = -0.08 + sin(p) * 0.09
        }

        ctx.saveGState()
        ctx.translateBy(x: 0.8, y: -18.5)
        ctx.rotate(by: headTilt)

        // 头顶小呆毛
        let hair = CGMutablePath()
        hair.move(to: CGPoint(x: -0.5, y: -6.5))
        hair.addQuadCurve(to: CGPoint(x: 2.2, y: -10.5), control: CGPoint(x: -2.0, y: -10.0))
        ctx.setStrokeColor(b.outline)
        ctx.setLineWidth(1.35)
        ctx.setLineCap(.round)
        ctx.addPath(hair)
        ctx.strokePath()

        let headPath = CGPath(ellipseIn: CGRect(x: -7.0, y: -6.8, width: 14.2, height: 13.4), transform: nil)
        fillStyledShape(in: ctx, path: headPath, top: b.palette.light, bottom: b.palette.dark, b: b)

        // 呆萌大小豆豆眼 + 萌粉腮红
        drawZombieEyesAndCheeks(in: ctx, isSleep: isSleep, bigRightEye: true, b: b)

        // 额角小创可贴（摸头掉落时短暂飘飞旋转）
        ctx.saveGState()
        if b.state.lostBandageTimer > 0 {
            let progress = 1.6 - b.state.lostBandageTimer
            ctx.translateBy(x: -3.0 - progress * 5.0, y: -3.2 + progress * 10.0)
            ctx.rotate(by: progress * 3.5)
        } else {
            ctx.translateBy(x: -2.8, y: -3.6)
            ctx.rotate(by: -0.35)
        }
        let patch = CGPath(
            roundedRect: CGRect(x: -2.4, y: -1.1, width: 4.8, height: 2.2),
            cornerWidth: 0.8, cornerHeight: 0.8, transform: nil
        )
        ctx.setFillColor(b.palette.collar)
        ctx.addPath(patch)
        ctx.fillPath()
        ctx.setStrokeColor(b.outline)
        ctx.setLineWidth(0.55)
        ctx.addPath(patch)
        ctx.strokePath()
        ctx.restoreGState()

        ctx.restoreGState()
    }

    // MARK: - 中国僵尸（清代小官帽+红珠+飘动亮黄朱砂符+祥云官服+平举双手）

    private static func drawChineseZombie(_ b: BipedalCtx) {
        let ctx = b.ctx
        let p = b.state.gaitPhase
        let isSleepOrFrozen = b.state.pose == .sleep || b.state.pose == .frozen

        // 双脚并拢同步小腿
        let kneeBend = isSleepOrFrozen ? 0 : (b.state.y > 0.6 ? -0.22 : 0.06)
        drawBipedalLeg(origin: CGPoint(x: -1.4, y: -5.6), angle: kneeBend,
                       color: b.palette.markingDark, isBack: true, b: b)
        drawBipedalLeg(origin: CGPoint(x: 1.3, y: -5.6), angle: kneeBend,
                       color: b.palette.marking, isBack: false, b: b)

        // 藏青祥云滚边清官服
        let torsoRect = CGRect(x: -5.2, y: -13.6, width: 10.4, height: 9.2)
        let torsoPath = CGPath(roundedRect: torsoRect, cornerWidth: 3.4, cornerHeight: 3.4, transform: nil)
        fillStyledShape(in: ctx, path: torsoPath, top: b.palette.marking, bottom: b.palette.markingDark, b: b)

        // 祥云金丝下摆与领口白边
        ctx.setFillColor(b.palette.bellyTop)
        ctx.fill(CGRect(x: -4.4, y: -5.8, width: 8.8, height: 1.4))
        ctx.setFillColor(b.palette.light)
        ctx.fill(CGRect(x: -1.4, y: -13.5, width: 3.8, height: 1.6))

        // 僵直平举双臂（工具态摇小铜铃 / 轻庆祝抱拳作揖）
        drawJiangshiArms(b, p: p)

        // 瓷白萌脸 + 小官帽 + 惯性飘动亮黄朱砂符
        drawChineseZombieHeadAndHat(b, isSleepOrFrozen: isSleepOrFrozen)
    }

    private static func drawJiangshiArms(_ b: BipedalCtx, p: Double) {
        let ctx = b.ctx
        let isCelebrateLight = b.state.pose == .celebrate && b.state.celebrationTier == .light
        let isTool = b.state.pose == .paw
        let armAngle = isCelebrateLight ? -0.55 + sin(p * 2.0) * 0.25 : (isTool ? -0.35 + sin(p) * 0.45 : -0.04)

        drawZombieArm(ArmSpec(origin: CGPoint(x: 3.2, y: -11.4), length: 6.6,
                              angle: armAngle - 0.08, sleeve: b.palette.markingDark, hand: b.palette.mid), b: b)
        drawZombieArm(ArmSpec(origin: CGPoint(x: 1.6, y: -11.0), length: 7.0,
                              angle: armAngle, sleeve: b.palette.marking, hand: b.palette.light), b: b)

        // 调工具状态手执金色小铜铃
        if isTool {
            let bellPos = CGPoint(x: 1.6 + cos(armAngle) * 7.5, y: -11.0 + sin(armAngle) * 7.5)
            ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFBBF24))
            ctx.fillEllipse(in: CGRect(x: bellPos.x - 1.8, y: bellPos.y - 1.2, width: 3.6, height: 3.4))
            ctx.setFillColor(PetEmoji3DPalette.cgColor(0xD97706))
            ctx.fill(CGRect(x: bellPos.x - 1.8, y: bellPos.y + 1.2, width: 3.6, height: 0.9))
        }
    }

    private static func drawChineseZombieHeadAndHat(_ b: BipedalCtx, isSleepOrFrozen: Bool) {
        let ctx = b.ctx
        ctx.saveGState()
        ctx.translateBy(x: 0.5, y: -18.8)

        // 小辫子
        let braid = CGMutablePath()
        braid.move(to: CGPoint(x: -5.5, y: -2.0))
        braid.addQuadCurve(to: CGPoint(x: -8.2, y: 4.5), control: CGPoint(x: -7.5, y: 1.5))
        ctx.setStrokeColor(b.outline)
        ctx.setLineWidth(1.8)
        ctx.addPath(braid)
        ctx.strokePath()

        let headPath = CGPath(ellipseIn: CGRect(x: -6.8, y: -6.6, width: 13.6, height: 13.2), transform: nil)
        fillStyledShape(in: ctx, path: headPath, top: b.palette.light, bottom: b.palette.mid, b: b)
        drawZombieEyesAndCheeks(in: ctx, isSleep: isSleepOrFrozen, bigRightEye: false, b: b)

        // 清代小官帽 + 顶戴红珠
        let capDome = CGPath(ellipseIn: CGRect(x: -6.6, y: -9.8, width: 13.2, height: 6.2), transform: nil)
        fillStyledShape(in: ctx, path: capDome, top: b.palette.marking, bottom: b.palette.markingDark, b: b)
        let capBrim = CGPath(
            roundedRect: CGRect(x: -8.4, y: -5.8, width: 16.8, height: 2.3),
            cornerWidth: 1.1, cornerHeight: 1.1, transform: nil
        )
        fillStyledShape(in: ctx, path: capBrim, top: b.palette.marking, bottom: b.palette.markingDark, b: b)
        ctx.setFillColor(b.palette.nose)
        ctx.fillEllipse(in: CGRect(x: -1.8, y: -11.5, width: 3.6, height: 3.6))

        // 额前亮黄朱砂镇尸符（随惯性摆角飘动，重度庆祝高跳飞起再拍回额头）
        ctx.saveGState()
        let extraY = b.state.pose == .frozen ? 1.2 : -b.state.talismanDetachedOffsetY
        ctx.translateBy(x: 4.5, y: -4.2 + extraY)
        ctx.rotate(by: b.state.pose == .frozen ? 0 : b.state.talismanFlutterAngle)
        let paper = CGPath(
            roundedRect: CGRect(x: -2.1, y: 0, width: 4.2, height: 8.6),
            cornerWidth: 0.6, cornerHeight: 0.6, transform: nil
        )
        ctx.setFillColor(b.palette.bellyTop)
        ctx.addPath(paper)
        ctx.fillPath()
        ctx.setStrokeColor(b.outline)
        ctx.setLineWidth(0.55)
        ctx.addPath(paper)
        ctx.strokePath()
        ctx.setFillColor(b.palette.nose)
        ctx.fill(CGRect(x: -0.7, y: 1.8, width: 1.4, height: 4.6))
        ctx.fill(CGRect(x: -1.4, y: 2.6, width: 2.8, height: 0.9))
        ctx.restoreGState()

        ctx.restoreGState()
    }

    // MARK: - 公共组件绘制

    private static func drawZombieEyesAndCheeks(in ctx: CGContext, isSleep: Bool, bigRightEye: Bool, b: BipedalCtx) {
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFDA4AF, alpha: 0.62))
        ctx.fillEllipse(in: CGRect(x: 1.6, y: 0.6, width: 2.6, height: 1.6))

        if isSleep || b.state.isBlinking {
            ctx.setStrokeColor(b.palette.irisCore)
            ctx.setLineWidth(1.25)
            ctx.move(to: CGPoint(x: 0.8, y: -1.0)); ctx.addLine(to: CGPoint(x: 2.6, y: -1.0))
            ctx.move(to: CGPoint(x: 3.8, y: -1.0)); ctx.addLine(to: CGPoint(x: 5.8, y: -1.0))
            ctx.strokePath()
            return
        }
        let rL: CGFloat = bigRightEye ? 1.35 : 1.55
        let rR: CGFloat = bigRightEye ? 2.05 : 1.60
        ctx.setFillColor(b.palette.irisCore)
        ctx.fillEllipse(in: CGRect(x: 1.5 - rL, y: -1.2 - rL, width: rL * 2, height: rL * 2))
        ctx.fillEllipse(in: CGRect(x: 4.8 - rR, y: -1.4 - rR, width: rR * 2, height: rR * 2))
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFFFFFF, alpha: 0.92))
        ctx.fillEllipse(in: CGRect(x: 1.0, y: -1.9, width: 0.9, height: 0.9))
        ctx.fillEllipse(in: CGRect(x: 4.3, y: -2.2, width: 1.1, height: 1.1))
    }

    private struct ArmSpec {
        let origin: CGPoint
        let length: Double
        let angle: Double
        let sleeve: CGColor
        let hand: CGColor
    }

    private static func drawBipedalLeg(
        origin: CGPoint, angle: Double, color: CGColor, isBack: Bool, b: BipedalCtx
    ) {
        let ctx = b.ctx
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.rotate(by: angle)
        let rect = CGRect(x: -1.6, y: 0, width: 3.2, height: 5.8)
        let path = CGPath(roundedRect: rect, cornerWidth: 1.4, cornerHeight: 1.4, transform: nil)
        ctx.setFillColor(isBack ? b.palette.markingDark : color)
        ctx.addPath(path)
        ctx.fillPath()
        if b.isCartoon {
            ctx.setStrokeColor(b.outline)
            ctx.setLineWidth(1.1)
            ctx.addPath(path)
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    private static func drawZombieArm(_ spec: ArmSpec, b: BipedalCtx) {
        let ctx = b.ctx
        ctx.saveGState()
        ctx.translateBy(x: spec.origin.x, y: spec.origin.y)
        ctx.rotate(by: spec.angle)
        let sleevePath = CGPath(
            roundedRect: CGRect(x: 0, y: -1.4, width: spec.length - 1.5, height: 2.8),
            cornerWidth: 1.3, cornerHeight: 1.3, transform: nil
        )
        ctx.setFillColor(spec.sleeve)
        ctx.addPath(sleevePath)
        ctx.fillPath()
        if b.isCartoon {
            ctx.setStrokeColor(b.outline)
            ctx.setLineWidth(1.0)
            ctx.addPath(sleevePath)
            ctx.strokePath()
        }
        ctx.setFillColor(spec.hand)
        ctx.fillEllipse(in: CGRect(x: spec.length - 2.3, y: -1.4, width: 2.8, height: 2.8))
        ctx.restoreGState()
    }

    private static func fillStyledShape(in ctx: CGContext, path: CGPath, top: CGColor, bottom: CGColor, b: BipedalCtx) {
        if b.isCartoon {
            ctx.setFillColor(top)
            ctx.addPath(path)
            ctx.fillPath()
            ctx.setStrokeColor(b.outline)
            ctx.setLineWidth(1.35)
            ctx.addPath(path)
            ctx.strokePath()
        } else {
            fillLinearGradient(in: ctx, path: path, start: CGPoint(x: 0, y: -8), end: CGPoint(x: 0, y: 8),
                               stops: [(0, top), (1, bottom)])
        }
    }
}
