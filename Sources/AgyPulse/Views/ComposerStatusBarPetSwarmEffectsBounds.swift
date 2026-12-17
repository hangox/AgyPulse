import AgyPulseCore
import CoreGraphics

/// Swarm 多宠与龙舟前景/背景特效世界包围盒及指纹计算（独立拆分以保持文件精简）
enum ComposerStatusBarPetSwarmEffectsBounds {
    static func backEffectsRect(context: ComposerStatusBarPetRenderer.SwarmWorldRenderContext) -> CGRect? {
        guard context.size.width > 1, context.size.height > 1 else { return nil }
        if context.swarmState.boat.isVisible {
            let boat = context.swarmState.boat
            let ps = max(0.5, context.petScale)
            let halfW = CGFloat(boat.hullWidth * 0.58) * ps + 28.0 * ps
            let height = (boat.isJumpingGap ? 20.0 : 12.0) * ps
            let topOffset = (boat.isJumpingGap ? 14.0 : 6.0) * ps
            let rect = CGRect(
                x: CGFloat(boat.centerX) - halfW,
                y: max(0, context.roofY - topOffset),
                width: halfW * 2.0,
                height: height
            )
            return clampToContainer(rect, containerSize: context.size)
        }
        var unionRect = CGRect.null
        for guest in context.swarmState.guests {
            if let guestRect = ComposerStatusBarPetEffectsBounds.backEffectsRect(
                state: guest.state, roofY: context.roofY, containerSize: context.size, petScale: context.petScale
            ) {
                unionRect = unionRect.union(guestRect)
            }
        }
        return clampToContainer(unionRect, containerSize: context.size)
    }

    static func frontEffectsRect(context: ComposerStatusBarPetRenderer.SwarmWorldRenderContext) -> CGRect? {
        guard context.size.width > 1, context.size.height > 1 else { return nil }
        let ps = max(0.5, context.petScale)
        if context.swarmState.boat.isVisible {
            return boatFrontEffectsRect(context: context, ps: ps)
        }

        var unionRect = CGRect.null
        for guest in context.swarmState.guests {
            unionRect = unionRect.union(guestEffectsRect(guest, roofY: context.roofY))
            if guest.nameTagTimer > 0 || context.hoveredMemberName == guest.memberName {
                let elev = guest.state.y + guest.spawnDropOffsetY
                unionRect = unionRect.union(nameTagRect(x: guest.state.x, elevationY: elev, roofY: context.roofY, ps: ps))
            }
        }
        if context.swarmState.hostNameTagTimer > 0 || context.hoveredMemberName == context.swarmState.coordinatorName {
            unionRect = unionRect.union(nameTagRect(x: context.hostState.x, elevationY: context.hostState.y, roofY: context.roofY, ps: ps))
        }
        for wave in context.swarmState.broadcastWaves {
            let r = wave.maxRadius + 8.0
            let rect = CGRect(x: wave.x - r, y: Double(context.roofY) - 24.0 * Double(ps), width: r * 2.0, height: 28.0 * Double(ps))
            unionRect = unionRect.union(rect)
        }
        for projectile in context.swarmState.projectiles {
            unionRect = unionRect.union(projectileRect(projectile, roofY: context.roofY, ps: ps))
        }
        if context.swarmState.overflowCount > 0 {
            let badgeRect = CGRect(
                x: max(0, context.size.width - 54.0 * ps), y: max(0, context.roofY - 34.0 * ps),
                width: 54.0 * ps, height: 28.0 * ps
            )
            unionRect = unionRect.union(badgeRect)
        }
        return clampToContainer(unionRect, containerSize: context.size)
    }

    private static func boatFrontEffectsRect(
        context: ComposerStatusBarPetRenderer.SwarmWorldRenderContext, ps: CGFloat
    ) -> CGRect? {
        let boat = context.swarmState.boat
        let isTransitioning = boat.transitionPhase == .entering || boat.transitionPhase == .exiting
        let calloutCount = boat.seats.filter {
            $0.activity == .working || context.hoveredMemberName == $0.memberName
        }.count
        let extraPad: CGFloat = isTransitioning
            ? 130.0
            : (calloutCount == 0 ? 28.0 : (calloutCount <= 2 ? 76.0 : 118.0))
        let halfSpan = CGFloat(boat.hullWidth * 0.5) * ps + extraPad * ps
        let minX = max(0.0, CGFloat(boat.centerX) - halfSpan)
        let maxX = min(context.size.width, CGFloat(boat.centerX) + halfSpan)
        var rect = CGRect(x: minX, y: 0, width: max(1.0, maxX - minX), height: context.roofY + 6.0)
        if context.swarmState.overflowCount > 0 {
            let badgeRect = CGRect(
                x: max(0, context.size.width - 54.0 * ps), y: max(0, context.roofY - 34.0 * ps),
                width: 54.0 * ps, height: 28.0 * ps
            )
            rect = rect.union(badgeRect)
        }
        return clampToContainer(rect, containerSize: context.size)
    }

    private static func guestEffectsRect(_ guest: SwarmPetMemberRuntime, roofY: CGFloat) -> CGRect {
        var rect = CGRect.null
        for fl in guest.state.floaters {
            rect = rect.union(CGRect(x: fl.x - 20.0, y: Double(roofY) - fl.y - 22.0, width: 44.0, height: 30.0))
        }
        for pt in guest.state.celebrationParticles {
            let pad = max(8.0, pt.size + 4.5)
            rect = rect.union(CGRect(x: pt.x - pad, y: Double(roofY) - pt.y - pad, width: pad * 2.0, height: pad * 2.0))
        }
        return rect
    }

    private static func nameTagRect(x: Double, elevationY: Double, roofY: CGFloat, ps: CGFloat) -> CGRect {
        let topY = Double(roofY) - (elevationY + 82.0) * Double(ps)
        return CGRect(x: x - 68.0 * Double(ps), y: max(0, topY), width: 136.0 * Double(ps), height: 64.0 * Double(ps))
    }

    private static func projectileRect(_ p: SwarmPetProjectile, roofY: CGFloat, ps: CGFloat) -> CGRect {
        let minX = min(p.x, p.startX) - 24.0 * Double(ps)
        let maxX = max(p.x, p.startX) + 24.0 * Double(ps)
        let minY = Double(roofY) - max(p.y, p.arcHeight) * Double(ps) - 22.0 * Double(ps)
        let h = max(p.y, p.arcHeight) * Double(ps) + 32.0 * Double(ps)
        return CGRect(x: minX, y: max(0, minY), width: maxX - minX, height: h)
    }

    private static func clampToContainer(_ rect: CGRect, containerSize: CGSize) -> CGRect? {
        guard !rect.isNull, !rect.isEmpty else { return nil }
        let clipped = rect.integral.intersection(CGRect(origin: .zero, size: containerSize))
        guard !clipped.isNull, clipped.width >= 1.0, clipped.height >= 1.0 else { return nil }
        return clipped.integral
    }
}
