import AgyPulseCore
import AppKit
import CoreGraphics

/// 中国龙舟水底投影/尾波、Leader 红漆大鼓、木桨水花与龙头灯笼绘制扩展
extension ComposerStatusBarPetRenderer {
    static func drawWaterAssemblyTrack(
        in ctx: CGContext, boat: SwarmBoatState, metrics: SwarmDragonBoatMetrics, context: SwarmWorldRenderContext, trackAlpha: Double
    ) {
        let ps = max(0.5, context.petScale)
        let halfSpan = CGFloat(metrics.totalWidth) * ps * 0.58
        let cx = CGFloat(boat.centerX)
        let roofY = context.roofY
        let color = PetEmoji3DPalette.cgColor(context.isDark ? 0x38BDF8 : 0x0284C7)
        let peakAlpha = CGFloat((context.isDark ? 0.62 : 0.45) * trackAlpha)
        guard let gradient = CGGradient(
            colorsSpace: rgbSpace,
            colors: [color.copy(alpha: 0.0) ?? color, color.copy(alpha: peakAlpha) ?? color, color.copy(alpha: 0.0) ?? color] as CFArray,
            locations: [0.0, 0.5, 1.0]
        ) else { return }
        ctx.saveGState()
        ctx.setLineWidth(2.0 * ps)
        ctx.move(to: CGPoint(x: cx - halfSpan, y: roofY - 1.0))
        ctx.addLine(to: CGPoint(x: cx + halfSpan, y: roofY - 1.0))
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        ctx.drawLinearGradient(gradient, start: CGPoint(x: cx - halfSpan, y: roofY), end: CGPoint(x: cx + halfSpan, y: roofY), options: [])
        ctx.restoreGState()
    }

    static func drawSplitGapWaterBridge(
        in ctx: CGContext, boat: SwarmBoatState, metrics: SwarmDragonBoatMetrics, context: SwarmWorldRenderContext, alpha: Double
    ) {
        let ps = max(0.5, context.petScale)
        let cx = CGFloat(boat.centerX)
        let span = CGFloat(metrics.midWidth * 0.85) * ps
        let roofY = context.roofY
        let colorHex: UInt32 = context.isDark ? 0x38BDF8 : 0x0284C7
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(colorHex, alpha: 0.24 * alpha))
        ctx.setLineWidth(3.8 * ps)
        ctx.move(to: CGPoint(x: cx - span, y: roofY - 1.0))
        ctx.addQuadCurve(to: CGPoint(x: cx + span, y: roofY - 1.0), control: CGPoint(x: cx, y: roofY - 10.0 * ps))
        ctx.strokePath()
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(colorHex, alpha: 0.68 * alpha))
        ctx.setLineWidth(1.3 * ps)
        ctx.move(to: CGPoint(x: cx - span, y: roofY - 1.0))
        ctx.addQuadCurve(to: CGPoint(x: cx + span, y: roofY - 1.0), control: CGPoint(x: cx, y: roofY - 10.0 * ps))
        ctx.strokePath()
        ctx.restoreGState()
    }

    static func drawBoatWaterShadowAndWake(
        in ctx: CGContext, boat: SwarmBoatState, metrics: SwarmDragonBoatMetrics, context: SwarmWorldRenderContext, alpha: CGFloat
    ) {
        let ps = max(0.5, context.petScale)
        let cx = CGFloat(boat.centerX)
        let roofY = context.roofY
        let width = CGFloat(metrics.totalWidth) * ps * alpha
        let halfW = max(8.0, width * 0.50)
        let shadowRect = CGRect(x: cx - halfW, y: roofY - 1.6 * ps, width: halfW * 2.0, height: 4.0 * ps)
        ctx.saveGState()
        let shadowColor: CGColor
        if context.isDark {
            shadowColor = PetEmoji3DPalette.cgColor(0x38BDF8, alpha: Double(alpha) * 0.14)
        } else {
            shadowColor = PetEmoji3DPalette.cgColor(0x0EA5E9, alpha: Double(alpha) * 0.08)
        }
        ctx.setFillColor(shadowColor)
        ctx.fillEllipse(in: shadowRect)
        ctx.restoreGState()

        guard boat.transitionPhase == .cruising, boat.seats.contains(where: { $0.activity == .working }) else {
            return
        }
        let wakeHex: UInt32 = context.isDark ? 0x7DD3FC : 0x0284C7
        let dir = CGFloat(boat.directionSign)
        let tailX = cx - dir * width * 0.44
        let phaseOff = CGFloat((boat.clockSec * 14.0).truncatingRemainder(dividingBy: 9.0))
        ctx.saveGState()
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(wakeHex, alpha: Double(alpha) * 0.22))
        ctx.setLineWidth(1.0 * ps)
        ctx.setLineCap(.round)
        for idx in 0 ..< 2 {
            let rx = tailX - dir * (CGFloat(idx) * 8.0 + phaseOff * 0.5) * ps
            ctx.move(to: CGPoint(x: rx, y: roofY - 1.0 * ps))
            ctx.addLine(to: CGPoint(x: rx - dir * 5.5 * ps, y: roofY - 1.0 * ps))
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    static func drawLeaderDrumAndSticks(in ctx: CGContext, layout: DragonBoatStageLayout, isDark: Bool) {
        guard let bundle = layout.scaledBundle, layout.parade.boatAlpha > 0.04 else { return }
        let ps = layout.ps
        let dx = CGFloat(layout.metrics.drumLocalX) * ps
        let drumSize = bundle.drumSize
        let beatHit = layout.anyWorking ? pow(abs(sin(layout.beatPhase)), 6.0) : 0.0
        let drumTopY = layout.y0 + layout.rimOffset - drumSize.height * 0.72

        drawDrumWaveArcs(in: ctx, dx: dx, drumTopY: drumTopY, layout: layout)

        ctx.saveGState()
        ctx.setAlpha(CGFloat(layout.parade.boatAlpha))
        ctx.translateBy(x: dx, y: drumTopY + drumSize.height * 0.5)
        ctx.scaleBy(x: CGFloat(1.0 + beatHit * 0.05), y: CGFloat(1.0 - beatHit * 0.06))
        drawFlippedCGImage(
            in: ctx, image: bundle.drumImage,
            rect: CGRect(x: -drumSize.width * 0.5, y: -drumSize.height * 0.5, width: drumSize.width, height: drumSize.height)
        )
        ctx.restoreGState()

        drawDrumsticks(in: ctx, layout: layout, isDark: isDark)
    }

    static func drawPaddlerOarsAndSplashes(in ctx: CGContext, layout: DragonBoatStageLayout, isDark: Bool) {
        guard let bundle = layout.scaledBundle, layout.parade.oarAlpha > 0.04 else { return }
        let ps = layout.ps
        let oarSize = bundle.oarSize
        let pivotY = layout.y0 + layout.rimOffset + 1.5 * ps

        for idx in 1 ..< layout.boat.seats.count where idx < layout.parade.members.count {
            let seat = layout.boat.seats[idx]
            let member = layout.parade.members[idx]
            guard member.visible, member.inSeat else { continue }
            let pivotX = CGFloat(seat.localOffsetX) * ps + 3.5 * ps
            if layout.boat.transitionPhase != .exiting && seat.activity == .working {
                let oarInput = ActiveOarDrawInput(
                    oarImg: bundle.oarImage, oarSize: oarSize,
                    pivot: CGPoint(x: pivotX, y: pivotY), index: idx, alpha: member.alpha
                )
                drawActiveOarAndSplash(in: ctx, input: oarInput, layout: layout, isDark: isDark)
            } else {
                ctx.saveGState()
                ctx.setAlpha(CGFloat(layout.parade.boatAlpha * layout.parade.oarAlpha * member.alpha * 0.38))
                ctx.translateBy(x: pivotX, y: pivotY)
                ctx.rotate(by: -0.95)
                let rect = CGRect(
                    x: -oarSize.width * 0.5, y: -oarSize.height * 0.34,
                    width: oarSize.width, height: oarSize.height
                )
                drawFlippedCGImage(in: ctx, image: bundle.oarImage, rect: rect)
                ctx.restoreGState()
            }
        }
    }

    static func drawBowLantern(in ctx: CGContext, layout: DragonBoatStageLayout) {
        guard let bundle = layout.scaledBundle else { return }
        let ps = layout.ps
        let boatH = CGFloat(SwarmDragonBoatMetrics.boatHeight) * ps
        let lx = layout.totalW * 0.5 - CGFloat(SwarmDragonBoatMetrics.lanternFromBowEdge) * ps
        let ly = layout.y0 + boatH * CGFloat(SwarmDragonBoatMetrics.lanternYRatio)

        ctx.saveGState()
        if layout.lightsOn && layout.parade.lightAlpha > 0.05 {
            let litSize = bundle.lanternLitSize
            let glowM = bundle.lanternGlowMargin
            ctx.setAlpha(CGFloat(layout.parade.boatAlpha * layout.parade.lightAlpha))
            drawFlippedCGImage(
                in: ctx, image: bundle.lanternLitImage,
                rect: CGRect(x: lx - litSize.width * 0.5, y: ly - glowM, width: litSize.width, height: litSize.height)
            )
        } else {
            let offSize = bundle.lanternOffSize
            ctx.setAlpha(CGFloat(layout.parade.boatAlpha) * (layout.lightsOn ? 1.0 : 0.92))
            drawFlippedCGImage(
                in: ctx, image: bundle.lanternOffImage,
                rect: CGRect(x: lx - offSize.width * 0.5, y: ly, width: offSize.width, height: offSize.height)
            )
        }
        ctx.restoreGState()
    }

    static func drawSleepZsInWorld(in ctx: CGContext, layout: DragonBoatStageLayout, isDark: Bool) {
        guard let bundle = layout.scaledBundle else { return }
        _ = isDark
        let ps = layout.ps
        for (idx, seat) in layout.boat.seats.enumerated() where idx < layout.parade.members.count {
            let member = layout.parade.members[idx]
            guard member.visible, member.inSeat else { continue }
            let isSleeping = idx == 0 ? (!layout.anyWorking && seat.activity != .working) : (seat.activity != .working)
            guard isSleeping, sin(layout.boat.clockSec * 2.1 + Double(idx)) > 0.25 else { continue }
            let wx = CGFloat(layout.boat.worldX(forLocalOffsetX: seat.localOffsetX, petScale: Double(ps)))
            let wy = layout.y0 + layout.rimOffset - 23.0 * ps
            ctx.saveGState()
            ctx.setAlpha(CGFloat(layout.parade.boatAlpha * member.alpha))
            drawFlippedCGImage(
                in: ctx, image: bundle.sleepZImage,
                rect: CGRect(x: wx + 5.5 * ps, y: wy, width: bundle.sleepZSize.width, height: bundle.sleepZSize.height)
            )
            ctx.restoreGState()
        }
    }

    static func drawParadeBubble(in ctx: CGContext, spec: ParadeBubbleSpec) {
        let fg = NSColor(cgColor: PetEmoji3DPalette.cgColor(spec.isDark ? 0xEEF3FA : 0x0F172A)) ?? .labelColor
        let attr = NSAttributedString(
            string: spec.text,
            attributes: [.font: NSFont.systemFont(ofSize: 8.5 * spec.ps, weight: .semibold), .foregroundColor: fg]
        )
        let sz = attr.size()
        let bw = ceil(sz.width) + 12.0 * spec.ps
        let bh = 15.0 * spec.ps
        let rawX = spec.x - bw * 0.5
        let clampedX = spec.containerWidth > bw + 8.0
            ? min(max(4.0, rawX), spec.containerWidth - bw - 4.0)
            : max(4.0, rawX)
        let rect = CGRect(x: clampedX, y: max(2.0, spec.topY), width: bw, height: bh)
        let path = CGPath(roundedRect: rect, cornerWidth: bh * 0.5, cornerHeight: bh * 0.5, transform: nil)
        ctx.saveGState()
        ctx.setAlpha(CGFloat(spec.alpha))
        ctx.setFillColor(PetEmoji3DPalette.cgColor(spec.isDark ? 0x141B28 : 0xFFFFFF, alpha: spec.isDark ? 0.92 : 0.96))
        ctx.addPath(path)
        ctx.fillPath()
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(spec.isDark ? 0x4DA3FF : 0x0B7AF0, alpha: 0.58))
        ctx.setLineWidth(1.0)
        ctx.addPath(path)
        ctx.strokePath()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        attr.draw(at: NSPoint(x: rect.minX + 6.0 * spec.ps, y: rect.minY + (rect.height - sz.height) * 0.5 - 0.5))
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
    }
}

private extension ComposerStatusBarPetRenderer {
    struct ActiveOarDrawInput {
        let oarImg: CGImage
        let oarSize: CGSize
        let pivot: CGPoint
        let index: Int
        let alpha: Double
    }

    static func drawDrumWaveArcs(in ctx: CGContext, dx: CGFloat, drumTopY: CGFloat, layout: DragonBoatStageLayout) {
        let ps = layout.ps
        for wave in layout.boat.drumWaves {
            let wp = CGFloat(wave.progress)
            let radius = (3.0 + wp * 9.0) * ps
            let alpha = Double(1.0 - wp) * 0.65 * layout.parade.boatAlpha
            let waveCol = PetEmoji3DPalette.cgColor(layout.lightsOn ? 0x7DD3FC : 0x0284C7, alpha: alpha)
            let cy = drumTopY + 1.0 * ps
            ctx.saveGState()
            ctx.setStrokeColor(waveCol)
            ctx.setLineWidth(1.1 * ps)
            ctx.move(to: CGPoint(x: dx - radius * 0.85, y: cy - radius * 0.45))
            ctx.addQuadCurve(to: CGPoint(x: dx + radius * 0.85, y: cy - radius * 0.45), control: CGPoint(x: dx, y: cy - radius * 1.35))
            ctx.strokePath()
            ctx.restoreGState()
        }
    }

    static func drawDrumsticks(in ctx: CGContext, layout: DragonBoatStageLayout, isDark: Bool) {
        let ps = layout.ps
        let leaderLocalX = CGFloat(layout.boat.seats.first?.localOffsetX ?? layout.metrics.seatLocalXs.first ?? 0.0) * ps
        let stickLen = 10.5 * ps
        let activeDrum = layout.anyWorking && (layout.parade.members.first?.inSeat == true)
        for sIdx in 0 ..< 2 {
            let waveSign = sIdx == 0 ? -sin(layout.beatPhase) : sin(layout.beatPhase)
            let armAngle = CGFloat(activeDrum ? (waveSign * 0.52 + 0.35) : 0.85)
            let handX = leaderLocalX - 5.0 * ps
            let handY = layout.y0 + layout.rimOffset - CGFloat(sIdx == 0 ? 5.5 : 4.2) * ps
            ctx.saveGState()
            ctx.setAlpha(CGFloat(layout.parade.boatAlpha) * (activeDrum ? 1.0 : 0.45))
            ctx.translateBy(x: handX, y: handY)
            ctx.rotate(by: armAngle)
            ctx.setStrokeColor(PetEmoji3DPalette.cgColor(isDark ? 0xCBD5E1 : 0x475569))
            ctx.setLineWidth(1.45 * ps)
            ctx.setLineCap(.round)
            ctx.move(to: .zero)
            ctx.addLine(to: CGPoint(x: -stickLen, y: -stickLen * 0.32))
            ctx.strokePath()
            ctx.setFillColor(PetEmoji3DPalette.cgColor(isDark ? 0x7DD3FC : 0x0284C7))
            let headR = 1.45 * ps
            ctx.fillEllipse(in: CGRect(x: -stickLen - headR, y: -stickLen * 0.32 - headR, width: headR * 2.0, height: headR * 2.0))
            ctx.restoreGState()
        }
    }

    static func drawActiveOarAndSplash(
        in ctx: CGContext,
        input: ActiveOarDrawInput,
        layout: DragonBoatStageLayout,
        isDark: Bool
    ) {
        let ps = layout.ps
        let phase = layout.beatPhase - Double(input.index) * 0.24
        let swingAngle = CGFloat(sin(phase) * 0.44 + 0.14)
        let dipY = CGFloat(cos(phase) * 1.3) * ps
        ctx.saveGState()
        ctx.setAlpha(CGFloat(layout.parade.boatAlpha * layout.parade.oarAlpha * input.alpha))
        ctx.translateBy(x: input.pivot.x, y: input.pivot.y + dipY)
        ctx.rotate(by: swingAngle)
        let oarRect = CGRect(
            x: -input.oarSize.width * 0.5, y: -input.oarSize.height * 0.28,
            width: input.oarSize.width, height: input.oarSize.height
        )
        drawFlippedCGImage(in: ctx, image: input.oarImg, rect: oarRect)
        ctx.restoreGState()

        guard cos(phase) > 0.35, layout.boat.transitionPhase == .cruising, !layout.boat.isJumpingGap else {
            return
        }
        let bladeX = input.pivot.x - sin(swingAngle) * input.oarSize.height * 0.65
        let splashA = (cos(phase) - 0.35) * 1.1 * layout.parade.boatAlpha
        ctx.saveGState()
        ctx.setFillColor(PetEmoji3DPalette.cgColor(isDark ? 0xBAE6FD : 0x0EA5E9, alpha: (isDark ? 0.46 : 0.42) * splashA))
        ctx.fillEllipse(in: CGRect(x: bladeX - 1.3 * ps, y: layout.baseY - 1.8 * ps, width: 2.6 * ps, height: 2.6 * ps))
        ctx.fillEllipse(in: CGRect(x: bladeX - 3.5 * ps, y: layout.baseY - 2.3 * ps, width: 1.8 * ps, height: 1.8 * ps))
        ctx.restoreGState()
    }
}
