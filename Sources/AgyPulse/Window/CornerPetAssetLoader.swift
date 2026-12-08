import AgyPulseCore
import AppKit
import CoreGraphics
import Foundation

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
    var customEntriesByID: [String: CustomCornerPetEntry] = [:]
    var customEntryOrder: [String] = []

    public init() {}

    /// 清除内存缓存（供热更新或调试刷新使用）
    public func invalidateCache() {
        cachedManifest = nil
        cachedVisuals.removeAll()
        cachedAssetDirectory = nil
    }

    /// 同步自定义皮肤列表并刷新内存清单与纹理缓存
    public func updateCustomEntries(_ entries: [CustomCornerPetEntry]) {
        customEntriesByID = Dictionary(uniqueKeysWithValues: entries.map { ($0.spec.id, $0) })
        customEntryOrder = entries.map(\.spec.id)
        cachedManifest = nil
        cachedVisuals.removeAll()
    }

    /// 获取自定义皮肤目录的内部文件解析基址与可选 skinID
    func resolveVisualDirectory(for kind: CornerPetKind) -> (baseDir: URL?, customSkinID: String?) {
        if let customEntry = customEntriesByID[kind.rawValue] {
            return (customEntry.directoryURL, customEntry.spec.id)
        }
        return (resolveAssetDirectory(), nil)
    }

    /// 返回内置官方资产文件路径（供导出自定义示例模板复用）
    public func builtInAssetURL(relativePath: String) -> URL? {
        guard let dir = resolveAssetDirectory() else { return nil }
        return resolveResourceURL(relativePath: relativePath, baseDirectory: dir)
    }

    /// 加载或读取缓存的 rig-manifest.json（自动合并官方角色与 ~/.config/agypulse/corner-pets/ 自定义皮肤）
    public func loadManifest() -> CornerPetRigManifest {
        if let cachedManifest {
            return cachedManifest
        }
        let builtInManifest: CornerPetRigManifest
        if let dir = resolveAssetDirectory() {
            let manifestURL = dir.appendingPathComponent("rig-manifest.json", isDirectory: false)
            if let data = try? Data(contentsOf: manifestURL),
               let decoded = try? JSONDecoder().decode(CornerPetRigManifest.self, from: data),
               decoded.schemaVersion >= 1 {
                builtInManifest = decoded
            } else {
                builtInManifest = .defaultFallback
            }
        } else {
            builtInManifest = .defaultFallback
        }
        let customSpecs = customEntryOrder.compactMap { customEntriesByID[$0]?.spec }
        let resolved = CornerPetRigManifest(
            schemaVersion: builtInManifest.schemaVersion,
            pets: builtInManifest.pets + customSpecs
        )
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
        let (dir, customID) = resolveVisualDirectory(for: kind)

        let loadedBody = dir.flatMap { loadCGImage(relativePath: spec.bodyImage, baseDirectory: $0, customSkinID: customID) }
        let happyOverlay = dir.flatMap { base in
            spec.happyOverlayImage.flatMap { loadCGImage(relativePath: $0, baseDirectory: base, customSkinID: customID) }
        }
        let sleepOverlay = dir.flatMap { base in
            spec.sleepOverlayImage.flatMap { loadCGImage(relativePath: $0, baseDirectory: base, customSkinID: customID) }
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
            customSkinID: customID,
            primaryCGImage: primary.cgImage,
            primaryMask: primaryMask
        )

        let sideAssets = loadSidePeekAssets(spec: spec, dir: dir, customSkinID: customID)

        let visual = CornerPetLoadedVisual(
            spec: spec,
            bodyImage: primary.nsImage,
            bodyCGImage: primary.cgImage,
            alphaMask: primaryMask,
            happyOverlayImage: happyOverlay,
            sleepOverlayImage: sleepOverlay,
            spriteImages: spriteImages,
            spriteAlphaMasks: spriteMasks,
            layeredRig: loadLayeredRig(spec: spec, dir: dir, customSkinID: customID),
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
}

private extension CornerPetAssetLoader {
    struct SidePeekLoadedAssets {
        let image: CGImage?
        let mask: CornerPetAlphaMask?
        let baseImage: CGImage?
        let baseMask: CornerPetAlphaMask?
        let pawUpper: CGImage?
        let pawLower: CGImage?
    }

    func loadSidePeekAssets(spec: CornerPetRigSpec, dir: URL?, customSkinID: String?) -> SidePeekLoadedAssets {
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
        let img = loadCGImage(relativePath: sideSpec.image, baseDirectory: dir, customSkinID: customSkinID)
        let baseImg = sideSpec.baseHeadBodyImage.flatMap {
            loadCGImage(relativePath: $0, baseDirectory: dir, customSkinID: customSkinID)
        }
        return SidePeekLoadedAssets(
            image: img,
            mask: img.map { CornerPetAlphaMask.from(cgImage: $0) },
            baseImage: baseImg,
            baseMask: baseImg.map { CornerPetAlphaMask.from(cgImage: $0) },
            pawUpper: sideSpec.pawUpperImage.flatMap {
                loadCGImage(relativePath: $0, baseDirectory: dir, customSkinID: customSkinID)
            },
            pawLower: sideSpec.pawLowerImage.flatMap {
                loadCGImage(relativePath: $0, baseDirectory: dir, customSkinID: customSkinID)
            }
        )
    }

    struct PrimaryArtworkResult {
        let cgImage: CGImage
        let nsImage: NSImage
        let isFallback: Bool
    }

    func resolvePrimaryArtwork(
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

    func loadMultiStateSprites(
        spec: CornerPetRigSpec,
        dir: URL?,
        customSkinID: String?,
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
            if let img = loadCGImage(relativePath: frameSpec.image, baseDirectory: dir, customSkinID: customSkinID) {
                spriteImages[key] = img
                spriteMasks[key] = CornerPetAlphaMask.from(cgImage: img)
            }
        }
        return (spriteImages, spriteMasks)
    }

    func resolveAssetDirectory() -> URL? {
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

    func loadLayeredRig(spec: CornerPetRigSpec, dir: URL?, customSkinID: String?) -> CornerPetLayeredRigAssets? {
        guard let rigSpec = spec.layeredRig, let dir,
              let baseHeadBody = loadCGImage(relativePath: rigSpec.baseHeadBodyImage, baseDirectory: dir, customSkinID: customSkinID),
              let earLeft = loadCGImage(relativePath: rigSpec.earLeftImage, baseDirectory: dir, customSkinID: customSkinID),
              let earRight = loadCGImage(relativePath: rigSpec.earRightImage, baseDirectory: dir, customSkinID: customSkinID),
              let pawLeft = loadCGImage(relativePath: rigSpec.pawLeftImage, baseDirectory: dir, customSkinID: customSkinID),
              let pawRight = loadCGImage(relativePath: rigSpec.pawRightImage, baseDirectory: dir, customSkinID: customSkinID) else {
            return nil
        }
        var clipURLs: [CornerPetActiveVideoClip: URL] = [:]
        if let path = rigSpec.trotLoopVideo,
           let url = resolveResourceURL(relativePath: path, baseDirectory: dir, customSkinID: customSkinID) {
            clipURLs[.trotLoop] = url
        }
        if let path = rigSpec.greetWaveVideo,
           let url = resolveResourceURL(relativePath: path, baseDirectory: dir, customSkinID: customSkinID) {
            clipURLs[.greetWave] = url
        }
        if let path = rigSpec.yawnToSleepVideo,
           let url = resolveResourceURL(relativePath: path, baseDirectory: dir, customSkinID: customSkinID) {
            clipURLs[.yawnToSleep] = url
        }
        return CornerPetLayeredRigAssets(
            spec: rigSpec,
            baseHeadBody: baseHeadBody,
            earLeft: earLeft,
            earRight: earRight,
            pawLeft: pawLeft,
            pawRight: pawRight,
            eyeSparkleOverlay: rigSpec.eyeSparkleOverlayImage.flatMap {
                loadCGImage(relativePath: $0, baseDirectory: dir, customSkinID: customSkinID)
            },
            eyeDrowsyOverlay: rigSpec.eyeDrowsyOverlayImage.flatMap {
                loadCGImage(relativePath: $0, baseDirectory: dir, customSkinID: customSkinID)
            },
            mouthFocusOverlay: rigSpec.mouthFocusOverlayImage.flatMap {
                loadCGImage(relativePath: $0, baseDirectory: dir, customSkinID: customSkinID)
            },
            mouthYawnOverlay: rigSpec.mouthYawnOverlayImage.flatMap {
                loadCGImage(relativePath: $0, baseDirectory: dir, customSkinID: customSkinID)
            },
            videoClipURLs: clipURLs
        )
    }

    func resolveResourceURL(
        relativePath: String,
        baseDirectory: URL,
        customSkinID: String? = nil
    ) -> URL? {
        if let customSkinID {
            return CornerPetCustomPaths.resolveSafeAssetURL(
                relativePath: relativePath,
                skinDirectoryURL: baseDirectory,
                skinId: customSkinID
            )
        }
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("..") else { return nil }
        let fileURL = baseDirectory.appendingPathComponent(trimmed, isDirectory: false)
        return FileManager.default.fileExists(atPath: fileURL.path) ? fileURL : nil
    }

    func loadCGImage(
        relativePath: String,
        baseDirectory: URL,
        customSkinID: String? = nil
    ) -> CGImage? {
        guard let fileURL = resolveResourceURL(
            relativePath: relativePath,
            baseDirectory: baseDirectory,
            customSkinID: customSkinID
        ) else { return nil }
        guard let image = NSImage(contentsOf: fileURL) else { return nil }
        var rect = CGRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }
}
