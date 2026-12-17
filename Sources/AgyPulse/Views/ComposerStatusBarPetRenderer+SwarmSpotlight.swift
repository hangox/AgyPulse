import AgyPulseCore
import AppKit
import CoreGraphics

/// 龙舟扫灯交接光弧、甲板涟漪与 3+ 人零重叠任务标牌渲染扩展
extension ComposerStatusBarPetRenderer {
    struct BoatEffectLayout {
        let baseY: CGFloat
        let shakeX: CGFloat
        let ps: CGFloat
        let isDark: Bool
    }

    private struct BoatCalloutBuildInput {
        let seat: SwarmBoatSeat
        let index: Int
        let baseY: CGFloat
        let context: SwarmWorldRenderContext
        let ps: CGFloat
        let visibility: CGFloat
    }

    private struct BoatCalloutCandidate {
        let seatX: CGFloat
        let seatTopY: CGFloat
        let rect: CGRect
        let badgeImage: CGImage
        let accentColor: CGColor
        let alpha: CGFloat
        let priority: Double
        let isActive: Bool
    }

    /// 按低眩光设计系统色板解析工作语义颜色
    static func boatWorkSemanticColor(for kind: SwarmMemberWorkKind, isDark: Bool) -> CGColor {
        switch kind {
        case .idle:
            return PetEmoji3DPalette.cgColor(isDark ? 0x94A3B8 : 0x64748B)
        case .streaming:
            return PetEmoji3DPalette.cgColor(isDark ? 0x4DA3FF : 0x0B7AF0)
        case .tool:
            return PetEmoji3DPalette.cgColor(isDark ? 0xD99B26 : 0xD97706)
        case .thinking:
            return PetEmoji3DPalette.cgColor(isDark ? 0xF59E0B : 0xC2410C)
        case .reading:
            return PetEmoji3DPalette.cgColor(isDark ? 0x30B87A : 0x0D9488)
        case .blocked:
            return PetEmoji3DPalette.cgColor(isDark ? 0xE0626E : 0xDC2626)
        }
    }

    /// 绘制交接抛物线光弧、飞行光球与船舱扩散涟漪（已按航向换算世界 X）
    static func drawSwarmBoatSweepsAndRipples(
        in ctx: CGContext, boat: SwarmBoatState, layout: BoatEffectLayout
    ) {
        let ps = layout.ps
        for ripple in boat.ripples {
            let p = CGFloat(ripple.progress)
            let rx = CGFloat(7.0 + p * 14.0) * ps
            let ry = CGFloat(2.1 + p * 3.4) * ps
            let cx = CGFloat(boat.worldX(forLocalOffsetX: ripple.localOffsetX, petScale: Double(ps))) + layout.shakeX
            let cy = layout.baseY - 12.0 * ps
            let color = boatWorkSemanticColor(for: ripple.workKind, isDark: layout.isDark)
            let alphaMult = layout.isDark ? 0.72 : 0.50
            ctx.saveGState()
            ctx.setStrokeColor(color.copy(alpha: (1.0 - p) * CGFloat(alphaMult * boat.visibility)) ?? color)
            ctx.setLineWidth(1.1 * ps)
            ctx.strokeEllipse(in: CGRect(x: cx - rx, y: cy - ry, width: rx * 2.0, height: ry * 2.0))
            ctx.restoreGState()
        }

        for sweep in boat.activeSweeps {
            let p = CGFloat(sweep.progress)
            let startX = CGFloat(boat.worldX(forLocalOffsetX: sweep.fromOffsetX, petScale: Double(ps))) + layout.shakeX
            let endX = CGFloat(boat.worldX(forLocalOffsetX: sweep.toOffsetX, petScale: Double(ps))) + layout.shakeX
            let anchorY = layout.baseY - 26.0 * ps
            let midX = (startX + endX) * 0.5
            let arcTopY = anchorY - 16.0 * ps
            let color = boatWorkSemanticColor(for: sweep.workKind, isDark: layout.isDark)

            ctx.saveGState()
            ctx.setStrokeColor(color.copy(alpha: (1.0 - p * 0.5) * 0.62 * CGFloat(boat.visibility)) ?? color)
            ctx.setLineWidth(1.15 * ps)
            ctx.setLineDash(phase: 0, lengths: [3.0 * ps, 3.0 * ps])
            ctx.move(to: CGPoint(x: startX, y: anchorY))
            ctx.addQuadCurve(to: CGPoint(x: endX, y: anchorY), control: CGPoint(x: midX, y: arcTopY))
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])

            let inv = 1.0 - p
            let orbX = inv * inv * startX + 2.0 * inv * p * midX + p * p * endX
            let orbY = inv * inv * anchorY + 2.0 * inv * p * arcTopY + p * p * anchorY
            let orbR = 2.4 * ps
            if layout.isDark {
                ctx.setShadow(offset: .zero, blur: 5.0 * ps, color: color)
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: CGFloat(boat.visibility)))
            } else {
                ctx.setFillColor(color.copy(alpha: CGFloat(boat.visibility)) ?? color)
            }
            ctx.fillEllipse(in: CGRect(x: orbX - orbR, y: orbY - orbR, width: orbR * 2.0, height: orbR * 2.0))
            ctx.restoreGState()
        }
    }

    /// 绘制受光者及悬停者正上方的 3 层防重叠任务标牌（他是谁 + 正在干什么具体的活）
    static func drawSwarmBoatCallouts(
        in ctx: CGContext, context: SwarmWorldRenderContext, boat: SwarmBoatState, baseY: CGFloat
    ) {
        let ps = max(0.5, context.petScale)
        var candidates: [BoatCalloutCandidate] = []
        candidates.reserveCapacity(boat.seats.count)

        for (index, seat) in boat.seats.enumerated() {
            let isHovered = context.hoveredMemberName == seat.memberName
            let isWorking = seat.activity == .working
            guard isWorking || isHovered else { continue }
            let input = BoatCalloutBuildInput(
                seat: seat, index: index, baseY: baseY,
                context: context, ps: ps, visibility: CGFloat(boat.visibility)
            )
            if let candidate = makeBoatCalloutCandidate(input) {
                candidates.append(candidate)
            }
        }

        drawPlacedBoatCallouts(in: ctx, candidates: candidates, baseY: baseY, context: context, ps: ps)
        drawBoatOverflowBadgeIfNeeded(in: ctx, context: context)
    }
}

private extension ComposerStatusBarPetRenderer {
    private static func makeBoatCalloutCandidate(_ input: BoatCalloutBuildInput) -> BoatCalloutCandidate? {
        let seat = input.seat
        let context = input.context
        let ps = input.ps
        let isHovered = context.hoveredMemberName == seat.memberName
        let isWorking = seat.activity == .working
        let idleTask = seat.isHost ? L10n.tr("船头歇鼓", en: "Resting drum") : L10n.tr("停桨待命", en: "Oars resting")
        let taskText = isWorking
            ? (seat.workLabel.isEmpty ? L10n.tr("处理中", en: "Working") : seat.workLabel)
            : idleTask
        let label = "\(seat.isHost ? "🥁 ★ " : "")\(seat.memberName) · \(taskText)"
        guard !label.isEmpty, input.visibility > 0.02 else { return nil }

        let isBlocked = seat.workKind == .blocked
        let badgeReq = SwarmBoatCalloutBadgeCache.Request(
            label: label,
            workKind: seat.workKind,
            isWorking: isWorking,
            isHovered: isHovered,
            isDark: context.isDark,
            petScale: ps,
            backingScale: context.backingScale,
            colorSpace: context.colorSpace
        )
        guard let badge = SwarmBoatCalloutBadgeCache.shared.badge(for: badgeReq) else { return nil }
        let pillW = badge.size.width
        let pillH = badge.size.height
        let clampedX = min(max(4.0, CGFloat(seat.worldX) - pillW * 0.5), max(4.0, context.size.width - pillW - 4.0))
        let topLimit = max(4.0, input.baseY - 40.0 * ps)
        let clampedY = min(topLimit, max(4.0, context.roofY - pillH - 22.0 * ps))
        let activePrio = seat.isHost ? 85.0 : (seat.isFocused ? 75.0 : 50.0 - Double(input.index))
        let priority: Double = isHovered ? 120.0 : (isBlocked ? 100.0 : activePrio)

        return BoatCalloutCandidate(
            seatX: CGFloat(seat.worldX),
            seatTopY: input.baseY - 19.0 * ps - CGFloat(seat.popBounce * 2.5) * ps,
            rect: CGRect(x: clampedX, y: clampedY, width: pillW, height: pillH),
            badgeImage: badge.image,
            accentColor: badge.dotColor,
            alpha: input.visibility * (isWorking || isHovered ? 1.0 : 0.80),
            priority: priority,
            isActive: isWorking || isHovered
        )
    }

    private static func drawPlacedBoatCallouts(
        in ctx: CGContext, candidates: [BoatCalloutCandidate], baseY: CGFloat, context: SwarmWorldRenderContext, ps: CGFloat
    ) {
        guard !candidates.isEmpty else { return }
        let sorted = candidates.sorted {
            abs($0.priority - $1.priority) > 0.05 ? $0.priority > $1.priority : $0.rect.minX < $1.rect.minX
        }
        var placed: [CGRect] = []
        let env = CalloutPlacementEnv(maxX: max(4.0, context.size.width), ps: ps)

        for item in sorted {
            let resolvedRect = resolveNonOverlappingCalloutRect(item: item, placed: placed, env: env)
            placed.append(resolvedRect)
            drawSingleBoatCallout(in: ctx, item: item, rect: resolvedRect, context: context, ps: ps)
        }
    }

    struct CalloutPlacementEnv {
        let maxX: CGFloat
        let ps: CGFloat
    }

    private static func resolveNonOverlappingCalloutRect(
        item: BoatCalloutCandidate,
        placed: [CGRect],
        env: CalloutPlacementEnv
    ) -> CGRect {
        let base = item.rect
        let ps = env.ps
        let tierOffsetsY: [CGFloat] = [0.0, -16.0 * ps, -32.0 * ps]
        let offsetsX: [CGFloat] = [0.0, -36.0 * ps, 36.0 * ps, -72.0 * ps, 72.0 * ps, -108.0 * ps, 108.0 * ps]
        let hitsPlaced: (CGRect) -> Bool = { rect in
            placed.contains { $0.insetBy(dx: -3.5 * ps, dy: -2.0 * ps).intersects(rect) }
        }
        guard hitsPlaced(base) else { return base }
        for dy in tierOffsetsY {
            let candidateY = base.minY + dy
            guard candidateY >= 3.0 else { continue }
            for dx in offsetsX {
                let clampedX = min(max(4.0, base.minX + dx), max(4.0, env.maxX - base.width - 4.0))
                let trial = CGRect(x: clampedX, y: candidateY, width: base.width, height: base.height)
                if !hitsPlaced(trial) {
                    return trial
                }
            }
        }
        return base
    }

    private static func drawSingleBoatCallout(
        in ctx: CGContext, item: BoatCalloutCandidate, rect: CGRect, context: SwarmWorldRenderContext, ps: CGFloat
    ) {
        _ = context
        ctx.saveGState()
        ctx.setAlpha(item.alpha)

        if item.isActive {
            ctx.setStrokeColor(item.accentColor.copy(alpha: 0.44) ?? item.accentColor)
            ctx.setLineWidth(0.85 * ps)
            ctx.setLineDash(phase: 0, lengths: [2.0 * ps, 2.0 * ps])
            ctx.move(to: CGPoint(x: rect.midX, y: rect.maxY))
            ctx.addLine(to: CGPoint(x: item.seatX, y: max(rect.maxY + 2.0, item.seatTopY)))
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
        }
        drawFlippedCGImage(in: ctx, image: item.badgeImage, rect: rect)
        ctx.restoreGState()
    }

    static func drawBoatOverflowBadgeIfNeeded(in ctx: CGContext, context: SwarmWorldRenderContext) {
        let count = context.swarmState.overflowCount
        guard count > 0 else { return }
        let ps = max(0.5, context.petScale)
        let fg = NSColor(cgColor: PetEmoji3DPalette.cgColor(context.isDark ? 0xE6F0FF : 0x2E384D)) ?? .labelColor
        let attr = NSAttributedString(
            string: "+\(count)",
            attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 8.6 * ps, weight: .semibold), .foregroundColor: fg]
        )
        let pillW = ceil(attr.size().width) + 10.0 * ps
        let pillH = 14.5 * ps
        let rect = CGRect(
            x: max(4.0, context.size.width - pillW - 6.0),
            y: max(2.0, context.roofY - 22.0 * ps),
            width: pillW,
            height: pillH
        )
        let path = CGPath(roundedRect: rect, cornerWidth: pillH * 0.5, cornerHeight: pillH * 0.5, transform: nil)
        ctx.saveGState()
        ctx.setFillColor(PetEmoji3DPalette.cgColor(context.isDark ? 0x1C2433 : 0xFFFFFF, alpha: 0.88))
        ctx.addPath(path)
        ctx.fillPath()
        ctx.setStrokeColor(PetEmoji3DPalette.cgColor(context.isDark ? 0xFFFFFF : 0x141F33, alpha: 0.16))
        ctx.setLineWidth(0.75 * ps)
        ctx.addPath(path)
        ctx.strokePath()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        let sz = attr.size()
        attr.draw(at: NSPoint(x: rect.minX + (rect.width - sz.width) * 0.5, y: rect.minY + (rect.height - sz.height) * 0.5 - 0.5))
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
    }
}
