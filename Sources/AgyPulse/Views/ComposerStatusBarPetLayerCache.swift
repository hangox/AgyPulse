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

    var appearanceEpochKey: String {
        "\(companion.rawValue)|\(customPetFingerprint)|\(renderStyle.rawValue)|\(isDark)|\(scaleQuarter)|\(colorSpaceName)"
    }
}

/// 宠物本体 76×68pt 紧致 CGImage 有界 LRU 缓存（上限 64 帧，避免常规漫步反复重绘）
@MainActor
final class PetBodySpriteCache {
    private let maxEntries = 64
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

/// 宠物脚底软阴影缓存（常规 28×8pt / 圣诞雪橇 64×8pt，随暗亮/屏幕缩放/色域缓存一次并全程 GPU 缩放位移）
@MainActor
final class PetGroundShadowCache {
    private struct Key: Hashable {
        let isDark: Bool
        let scaleQuarter: Int
        let colorSpaceName: String
        let isWideSleigh: Bool
    }

    private var lastKey: Key?
    private var cachedImage: CGImage?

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
        if key == lastKey, let cachedImage {
            return cachedImage
        }
        let img = ComposerStatusBarPetRenderer.renderGroundShadow(
            isDark: isDark,
            scale: scale,
            colorSpace: colorSpace,
            isWideSleigh: isWideSleigh
        )
        lastKey = key
        cachedImage = img
        return img
    }

    func clear() {
        lastKey = nil
        cachedImage = nil
    }
}

/// 紧致局部世界特效图层（由 QuartzCore 分配屏幕原生色域 Backing Store，按世界原点平移局部绘制）
final class PetWorldEffectsLayer: CALayer {
    var worldOrigin: CGPoint = .zero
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
