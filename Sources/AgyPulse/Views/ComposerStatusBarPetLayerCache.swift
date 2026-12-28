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
    let separateBall: Bool
    let huggingGap: Bool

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
            OverlayPerformance.shared.record(\.hits)
            promoteToMostRecent(key)
            return cached
        }

        OverlayPerformance.shared.record(\.misses)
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
        // 强制 8-bit 整型像素格式，避开昂贵的 RGBAf16 软件浮点重采样
        needsDisplayOnBoundsChange = false
        drawsAsynchronously = false
        contentsFormat = .RGBA8Uint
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
