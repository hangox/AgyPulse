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

    /// 船帮之前的动态前景与船外转场共用一块透明画布。
    static func drawSwarmBoatWorld(in ctx: CGContext, context: SwarmWorldRenderContext, layout: DragonBoatStageLayout) {
        let boat = layout.boat
        let shakeX = layout.cx - CGFloat(boat.centerX)

        ctx.saveGState()
        ctx.clip(to: CGRect(x: 0, y: 0, width: context.size.width, height: context.roofY + 4.0))
        ctx.interpolationQuality = .low

        if layout.parade.boatAlpha > 0.01 {
            drawMirroredBoatAssembly(in: ctx, layout: layout) {
                drawPaddlerOarsAndSplashes(in: ctx, layout: layout, isDark: context.isDark)
                drawBowLantern(in: ctx, layout: layout)
            }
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
    }

    static func drawBoatCrew(in ctx: CGContext, context: SwarmWorldRenderContext, layout: DragonBoatStageLayout) {
        guard layout.parade.boatAlpha > 0.01 else { return }
        drawMirroredBoatAssembly(in: ctx, layout: layout) {
            if layout.scaledBundle == nil {
                ctx.saveGState()
                ctx.setAlpha(CGFloat(layout.parade.boatAlpha * 0.97))
                ctx.setFillColor(PetEmoji3DPalette.cgColor(0x94A3B8))
                ctx.fill(CGRect(
                    x: -layout.totalW * 0.5 + 6 * layout.ps, y: layout.y0 + layout.rimOffset - 4 * layout.ps,
                    width: layout.totalW - 12 * layout.ps, height: 14 * layout.ps
                ))
                ctx.restoreGState()
            }
            drawSeatedCrewWithSpotlights(in: ctx, layout: layout, context: context)
            drawLeaderDrumAndSticks(in: ctx, layout: layout, isDark: context.isDark)
        }
    }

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

    private static func drawMirroredBoatAssembly(
        in ctx: CGContext, layout: DragonBoatStageLayout, draw: () -> Void
    ) {
        ctx.saveGState()
        ctx.interpolationQuality = .low
        ctx.translateBy(x: layout.cx, y: 0)
        if layout.boat.direction < 0 { ctx.scaleBy(x: -1, y: 1) }
        draw()
        ctx.restoreGState()
    }

    private static func drawSeatedCrewWithSpotlights(in ctx: CGContext, layout: DragonBoatStageLayout, context: SwarmWorldRenderContext) {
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
