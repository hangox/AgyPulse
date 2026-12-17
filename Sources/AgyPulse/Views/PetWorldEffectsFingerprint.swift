import AgyPulseCore
import CoreGraphics
import QuartzCore

/// 屋顶前后景特效层轻量指纹计算（跳过静态帧的无效 CoreGraphics 重绘与纯平移硬件复用）
enum PetWorldEffectsFingerprint {
    static func back(
        rect: CGRect,
        request: ComposerStatusBarPetRenderer.RenderRequest,
        swarmContext: ComposerStatusBarPetRenderer.SwarmWorldRenderContext,
        showSwarmFX: Bool
    ) -> Int {
        var h = Hasher()
        if showSwarmFX && swarmContext.swarmState.boat.isVisible {
            combineBoatRectAndEnv(&h, rect: rect, request: request, swarmContext: swarmContext)
            combineSwarmBoatBack(&h, rect: rect, boat: swarmContext.swarmState.boat)
            return h.finalize()
        }
        combineRectAndEnv(&h, rect: rect, request: request, showSwarmFX: showSwarmFX)
        combineBackState(&h, state: request.state)
        if showSwarmFX {
            for guest in swarmContext.swarmState.guests {
                h.combine(guest.memberName)
                h.combine(Int((guest.alpha * 50.0).rounded()))
                combineBackState(&h, state: guest.state)
            }
        }
        return h.finalize()
    }

    static func front(
        rect: CGRect,
        request: ComposerStatusBarPetRenderer.RenderRequest,
        swarmContext: ComposerStatusBarPetRenderer.SwarmWorldRenderContext,
        showSwarmFX: Bool
    ) -> Int {
        var h = Hasher()
        if showSwarmFX && swarmContext.swarmState.boat.isVisible {
            combineBoatRectAndEnv(&h, rect: rect, request: request, swarmContext: swarmContext)
            combineSwarmBoatFront(&h, rect: rect, swarmContext: swarmContext)
            return h.finalize()
        }
        combineRectAndEnv(&h, rect: rect, request: request, showSwarmFX: showSwarmFX)
        combineFrontState(&h, state: request.state)
        if let treat = request.state.activeTreat {
            h.combine(treat.kind.rawValue)
            h.combine(Int((treat.x * 2.0).rounded()))
            h.combine(Int((treat.y * 2.0).rounded()))
            h.combine(Int((treat.eatProgress * 50.0).rounded()))
            h.combine(treat.customEmoji)
        }
        h.combine(request.state.speechBubble?.text)
        h.combine(request.state.speechBubble.map { Int(($0.life * 20.0).rounded()) })
        if request.state.speechBubble != nil {
            h.combine(Int((request.state.x * 2.0).rounded()))
            h.combine(Int((request.state.y * 2.0).rounded()))
        }
        if showSwarmFX {
            combineSwarmFront(&h, swarmContext: swarmContext)
        }
        return h.finalize()
    }

    private static func combineBoatRectAndEnv(
        _ h: inout Hasher,
        rect: CGRect,
        request: ComposerStatusBarPetRenderer.RenderRequest,
        swarmContext: ComposerStatusBarPetRenderer.SwarmWorldRenderContext
    ) {
        // 常规平移时不把 rect.minX 混入内容指纹，交由 CALayer 硬件平移已有位图；仅触及容器边或有固定角标时精准重绘
        let touchesHorizontalEdge = rect.minX <= 8.0 || rect.maxX >= swarmContext.size.width - 8.0
        if touchesHorizontalEdge || swarmContext.swarmState.overflowCount > 0 {
            h.combine(Int(rect.minX.rounded()))
        }
        h.combine(Int((rect.minY * 2.0).rounded()))
        h.combine(Int((rect.width * 2.0).rounded()))
        h.combine(Int((rect.height * 2.0).rounded()))
        h.combine(request.isDark)
        h.combine(Int((request.petScale * 20.0).rounded()))
        h.combine(Int((request.scale * 4.0).rounded()))
    }

    private static func combineRectAndEnv(
        _ h: inout Hasher,
        rect: CGRect,
        request: ComposerStatusBarPetRenderer.RenderRequest,
        showSwarmFX: Bool
    ) {
        h.combine(Int((rect.minX * 2.0).rounded()))
        h.combine(Int((rect.minY * 2.0).rounded()))
        h.combine(Int((rect.width * 2.0).rounded()))
        h.combine(Int((rect.height * 2.0).rounded()))
        h.combine(request.isDark)
        h.combine(request.isCritical)
        h.combine(Int((request.petScale * 20.0).rounded()))
        h.combine(Int((request.scale * 4.0).rounded()))
        h.combine(showSwarmFX)
    }

    private static func combineBackState(_ h: inout Hasher, state: ComposerStatusBarPetState) {
        h.combine(state.footprints.count)
        for fp in state.footprints {
            h.combine(Int((fp.x * 2.0).rounded()))
            h.combine(Int((fp.life * 25.0).rounded()))
        }
        h.combine(state.ripples.count)
        for rp in state.ripples {
            h.combine(Int((rp.x * 2.0).rounded()))
            h.combine(Int((rp.radius * 2.0).rounded()))
            h.combine(Int((rp.life * 25.0).rounded()))
        }
        h.combine(state.activeShot.map { Int(($0.hoopAppearProgress * 50.0).rounded()) })
        h.combine(state.activeShot.map { Int(($0.ballWorldX * 2.0).rounded()) })
        h.combine(state.activeShot.map { Int(($0.ballWorldY * 2.0).rounded()) })
        h.combine(state.activeShot.map { Int(($0.swishTimer * 25.0).rounded()) })
    }

    private static func combineFrontState(_ h: inout Hasher, state: ComposerStatusBarPetState) {
        h.combine(state.landingDust.count)
        for d in state.landingDust {
            h.combine(Int((d.x * 2.0).rounded()))
            h.combine(Int((d.y * 2.0).rounded()))
            h.combine(Int((d.life * 25.0).rounded()))
        }
        h.combine(state.floaters.count)
        for fl in state.floaters {
            h.combine(Int((fl.x * 2.0).rounded()))
            h.combine(Int((fl.y * 2.0).rounded()))
            h.combine(Int((fl.life * 25.0).rounded()))
        }
        h.combine(state.celebrationParticles.count)
        for pt in state.celebrationParticles {
            h.combine(Int((pt.x * 2.0).rounded()))
            h.combine(Int((pt.y * 2.0).rounded()))
            h.combine(Int((pt.life * 25.0).rounded()))
        }
    }

    private static func combineSwarmBoatBack(_ h: inout Hasher, rect: CGRect, boat: SwarmBoatState) {
        h.combine(boat.isVisible)
        h.combine(boat.transitionPhase)
        h.combine(boat.direction >= 0)
        h.combine(boat.isJumpingGap)
        h.combine(Int((boat.visibility * 50.0).rounded()))
        h.combine(Int(((boat.centerX - Double(rect.minX)) * 2.0).rounded()))
        h.combine(Int((boat.hullWidth * 2.0).rounded()))
        h.combine(Int((boat.jumpY * 2.0).rounded()))
        let hasAnimatedWake = boat.transitionPhase == .entering
            || (boat.transitionPhase == .cruising && boat.seats.contains { $0.activity == .working })
        if boat.transitionPhase == .entering || boat.transitionPhase == .exiting {
            h.combine(Int((boat.transitionElapsed * 30.0).rounded()))
        }
        if hasAnimatedWake {
            h.combine(Int((boat.clockSec * 8.0).rounded()))
        }
    }

    private static func combineSwarmBoatFront(
        _ h: inout Hasher,
        rect: CGRect,
        swarmContext: ComposerStatusBarPetRenderer.SwarmWorldRenderContext
    ) {
        let boat = swarmContext.swarmState.boat
        let isTransitioning = boat.transitionPhase == .entering || boat.transitionPhase == .exiting
        let isCruisingActive = boat.transitionPhase == .cruising && boat.seats.contains { $0.activity == .working }
        h.combine(boat.isVisible)
        h.combine(boat.transitionPhase)
        h.combine(Int((boat.visibility * 50.0).rounded()))
        if isTransitioning { h.combine(Int((boat.transitionElapsed * 60.0).rounded())) }
        h.combine(Int(((boat.centerX - Double(rect.minX)) * 2.0).rounded()))
        h.combine(boat.direction >= 0)
        h.combine(Int((boat.jumpY * 2.0).rounded()))
        h.combine(Int((boat.shakeTimer * 40.0).rounded()))
        h.combine(Int((boat.hullWidth * 2.0).rounded()))
        let clockHz = isTransitioning ? 24.0 : (isCruisingActive ? 12.0 : 2.0)
        h.combine(Int((boat.clockSec * clockHz).rounded()))
        h.combine(swarmContext.hoveredMemberName)
        h.combine(swarmContext.swarmState.overflowCount)
        h.combine(swarmContext.renderStyle)
        h.combine(swarmContext.customPet?.contentFingerprint)
        h.combine(boat.drumWaves.count)
        combineSwarmBoatSeatsAndEffects(&h, boat: boat)
    }

    private static func combineSwarmBoatSeatsAndEffects(_ h: inout Hasher, boat: SwarmBoatState) {
        for seat in boat.seats {
            h.combine(seat.memberName)
            h.combine(seat.companion)
            h.combine(seat.isHost)
            h.combine(seat.activity)
            h.combine(seat.workKind)
            h.combine(seat.workLabel)
            h.combine(Int((seat.spotlightAlpha * 40.0).rounded()))
            h.combine(Int((seat.popBounce * 40.0).rounded()))
        }
        for sweep in boat.activeSweeps {
            h.combine(sweep.id)
            h.combine(Int((sweep.progress * 50.0).rounded()))
        }
        for ripple in boat.ripples {
            h.combine(ripple.id)
            h.combine(Int((ripple.progress * 40.0).rounded()))
        }
    }

    private static func combineSwarmFront(
        _ h: inout Hasher,
        swarmContext: ComposerStatusBarPetRenderer.SwarmWorldRenderContext
    ) {
        let s = swarmContext.swarmState
        h.combine(s.overflowCount)
        h.combine(swarmContext.hoveredMemberName)
        h.combine(s.coordinatorName)
        h.combine(s.focusedMemberName)
        let hostHovered = swarmContext.hoveredMemberName == s.coordinatorName
        let hostAlpha = hostHovered ? 50 : (s.hostNameTagTimer > 0 ? Int(min(1.0, s.hostNameTagTimer / 0.35) * 50.0) : 0)
        h.combine(hostAlpha)
        if hostAlpha > 0 {
            h.combine(Int((swarmContext.hostState.x * 2.0).rounded()))
            h.combine(Int((swarmContext.hostState.y * 2.0).rounded()))
        }
        for w in s.broadcastWaves {
            h.combine(Int((w.x * 2.0).rounded()))
            h.combine(Int((w.radius * 2.0).rounded()))
            h.combine(Int((w.life * 25.0).rounded()))
        }
        for p in s.projectiles {
            h.combine(Int((p.x * 2.0).rounded()))
            h.combine(Int((p.y * 2.0).rounded()))
            h.combine(Int((p.spinAngle * 20.0).rounded()))
        }
        for g in s.guests {
            h.combine(g.memberName)
            h.combine(g.isExiting)
            h.combine(Int((g.alpha * 50.0).rounded()))
            h.combine(Int((g.roofEmergenceVisibility * 50.0).rounded()))
            let hovered = swarmContext.hoveredMemberName == g.memberName
            let tagAlpha = hovered ? 50 : (g.nameTagTimer > 0 ? Int(min(1.0, g.nameTagTimer / 0.35) * 50.0) : 0)
            h.combine(tagAlpha)
            if tagAlpha > 0 {
                h.combine(Int((g.state.x * 2.0).rounded()))
                h.combine(Int(((g.state.y + max(0.0, g.spawnDropOffsetY)) * 2.0).rounded()))
            }
            combineFrontState(&h, state: g.state)
        }
    }
}
