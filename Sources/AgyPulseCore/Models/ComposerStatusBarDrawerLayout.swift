import CoreGraphics
import Foundation

/// 抽屉展开与收起的动效规格（120Hz 物理弹簧 / 210ms 曲线 / Reduce Motion 淡入淡出）
public struct ComposerStatusBarDrawerTransitionSpec: Equatable, Sendable {
    public let duration: Double
    public let bounce: Double
    public let usesSpring: Bool
    public let usesTimingCurve: Bool

    public init(duration: Double, bounce: Double, usesSpring: Bool, usesTimingCurve: Bool) {
        self.duration = duration
        self.bounce = bounce
        self.usesSpring = usesSpring
        self.usesTimingCurve = usesTimingCurve
    }
}

/// 一体式状态条展开抽屉的纯几何求解器与穿透判定（无 AppKit 副作用，可全量单测）
public enum ComposerStatusBarDrawerLayoutPlanner {
    /// 抽屉展开态顶部主圆角半径（与主视觉玻璃大面板保持流畅柔和弧度）
    public static let expandedCornerRadius: CGFloat = 20
    /// 抽屉无双栏诊断区时的基础理想总高度（含底缘状态条）
    public static let compactIdealTotalHeight: CGFloat = 216
    /// 抽屉含双栏上下文诊断区时的完整理想总高度（含底缘状态条）
    public static let fullIdealTotalHeight: CGFloat = 344
    /// 空间受限下仍允许打开的最小抽屉高度阈值（包含底缘状态条与可滚动回退区）
    public static let minimumReadableTotalHeight: CGFloat = 132

    /// 根据 UI 缩放计算理想抽屉总高度（含底缘状态条高度）
    public static func idealTotalHeight(
        hasDiagnostics: Bool,
        barHeight: CGFloat,
        uiScale: CGFloat
    ) -> CGFloat {
        let clampedScale = min(1.30, max(0.90, uiScale))
        let baseContentHeight = hasDiagnostics
            ? (fullIdealTotalHeight - ComposerStatusBarLayoutCalculator.barHeight)
            : (compactIdealTotalHeight - ComposerStatusBarLayoutCalculator.barHeight)
        return roundToHalfPoint(barHeight + baseContentHeight * clampedScale)
    }

    /// 计算当前宿主窗口与屏幕可见区下，状态条上方安全允许的最大展开高度（含底缘状态条）
    public static func maxAllowedTotalHeight(
        barFrameCocoa: CGRect,
        hostFrameCocoa: CGRect,
        visibleScreenFrame: CGRect?,
        petRoofHeight: CGFloat = 0
    ) -> CGFloat {
        var ceilingY = hostFrameCocoa.maxY - ComposerStatusBarLayoutCalculator.hostTopChromeSafeInset
        if let visible = visibleScreenFrame {
            ceilingY = min(ceilingY, visible.maxY - 6)
        }
        // 开启屋顶桌宠时适度保留顶缘让位空间，同时不把极窄屏幕下的抽屉压到不可读
        let petReserve = petRoofHeight > 0 ? min(petRoofHeight * 0.45, 48) : 0
        let rawAvailable = floor(ceilingY - barFrameCocoa.minY - petReserve)
        return max(barFrameCocoa.height, rawAvailable)
    }

    /// 求解固定包络 NSPanel 顶部所需的稳定透明抽屉预留高度（不随展开/收起切换变化，严禁动画期改 NSWindow 尺寸）
    public static func stableDrawerTopReserve(
        barMinY: CGFloat,
        barHeight: CGFloat,
        hostFrameCocoa: CGRect,
        visibleScreenFrame: CGRect?,
        uiScale: CGFloat,
        petRoofHeight: CGFloat = 0
    ) -> CGFloat {
        let mockBarFrame = CGRect(x: hostFrameCocoa.minX, y: barMinY, width: 400, height: barHeight)
        let maxIdeal = idealTotalHeight(hasDiagnostics: true, barHeight: barHeight, uiScale: uiScale)
        let safeCap = maxAllowedTotalHeight(
            barFrameCocoa: mockBarFrame,
            hostFrameCocoa: hostFrameCocoa,
            visibleScreenFrame: visibleScreenFrame,
            petRoofHeight: petRoofHeight
        )
        let resolvedMaxHeight = min(maxIdeal, safeCap)
        return max(0, roundToHalfPoint(resolvedMaxHeight - barHeight))
    }

    /// 解析当前抽屉展开后的实际渲染总高度与是否需要启用内部滚动回退
    public static func resolveExpandedHeight(
        hasDiagnostics: Bool,
        barFrameCocoa: CGRect,
        hostFrameCocoa: CGRect,
        visibleScreenFrame: CGRect?,
        uiScale: CGFloat,
        petRoofHeight: CGFloat = 0
    ) -> (totalHeight: CGFloat, needsScrollFallback: Bool) {
        let ideal = idealTotalHeight(
            hasDiagnostics: hasDiagnostics,
            barHeight: barFrameCocoa.height,
            uiScale: uiScale
        )
        let safeCap = maxAllowedTotalHeight(
            barFrameCocoa: barFrameCocoa,
            hostFrameCocoa: hostFrameCocoa,
            visibleScreenFrame: visibleScreenFrame,
            petRoofHeight: petRoofHeight
        )
        let total = max(barFrameCocoa.height, roundToHalfPoint(min(ideal, safeCap)))
        let needsScroll = total + 1.0 < ideal
        return (total, needsScroll)
    }

    /// 根据抽屉展开态动态计算 NSPanel 局部坐标系内的精确交互命中矩形（收起态透明区 100% 穿透）
    public static func resolveInteractiveRectsInPanel(
        layout: ComposerStatusBarLayout,
        isDrawerExpanded: Bool,
        expandedTotalHeight: CGFloat,
        petHitRectInBar: CGRect?,
        petRoofHeight: CGFloat
    ) -> [CGRect] {
        let barRect = layout.barRectInPanel
        let liftOffset: CGFloat = isDrawerExpanded ? max(0, expandedTotalHeight - barRect.height) : 0
        let petRect: CGRect? = petHitRectInBar.flatMap { rect in
            guard rect.width > 1, rect.height > 1 else { return nil }
            return CGRect(
                x: barRect.minX + rect.minX,
                y: barRect.maxY + liftOffset + (petRoofHeight - rect.maxY),
                width: rect.width,
                height: rect.height
            )
        }

        if isDrawerExpanded {
            let safeHeight = max(barRect.height, expandedTotalHeight)
            let drawerRect = CGRect(
                x: barRect.minX,
                y: barRect.minY,
                width: barRect.width,
                height: safeHeight
            )
            if let petRect {
                return [drawerRect, petRect]
            }
            return [drawerRect]
        }

        if let petRect {
            return layout.interactiveRectsInPanel + [petRect]
        }
        return layout.interactiveRectsInPanel
    }

    /// 根据当前与展开态决定 120Hz 动效或 Reduce Motion 降级参数
    public static func resolvedTransitionSpec(
        isExpanding: Bool,
        reduceMotion: Bool
    ) -> ComposerStatusBarDrawerTransitionSpec {
        if reduceMotion {
            return ComposerStatusBarDrawerTransitionSpec(
                duration: AgyMotion.statusBarDrawerReduceMotionDuration,
                bounce: 0,
                usesSpring: false,
                usesTimingCurve: false
            )
        }
        if isExpanding {
            return ComposerStatusBarDrawerTransitionSpec(
                duration: AgyMotion.statusBarDrawerExpandDuration,
                bounce: AgyMotion.statusBarDrawerExpandBounce,
                usesSpring: true,
                usesTimingCurve: false
            )
        }
        return ComposerStatusBarDrawerTransitionSpec(
            duration: AgyMotion.statusBarDrawerCollapseDuration,
            bounce: 0,
            usesSpring: false,
            usesTimingCurve: true
        )
    }

    private static func roundToHalfPoint(_ value: CGFloat) -> CGFloat {
        (value * 2.0).rounded() / 2.0
    }
}
