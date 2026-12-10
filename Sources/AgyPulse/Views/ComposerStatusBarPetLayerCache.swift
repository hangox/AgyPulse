import AgyPulseCore
import CoreGraphics
import QuartzCore

/// 屋顶萌宠本体小纹理 LRU 缓存键（外观参数变更或跨物种/画风/屏幕色域切换时自动失配刷新）
struct PetBodySpriteCacheKey: Hashable {
    let companion: ComposerStatusBarPetCompanion
    let customPetFingerprint: String
    let renderStyle: ComposerStatusBarPetRenderStyle
    let isDark: Bool
    let isCritical: Bool
    let scaleQuarter: Int
    let colorSpaceName: String
    let poseKey: ComposerStatusBarPetBodyPoseKey

    /// 共享环境纪元键（仅随画风、暗亮、缩放与色域变化，允许不同品种在 Swarm 同屏时共用 LRU 缓存）
    var appearanceEpochKey: String {
        "\(renderStyle.rawValue)|\(isDark)|\(scaleQuarter)|\(colorSpaceName)"
    }
}

/// 宠物本体 76×68pt 紧致 CGImage 有界 LRU 缓存（上限 320 帧，支持单宠与 Swarm 多宠同屏共用缓存）
@MainActor
final class PetBodySpriteCache {
    private let maxEntries = 320
    private var currentEpoch: String = ""
    private var entries: [PetBodySpriteCacheKey: CGImage] = [:]
    private var lruOrder: [PetBodySpriteCacheKey] = []

    func image(
        for key: PetBodySpriteCacheKey,
        render: () -> CGImage?
    ) -> CGImage? {
        let epoch = key.appearanceEpochKey
        if epoch != currentEpoch {
            clear()
            currentEpoch = epoch
        }

        if let cached = entries[key] {
            promoteToMostRecent(key)
            return cached
        }

        guard let rendered = render() else { return nil }
        insert(rendered, for: key)
        return rendered
    }

    func clear() {
        entries.removeAll()
        lruOrder.removeAll()
        currentEpoch = ""
    }

    private func promoteToMostRecent(_ key: PetBodySpriteCacheKey) {
        if lruOrder.last == key { return }
        if let idx = lruOrder.firstIndex(of: key) {
            lruOrder.remove(at: idx)
        }
        lruOrder.append(key)
    }

    private func insert(_ image: CGImage, for key: PetBodySpriteCacheKey) {
        entries[key] = image
        promoteToMostRecent(key)
        while lruOrder.count > maxEntries {
            let evicted = lruOrder.removeFirst()
            entries.removeValue(forKey: evicted)
        }
    }
}

/// 宠物脚底软阴影缓存（常规 28×8pt / 圣诞雪橇 64×8pt，按规格字典缓存并全程 GPU 缩放位移）
@MainActor
final class PetGroundShadowCache {
    private struct Key: Hashable {
        let isDark: Bool
        let scaleQuarter: Int
        let colorSpaceName: String
        let isWideSleigh: Bool
    }

    private var cachedImages: [Key: CGImage] = [:]

    func image(
        isDark: Bool,
        scale: CGFloat,
        colorSpace: CGColorSpace,
        isWideSleigh: Bool = false
    ) -> CGImage? {
        let csName = (colorSpace.name as String?) ?? "sRGB"
        let key = Key(
            isDark: isDark,
            scaleQuarter: Int((scale * 4.0).rounded()),
            colorSpaceName: csName,
            isWideSleigh: isWideSleigh
        )
        if let existing = cachedImages[key] {
            return existing
        }
        guard let img = ComposerStatusBarPetRenderer.renderGroundShadow(
            isDark: isDark,
            scale: scale,
            colorSpace: colorSpace,
            isWideSleigh: isWideSleigh
        ) else {
            return nil
        }
        if cachedImages.count >= 8 {
            cachedImages.removeAll()
        }
        cachedImages[key] = img
        return img
    }

    func clear() {
        cachedImages.removeAll()
    }
}

/// 紧致局部世界特效图层（由 QuartzCore 分配屏幕原生色域 Backing Store，按世界原点平移局部绘制）
final class PetWorldEffectsLayer: CALayer {
    var worldOrigin: CGPoint = .zero
    var lastRenderedFingerprint: Int?
    var drawContent: ((CGContext) -> Void)?

    override init() {
        super.init()
        configureDefaults()
    }

    override init(layer: Any) {
        super.init(layer: layer)
        configureDefaults()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("不支持从 Interface Builder 初始化")
    }

    private func configureDefaults() {
        // PetRoofCALayerView.isFlipped == true 已使宿主根图层翻转；子层不可再设 isGeometryFlipped = true，
        // 否则 Core Animation 的相对 XOR 翻转会负负得正，导致篮筐、气泡与粒子上下倒立
        needsDisplayOnBoundsChange = false
        drawsAsynchronously = false
        anchorPoint = .zero
    }

    override func draw(in ctx: CGContext) {
        guard let drawContent else { return }
        ctx.saveGState()
        ctx.translateBy(x: -worldOrigin.x, y: -worldOrigin.y)
        drawContent(ctx)
        ctx.restoreGState()
    }
}

/// Swarm 多宠前景/背景特效世界包围盒计算（供 CALayer 局部紧致重绘与防裁剪）
enum ComposerStatusBarPetSwarmEffectsBounds {
    static func backEffectsRect(context: ComposerStatusBarPetRenderer.SwarmWorldRenderContext) -> CGRect? {
        guard context.size.width > 1, context.size.height > 1 else { return nil }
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

/// 屋顶前后景特效层轻量指纹计算（跳过静态帧的无效 CoreGraphics 重绘）
enum PetWorldEffectsFingerprint {
    static func back(
        rect: CGRect,
        request: ComposerStatusBarPetRenderer.RenderRequest,
        swarmContext: ComposerStatusBarPetRenderer.SwarmWorldRenderContext,
        showSwarmFX: Bool
    ) -> Int {
        var h = Hasher()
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
