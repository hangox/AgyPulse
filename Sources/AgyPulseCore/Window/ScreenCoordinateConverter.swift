import CoreGraphics
import Foundation

/// Quartz（左上角原点，Y 轴向下）与 Cocoa（主屏左下角原点，Y 轴向上）屏幕坐标纯函数转换器
public enum ScreenCoordinateConverter {
    /// 将 Quartz 全局屏幕点转换为 Cocoa 全局屏幕点（兼容多显示器负坐标与上下排列）
    public static func quartzToCocoa(
        point: CGPoint,
        primaryScreenHeight: CGFloat
    ) -> CGPoint {
        CGPoint(
            x: point.x,
            y: primaryScreenHeight - point.y
        )
    }

    /// 将 Cocoa 全局屏幕点转换为 Quartz 全局屏幕点
    public static func cocoaToQuartz(
        point: CGPoint,
        primaryScreenHeight: CGFloat
    ) -> CGPoint {
        CGPoint(
            x: point.x,
            y: primaryScreenHeight - point.y
        )
    }

    /// 将 Quartz 窗口矩形（左上角 origin）转换为 Cocoa 窗口矩形（左下角 origin）
    public static func quartzToCocoa(
        rect: CGRect,
        primaryScreenHeight: CGFloat
    ) -> CGRect {
        CGRect(
            x: rect.origin.x,
            y: primaryScreenHeight - rect.origin.y - rect.size.height,
            width: rect.size.width,
            height: rect.size.height
        )
    }

    /// 将 Cocoa 窗口矩形（左下角 origin）转换为 Quartz 窗口矩形（左上角 origin）
    public static func cocoaToQuartz(
        rect: CGRect,
        primaryScreenHeight: CGFloat
    ) -> CGRect {
        CGRect(
            x: rect.origin.x,
            y: primaryScreenHeight - rect.origin.y - rect.size.height,
            width: rect.size.width,
            height: rect.size.height
        )
    }

    /// 将容器内 SwiftUI 局部矩形（左上角原点）转换为未翻转 AppKit NSView 局部矩形（左下角原点）
    public static func swiftUIToAppKitRect(
        _ swiftUIRect: CGRect,
        containerHeight: CGFloat
    ) -> CGRect {
        CGRect(
            x: swiftUIRect.origin.x,
            y: containerHeight - swiftUIRect.origin.y - swiftUIRect.size.height,
            width: swiftUIRect.size.width,
            height: swiftUIRect.size.height
        )
    }
}
