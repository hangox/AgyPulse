import CoreGraphics
import Foundation

/// 右键菜单与悬浮微胶囊滑块的缩放区间定义
public struct ComposerStatusBarScaleSliderRange: Equatable, Sendable {
    public let min: Double
    public let max: Double
    public let defaultValue: Double

    public static let statusBar = Self(
        min: DropletDisplayPreferences.minStatusBarScale,
        max: DropletDisplayPreferences.maxStatusBarScale,
        defaultValue: DropletDisplayPreferences.defaultStatusBarScale
    )

    public static let pet = Self(
        min: DropletDisplayPreferences.minStatusBarPetScale,
        max: DropletDisplayPreferences.maxStatusBarPetScale,
        defaultValue: DropletDisplayPreferences.defaultStatusBarPetScale
    )

    public static let cornerPet = Self(
        min: CornerPetPreferences.minScale,
        max: CornerPetPreferences.maxScale,
        defaultValue: CornerPetPreferences.defaultScale
    )

    public init(min: Double, max: Double, defaultValue: Double) {
        self.min = min
        self.max = Swift.max(min + 0.01, max)
        self.defaultValue = Swift.min(Swift.max(defaultValue, min), self.max)
    }
}

/// 缩放拖动条的归一化、默认档轻磁吸与悬浮微胶囊原地对齐计算（纯函数）
public enum ComposerStatusBarScaleSliderMath {
    public static let defaultSnapThreshold: Double = 0.015
    /// 悬浮微胶囊透明外阴影留白宽度（与 Liquid Glass 面板 Even-Odd 外扩阴影一致）
    public static let floatingShadowBleed: CGFloat = 14

    /// 将缩放倍率归一化到 0.0 ... 1.0 进度值
    public static func normalizedProgress(
        for value: Double,
        range: ComposerStatusBarScaleSliderRange
    ) -> CGFloat {
        guard value.isFinite else {
            return normalizedProgress(for: range.defaultValue, range: range)
        }
        let span = range.max - range.min
        guard span > 0 else { return 0 }
        let clamped = min(max(value, range.min), range.max)
        return CGFloat((clamped - range.min) / span)
    }

    /// 将 0.0 ... 1.0 进度映射回缩放倍率（接近默认值 100% 时轻吸附便于精准回中）
    public static func value(
        forNormalizedProgress progress: CGFloat,
        range: ComposerStatusBarScaleSliderRange,
        snapToDefault: Bool = true
    ) -> Double {
        guard progress.isFinite else { return range.defaultValue }
        let clampedProgress = Double(min(max(progress, 0.0), 1.0))
        let raw = range.min + (range.max - range.min) * clampedProgress
        if snapToDefault, abs(raw - range.defaultValue) <= defaultSnapThreshold {
            return range.defaultValue
        }
        return raw
    }

    /// 将轨道内横坐标映射为缩放倍率
    public static func value(
        forTrackX x: CGFloat,
        trackMinX: CGFloat,
        trackMaxX: CGFloat,
        range: ComposerStatusBarScaleSliderRange,
        snapToDefault: Bool = true
    ) -> Double {
        let width = trackMaxX - trackMinX
        guard width > 0.5 else { return range.defaultValue }
        let progress = (x - trackMinX) / width
        return value(forNormalizedProgress: progress, range: range, snapToDefault: snapToDefault)
    }

    /// 计算与原菜单滑块项中心原地对齐的悬浮微胶囊屏幕矩形，并在接近屏幕边缘时先夹回卡片本体，再向外扩展阴影留白
    public static func floatingPanelFrame(
        matchingMenuItemRect menuRect: CGRect,
        panelSize: CGSize,
        visibleScreenFrame: CGRect?,
        edgePadding: CGFloat = 8,
        shadowBleed: CGFloat = 0
    ) -> CGRect {
        let rawOrigin = CGPoint(
            x: round(menuRect.midX - panelSize.width * 0.5),
            y: round(menuRect.midY - panelSize.height * 0.5)
        )
        var cardFrame = CGRect(origin: rawOrigin, size: panelSize)
        if let visible = visibleScreenFrame,
           visible.width > panelSize.width + edgePadding * 2,
           visible.height > panelSize.height + edgePadding * 2 {
            let minX = visible.minX + edgePadding
            let maxX = visible.maxX - panelSize.width - edgePadding
            let minY = visible.minY + edgePadding
            let maxY = visible.maxY - panelSize.height - edgePadding
            cardFrame.origin.x = min(max(cardFrame.origin.x, minX), maxX)
            cardFrame.origin.y = min(max(cardFrame.origin.y, minY), maxY)
        }
        return cardFrame.insetBy(dx: -shadowBleed, dy: -shadowBleed)
    }

    /// 从包含阴影留白的 NSPanel 矩形中还原可视微胶囊卡片本体区域（用于鼠标离开命中判定）
    public static func cardBodyFrame(
        inPanelFrame panelFrame: CGRect,
        shadowBleed: CGFloat = floatingShadowBleed
    ) -> CGRect {
        panelFrame.insetBy(dx: shadowBleed, dy: shadowBleed)
    }
}
