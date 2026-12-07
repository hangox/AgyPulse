import AgyPulseCore
import AppKit
import CoreGraphics
import Foundation

/// 位图透明通道像素级查找表（供 0.12 Alpha 阈值 O(1) 命中检测）
public struct CornerPetAlphaMask: Sendable {
    public let width: Int
    public let height: Int
    private let alphaBytes: [UInt8]

    public init(width: Int, height: Int, alphaBytes: [UInt8]) {
        self.width = max(0, width)
        self.height = max(0, height)
        self.alphaBytes = alphaBytes
    }

    /// 从 CGImage 提取 8-bit 透明通道查表数组（顶左上原点布局）
    public static func from(cgImage: CGImage) -> CornerPetAlphaMask {
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else {
            return CornerPetAlphaMask(width: 0, height: 0, alphaBytes: [])
        }
        var bytes = [UInt8](repeating: 0, count: width * height)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        let bitmapInfo = CGImageAlphaInfo.alphaOnly.rawValue
        guard let context = CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return CornerPetAlphaMask(width: 0, height: 0, alphaBytes: [])
        }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return CornerPetAlphaMask(width: width, height: height, alphaBytes: bytes)
    }

    /// 查询顶左上归一化坐标 (0...1, 0...1) 处的像素 Alpha 值（0.0...1.0）
    public func alpha(atNormalizedPoint point: CGPoint) -> CGFloat {
        guard width > 0, height > 0,
              point.x >= 0, point.x <= 1,
              point.y >= 0, point.y <= 1 else {
            return 0
        }
        let px = min(width - 1, max(0, Int((point.x * CGFloat(width - 1)).rounded())))
        let py = min(height - 1, max(0, Int((point.y * CGFloat(height - 1)).rounded())))
        let index = py * width + px
        guard index >= 0, index < alphaBytes.count else { return 0 }
        return CGFloat(alphaBytes[index]) / 255.0
    }

    /// 判断归一化坐标是否命中非透明实体区域（默认阈值 > 0.12）
    public func isHit(atNormalizedPoint point: CGPoint, threshold: CGFloat = 0.12) -> Bool {
        alpha(atNormalizedPoint: point) > threshold
    }
}

/// 方案 3 拆层微表情与 24fps 透明视频本地已加载资源集合
public struct CornerPetLayeredRigAssets {
    public let spec: CornerPetLayeredRigSpec
    public let baseHeadBody: CGImage
    public let earLeft: CGImage
    public let earRight: CGImage
    public let pawLeft: CGImage
    public let pawRight: CGImage
    public let eyeSparkleOverlay: CGImage?
    public let eyeDrowsyOverlay: CGImage?
    public let mouthFocusOverlay: CGImage?
    public let mouthYawnOverlay: CGImage?
    public let videoClipURLs: [CornerPetActiveVideoClip: URL]
}

/// 单个萌宠已加载的规范、多动作图层纹理与像素级 Alpha 遮罩缓存
public struct CornerPetLoadedVisual {
    public let spec: CornerPetRigSpec
    public let bodyImage: NSImage
    public let bodyCGImage: CGImage
    public let alphaMask: CornerPetAlphaMask
    public let happyOverlayImage: CGImage?
    public let sleepOverlayImage: CGImage?
    public let spriteImages: [CornerPetSpriteKey: CGImage]
    public let spriteAlphaMasks: [CornerPetSpriteKey: CornerPetAlphaMask]
    public let layeredRig: CornerPetLayeredRigAssets?
    public let sidePeekImage: CGImage?
    public let sidePeekAlphaMask: CornerPetAlphaMask?
    public let sidePeekBaseImage: CGImage?
    public let sidePeekBaseAlphaMask: CornerPetAlphaMask?
    public let sidePeekPawUpperImage: CGImage?
    public let sidePeekPawLowerImage: CGImage?
    public let isUsingFallbackArtwork: Bool

    public init(
        spec: CornerPetRigSpec,
        bodyImage: NSImage,
        bodyCGImage: CGImage,
        alphaMask: CornerPetAlphaMask,
        happyOverlayImage: CGImage?,
        sleepOverlayImage: CGImage?,
        spriteImages: [CornerPetSpriteKey: CGImage],
        spriteAlphaMasks: [CornerPetSpriteKey: CornerPetAlphaMask],
        layeredRig: CornerPetLayeredRigAssets? = nil,
        sidePeekImage: CGImage? = nil,
        sidePeekAlphaMask: CornerPetAlphaMask? = nil,
        sidePeekBaseImage: CGImage? = nil,
        sidePeekBaseAlphaMask: CornerPetAlphaMask? = nil,
        sidePeekPawUpperImage: CGImage? = nil,
        sidePeekPawLowerImage: CGImage? = nil,
        isUsingFallbackArtwork: Bool
    ) {
        self.spec = spec
        self.bodyImage = bodyImage
        self.bodyCGImage = bodyCGImage
        self.alphaMask = alphaMask
        self.happyOverlayImage = happyOverlayImage
        self.sleepOverlayImage = sleepOverlayImage
        self.spriteImages = spriteImages
        self.spriteAlphaMasks = spriteAlphaMasks
        self.layeredRig = layeredRig
        self.sidePeekImage = sidePeekImage
        self.sidePeekAlphaMask = sidePeekAlphaMask
        self.sidePeekBaseImage = sidePeekBaseImage
        self.sidePeekBaseAlphaMask = sidePeekBaseAlphaMask
        self.sidePeekPawUpperImage = sidePeekPawUpperImage
        self.sidePeekPawLowerImage = sidePeekPawLowerImage
        self.isUsingFallbackArtwork = isUsingFallbackArtwork
    }

    /// 获取指定动作精灵键对应的纹理（缺失时自动回退主立绘）
    public func cgImage(for key: CornerPetSpriteKey) -> CGImage {
        spriteImages[key] ?? bodyCGImage
    }

    /// 获取指定动作精灵键对应的像素 Alpha 遮罩（缺失时自动回退主立绘遮罩）
    public func alphaMask(for key: CornerPetSpriteKey) -> CornerPetAlphaMask {
        spriteAlphaMasks[key] ?? alphaMask
    }
}

/// 窗口右上角萌宠资产加载与缓存管理器
///
/// 按优先级查找：
/// 1. `Bundle.main.resourceURL/CornerPet`
/// 2. 开发运行态工程根目录 `Resources/CornerPet`
/// 3. 资源缺失时自动回退内建矢量降级立绘，确保永不崩溃
@MainActor
public final class CornerPetAssetLoader {
    public static let shared = CornerPetAssetLoader()

    private var cachedManifest: CornerPetRigManifest?
    private var cachedVisuals: [CornerPetKind: CornerPetLoadedVisual] = [:]
    private var cachedAssetDirectory: URL?

    public init() {}

    /// 清除内存缓存（供热更新或调试刷新使用）
    public func invalidateCache() {
        cachedManifest = nil
        cachedVisuals.removeAll()
        cachedAssetDirectory = nil
    }

    /// 加载或读取缓存的 rig-manifest.json（缺失或解析失败时自动回退内建默认值）
    public func loadManifest() -> CornerPetRigManifest {
        if let cachedManifest {
            return cachedManifest
        }
        let resolved: CornerPetRigManifest
        if let dir = resolveAssetDirectory() {
            let manifestURL = dir.appendingPathComponent("rig-manifest.json", isDirectory: false)
            if let data = try? Data(contentsOf: manifestURL),
               let decoded = try? JSONDecoder().decode(CornerPetRigManifest.self, from: data),
               decoded.schemaVersion >= 1 {
                resolved = decoded
            } else {
                resolved = .defaultFallback
            }
        } else {
            resolved = .defaultFallback
        }
        cachedManifest = resolved
        return resolved
    }

    /// 加载指定品种萌宠的骨骼规范、全套多动作 PNG 纹理与像素级 Alpha 遮罩
    public func loadVisual(for kind: CornerPetKind) -> CornerPetLoadedVisual {
        if let cached = cachedVisuals[kind] {
            return cached
        }
        let manifest = loadManifest()
        let spec = manifest.spec(for: kind)
        let dir = resolveAssetDirectory()

        let loadedBody = dir.flatMap { loadCGImage(relativePath: spec.bodyImage, baseDirectory: $0) }
        let happyOverlay = dir.flatMap { base in
            spec.happyOverlayImage.flatMap { loadCGImage(relativePath: $0, baseDirectory: base) }
        }
        let sleepOverlay = dir.flatMap { base in
            spec.sleepOverlayImage.flatMap { loadCGImage(relativePath: $0, baseDirectory: base) }
        }
        let primary = resolvePrimaryArtwork(
            loadedBody: loadedBody,
            spec: spec,
            kind: kind
        )
        let primaryMask = CornerPetAlphaMask.from(cgImage: primary.cgImage)
        let (spriteImages, spriteMasks) = loadMultiStateSprites(
            spec: spec,
            dir: dir,
            primaryCGImage: primary.cgImage,
            primaryMask: primaryMask
        )

        let sideAssets = loadSidePeekAssets(spec: spec, dir: dir)

        let visual = CornerPetLoadedVisual(
            spec: spec,
            bodyImage: primary.nsImage,
            bodyCGImage: primary.cgImage,
            alphaMask: primaryMask,
            happyOverlayImage: happyOverlay,
            sleepOverlayImage: sleepOverlay,
            spriteImages: spriteImages,
            spriteAlphaMasks: spriteMasks,
            layeredRig: loadLayeredRig(spec: spec, dir: dir),
            sidePeekImage: sideAssets.image,
            sidePeekAlphaMask: sideAssets.mask,
            sidePeekBaseImage: sideAssets.baseImage,
            sidePeekBaseAlphaMask: sideAssets.baseMask,
            sidePeekPawUpperImage: sideAssets.pawUpper,
            sidePeekPawLowerImage: sideAssets.pawLower,
            isUsingFallbackArtwork: primary.isFallback
        )
        cachedVisuals[kind] = visual
        return visual
    }

    private struct SidePeekLoadedAssets {
        let image: CGImage?
        let mask: CornerPetAlphaMask?
        let baseImage: CGImage?
        let baseMask: CornerPetAlphaMask?
        let pawUpper: CGImage?
        let pawLower: CGImage?
    }

    private func loadSidePeekAssets(spec: CornerPetRigSpec, dir: URL?) -> SidePeekLoadedAssets {
        guard let dir, let sideSpec = spec.sidePeek else {
            return SidePeekLoadedAssets(
                image: nil,
                mask: nil,
                baseImage: nil,
                baseMask: nil,
                pawUpper: nil,
                pawLower: nil
            )
        }
        let img = loadCGImage(relativePath: sideSpec.image, baseDirectory: dir)
        let baseImg = sideSpec.baseHeadBodyImage.flatMap { loadCGImage(relativePath: $0, baseDirectory: dir) }
        return SidePeekLoadedAssets(
            image: img,
            mask: img.map { CornerPetAlphaMask.from(cgImage: $0) },
            baseImage: baseImg,
            baseMask: baseImg.map { CornerPetAlphaMask.from(cgImage: $0) },
            pawUpper: sideSpec.pawUpperImage.flatMap { loadCGImage(relativePath: $0, baseDirectory: dir) },
            pawLower: sideSpec.pawLowerImage.flatMap { loadCGImage(relativePath: $0, baseDirectory: dir) }
        )
    }

    private struct PrimaryArtworkResult {
        let cgImage: CGImage
        let nsImage: NSImage
        let isFallback: Bool
    }

    private func resolvePrimaryArtwork(
        loadedBody: CGImage?,
        spec: CornerPetRigSpec,
        kind: CornerPetKind
    ) -> PrimaryArtworkResult {
        if let loadedBody {
            let nsImage = NSImage(cgImage: loadedBody, size: NSSize(width: spec.baseWidthPt, height: spec.baseHeightPt))
            return PrimaryArtworkResult(cgImage: loadedBody, nsImage: nsImage, isFallback: false)
        }
        let fallback = CornerPetFallbackArtwork.renderBodyImage(for: spec, kind: kind)
        return PrimaryArtworkResult(cgImage: fallback.cgImage, nsImage: fallback.nsImage, isFallback: true)
    }

    private func loadMultiStateSprites(
        spec: CornerPetRigSpec,
        dir: URL?,
        primaryCGImage: CGImage,
        primaryMask: CornerPetAlphaMask
    ) -> ([CornerPetSpriteKey: CGImage], [CornerPetSpriteKey: CornerPetAlphaMask]) {
        var spriteImages: [CornerPetSpriteKey: CGImage] = [.peekIdle: primaryCGImage]
        var spriteMasks: [CornerPetSpriteKey: CornerPetAlphaMask] = [.peekIdle: primaryMask]
        guard let multi = spec.multiState, let dir else {
            return (spriteImages, spriteMasks)
        }
        for (key, frameSpec) in multi.frames {
            if key == .peekIdle, frameSpec.image == spec.bodyImage {
                continue
            }
            if let img = loadCGImage(relativePath: frameSpec.image, baseDirectory: dir) {
                spriteImages[key] = img
                spriteMasks[key] = CornerPetAlphaMask.from(cgImage: img)
            }
        }
        return (spriteImages, spriteMasks)
    }

    private func resolveAssetDirectory() -> URL? {
        if let cachedAssetDirectory {
            return cachedAssetDirectory
        }
        let fm = FileManager.default
        if let bundleCornerPet = Bundle.main.resourceURL?.appendingPathComponent("CornerPet", isDirectory: true),
           fm.fileExists(atPath: bundleCornerPet.path) {
            cachedAssetDirectory = bundleCornerPet
            return bundleCornerPet
        }

        // 开发态回退：向上探查工程 Resources/CornerPet 目录
        let seeds: [URL] = [
            URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true),
            Bundle.main.bundleURL.deletingLastPathComponent(),
        ]
        for seed in seeds {
            var current = seed
            for _ in 0..<6 {
                let candidate = current
                    .appendingPathComponent("Resources", isDirectory: true)
                    .appendingPathComponent("CornerPet", isDirectory: true)
                if fm.fileExists(atPath: candidate.path) {
                    cachedAssetDirectory = candidate
                    return candidate
                }
                let parent = current.deletingLastPathComponent()
                if parent.path == current.path { break }
                current = parent
            }
        }
        return nil
    }

    private func loadLayeredRig(spec: CornerPetRigSpec, dir: URL?) -> CornerPetLayeredRigAssets? {
        guard let rigSpec = spec.layeredRig, let dir,
              let baseHeadBody = loadCGImage(relativePath: rigSpec.baseHeadBodyImage, baseDirectory: dir),
              let earLeft = loadCGImage(relativePath: rigSpec.earLeftImage, baseDirectory: dir),
              let earRight = loadCGImage(relativePath: rigSpec.earRightImage, baseDirectory: dir),
              let pawLeft = loadCGImage(relativePath: rigSpec.pawLeftImage, baseDirectory: dir),
              let pawRight = loadCGImage(relativePath: rigSpec.pawRightImage, baseDirectory: dir) else {
            return nil
        }
        var clipURLs: [CornerPetActiveVideoClip: URL] = [:]
        if let path = rigSpec.trotLoopVideo, let url = resolveResourceURL(relativePath: path, baseDirectory: dir) {
            clipURLs[.trotLoop] = url
        }
        if let path = rigSpec.greetWaveVideo, let url = resolveResourceURL(relativePath: path, baseDirectory: dir) {
            clipURLs[.greetWave] = url
        }
        if let path = rigSpec.yawnToSleepVideo, let url = resolveResourceURL(relativePath: path, baseDirectory: dir) {
            clipURLs[.yawnToSleep] = url
        }
        return CornerPetLayeredRigAssets(
            spec: rigSpec,
            baseHeadBody: baseHeadBody,
            earLeft: earLeft,
            earRight: earRight,
            pawLeft: pawLeft,
            pawRight: pawRight,
            eyeSparkleOverlay: rigSpec.eyeSparkleOverlayImage.flatMap { loadCGImage(relativePath: $0, baseDirectory: dir) },
            eyeDrowsyOverlay: rigSpec.eyeDrowsyOverlayImage.flatMap { loadCGImage(relativePath: $0, baseDirectory: dir) },
            mouthFocusOverlay: rigSpec.mouthFocusOverlayImage.flatMap { loadCGImage(relativePath: $0, baseDirectory: dir) },
            mouthYawnOverlay: rigSpec.mouthYawnOverlayImage.flatMap { loadCGImage(relativePath: $0, baseDirectory: dir) },
            videoClipURLs: clipURLs
        )
    }

    private func resolveResourceURL(relativePath: String, baseDirectory: URL) -> URL? {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("..") else { return nil }
        let fileURL = baseDirectory.appendingPathComponent(trimmed, isDirectory: false)
        return FileManager.default.fileExists(atPath: fileURL.path) ? fileURL : nil
    }

    private func loadCGImage(relativePath: String, baseDirectory: URL) -> CGImage? {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("..") else { return nil }
        let fileURL = baseDirectory.appendingPathComponent(trimmed, isDirectory: false)
        guard let image = NSImage(contentsOf: fileURL) else { return nil }
        var rect = CGRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }
}
