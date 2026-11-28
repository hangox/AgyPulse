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

    /// 仅采样单一锚点正下方画面亮度的兼容入口
    @MainActor
    public static func sampleLuminance(
        belowAnchorCocoaFrame anchorFrame: CGRect,
        excludingBundleId: String? = Bundle.main.bundleIdentifier
    ) async -> Double? {
        await sampleLuminances(
            dropletAnchorCocoaFrame: anchorFrame,
            composerBarCocoaFrame: nil,
            excludingBundleId: excludingBundleId
        ).dropletLuminance
    }

    /// 单次枚举屏幕共享内容，分别为水滴球与输入框状态条按实际宽高比采集正下方 BT.709 亮度（0.0...1.0）
    @MainActor
    public static func sampleLuminances(
        dropletAnchorCocoaFrame: CGRect?,
        composerBarCocoaFrame: CGRect?,
        excludingBundleId: String? = Bundle.main.bundleIdentifier
    ) async -> DualBackdropLuminanceSample {
        guard hasScreenCapturePermission,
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

        let currentPID = ProcessInfo.processInfo.processIdentifier
        return await captureDualLuminances(
            dropletTarget: dropletTarget,
            composerBarTarget: barTarget,
            currentPID: currentPID,
            excludingBundleId: excludingBundleId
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
        currentPID: pid_t,
        excludingBundleId: String?
    ) async -> DualBackdropLuminanceSample {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let excludedApps = content.applications.filter { app in
                app.processID == currentPID
                    || (excludingBundleId != nil && app.bundleIdentifier == excludingBundleId)
            }
            let dropletLum: Double? = if let dropletTarget {
                try? await captureRegionLuminance(
                    target: dropletTarget,
                    displays: content.displays,
                    excludedApps: excludedApps
                )
            } else {
                nil
            }
            let barLum: Double? = if let composerBarTarget {
                try? await captureRegionLuminance(
                    target: composerBarTarget,
                    displays: content.displays,
                    excludedApps: excludedApps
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
        displays: [SCDisplay],
        excludedApps: [SCRunningApplication]
    ) async throws -> Double? {
        let display = selectDisplay(
            from: displays,
            preferredDisplayID: target.preferredDisplayID,
            quartzCenter: CGPoint(x: target.quartzRect.midX, y: target.quartzRect.midY)
        )
        guard let display else { return nil }

        let localRect = CGRect(
            x: target.quartzRect.minX - display.frame.minX,
            y: target.quartzRect.minY - display.frame.minY,
            width: target.quartzRect.width,
            height: target.quartzRect.height
        ).intersection(CGRect(origin: .zero, size: display.frame.size))

        guard !localRect.isNull, localRect.width >= 2, localRect.height >= 2 else {
            return nil
        }

        let pixelSize = BackdropContrastEvaluator.samplePixelSize(forAspectSize: localRect.size)
        let filter = SCContentFilter(display: display, excludingApplications: excludedApps, exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.sourceRect = localRect
        config.width = pixelSize.width
        config.height = pixelSize.height
        config.showsCursor = false
        config.scalesToFit = true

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
