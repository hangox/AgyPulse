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
