import AgyPulseCore
import AppKit
import CoreGraphics

/// 中国龙舟 2.5D 拆件主舞台编排与水底接触影绘制扩展
extension ComposerStatusBarPetRenderer {
    private struct SeatGlowDrawTarget {
        let seat: SwarmBoatSeat
        let localX: CGFloat
        let slotW: CGFloat
    }
    struct DragonBoatStageLayout {
        let boat: SwarmBoatState
        let metrics: SwarmDragonBoatMetrics
        let parade: BoatCrewParadeFrame
        let scaledBundle: SwarmDragonBoatScaledBundle?
        let ps: CGFloat
        let cx: CGFloat
        let baseY: CGFloat
        let y0: CGFloat
        let rimOffset: CGFloat
        let totalW: CGFloat
        let anyWorking: Bool
        let beatPhase: Double
        let lightsOn: Bool
    }

    /// 绘制龙舟水底柔和接触影、入场集结水波线或跃过裂口的水波光桥
    static func drawSwarmBoatBackShadow(in ctx: CGContext, context: SwarmWorldRenderContext) {
        let boat = context.swarmState.boat
        guard boat.isVisible, boat.visibility > 0.02 || boat.transitionPhase == .exiting else { return }
        let ps = max(0.5, context.petScale)
        let metrics = SwarmDragonBoatMetrics.compute(crewCount: boat.seats.count)
        let parade = resolveCrewParadeFrame(boat: boat, metrics: metrics, roofY: context.roofY, ps: ps)

        if parade.waterTrackAlpha > 0.02 {
            drawWaterAssemblyTrack(in: ctx, boat: boat, metrics: metrics, context: context, trackAlpha: parade.waterTrackAlpha)
        }
        if boat.isJumpingGap {
            drawSplitGapWaterBridge(in: ctx, boat: boat, metrics: metrics, context: context, alpha: parade.boatAlpha)
            return
        }
        guard parade.boatAlpha > 0.03 else { return }
        drawBoatWaterShadowAndWake(
            in: ctx, boat: boat, metrics: metrics, context: context, alpha: CGFloat(parade.boatAlpha)
        )
    }

    /// 绘制完整龙舟舞台：后层龙舟 → 舱位光效 → 原生小人 → 红鼓与双鼓槌 → 前船帮 → 木桨水花 → 龙头灯笼 → 船外接力小人 → 标牌
    static func drawSwarmBoatWorld(in ctx: CGContext, context: SwarmWorldRenderContext) {
        let boat = context.swarmState.boat
        guard boat.isVisible else { return }
        let layout = buildDragonBoatStageLayout(boat: boat, context: context)
        let shakeX = layout.cx - CGFloat(boat.centerX)

        ctx.saveGState()
        ctx.clip(to: CGRect(x: 0, y: 0, width: context.size.width, height: context.roofY + 4.0))
        ctx.interpolationQuality = .low

        if layout.parade.boatAlpha > 0.01 {
            drawMirroredBoatAssembly(in: ctx, layout: layout, context: context)
        }
        for (idx, seat) in boat.seats.enumerated() where idx < layout.parade.members.count {
            let member = layout.parade.members[idx]
            let input = BoatExternalPetDrawInput(
                seat: seat, memberState: member, boat: boat, context: context
            )
            drawBoatExternalNativePet(in: ctx, input: input)
            if member.visible, member.inSeat, let bubble = member.bubbleText, !bubble.isEmpty {
                let seatFootY = resolveSeatFootY(
                    seat: seat, metrics: layout.metrics, roofY: context.roofY, ps: layout.ps, isLeader: idx == 0
                )
                let wx = CGFloat(boat.worldX(forLocalOffsetX: seat.localOffsetX, petScale: Double(layout.ps)))
                let spec = ParadeBubbleSpec(
                    text: bubble, x: wx, topY: CGFloat(seatFootY) - 38.0 * layout.ps,
                    alpha: member.alpha, ps: layout.ps, isDark: context.isDark,
                    containerWidth: context.size.width
                )
                drawParadeBubble(in: ctx, spec: spec)
            }
        }
        drawSleepZsInWorld(in: ctx, layout: layout, isDark: context.isDark)

        let effectLayout = BoatEffectLayout(baseY: layout.baseY, shakeX: shakeX, ps: layout.ps, isDark: context.isDark)
        drawSwarmBoatSweepsAndRipples(in: ctx, boat: boat, layout: effectLayout)
        ctx.restoreGState()

        if layout.parade.calloutAlpha > 0.05 && layout.parade.boatAlpha > 0.25 {
            ctx.saveGState()
            ctx.setAlpha(CGFloat(layout.parade.calloutAlpha))
            drawSwarmBoatCallouts(in: ctx, context: context, boat: boat, baseY: layout.y0 + layout.rimOffset)
            ctx.restoreGState()
        }
    }
}

private extension ComposerStatusBarPetRenderer {
    static func buildDragonBoatStageLayout(
        boat: SwarmBoatState, context: SwarmWorldRenderContext
    ) -> DragonBoatStageLayout {
        let ps = max(0.5, context.petScale)
        let metrics = SwarmDragonBoatMetrics.compute(crewCount: boat.seats.count)
        let parade = resolveCrewParadeFrame(boat: boat, metrics: metrics, roofY: context.roofY, ps: ps)
        let gentleBob = boat.transitionPhase == .cruising && !boat.isJumpingGap
            ? sin(boat.clockSec * 2.4) * 0.5
            : 0.0
        let shakeX = boat.shakeTimer > 0
            ? sin(boat.clockSec * 52.0) * 1.5 * (boat.shakeTimer / 0.45)
            : 0.0
        let cx = CGFloat(boat.centerX + shakeX)
        let baseY = context.roofY - CGFloat(boat.jumpY + gentleBob - parade.bounceDipY) * ps
        let boatH = CGFloat(SwarmDragonBoatMetrics.boatHeight) * ps
        return DragonBoatStageLayout(
            boat: boat,
            metrics: metrics,
            parade: parade,
            scaledBundle: SwarmDragonBoatRenderCache.shared.bundle(metrics: metrics, context: context),
            ps: ps,
            cx: cx,
            baseY: baseY,
            y0: baseY - boatH,
            rimOffset: CGFloat(metrics.frontRimOffset) * ps,
            totalW: CGFloat(metrics.totalWidth) * ps,
            anyWorking: boat.transitionPhase != .exiting && boat.seats.contains { $0.activity == .working },
            beatPhase: boat.clockSec * 4.8,
            lightsOn: context.isDark
        )
    }

    static func drawMirroredBoatAssembly(
        in ctx: CGContext, layout: DragonBoatStageLayout, context: SwarmWorldRenderContext
    ) {
        ctx.saveGState()
        ctx.translateBy(x: layout.cx, y: 0)
        if layout.boat.direction < 0 {
            ctx.scaleBy(x: -1.0, y: 1.0)
        }
        drawDragonBoatBackHull(in: ctx, layout: layout)
        drawSeatedCrewWithSpotlights(in: ctx, layout: layout, context: context)
        drawLeaderDrumAndSticks(in: ctx, layout: layout, isDark: context.isDark)
        drawDragonBoatFrontRim(in: ctx, layout: layout)
        drawPaddlerOarsAndSplashes(in: ctx, layout: layout, isDark: context.isDark)
        drawBowLantern(in: ctx, layout: layout)
        ctx.restoreGState()
    }

    static func drawDragonBoatBackHull(in ctx: CGContext, layout: DragonBoatStageLayout) {
        let ps = layout.ps
        let x0 = -layout.totalW * 0.5
        ctx.saveGState()
        ctx.setAlpha(CGFloat(layout.parade.boatAlpha * 0.97))
        if let bundle = layout.scaledBundle {
            let m = bundle.hullMargin
            drawFlippedCGImage(
                in: ctx, image: bundle.backHullImage,
                rect: CGRect(x: x0 - m, y: layout.y0 - m, width: bundle.hullSize.width, height: bundle.hullSize.height)
            )
        } else {
            let fallbackRect = CGRect(
                x: x0 + 6.0 * ps, y: layout.y0 + layout.rimOffset - 4.0 * ps,
                width: layout.totalW - 12.0 * ps, height: 14.0 * ps
            )
            ctx.setFillColor(PetEmoji3DPalette.cgColor(0x94A3B8))
            ctx.fill(fallbackRect)
        }
        ctx.restoreGState()
    }

    static func drawDragonBoatFrontRim(in ctx: CGContext, layout: DragonBoatStageLayout) {
        guard let bundle = layout.scaledBundle else { return }
        let m = bundle.hullMargin
        let x0 = -layout.totalW * 0.5
        ctx.saveGState()
        ctx.setAlpha(CGFloat(layout.parade.boatAlpha))
        drawFlippedCGImage(
            in: ctx, image: bundle.frontRimImage,
            rect: CGRect(x: x0 - m, y: layout.y0 - m, width: bundle.hullSize.width, height: bundle.hullSize.height)
        )
        ctx.restoreGState()
    }

    static func drawSeatedCrewWithSpotlights(in ctx: CGContext, layout: DragonBoatStageLayout, context: SwarmWorldRenderContext) {
        let ps = layout.ps
        let slotW = CGFloat(layout.metrics.seatSpacing * 0.92) * ps
        for (idx, seat) in layout.boat.seats.enumerated() where idx < layout.parade.members.count {
            let member = layout.parade.members[idx]
            guard member.visible, member.inSeat else { continue }
            let localX = CGFloat(seat.localOffsetX) * ps
            let target = SeatGlowDrawTarget(seat: seat, localX: localX, slotW: slotW)
            drawSeatGlowOrSpotlight(in: ctx, target: target, layout: layout, context: context)
            drawBoatSeatedNativePet(
                in: ctx,
                input: BoatSeatDrawInput(
                    seat: seat, localX: localX, memberState: member, index: idx,
                    y0: layout.y0, metrics: layout.metrics, ps: ps,
                    anyWorking: layout.anyWorking, beatPhase: layout.beatPhase,
                    lightsOn: layout.lightsOn, context: context
                )
            )
        }
    }

    private static func drawSeatGlowOrSpotlight(
        in ctx: CGContext,
        target: SeatGlowDrawTarget,
        layout: DragonBoatStageLayout,
        context: SwarmWorldRenderContext
    ) {
        let seat = target.seat
        let intensity = seat.spotlightAlpha * layout.parade.lightAlpha * layout.parade.boatAlpha
        guard intensity > 0.03 else { return }
        let req = SwarmDragonBoatRenderCache.SeatGlowRequest(
            workKind: seat.workKind,
            slotWidth: target.slotW,
            rimOffset: layout.rimOffset,
            ps: layout.ps,
            isDark: layout.lightsOn,
            backingScale: context.backingScale,
            colorSpace: context.colorSpace
        )
        guard let glow = SwarmDragonBoatRenderCache.shared.seatGlowImage(for: req) else { return }
        let rect = CGRect(
            x: (target.localX - glow.anchorOffset.x).rounded(),
            y: (layout.y0 - glow.anchorOffset.y).rounded(),
            width: glow.size.width,
            height: glow.size.height
        )
        ctx.saveGState()
        ctx.setAlpha(CGFloat(intensity))
        drawFlippedCGImage(in: ctx, image: glow.image, rect: rect)
        ctx.restoreGState()
    }
}
