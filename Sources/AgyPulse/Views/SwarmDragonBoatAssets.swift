import AgyPulseCore
import AppKit
import CoreGraphics
import Foundation
import ImageIO

/// 赛博银钛透明机甲龙舟 2.5D 透明 PNG 拆件集合（共 9 张）
struct SwarmDragonBoatImageSet {
    let stern: CGImage
    let midBack: CGImage
    let bow: CGImage
    let sternFront: CGImage
    let midFront: CGImage
    let bowFront: CGImage
    let drum: CGImage
    let oar: CGImage
    let lantern: CGImage
}

/// 龙舟拆件 PNG 加载与永久缓存管理器
///
/// 按优先级探查：
/// 1. `Bundle.main.resourceURL/SwarmDragonBoat`
/// 2. 开发运行态或 `swift test` 向上探查工程根目录 `Resources/SwarmDragonBoat`
final class SwarmDragonBoatAssetStore: @unchecked Sendable {
    static let shared = SwarmDragonBoatAssetStore()

    private let lock = NSLock()
    private var didAttemptLoad = false
    private var cachedImages: SwarmDragonBoatImageSet?

    private init() {}

    func imageSet() -> SwarmDragonBoatImageSet? {
        lock.lock()
        defer { lock.unlock() }
        if didAttemptLoad {
            return cachedImages
        }
        didAttemptLoad = true
        guard let dir = resolveAssetDirectory() else {
            return nil
        }
        guard let stern = loadPNG("cyber_stern.png", in: dir),
              let midBack = loadPNG("cyber_mid_back.png", in: dir),
              let bow = loadPNG("cyber_bow.png", in: dir),
              let sternFront = loadPNG("cyber_stern_front.png", in: dir),
              let midFront = loadPNG("cyber_mid_front.png", in: dir),
              let bowFront = loadPNG("cyber_bow_front.png", in: dir),
              let drum = loadPNG("tech_drum.png", in: dir),
              let oar = loadPNG("tech_oar.png", in: dir),
              let lantern = loadPNG("tech_lantern.png", in: dir) else {
            return nil
        }
        let loaded = SwarmDragonBoatImageSet(
            stern: stern,
            midBack: midBack,
            bow: bow,
            sternFront: sternFront,
            midFront: midFront,
            bowFront: bowFront,
            drum: drum,
            oar: oar,
            lantern: lantern
        )
        cachedImages = loaded
        return loaded
    }

    private func resolveAssetDirectory() -> URL? {
        let fm = FileManager.default
        if let bundleDir = Bundle.main.resourceURL?.appendingPathComponent("SwarmDragonBoat", isDirectory: true),
           fm.fileExists(atPath: bundleDir.path) {
            return bundleDir
        }
        let seeds: [URL] = [
            URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true),
            Bundle.main.bundleURL.deletingLastPathComponent(),
            URL(fileURLWithPath: #filePath).deletingLastPathComponent(),
        ]
        for seed in seeds {
            var current = seed
            for _ in 0 ..< 7 {
                let candidate = current
                    .appendingPathComponent("Resources", isDirectory: true)
                    .appendingPathComponent("SwarmDragonBoat", isDirectory: true)
                if fm.fileExists(atPath: candidate.path) {
                    return candidate
                }
                let parent = current.deletingLastPathComponent()
                if parent.path == current.path { break }
                current = parent
            }
        }
        return nil
    }

    private func loadPNG(_ fileName: String, in directory: URL) -> CGImage? {
        let url = directory.appendingPathComponent(fileName, isDirectory: false)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}

/// 龙舟船员原生精灵姿态分类（坐姿已预先缩至 1:1 屏幕像素并裁去透明边距）
enum SwarmBoatPetPoseKind: Hashable {
    case active
    case sleep
    case walk(frame: Int)
    case seated(facingLeft: Bool, active: Bool)
}

/// 龙舟船员复用原生小人精灵有界 LRU 缓存（上限 96 帧）
@MainActor
final class SwarmDragonBoatPetSpriteCache {
    static let shared = SwarmDragonBoatPetSpriteCache()

    struct Entry {
        let image: CGImage
        let canvas: ComposerStatusBarPetCanvasSpec
        let tightSize: CGSize
        let anchorOffset: CGPoint
    }

    private struct CacheKey: Hashable {
        let companion: ComposerStatusBarPetCompanion
        let customPetFingerprint: String
        let renderStyle: ComposerStatusBarPetRenderStyle
        let isDark: Bool
        let petScaleQuarter: Int
        let backingScaleQuarter: Int
        let colorSpaceName: String
        let poseKind: SwarmBoatPetPoseKind
    }

    private let maxEntries = 96
    private var entries: [CacheKey: Entry] = [:]
    private var lruOrder: [CacheKey] = []

    private init() {}

    func sprite(
        seat: SwarmBoatSeat,
        poseKind: SwarmBoatPetPoseKind,
        context: ComposerStatusBarPetRenderer.SwarmWorldRenderContext
    ) -> Entry? {
        let customPet = seat.isCustomHostPet ? context.customPet : nil
        let ps = max(0.5, context.petScale)
        let effScale = max(1.0, context.backingScale)
        let csName = (context.colorSpace?.name as String?) ?? "sRGB"
        let key = CacheKey(
            companion: seat.companion,
            customPetFingerprint: customPet?.contentFingerprint ?? "",
            renderStyle: context.renderStyle,
            isDark: context.isDark,
            petScaleQuarter: Int((ps * 4.0).rounded()),
            backingScaleQuarter: Int((effScale * 4.0).rounded()),
            colorSpaceName: csName,
            poseKind: poseKind
        )
        if let cached = entries[key] {
            promote(key)
            return cached
        }
        let canvas = ComposerStatusBarPetBodyCanvas.spec(for: seat.companion, customPet: customPet)
        guard let rawImage = renderRawSprite(
            seat: seat, poseKind: poseKind, customPet: customPet, context: context, effScale: effScale
        ) else {
            return nil
        }
        let entry: Entry
        if case let .seated(facingLeft, _) = poseKind {
            let bakeInput = SeatedBakeInput(
                rawImage: rawImage, canvas: canvas, companion: seat.companion,
                facingLeft: facingLeft, ps: ps, effScale: effScale, colorSpace: context.colorSpace
            )
            entry = bakeTightSeatedEntry(bakeInput)
        } else {
            entry = Entry(
                image: rawImage, canvas: canvas,
                tightSize: canvas.size, anchorOffset: canvas.footOrigin
            )
        }
        insert(entry, for: key)
        return entry
    }

    private func renderRawSprite(
        seat: SwarmBoatSeat,
        poseKind: SwarmBoatPetPoseKind,
        customPet: CustomPetDefinition?,
        context: ComposerStatusBarPetRenderer.SwarmWorldRenderContext,
        effScale: CGFloat
    ) -> CGImage? {
        let ps = max(0.5, context.petScale)
        let petState = makePetState(for: seat, poseKind: poseKind, customPet: customPet)
        let isActive: Bool
        switch poseKind {
        case .sleep, .seated(_, false): isActive = false
        case .active, .walk, .seated(_, true): isActive = true
        }
        let semantic = ComposerStatusBarOpticalPalette.color(for: isActive ? .streaming : .idle, isDark: context.isDark)
        let request = ComposerStatusBarPetRenderer.RenderRequest(
            size: context.size, roofY: context.roofY, scale: effScale,
            state: petState, companion: seat.companion, customPet: customPet,
            renderStyle: context.renderStyle,
            activityColor: ComposerStatusBarOpticalPalette.resolveCGColor(semantic),
            isDark: context.isDark, isCritical: false, petScale: ps, colorSpace: context.colorSpace
        )
        return ComposerStatusBarPetRenderer.renderBodySprite(request)
    }

    private struct SeatedBakeInput {
        let rawImage: CGImage
        let canvas: ComposerStatusBarPetCanvasSpec
        let companion: ComposerStatusBarPetCompanion
        let facingLeft: Bool
        let ps: CGFloat
        let effScale: CGFloat
        let colorSpace: CGColorSpace?
    }

    /// 1:1 屏幕像素预缩 + 预镜像 + 紧致 Alpha 裁剪，彻底消除绘制期软件双线性重采样
    private func bakeTightSeatedEntry(_ input: SeatedBakeInput) -> Entry {
        let canvas = input.canvas
        let tweak = ComposerStatusBarPetRenderer.seatTweak(for: input.companion, isWideSleigh: canvas.isWideSleigh)
        let logicalW = ceil(canvas.size.width * input.ps * tweak.scale)
        let logicalH = ceil(canvas.size.height * input.ps * tweak.scale)
        let logicalSize = CGSize(width: logicalW, height: logicalH)
        let footPtX = logicalW * (canvas.footOrigin.x / canvas.size.width)
        let footPtY = logicalH * (canvas.footOrigin.y / canvas.size.height)

        guard let ctx = NativeBitmapContextFactory.makeFlippedContext(
            size: logicalSize, scale: input.effScale, colorSpace: input.colorSpace
        ) else {
            return Entry(
                image: input.rawImage, canvas: canvas, tightSize: logicalSize,
                anchorOffset: CGPoint(x: footPtX, y: footPtY)
            )
        }
        ctx.interpolationQuality = .high
        ctx.translateBy(x: footPtX, y: footPtY)
        if input.facingLeft {
            ctx.scaleBy(x: -1.0, y: 1.0)
        }
        ComposerStatusBarPetRenderer.drawFlippedCGImage(
            in: ctx, image: input.rawImage,
            rect: CGRect(x: -footPtX, y: -footPtY, width: logicalW, height: logicalH)
        )
        guard let fullImg = ctx.makeImage(),
              let cropPx = tightAlphaPixelBounds(in: ctx, width: fullImg.width, height: fullImg.height),
              let croppedImg = fullImg.cropping(to: cropPx) else {
            return Entry(
                image: input.rawImage, canvas: canvas, tightSize: logicalSize,
                anchorOffset: CGPoint(x: footPtX, y: footPtY)
            )
        }
        let tightSize = CGSize(width: CGFloat(cropPx.width) / input.effScale, height: CGFloat(cropPx.height) / input.effScale)
        let anchorOffset = CGPoint(
            x: (footPtX * input.effScale - cropPx.minX) / input.effScale,
            y: (footPtY * input.effScale - cropPx.minY) / input.effScale
        )
        return Entry(image: croppedImg, canvas: canvas, tightSize: tightSize, anchorOffset: anchorOffset)
    }

    private func tightAlphaPixelBounds(in ctx: CGContext, width: Int, height: Int) -> CGRect? {
        guard let rawData = ctx.data, width > 2, height > 2 else { return nil }
        let bytesPerRow = ctx.bytesPerRow
        let ptr = rawData.assumingMemoryBound(to: UInt8.self)
        var minX = width
        var minY = height
        var maxX = -1
        var maxY = -1
        for py in 0 ..< height {
            let row = ptr + py * bytesPerRow
            for px in 0 ..< width where row[px * 4 + 3] > 2 {
                if px < minX { minX = px }
                if px > maxX { maxX = px }
                if py < minY { minY = py }
                if py > maxY { maxY = py }
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        let x0 = max(0, minX - 1)
        let y0 = max(0, minY - 1)
        let x1 = min(width, maxX + 2)
        let y1 = min(height, maxY + 2)
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    private func makePetState(
        for seat: SwarmBoatSeat,
        poseKind: SwarmBoatPetPoseKind,
        customPet: CustomPetDefinition?
    ) -> ComposerStatusBarPetState {
        var state = ComposerStatusBarPetState(initialX: 0)
        state.activeCompanion = seat.companion
        state.activeCustomPet = customPet
        state.gaitProfile = customPet?.behavior.gaitProfile ?? seat.companion.defaultGaitProfile
        state.direction = 1
        switch poseKind {
        case .active, .seated(_, true):
            state.pose = .sit
            state.gaitPhase = 0
        case .sleep, .seated(_, false):
            state.pose = .sleep
            state.gaitPhase = 0
        case let .walk(frame):
            state.pose = .walk
            state.gaitPhase = Double(frame % 4) * (.pi * 0.5)
        }
        return state
    }

    private func promote(_ key: CacheKey) {
        if lruOrder.last == key { return }
        if let idx = lruOrder.firstIndex(of: key) { lruOrder.remove(at: idx) }
        lruOrder.append(key)
    }

    private func insert(_ entry: Entry, for key: CacheKey) {
        entries[key] = entry
        promote(key)
        while lruOrder.count > maxEntries {
            let evicted = lruOrder.removeFirst()
            entries.removeValue(forKey: evicted)
        }
    }
}
