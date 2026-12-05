import AgyPulseCore
import CoreGraphics
import Foundation

/// 圣诞中西双雪橇（西方圣诞老人 × 中国鳌拜）纯 3D 精致画风总入口与通用立体组件扩展
extension ComposerStatusBarPetRenderer {
    enum SleighEyeMode {
        case open
        case blink
        case happy
        case sleep
    }

    struct SleighGradientStyle {
        let top: UInt32
        let mid: UInt32?
        let bottom: UInt32
        let gy0: CGFloat
        let gy1: CGFloat
        let softWidth: CGFloat

        init(
            top: UInt32,
            mid: UInt32? = nil,
            bottom: UInt32,
            gy0: CGFloat = -24,
            gy1: CGFloat = 0,
            softWidth: CGFloat = 0.65
        ) {
            self.top = top
            self.mid = mid
            self.bottom = bottom
            self.gy0 = gy0
            self.gy1 = gy1
            self.softWidth = softWidth
        }
    }

    struct SleighDrawCtx {
        let ctx: CGContext
        let request: RenderRequest
        var state: ComposerStatusBarPetState { request.state }
        var isDark: Bool { request.isDark }
        var phase: Double { state.gaitPhase }
        var pose: ComposerStatusBarPetPose { state.pose }
        var isRun: Bool { pose == .run }
        var isFast: Bool { state.isSleighLowFlying }
        var isSleep: Bool { pose == .sleep }
        var isSit: Bool { pose == .sit }
        var isPaw: Bool { pose == .paw }
        var isCompact: Bool { pose == .compact }
        var isCelebrate: Bool { pose == .celebrate }
        var isJump: Bool { pose == .jump }
        var isDragged: Bool { pose == .dragged }

        var eyeMode: SleighEyeMode {
            if isSleep { return .sleep }
            if isCelebrate || state.happyTimer > 0 { return .happy }
            if state.isBlinking { return .blink }
            return .open
        }
    }

    struct GiftBoxSpec {
        let x: CGFloat
        let y: CGFloat
        let width: CGFloat
        let height: CGFloat
        let topHex: UInt32
        let bottomHex: UInt32
        let ribbonHex: UInt32
    }

    struct TanghuluSpec {
        let x: CGFloat
        let y: CGFloat
        let angle: CGFloat
        let scale: CGFloat
    }

    /// 唯一 3D 精致画风圣诞双雪橇主渲染入口
    static func drawChristmasSleigh(in ctx: CGContext, request: RenderRequest) {
        let shadowColor = request.isDark
            ? CGColor(red: 0, green: 0, blue: 0, alpha: 0.48)
            : CGColor(red: 0.14, green: 0.08, blue: 0.04, alpha: 0.18)
        ctx.setShadow(offset: CGSize(width: 0, height: 0.9), blur: 2.6, color: shadowColor)

        let drawCtx = SleighDrawCtx(ctx: ctx, request: request)
        if request.companion == .westernSantaSleigh {
            drawWesternSantaSleigh(drawCtx)
        } else if request.aobaiPullMode == .warrior {
            drawAobaiWarriorSleigh(drawCtx)
        } else {
            drawAobaiBeastSleigh(drawCtx)
        }
    }

    // MARK: - 3D 精致体积渐变统一填充与融色轮廓

    static func fillSleighStyled(
        in ctx: CGContext,
        path: CGPath,
        style: SleighGradientStyle,
        isDark: Bool
    ) {
        var stops: [(CGFloat, CGColor)] = [(0.0, PetEmoji3DPalette.cgColor(style.top))]
        if let mid = style.mid {
            stops.append((0.55, PetEmoji3DPalette.cgColor(mid)))
        }
        stops.append((1.0, PetEmoji3DPalette.cgColor(style.bottom)))
        fillLinearGradient(
            in: ctx,
            path: path,
            start: CGPoint(x: 0, y: style.gy0),
            end: CGPoint(x: 0, y: style.gy1),
            stops: stops
        )
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        let softStroke = isDark
            ? CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.16)
            : CGColor(red: 0.18, green: 0.10, blue: 0.07, alpha: 0.18)
        ctx.setStrokeColor(softStroke)
        ctx.setLineWidth(style.softWidth)
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        ctx.addPath(path)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// 立体双高光玻璃珠眼眸 / 眨眼 / 眯笑 / 睡觉弧
    static func drawSleighEye(
        in ctx: CGContext,
        x: CGFloat,
        y: CGFloat,
        radius r: CGFloat,
        mode: SleighEyeMode
    ) {
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.translateBy(x: x, y: y)
        switch mode {
        case .sleep:
            ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0x2B1D17))
            ctx.setLineWidth(1.25)
            ctx.setLineCap(.round)
            ctx.addArc(center: CGPoint(x: 0, y: -0.3), radius: r * 1.05, startAngle: 0.15 * .pi, endAngle: 0.85 * .pi, clockwise: false)
            ctx.strokePath()
        case .happy, .blink:
            ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0x2B1D17))
            ctx.setLineWidth(1.3)
            ctx.setLineCap(.round)
            ctx.addArc(center: CGPoint(x: 0, y: 0.7), radius: r * 1.1, startAngle: 1.15 * .pi, endAngle: 1.85 * .pi, clockwise: false)
            ctx.strokePath()
        case .open:
            ctx.setFillColor(PetEmoji3DPalette.cgColor(0x181210))
            ctx.fillEllipse(in: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
            let hi1 = max(0.55, r * 0.40)
            ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFFFFFF))
            ctx.fillEllipse(in: CGRect(x: -r * 0.34 - hi1, y: -r * 0.34 - hi1, width: hi1 * 2, height: hi1 * 2))
            let hi2 = max(0.35, r * 0.22)
            ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFFFFFF, alpha: 0.68))
            ctx.fillEllipse(in: CGRect(x: r * 0.32 - hi2, y: r * 0.32 - hi2, width: hi2 * 2, height: hi2 * 2))
        }
        ctx.restoreGState()
    }

    // MARK: - 共享 3D 节日道具（雪橇主体与庆祝粒子复用）

    /// 绘制 3D 船形金元宝
    static func drawSleighGoldIngot(
        in ctx: CGContext,
        x: CGFloat,
        y: CGFloat,
        scale: CGFloat,
        isDark: Bool
    ) {
        ctx.saveGState()
        ctx.translateBy(x: x, y: y)
        ctx.scaleBy(x: scale, y: scale)

        let dome = CGPath(ellipseIn: CGRect(x: -3.2, y: -4.7, width: 6.4, height: 4.4), transform: nil)
        fillSleighStyled(
            in: ctx, path: dome,
            style: SleighGradientStyle(top: 0xFEF9C3, mid: 0xFACC15, bottom: 0xCA8A04, gy0: -5, gy1: 0),
            isDark: isDark
        )
        let boat = CGMutablePath()
        boat.move(to: CGPoint(x: -6.0, y: -2.2))
        boat.addQuadCurve(to: CGPoint(x: 6.0, y: -2.2), control: CGPoint(x: 0, y: 0.2))
        boat.addQuadCurve(to: CGPoint(x: 0, y: 2.6), control: CGPoint(x: 5.2, y: 2.4))
        boat.addQuadCurve(to: CGPoint(x: -6.0, y: -2.2), control: CGPoint(x: -5.2, y: 2.4))
        boat.closeSubpath()
        fillSleighStyled(
            in: ctx, path: boat,
            style: SleighGradientStyle(top: 0xFDE047, mid: 0xF59E0B, bottom: 0xB45309, gy0: -3, gy1: 3),
            isDark: isDark
        )
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFFFFFF, alpha: 0.85))
        ctx.fillEllipse(in: CGRect(x: -2.5, y: -3.65, width: 2.2, height: 1.1))
        ctx.restoreGState()
    }

    /// 绘制 3D 晶莹冰糖葫芦
    static func drawSleighTanghulu(in ctx: CGContext, spec: TanghuluSpec, isDark: Bool) {
        ctx.saveGState()
        ctx.translateBy(x: spec.x, y: spec.y)
        ctx.rotate(by: spec.angle)
        ctx.scaleBy(x: spec.scale, y: spec.scale)

        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xB45309))
        ctx.setLineWidth(1.25)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: 0, y: 5.0))
        ctx.addLine(to: CGPoint(x: 0, y: -11.0))
        ctx.strokePath()

        for cy: CGFloat in [-2.2, -5.8, -9.4] {
            let berry = CGPath(ellipseIn: CGRect(x: -2.1, y: cy - 2.1, width: 4.2, height: 4.2), transform: nil)
            fillSleighStyled(
                in: ctx, path: berry,
                style: SleighGradientStyle(top: 0xFCA5A5, mid: 0xEF4444, bottom: 0x991B1B, gy0: cy - 2.2, gy1: cy + 2.2),
                isDark: isDark
            )
            ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFFFFFF, alpha: 0.82))
            ctx.fillEllipse(in: CGRect(x: -1.3, y: cy - 1.3, width: 1.2, height: 1.2))
        }
        ctx.restoreGState()
    }

    /// 绘制 3D 立体礼盒与蝴蝶结
    static func drawSleighGiftBox(in ctx: CGContext, spec: GiftBoxSpec, isDark: Bool) {
        ctx.saveGState()
        ctx.translateBy(x: spec.x, y: spec.y)
        let boxRect = CGRect(x: -spec.width * 0.5, y: -spec.height, width: spec.width, height: spec.height)
        let boxPath = CGPath(roundedRect: boxRect, cornerWidth: 1.8, cornerHeight: 1.8, transform: nil)
        fillSleighStyled(
            in: ctx, path: boxPath,
            style: SleighGradientStyle(top: spec.topHex, bottom: spec.bottomHex, gy0: -spec.height, gy1: 0),
            isDark: isDark
        )
        ctx.setFillColor(PetEmoji3DPalette.cgColor(spec.ribbonHex))
        ctx.fill(CGRect(x: -1.0, y: -spec.height, width: 2.0, height: spec.height))
        ctx.fill(CGRect(x: -spec.width * 0.5, y: -spec.height * 0.56, width: spec.width, height: 1.7))

        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(spec.ribbonHex))
        ctx.setLineWidth(1.1)
        ctx.strokeEllipse(in: CGRect(x: -3.5, y: -spec.height - 2.1, width: 3.4, height: 2.1))
        ctx.strokeEllipse(in: CGRect(x: 0.1, y: -spec.height - 2.1, width: 3.4, height: 2.1))
        ctx.restoreGState()
    }

    /// 绘制 3D 红白拐杖糖
    static func drawSleighCandyCane(in ctx: CGContext, x: CGFloat, y: CGFloat, angle: CGFloat, scale: CGFloat = 1.0) {
        ctx.saveGState()
        ctx.translateBy(x: x, y: y)
        ctx.rotate(by: angle)
        ctx.scaleBy(x: scale, y: scale)
        ctx.setLineCap(.round)

        let cane = CGMutablePath()
        cane.move(to: CGPoint(x: 0, y: 4.0))
        cane.addLine(to: CGPoint(x: 0, y: -3.0))
        cane.addArc(center: CGPoint(x: 1.8, y: -3.0), radius: 1.8, startAngle: .pi, endAngle: 0, clockwise: false)

        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xFFFFFF))
        ctx.setLineWidth(2.4); ctx.addPath(cane); ctx.strokePath()
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xEF4444))
        ctx.setLineWidth(1.3); ctx.setLineDash(phase: 0, lengths: [1.8, 1.8])
        ctx.addPath(cane); ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
        ctx.restoreGState()
    }

    /// 绘制喜庆烫金小红包（庆祝粒子专用）
    static func drawSleighRedPacket(in ctx: CGContext, scale: CGFloat, isDark: Bool) {
        ctx.saveGState()
        ctx.scaleBy(x: scale, y: scale)
        let rect = CGRect(x: -3.4, y: -4.4, width: 6.8, height: 8.8)
        let path = CGPath(roundedRect: rect, cornerWidth: 1.3, cornerHeight: 1.3, transform: nil)
        fillSleighStyled(
            in: ctx, path: path,
            style: SleighGradientStyle(top: 0xF87171, mid: 0xDC2626, bottom: 0x991B1B, gy0: -4.5, gy1: 4.5),
            isDark: isDark
        )
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xFDE047))
        ctx.setLineWidth(0.9)
        ctx.move(to: CGPoint(x: -3.2, y: -1.8))
        ctx.addQuadCurve(to: CGPoint(x: 3.2, y: -1.8), control: CGPoint(x: 0, y: 0.4))
        ctx.strokePath()
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFACC15))
        ctx.fillEllipse(in: CGRect(x: -1.2, y: -1.2, width: 2.4, height: 2.4))
        ctx.restoreGState()
    }

    /// 绘制 6 瓣冰晶雪花
    static func drawSleighSnowflake(in ctx: CGContext, radius r: CGFloat, color: CGColor) {
        ctx.saveGState()
        ctx.setStrokeColor(color)
        ctx.setLineWidth(max(0.85, r * 0.24))
        ctx.setLineCap(.round)
        for i in 0..<3 {
            ctx.saveGState()
            ctx.rotate(by: CGFloat(i) * .pi / 3.0)
            ctx.move(to: CGPoint(x: -r, y: 0))
            ctx.addLine(to: CGPoint(x: r, y: 0))
            ctx.strokePath()
            ctx.restoreGState()
        }
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xFFFFFF, alpha: 0.9))
        ctx.fillEllipse(in: CGRect(x: -r * 0.28, y: -r * 0.28, width: r * 0.56, height: r * 0.56))
        ctx.restoreGState()
    }

    /// 急刹铲出的 3D 小雪堆
    static func drawSleighBrakeSnowMound(in ctx: CGContext, x: CGFloat, y: CGFloat, isDark: Bool) {
        ctx.saveGState()
        ctx.translateBy(x: x, y: y)
        let mound = CGMutablePath()
        mound.move(to: CGPoint(x: -7.0, y: 0))
        mound.addQuadCurve(to: CGPoint(x: 1.5, y: -5.2), control: CGPoint(x: -3.0, y: -6.5))
        mound.addQuadCurve(to: CGPoint(x: 8.5, y: 0), control: CGPoint(x: 5.5, y: -7.2))
        mound.closeSubpath()
        fillSleighStyled(
            in: ctx, path: mound,
            style: SleighGradientStyle(top: 0xFFFFFF, mid: 0xE0F2FE, bottom: 0xBAE6FD, gy0: -7, gy1: 0),
            isDark: isDark
        )
        ctx.restoreGState()
    }
}
