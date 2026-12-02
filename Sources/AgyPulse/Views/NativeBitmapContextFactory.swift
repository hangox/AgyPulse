import AppKit
import CoreGraphics

/// 原生屏幕色域与 WindowServer BGRA8888 硬件兼容位图上下文工厂（消除 vImage CPU 色彩转码）
@MainActor
enum NativeBitmapContextFactory {
    static let sRGBSpace: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    static let nativeBGRAInfo: UInt32 = CGBitmapInfo.byteOrder32Little.rawValue
        | CGImageAlphaInfo.premultipliedFirst.rawValue

    static func resolveDisplayColorSpace(for window: NSWindow?) -> CGColorSpace {
        window?.colorSpace?.cgColorSpace ?? sRGBSpace
    }

    static func makeContext(
        size: CGSize,
        scale: CGFloat,
        colorSpace: CGColorSpace? = nil
    ) -> CGContext? {
        guard size.width > 0, size.height > 0, scale > 0 else { return nil }
        let pxW = max(1, Int((size.width * scale).rounded()))
        let pxH = max(1, Int((size.height * scale).rounded()))
        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace ?? sRGBSpace,
            bitmapInfo: nativeBGRAInfo
        ) else {
            return nil
        }
        ctx.scaleBy(x: scale, y: scale)
        return ctx
    }

    static func makeFlippedContext(
        size: CGSize,
        scale: CGFloat,
        colorSpace: CGColorSpace? = nil
    ) -> CGContext? {
        guard size.width > 0, size.height > 0, scale > 0 else { return nil }
        let pxW = max(1, Int((size.width * scale).rounded()))
        let pxH = max(1, Int((size.height * scale).rounded()))
        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace ?? sRGBSpace,
            bitmapInfo: nativeBGRAInfo
        ) else {
            return nil
        }
        ctx.translateBy(x: 0, y: CGFloat(pxH))
        ctx.scaleBy(x: scale, y: -scale)
        return ctx
    }
}
