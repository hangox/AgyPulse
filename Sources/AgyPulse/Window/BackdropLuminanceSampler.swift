import AgyPulseCore
import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit

/// 双伴随浮窗（3D 水滴 + 输入框状态条）单次屏幕抓拍返回的独立 BT.709 相对亮度
public struct DualBackdropLuminanceSample: Sendable, Equatable {
    public let dropletLuminance: Double?
    public let composerBarLuminance: Double?
}

/// 通过 ScreenCaptureKit 按需截取水滴与状态条正下方局部画面并估算相对亮度，用于各自独立的自动明暗反色
public enum BackdropLuminanceSampler {
    private struct CaptureTarget: Sendable {
        let quartzRect: CGRect
        let preferredDisplayID: CGDirectDisplayID?
    }

    /// 仅读取系统屏幕录制权限状态，绝不主动弹出权限请求对话框
    public static var hasScreenCapturePermission: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// 显式由用户点击菜单项触发系统屏幕录制权限申请
    @discardableResult
    public static func requestScreenCapturePermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    /// 仅采样单一锚点正下方 Antigravity 宿主窗口画面亮度的兼容入口
    @MainActor
    public static func sampleLuminance(
        belowAnchorCocoaFrame anchorFrame: CGRect,
        hostWindowID: Int
    ) async -> Double? {
        await sampleLuminances(
            dropletAnchorCocoaFrame: anchorFrame,
            composerBarCocoaFrame: nil,
            hostWindowID: hostWindowID
        ).dropletLuminance
    }

    /// 单次枚举屏幕共享内容，分别为水滴球与输入框状态条按实际宽高比仅采样 Antigravity 宿主窗口局部 BT.709 亮度（0.0...1.0）
    @MainActor
    public static func sampleLuminances(
        dropletAnchorCocoaFrame: CGRect?,
        composerBarCocoaFrame: CGRect?,
        hostWindowID: Int
    ) async -> DualBackdropLuminanceSample {
        guard hasScreenCapturePermission,
              hostWindowID > 0,
              let primaryHeight = NSScreen.screens.first?.frame.height,
              primaryHeight > 0 else {
            return DualBackdropLuminanceSample(dropletLuminance: nil, composerBarLuminance: nil)
        }

        let dropletTarget = dropletAnchorCocoaFrame.flatMap {
            makeCaptureTarget(fromCocoaFrame: $0, primaryHeight: primaryHeight)
        }
        let barTarget = composerBarCocoaFrame.flatMap {
            makeCaptureTarget(fromCocoaFrame: $0, primaryHeight: primaryHeight)
        }
        guard dropletTarget != nil || barTarget != nil else {
            return DualBackdropLuminanceSample(dropletLuminance: nil, composerBarLuminance: nil)
        }

        return await captureDualLuminances(
            dropletTarget: dropletTarget,
            composerBarTarget: barTarget,
            hostWindowID: hostWindowID
        )
    }

    @MainActor
    private static func makeCaptureTarget(
        fromCocoaFrame cocoaFrame: CGRect,
        primaryHeight: CGFloat
    ) -> CaptureTarget? {
        guard cocoaFrame.width >= 4, cocoaFrame.height >= 4 else {
            return nil
        }
        let center = CGPoint(x: cocoaFrame.midX, y: cocoaFrame.midY)
        let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main
        let displayID = (targetScreen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
            .map { CGDirectDisplayID($0.uint32Value) }
        let quartzRect = ScreenCoordinateConverter.cocoaToQuartz(
            rect: cocoaFrame,
            primaryScreenHeight: primaryHeight
        )
        return CaptureTarget(quartzRect: quartzRect, preferredDisplayID: displayID)
    }

    private static func captureDualLuminances(
        dropletTarget: CaptureTarget?,
        composerBarTarget: CaptureTarget?,
        hostWindowID: Int
    ) async -> DualBackdropLuminanceSample {
        guard let targetWindowID = CGWindowID(exactly: hostWindowID), targetWindowID > 0 else {
            return DualBackdropLuminanceSample(dropletLuminance: nil, composerBarLuminance: nil)
        }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            // 仅白名单匹配当前追踪的 Antigravity 宿主窗口，未命中时直接返回 nil 交由主题配置兜底，绝不退回整屏抓拍
            guard let hostWindow = content.windows.first(where: { $0.windowID == targetWindowID }) else {
                return DualBackdropLuminanceSample(dropletLuminance: nil, composerBarLuminance: nil)
            }
            let dropletLum: Double? = if let dropletTarget {
                try? await captureRegionLuminance(
                    target: dropletTarget,
                    hostWindow: hostWindow,
                    displays: content.displays
                )
            } else {
                nil
            }
            let barLum: Double? = if let composerBarTarget {
                try? await captureRegionLuminance(
                    target: composerBarTarget,
                    hostWindow: hostWindow,
                    displays: content.displays
                )
            } else {
                nil
            }
            return DualBackdropLuminanceSample(dropletLuminance: dropletLum, composerBarLuminance: barLum)
        } catch {
            return DualBackdropLuminanceSample(dropletLuminance: nil, composerBarLuminance: nil)
        }
    }

    private static func captureRegionLuminance(
        target: CaptureTarget,
        hostWindow: SCWindow,
        displays: [SCDisplay]
    ) async throws -> Double? {
        let display = selectDisplay(
            from: displays,
            preferredDisplayID: target.preferredDisplayID,
            quartzCenter: CGPoint(x: target.quartzRect.midX, y: target.quartzRect.midY)
        )
        guard let display,
              let localRect = BackdropContrastEvaluator.hostLocalSampleRect(
                  targetQuartzRect: target.quartzRect,
                  hostWindowQuartzRect: hostWindow.frame,
                  displayQuartzRect: display.frame
              ) else {
            return nil
        }

        let pixelSize = BackdropContrastEvaluator.samplePixelSize(forAspectSize: localRect.size)
        let filter = SCContentFilter(display: display, including: [hostWindow])
        let config = SCStreamConfiguration()
        config.sourceRect = localRect
        config.width = pixelSize.width
        config.height = pixelSize.height
        config.showsCursor = false
        config.scalesToFit = true
        config.ignoreShadowsDisplay = true

        let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return computeAverageLuminance(from: cgImage)
    }

    private static func selectDisplay(
        from displays: [SCDisplay],
        preferredDisplayID: CGDirectDisplayID?,
        quartzCenter: CGPoint
    ) -> SCDisplay? {
        if let preferredDisplayID,
           let matched = displays.first(where: { $0.displayID == preferredDisplayID }) {
            return matched
        }
        return displays.first(where: { $0.frame.contains(quartzCenter) }) ?? displays.first
    }

    private static func computeAverageLuminance(from image: CGImage) -> Double? {
        let targetWidth = max(1, min(256, image.width))
        let targetHeight = max(1, min(256, image.height))
        let bytesPerRow = targetWidth * 4
        var rgbaBuffer = [UInt8](repeating: 0, count: targetHeight * bytesPerRow)
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        guard let context = CGContext(
            data: &rgbaBuffer,
            width: targetWidth,
            height: targetHeight,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        context.draw(image, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        return rgbaBuffer.withUnsafeBufferPointer { ptr in
            BackdropContrastEvaluator.averageLuminance(rgba8Bytes: ptr)
        }
    }
}
