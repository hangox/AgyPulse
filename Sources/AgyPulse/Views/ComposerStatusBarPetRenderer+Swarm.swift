import AgyPulseCore
import AppKit
import CoreGraphics

/// Swarm 多宠同屏渲染扩展：客宠粒子、在途纸飞机/篮球/星光信封、@all 声波涟漪、角色名胶囊与溢出角标
extension ComposerStatusBarPetRenderer {
    struct SwarmWorldRenderContext {
        let size: CGSize
        let roofY: CGFloat
        let isDark: Bool
        let petScale: CGFloat
        let hostState: ComposerStatusBarPetState
        let swarmState: ComposerStatusBarPetSwarmState
        let hoveredMemberName: String?
        let customPet: CustomPetDefinition?
        var renderStyle: ComposerStatusBarPetRenderStyle = .emoji3d
        var backingScale: CGFloat = 2.0
        var colorSpace: CGColorSpace?
    }

    private enum SwarmNameTagBadgeStyle {
        case standard
        case primaryHost
        case focusedGuest
    }

    private struct SwarmNameTagSpec {
        let text: String
        let anchorX: Double
        let topY: CGFloat
        let alpha: CGFloat
        let priority: Double
        let badgeStyle: SwarmNameTagBadgeStyle
    }

    private struct SwarmNameTagCandidate {
        let rect: CGRect
        let attr: NSAttributedString
        let alpha: CGFloat
        let priority: Double
        let badgeStyle: SwarmNameTagBadgeStyle
    }

    static func drawSwarmBackWorldEffects(in ctx: CGContext, context: SwarmWorldRenderContext) {
        if context.swarmState.boat.isVisible {
            drawSwarmBoatBackShadow(in: ctx, context: context)
            return
        }
        for guest in context.swarmState.guests {
            let activity: LiveActivityState = guest.activity == .working ? .streaming : .idle
            let semantic = ComposerStatusBarOpticalPalette.color(for: activity, isDark: context.isDark)
            let req = RenderRequest(
                size: context.size, roofY: context.roofY, scale: 2.0,
                state: guest.state, companion: guest.companion,
                activityColor: ComposerStatusBarOpticalPalette.resolveCGColor(semantic),
                isDark: context.isDark, isCritical: false, petScale: context.petScale
            )
            ctx.saveGState()
            ctx.setAlpha(CGFloat(guest.alpha))
            drawGroundSurfaceParticles(in: ctx, request: req)
            ctx.restoreGState()
        }
    }

    static func drawSwarmFrontWorldEffects(in ctx: CGContext, context: SwarmWorldRenderContext) {
        if context.swarmState.boat.isVisible {
            drawSwarmBoatWorld(in: ctx, context: context)
            return
        }
        drawSwarmBroadcastWaves(in: ctx, context: context)
        for guest in context.swarmState.guests {
            ctx.saveGState()
            ctx.setAlpha(CGFloat(guest.alpha))
            drawFloaters(in: ctx, floaters: guest.state.floaters, roofY: context.roofY, isDark: context.isDark)
            ctx.restoreGState()
        }
        drawSwarmProjectiles(in: ctx, context: context)
        drawSwarmNameTags(in: ctx, context: context)
        drawSwarmOverflowBadge(in: ctx, context: context)
    }

    private static func drawSwarmBroadcastWaves(in ctx: CGContext, context: SwarmWorldRenderContext) {
        let ps = max(0.5, context.petScale)
        let ringColor = PetEmoji3DPalette.cgColor(context.isDark ? 0x60A5FA : 0x2563EB)
        for wave in context.swarmState.broadcastWaves {
            let lifeRatio = CGFloat(min(1.0, max(0.0, wave.life / max(0.01, wave.maxLife))))
            let rx = CGFloat(wave.radius)
            let ry = max(2.2, rx * 0.24)
            let cy = context.roofY - 3.0 * ps
            ctx.saveGState()
            ctx.setStrokeColor(ringColor.copy(alpha: lifeRatio * 0.65) ?? ringColor)
            ctx.setLineWidth(1.4 * ps)
            ctx.strokeEllipse(in: CGRect(x: CGFloat(wave.x) - rx, y: cy - ry, width: rx * 2.0, height: ry * 2.0))
            if rx > 10.0 {
                let irx = rx * 0.62
                let iry = max(1.5, irx * 0.24)
                ctx.setStrokeColor(ringColor.copy(alpha: lifeRatio * 0.35) ?? ringColor)
                ctx.setLineWidth(0.9 * ps)
                ctx.strokeEllipse(in: CGRect(x: CGFloat(wave.x) - irx, y: cy - iry, width: irx * 2.0, height: iry * 2.0))
            }
            ctx.restoreGState()
        }
    }

    private static func drawSwarmProjectiles(in ctx: CGContext, context: SwarmWorldRenderContext) {
        let ps = max(0.5, context.petScale)
        for projectile in context.swarmState.projectiles {
            drawProjectileTrail(in: ctx, projectile: projectile, context: context)
            let px = CGFloat(projectile.x)
            let py = context.roofY - CGFloat(projectile.y) * ps - 5.0 * ps
            ctx.saveGState()
            ctx.translateBy(x: px, y: py)
            ctx.scaleBy(x: ps, y: ps)
            switch projectile.kind {
            case .paperPlane:
                ctx.rotate(by: resolveProjectileTangentAngle(projectile, ps: ps))
                drawPaperPlane(in: ctx, isDark: context.isDark)
            case .basketballPass:
                let outline = context.isDark
                    ? PetEmoji3DPalette.cgColor(0xE2E8F0, alpha: 0.72)
                    : PetEmoji3DPalette.cgColor(0x1E293B, alpha: 0.85)
                drawVectorBasketball(in: ctx, spinAngle: projectile.spinAngle, scaleY: 1.0, outline: outline)
            case .starEnvelope:
                ctx.rotate(by: sin(projectile.progress * .pi * 3.0) * 0.14)
                drawStarEnvelope(in: ctx, isDark: context.isDark)
            }
            ctx.restoreGState()
        }
    }

    private static func resolveProjectileTangentAngle(_ p: SwarmPetProjectile, ps: CGFloat) -> CGFloat {
        let dx = p.endX - p.startX
        let dy = -cos(p.progress * .pi) * .pi * p.arcHeight * Double(ps)
        return CGFloat(atan2(dy, abs(dx) < 0.01 ? 1.0 : dx))
    }

    private static func drawProjectileTrail(
        in ctx: CGContext,
        projectile p: SwarmPetProjectile,
        context: SwarmWorldRenderContext
    ) {
        let ps = max(0.5, context.petScale)
        let colorHex: UInt32
        switch p.kind {
        case .paperPlane: colorHex = context.isDark ? 0x93C5FD : 0x3B82F6
        case .basketballPass: colorHex = 0xFB923C
        case .starEnvelope: colorHex = 0xFBBF24
        }
        let trailColor = PetEmoji3DPalette.cgColor(colorHex)
        ctx.saveGState()
        for step in 1 ... 5 {
            let t = max(0.0, p.progress - Double(step) * 0.045)
            guard t > 0.0 else { continue }
            let tx = CGFloat(p.startX + (p.endX - p.startX) * t)
            let ty = context.roofY - CGFloat(sin(t * .pi) * p.arcHeight) * ps - 5.0 * ps
            let ratio = CGFloat(6 - step) / 6.0
            let r = (1.1 + ratio * 1.1) * ps
            ctx.setAlpha(ratio * 0.45)
            ctx.setFillColor(trailColor)
            ctx.fillEllipse(in: CGRect(x: tx - r, y: ty - r, width: r * 2.0, height: r * 2.0))
        }
        ctx.restoreGState()
    }

    private static func drawPaperPlane(in ctx: CGContext, isDark: Bool) {
        let shadow = isDark
            ? CGColor(red: 0.35, green: 0.65, blue: 1.0, alpha: 0.45)
            : CGColor(red: 0.12, green: 0.25, blue: 0.55, alpha: 0.22)
        ctx.setShadow(offset: CGSize(width: 0, height: 1.0), blur: 3.0, color: shadow)

        let upper = CGMutablePath()
        upper.move(to: CGPoint(x: 7.5, y: 0))
        upper.addLine(to: CGPoint(x: -6.5, y: -4.4))
        upper.addLine(to: CGPoint(x: -3.2, y: 0.2))
        upper.closeSubpath()
        fillLinearGradient(
            in: ctx, path: upper, start: CGPoint(x: -6.5, y: -4.4), end: CGPoint(x: 7.5, y: 0),
            stops: [(0, PetEmoji3DPalette.cgColor(0xFFFFFF)), (1, PetEmoji3DPalette.cgColor(0xDBEAFE))]
        )

        let lower = CGMutablePath()
        lower.move(to: CGPoint(x: 7.5, y: 0))
        lower.addLine(to: CGPoint(x: -3.2, y: 0.2))
        lower.addLine(to: CGPoint(x: -5.4, y: 4.0))
        lower.closeSubpath()
        fillLinearGradient(
            in: ctx, path: lower, start: CGPoint(x: -5.4, y: 4.0), end: CGPoint(x: 7.5, y: 0),
            stops: [(0, PetEmoji3DPalette.cgColor(0x93C5FD)), (1, PetEmoji3DPalette.cgColor(0x60A5FA))]
        )

        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(isDark ? 0x60A5FA : 0x2563EB, alpha: 0.65))
        ctx.setLineWidth(0.6)
        ctx.move(to: CGPoint(x: -3.2, y: 0.2))
        ctx.addLine(to: CGPoint(x: 7.5, y: 0))
        ctx.strokePath()
    }

    private static func drawStarEnvelope(in ctx: CGContext, isDark: Bool) {
        let rect = CGRect(x: -6.2, y: -4.2, width: 12.4, height: 8.4)
        let path = CGPath(roundedRect: rect, cornerWidth: 1.4, cornerHeight: 1.4, transform: nil)
        let shadow = isDark
            ? CGColor(red: 0.98, green: 0.80, blue: 0.20, alpha: 0.42)
            : CGColor(red: 0.45, green: 0.30, blue: 0.05, alpha: 0.22)
        ctx.setShadow(offset: CGSize(width: 0, height: 1.0), blur: 2.8, color: shadow)
        fillLinearGradient(
            in: ctx, path: path, start: CGPoint(x: 0, y: -4.2), end: CGPoint(x: 0, y: 4.2),
            stops: [(0, PetEmoji3DPalette.cgColor(0xFFFBEB)), (1, PetEmoji3DPalette.cgColor(0xFDE68A))]
        )
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(0xD97706, alpha: 0.72))
        ctx.setLineWidth(0.7)
        ctx.addPath(path)
        ctx.strokePath()
        ctx.move(to: CGPoint(x: -5.8, y: -3.6))
        ctx.addLine(to: CGPoint(x: 0, y: 0.8))
        ctx.addLine(to: CGPoint(x: 5.8, y: -3.6))
        ctx.strokePath()
        ctx.setFillColor(PetEmoji3DPalette.cgColor(0xEF4444))
        ctx.fillEllipse(in: CGRect(x: -1.4, y: -0.4, width: 2.8, height: 2.8))
    }

    private static func drawSwarmNameTags(in ctx: CGContext, context: SwarmWorldRenderContext) {
        let ps = max(0.5, context.petScale)
        var candidates: [SwarmNameTagCandidate] = []
        let hostHovered = context.hoveredMemberName == context.swarmState.coordinatorName
        if let alpha = resolveTagAlpha(timer: context.swarmState.hostNameTagTimer, isHovered: hostHovered) {
            let hasBubble = !(context.hostState.speechBubble?.text.isEmpty ?? true)
            let rawName = context.swarmState.coordinatorName
            let hostLabel = (rawName.isEmpty || rawName.lowercased() == "coordinator")
                ? L10n.tr("★ 主会话", en: "★ Main") : "★ \(rawName)"
            let spec = SwarmNameTagSpec(
                text: hostLabel, anchorX: context.hostState.x,
                topY: context.roofY - CGFloat(context.hostState.y + 34.0 + (hasBubble ? 21.0 : 0.0)) * ps,
                alpha: alpha, priority: hostHovered ? 100.0 : context.swarmState.hostNameTagTimer + 0.5, badgeStyle: .primaryHost
            )
            if let item = makeNameTagCandidate(spec: spec, context: context) { candidates.append(item) }
        }
        for guest in context.swarmState.guests where !guest.isExiting {
            let hovered = context.hoveredMemberName == guest.memberName
            let emergeVis = guest.roofEmergenceVisibility
            guard emergeVis > 0.05, let alpha = resolveTagAlpha(timer: guest.nameTagTimer, isHovered: hovered) else { continue }
            let isFocused = context.swarmState.focusedMemberName == guest.memberName
            let elev = guest.state.y + max(0.0, guest.spawnDropOffsetY)
            let spec = SwarmNameTagSpec(
                text: isFocused ? "● \(guest.memberName)" : guest.memberName, anchorX: guest.state.x,
                topY: context.roofY - CGFloat(elev + 34.0) * ps,
                alpha: alpha * CGFloat(guest.alpha * emergeVis), priority: hovered ? 100.0 : guest.nameTagTimer,
                badgeStyle: isFocused ? .focusedGuest : .standard
            )
            if let item = makeNameTagCandidate(spec: spec, context: context) { candidates.append(item) }
        }
        drawStaggeredNameTags(in: ctx, candidates: candidates, context: context)
    }

    private static func drawStaggeredNameTags(
        in ctx: CGContext,
        candidates: [SwarmNameTagCandidate],
        context: SwarmWorldRenderContext
    ) {
        guard !candidates.isEmpty else { return }
        let ps = max(0.5, context.petScale)
        let sorted = candidates.sorted {
            abs($0.priority - $1.priority) > 0.05 ? $0.priority > $1.priority : $0.rect.minX < $1.rect.minX
        }
        var placed: [CGRect] = []
        let stepY = 17.5 * ps
        for item in sorted {
            var rect = item.rect
            for _ in 0 ..< 3 {
                guard let hit = placed.first(where: { $0.insetBy(dx: -3.0 * ps, dy: -1.5 * ps).intersects(rect) }) else {
                    break
                }
                let shiftedUp = hit.minY - stepY
                if shiftedUp >= 2.0 {
                    rect.origin.y = shiftedUp
                } else if hit.maxY + 2.5 * ps + rect.height <= context.roofY - 4.0 {
                    rect.origin.y = hit.maxY + 2.5 * ps
                } else {
                    break
                }
            }
            rect.origin.y = max(2.0, min(rect.origin.y, max(2.0, context.size.height - rect.height - 2.0)))
            placed.append(rect)
            let finalItem = SwarmNameTagCandidate(
                rect: rect, attr: item.attr, alpha: item.alpha, priority: item.priority, badgeStyle: item.badgeStyle
            )
            drawCapsulePill(in: ctx, candidate: finalItem, context: context)
        }
    }

    private static func resolveTagAlpha(timer: Double, isHovered: Bool) -> CGFloat? {
        if isHovered { return 1.0 }
        guard timer > 0 else { return nil }
        return CGFloat(min(1.0, max(0.0, timer / 0.35)))
    }

    private static func makeNameTagCandidate(
        spec: SwarmNameTagSpec,
        context: SwarmWorldRenderContext
    ) -> SwarmNameTagCandidate? {
        guard !spec.text.isEmpty, spec.alpha > 0.01 else { return nil }
        let ps = max(0.5, context.petScale)
        let fg = resolveNameTagForeground(badgeStyle: spec.badgeStyle, isDark: context.isDark)
        let weight: NSFont.Weight = spec.badgeStyle == .primaryHost ? .semibold : .medium
        let attr = NSAttributedString(
            string: spec.text,
            attributes: [.font: NSFont.systemFont(ofSize: 8.8 * ps, weight: weight), .foregroundColor: fg]
        )
        let pillW = ceil(attr.size().width) + 10.0 * ps
        let pillH = 14.5 * ps
        let clampedX = min(max(4.0, CGFloat(spec.anchorX) - pillW * 0.5), max(4.0, context.size.width - pillW - 4.0))
        let clampedY = max(2.0, min(spec.topY - pillH, max(2.0, context.roofY - pillH - 2.0)))
        let rect = CGRect(x: clampedX, y: clampedY, width: pillW, height: pillH)
        return SwarmNameTagCandidate(
            rect: rect, attr: attr, alpha: spec.alpha, priority: spec.priority, badgeStyle: spec.badgeStyle
        )
    }

    private static func resolveNameTagForeground(badgeStyle: SwarmNameTagBadgeStyle, isDark: Bool) -> NSColor {
        switch badgeStyle {
        case .primaryHost:
            return NSColor(cgColor: PetEmoji3DPalette.cgColor(isDark ? 0xFDE08E : 0x9E5C0A)) ?? .labelColor
        case .focusedGuest:
            return NSColor(cgColor: PetEmoji3DPalette.cgColor(isDark ? 0xB8DEFF : 0x1C52B8)) ?? .labelColor
        case .standard:
            return NSColor(cgColor: PetEmoji3DPalette.cgColor(isDark ? 0xF0F5FC : 0x242938)) ?? .labelColor
        }
    }

    private static func drawSwarmOverflowBadge(in ctx: CGContext, context: SwarmWorldRenderContext) {
        let count = context.swarmState.overflowCount
        guard count > 0 else { return }
        let ps = max(0.5, context.petScale)
        let fg = NSColor(cgColor: PetEmoji3DPalette.cgColor(context.isDark ? 0xE6F0FF : 0x2E384D)) ?? .labelColor
        let attr = NSAttributedString(
            string: "+\(count)",
            attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 8.8 * ps, weight: .semibold), .foregroundColor: fg]
        )
        let pillW = ceil(attr.size().width) + 10.0 * ps
        let pillH = 14.5 * ps
        let rect = CGRect(
            x: max(4.0, context.size.width - pillW - 6.0), y: max(2.0, context.roofY - 22.0 * ps),
            width: pillW, height: pillH
        )
        drawCapsulePill(
            in: ctx,
            candidate: SwarmNameTagCandidate(rect: rect, attr: attr, alpha: 0.92, priority: 0, badgeStyle: .standard),
            context: context
        )
    }

    private static func drawCapsulePill(
        in ctx: CGContext, candidate: SwarmNameTagCandidate, context: SwarmWorldRenderContext
    ) {
        let rect = candidate.rect
        let badgeStyle = candidate.badgeStyle
        let ps = max(0.5, context.petScale)
        let path = CGPath(roundedRect: rect, cornerWidth: rect.height * 0.5, cornerHeight: rect.height * 0.5, transform: nil)
        let (fill, stroke) = resolveCapsuleColors(badgeStyle: badgeStyle, isDark: context.isDark)

        ctx.saveGState()
        ctx.setAlpha(candidate.alpha)
        ctx.setFillColor(fill)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.setStrokeColor(stroke)
        ctx.setLineWidth((badgeStyle == .standard ? 0.65 : 0.85) * ps)
        ctx.addPath(path)
        ctx.strokePath()

        let textSize = candidate.attr.size()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        let pt = NSPoint(x: rect.minX + (rect.width - textSize.width) * 0.5, y: rect.minY + (rect.height - textSize.height) * 0.5 - 0.5)
        candidate.attr.draw(at: pt)
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
    }

    private static func resolveCapsuleColors(badgeStyle: SwarmNameTagBadgeStyle, isDark: Bool) -> (CGColor, CGColor) {
        switch badgeStyle {
        case .primaryHost:
            return (
                PetEmoji3DPalette.cgColor(isDark ? 0x382B14 : 0xFFF7E0, alpha: isDark ? 0.92 : 0.95),
                PetEmoji3DPalette.cgColor(isDark ? 0xFAC74D : 0xD68A14, alpha: isDark ? 0.52 : 0.45)
            )
        case .focusedGuest:
            return (
                PetEmoji3DPalette.cgColor(isDark ? 0x1F2B42 : 0xF0F7FF, alpha: isDark ? 0.90 : 0.94),
                PetEmoji3DPalette.cgColor(isDark ? 0x73B8FF : 0x2E70E0, alpha: isDark ? 0.45 : 0.36)
            )
        case .standard:
            return (
                PetEmoji3DPalette.cgColor(isDark ? 0x1C2433 : 0xFFFFFF, alpha: isDark ? 0.86 : 0.88),
                PetEmoji3DPalette.cgColor(isDark ? 0xFFFFFF : 0x141F33, alpha: isDark ? 0.16 : 0.12)
            )
        }
    }
}
