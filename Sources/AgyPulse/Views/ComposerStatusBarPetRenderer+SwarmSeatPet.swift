import AgyPulseCore
import AppKit
import CoreGraphics

/// 龙舟船员原生精灵坐姿、接力登舟转场插值与反转坐标系绘制扩展
extension ComposerStatusBarPetRenderer {
    struct BoatSeatTweak {
        let scale: CGFloat
        let dropOffset: CGFloat
        let leaderLift: CGFloat
    }

    struct BoatSeatDrawInput {
        let seat: SwarmBoatSeat
        let localX: CGFloat
        let memberState: BoatCrewParadeMemberState
        let index: Int
        let y0: CGFloat
        let metrics: SwarmDragonBoatMetrics
        let ps: CGFloat
        let anyWorking: Bool
        let beatPhase: Double
        let lightsOn: Bool
        let context: SwarmWorldRenderContext
    }

    struct BoatExternalPetDrawInput {
        let seat: SwarmBoatSeat
        let memberState: BoatCrewParadeMemberState
        let boat: SwarmBoatState
        let context: SwarmWorldRenderContext
    }

    struct BoatCrewParadeMemberState {
        var visible: Bool = true
        var inSeat: Bool = true
        var alpha: Double = 1.0
        var worldX: Double = 0
        var worldY: Double = 0
        var scaleX: Double = 1.0
        var scaleY: Double = 1.0
        var walkingRunner: Bool = false
        var bubbleText: String?
    }

    struct BoatCrewParadeFrame {
        let boatAlpha: Double
        let waterTrackAlpha: Double
        let oarAlpha: Double
        let lightAlpha: Double
        let calloutAlpha: Double
        let bounceDipY: Double
        let members: [BoatCrewParadeMemberState]
    }

    private struct ParadeGuestContext {
        let boat: SwarmBoatState
        let metrics: SwarmDragonBoatMetrics
        let roofY: Double
        let ps: Double
        let progress: Double
        let stagger: Double
    }

    struct ParadeBubbleSpec {
        let text: String
        let x: CGFloat
        let topY: CGFloat
        let alpha: Double
        let ps: CGFloat
        let isDark: Bool
        var containerWidth: CGFloat = 0
    }

    /// 在 Y 轴向下的 flipped CGContext 中正向绘制 CGImage（防止上下倒立）
    static func drawFlippedCGImage(in ctx: CGContext, image: CGImage, rect: CGRect) {
        guard rect.width > 0.1, rect.height > 0.1 else { return }
        ctx.saveGState()
        let aligned = alignedBoatImageRect(rect, in: ctx)
        ctx.translateBy(x: aligned.minX, y: aligned.maxY)
        ctx.scaleBy(x: 1.0, y: -1.0)
        ctx.draw(image, in: CGRect(origin: .zero, size: aligned.size))
        ctx.restoreGState()
    }

    /// 解析「Leader 先擂鼓·队友接力登舟」单人 ⇄ 龙舟转场与常规巡航帧状态
    static func resolveCrewParadeFrame(
        boat: SwarmBoatState, metrics: SwarmDragonBoatMetrics, roofY: CGFloat, ps: CGFloat
    ) -> BoatCrewParadeFrame {
        var members = Array(repeating: BoatCrewParadeMemberState(), count: boat.seats.count)
        guard !members.isEmpty else {
            return BoatCrewParadeFrame(
                boatAlpha: boat.visibility, waterTrackAlpha: 0, oarAlpha: 1,
                lightAlpha: 1, calloutAlpha: 1, bounceDipY: 0, members: []
            )
        }
        switch boat.transitionPhase {
        case .hidden, .cruising:
            return BoatCrewParadeFrame(
                boatAlpha: boat.visibility, waterTrackAlpha: 0, oarAlpha: 1,
                lightAlpha: 1, calloutAlpha: 1, bounceDipY: 0, members: members
            )
        case .entering:
            return resolveEnteringParadeFrame(boat: boat, metrics: metrics, roofY: roofY, ps: ps, members: &members)
        case .exiting:
            return resolveExitingParadeFrame(boat: boat, metrics: metrics, roofY: roofY, ps: ps, members: &members)
        }
    }

    static func resolveSeatFootY(
        seat: SwarmBoatSeat, metrics: SwarmDragonBoatMetrics, roofY: CGFloat, ps: CGFloat, isLeader: Bool
    ) -> Double {
        let tweak = seatTweak(for: seat.companion, isWideSleigh: seat.companion.isSleigh && !seat.isCustomHostPet)
        let boatH = CGFloat(SwarmDragonBoatMetrics.boatHeight) * ps
        let baseRimY = roofY - boatH + CGFloat(metrics.frontRimOffset) * ps
        return Double(baseRimY + boatH * tweak.dropOffset + (isLeader ? tweak.leaderLift * ps : 0))
    }

    /// 绘制坐入龙舟舱位内的原生小人（已 1:1 预缩预镜像并裁去透明空白，整数对齐直拷）
    static func drawBoatSeatedNativePet(in ctx: CGContext, input: BoatSeatDrawInput) {
        guard input.memberState.visible, input.memberState.inSeat else { return }
        let isLeader = input.index == 0
        let petActive = isLeader ? (input.anyWorking || input.seat.activity == .working) : (input.seat.activity == .working)
        let poseKind = SwarmBoatPetPoseKind.seated(facingLeft: isLeader, active: petActive)
        guard let sprite = SwarmDragonBoatPetSpriteCache.shared.sprite(
            seat: input.seat, poseKind: poseKind, context: input.context
        ) else { return }

        let tweak = seatTweak(for: input.seat.companion, isWideSleigh: sprite.canvas.isWideSleigh)
        let ps = input.ps
        let boatH = CGFloat(SwarmDragonBoatMetrics.boatHeight) * ps
        let rimY = input.y0 + CGFloat(input.metrics.frontRimOffset) * ps
        let motionBob = resolveSeatMotionBob(isLeader: isLeader, petActive: petActive, input: input)
        let bounceLift = CGFloat(input.seat.popBounce * 2.0) * ps
        let footY = rimY + boatH * tweak.dropOffset + (isLeader ? tweak.leaderLift * ps : 0) - motionBob - bounceLift
        let activeOpacity: CGFloat = petActive ? 1.0 : (input.lightsOn ? 0.66 : 0.82)

        ctx.saveGState()
        ctx.setAlpha(CGFloat(input.memberState.alpha) * activeOpacity)
        if abs(input.memberState.scaleX - 1.0) < 0.001 && abs(input.memberState.scaleY - 1.0) < 0.001 {
            let drawX = (input.localX - sprite.anchorOffset.x).rounded()
            let drawY = (footY - sprite.anchorOffset.y).rounded()
            let rect = CGRect(x: drawX, y: drawY, width: sprite.tightSize.width, height: sprite.tightSize.height)
            drawFlippedCGImage(in: ctx, image: sprite.image, rect: rect)
        } else {
            ctx.translateBy(x: input.localX, y: footY)
            ctx.scaleBy(x: CGFloat(input.memberState.scaleX), y: CGFloat(input.memberState.scaleY))
            let rect = CGRect(
                x: -sprite.anchorOffset.x, y: -sprite.anchorOffset.y,
                width: sprite.tightSize.width, height: sprite.tightSize.height
            )
            drawFlippedCGImage(in: ctx, image: sprite.image, rect: rect)
        }
        ctx.restoreGState()
    }

    static func seatTweak(for companion: ComposerStatusBarPetCompanion, isWideSleigh: Bool) -> BoatSeatTweak {
        if isWideSleigh { return BoatSeatTweak(scale: 0.54, dropOffset: 0.05, leaderLift: -1.5) }
        switch companion {
        case .basketballChick: return BoatSeatTweak(scale: 0.94, dropOffset: 0.06, leaderLift: -2.0)
        case .chineseZombie, .westernZombie: return BoatSeatTweak(scale: 0.94, dropOffset: 0.07, leaderLift: -2.0)
        default: return BoatSeatTweak(scale: 0.98, dropOffset: 0.02, leaderLift: -1.5)
        }
    }

    /// 绘制处于船外（屋顶小跑或抛物线跳上/跳下龙舟）的原生小人、脚底软影与短气泡
    static func drawBoatExternalNativePet(in ctx: CGContext, input: BoatExternalPetDrawInput) {
        let memberState = input.memberState
        guard memberState.visible, !memberState.inSeat else { return }
        let context = input.context
        let ps = max(0.5, context.petScale)
        let poseKind: SwarmBoatPetPoseKind = memberState.walkingRunner
            ? .walk(frame: Int(floor(input.boat.clockSec * 12.0)) & 3)
            : .active
        guard let sprite = SwarmDragonBoatPetSpriteCache.shared.sprite(
            seat: input.seat, poseKind: poseKind, context: context
        ) else { return }
        let wx = CGFloat(memberState.worldX)
        let wy = CGFloat(memberState.worldY)
        drawExternalShadow(in: ctx, wx: wx, wy: wy, memberState: memberState, context: context)
        let scaleFactor: CGFloat = sprite.canvas.isWideSleigh ? 0.56 : 0.95
        let sw = sprite.canvas.size.width * ps * scaleFactor
        let sh = sprite.canvas.size.height * ps * scaleFactor
        let anchorX = sw * (sprite.canvas.footOrigin.x / sprite.canvas.size.width)
        let anchorY = sh * (sprite.canvas.footOrigin.y / sprite.canvas.size.height)
        ctx.saveGState()
        ctx.setAlpha(CGFloat(memberState.alpha))
        ctx.translateBy(x: wx, y: wy)
        ctx.scaleBy(x: CGFloat(input.boat.directionSign * memberState.scaleX), y: CGFloat(memberState.scaleY))
        drawFlippedCGImage(in: ctx, image: sprite.image, rect: CGRect(x: -anchorX, y: -anchorY, width: sw, height: sh))
        ctx.restoreGState()
        if let bubble = memberState.bubbleText, !bubble.isEmpty {
            drawParadeBubble(in: ctx, spec: ParadeBubbleSpec(
                text: bubble, x: wx, topY: wy - anchorY * 0.78 - 19.0 * ps,
                alpha: memberState.alpha, ps: ps, isDark: context.isDark, containerWidth: context.size.width
            ))
        }
    }
}

private extension ComposerStatusBarPetRenderer {
    static func resolveSeatMotionBob(isLeader: Bool, petActive: Bool, input: BoatSeatDrawInput) -> CGFloat {
        if isLeader && input.anyWorking {
            return CGFloat(abs(sin(input.beatPhase)) * 1.1) * input.ps
        }
        if !isLeader && petActive {
            return CGFloat(sin(input.beatPhase - Double(input.index) * 0.24) * 0.65) * input.ps
        }
        return 0
    }

    private static func drawExternalShadow(
        in ctx: CGContext, wx: CGFloat, wy: CGFloat, memberState: BoatCrewParadeMemberState, context: SwarmWorldRenderContext
    ) {
        let ps = max(0.5, context.petScale)
        let airFactor = max(0.35, 1.0 - max(0.0, (context.roofY - wy) / (30.0 * ps)))
        let fillColor = context.isDark ? CGColor(red: 0, green: 0, blue: 0, alpha: 0.42) : PetEmoji3DPalette.cgColor(0x0F172A, alpha: 0.14)
        ctx.saveGState()
        ctx.setAlpha(CGFloat(memberState.alpha) * 0.72)
        ctx.setFillColor(fillColor)
        let rect = CGRect(
            x: wx - 10.0 * ps * airFactor, y: context.roofY - 1.2 * ps * airFactor,
            width: 20.0 * ps * airFactor, height: 3.6 * ps * airFactor
        )
        ctx.fillEllipse(in: rect)
        ctx.restoreGState()
    }

    static func resolveEnteringParadeFrame(
        boat: SwarmBoatState,
        metrics: SwarmDragonBoatMetrics,
        roofY: CGFloat,
        ps: CGFloat,
        members: inout [BoatCrewParadeMemberState]
    ) -> BoatCrewParadeFrame {
        let p = boat.transitionProgress
        let leaderSeat = boat.seats[0]
        let leaderFootY = resolveSeatFootY(seat: leaderSeat, metrics: metrics, roofY: roofY, ps: ps, isLeader: true)
        let leaderTargetX = boat.worldX(forLocalOffsetX: leaderSeat.localOffsetX, petScale: Double(ps))

        if p < 0.28 {
            let sp = easeOutCubic(p / 0.28)
            members[0].inSeat = false
            members[0].worldX = leaderTargetX
            members[0].worldY = Double(roofY) + (leaderFootY - Double(roofY)) * sp
            if p > 0.06 {
                members[0].bubbleText = L10n.tr("🥁 击鼓聚队！", en: "🥁 Rally crew!")
            }
        }

        let count = members.count
        let stagger = count <= 2 ? 0.0 : min(0.16, (0.92 - 0.24 - 0.30) / Double(count - 2))
        let guestCtx = ParadeGuestContext(
            boat: boat, metrics: metrics, roofY: Double(roofY), ps: Double(ps), progress: p, stagger: stagger
        )
        var bounceDip = 0.0
        for idx in 1 ..< count {
            let result = stepEnteringGuest(index: idx, ctx: guestCtx)
            members[idx] = result.member
            bounceDip = max(bounceDip, result.impactDip)
        }
        return BoatCrewParadeFrame(
            boatAlpha: easeOutCubic(clamp01(p / 0.26)),
            waterTrackAlpha: sin(clamp01(p / 0.40) * .pi),
            oarAlpha: easeOutCubic(clamp01((p - 0.86) / 0.14)),
            lightAlpha: easeOutCubic(clamp01((p - 0.84) / 0.16)),
            calloutAlpha: easeOutCubic(clamp01((p - 0.88) / 0.12)),
            bounceDipY: bounceDip,
            members: members
        )
    }

    private static func stepEnteringGuest(index: Int, ctx: ParadeGuestContext) -> (member: BoatCrewParadeMemberState, impactDip: Double) {
        let sT = 0.24 + Double(index - 1) * ctx.stagger
        let dT = 0.30
        let tp = clamp01((ctx.progress - sT) / dT)
        var member = BoatCrewParadeMemberState()
        guard tp > 0 else {
            member.visible = false
            return (member, 0.0)
        }
        let seat = ctx.boat.seats[index]
        let dirSign = ctx.boat.directionSign
        let targetX = ctx.boat.worldX(forLocalOffsetX: seat.localOffsetX, petScale: ctx.ps)
        let hopX = targetX - dirSign * 30.0 * ctx.ps
        if tp < 0.45 {
            let runP = tp / 0.45
            let startX = ctx.boat.centerX - dirSign * (ctx.metrics.totalWidth * 0.5 + 20.0) * ctx.ps
            member.inSeat = false
            member.walkingRunner = true
            member.alpha = easeOutCubic(clamp01(runP * 1.4))
            member.worldX = startX + (hopX - startX) * runP
            member.worldY = ctx.roofY
            return (member, 0.0)
        }
        if tp < 1.0 {
            let jp = (tp - 0.45) / 0.55
            let seatFootY = resolveSeatFootY(
                seat: seat, metrics: ctx.metrics, roofY: CGFloat(ctx.roofY), ps: CGFloat(ctx.ps), isLeader: false
            )
            member.inSeat = false
            member.worldX = hopX + (targetX - hopX) * jp
            member.worldY = ctx.roofY + (seatFootY - ctx.roofY) * jp - sin(jp * .pi) * 20.0 * ctx.ps
            return (member, 0.0)
        }
        let impT = clamp01((ctx.progress - (sT + dT)) / 0.14)
        return (member, sin(impT * .pi) * 1.3)
    }

    static func resolveExitingParadeFrame(
        boat: SwarmBoatState,
        metrics: SwarmDragonBoatMetrics,
        roofY: CGFloat,
        ps: CGFloat,
        members: inout [BoatCrewParadeMemberState]
    ) -> BoatCrewParadeFrame {
        let p = boat.transitionProgress
        let count = members.count
        let stagger = count <= 2 ? 0.0 : min(0.09, 0.26 / Double(count - 2))
        let exitCtx = ParadeGuestContext(
            boat: boat, metrics: metrics, roofY: Double(roofY), ps: Double(ps), progress: p, stagger: stagger
        )
        var bounceDip = 0.0
        for idx in 1 ..< count {
            let reverseOrder = (count - 1) - idx
            let result = stepExitingGuest(index: idx, order: reverseOrder, ctx: exitCtx)
            members[idx] = result.member
            bounceDip = max(bounceDip, result.impactDip)
        }

        let leaderSeat = boat.seats[0]
        let leaderFootY = resolveSeatFootY(seat: leaderSeat, metrics: metrics, roofY: roofY, ps: ps, isLeader: true)
        let leaderWX = boat.worldX(forLocalOffsetX: leaderSeat.localOffsetX, petScale: Double(ps))
        if p >= 0.04 && p < 0.62 {
            members[0].bubbleText = L10n.tr("👋 任务收队！", en: "👋 Crew dismissed!")
        }
        if p >= 0.50 {
            let hostP = clamp01((p - 0.50) / 0.46)
            members[0].inSeat = false
            members[0].worldX = leaderWX
            members[0].worldY = leaderFootY + (Double(roofY) - leaderFootY) * easeOutCubic(hostP)
                - sin(hostP * .pi) * 13.0 * Double(ps)
        }

        return BoatCrewParadeFrame(
            boatAlpha: 1.0 - easeInOutCubic(clamp01((p - 0.52) / 0.48)),
            waterTrackAlpha: sin(clamp01((p - 0.48) / 0.50) * .pi) * 0.85,
            oarAlpha: 1.0 - easeOutCubic(clamp01(p / 0.22)),
            lightAlpha: 1.0 - easeOutCubic(clamp01(p / 0.30)),
            calloutAlpha: 1.0 - easeOutCubic(clamp01(p / 0.20)),
            bounceDipY: bounceDip,
            members: members
        )
    }

    private static func stepExitingGuest(
        index: Int, order: Int, ctx: ParadeGuestContext
    ) -> (member: BoatCrewParadeMemberState, impactDip: Double) {
        let tp = clamp01((ctx.progress - (0.04 + Double(order) * ctx.stagger)) / 0.46)
        var member = BoatCrewParadeMemberState()
        guard tp > 0 else { return (member, 0.0) }
        guard tp < 1.0 else {
            member.visible = false
            return (member, 0.0)
        }
        let seat = ctx.boat.seats[index]
        let dirSign = ctx.boat.directionSign
        let wx = ctx.boat.worldX(forLocalOffsetX: seat.localOffsetX, petScale: ctx.ps)
        let hopLandX = wx - dirSign * 22.0 * ctx.ps
        member.inSeat = false
        member.scaleX = -1.0
        if tp < 0.48 {
            let jp = tp / 0.48
            let seatFootY = resolveSeatFootY(
                seat: seat, metrics: ctx.metrics, roofY: CGFloat(ctx.roofY), ps: CGFloat(ctx.ps), isLeader: false
            )
            member.worldX = wx + (hopLandX - wx) * jp
            member.worldY = seatFootY + (ctx.roofY - seatFootY) * jp - sin(jp * .pi) * 16.0 * ctx.ps
            return (member, tp < 0.14 ? sin((tp / 0.14) * .pi) * 0.9 : 0.0)
        }
        let runP = (tp - 0.48) / 0.52
        member.walkingRunner = true
        member.worldX = hopLandX - dirSign * 34.0 * ctx.ps * easeOutCubic(runP)
        member.worldY = ctx.roofY
        member.alpha = 1.0 - easeInOutCubic(clamp01((runP - 0.25) / 0.75))
        member.visible = member.alpha > 0.02
        return (member, 0.0)
    }

    static func clamp01(_ v: Double) -> Double { min(1.0, max(0.0, v)) }
    static func easeOutCubic(_ t: Double) -> Double { 1.0 - pow(1.0 - clamp01(t), 3.0) }
    static func easeInOutCubic(_ t: Double) -> Double {
        let x = clamp01(t)
        return x < 0.5 ? 4.0 * x * x * x : 1.0 - pow(-2.0 * x + 2.0, 3.0) / 2.0
    }
}
