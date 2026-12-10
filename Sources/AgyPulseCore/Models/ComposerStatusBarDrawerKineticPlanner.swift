import CoreGraphics
import Foundation

/// 状态条抽屉内部线条、进度条、波形柱、轨迹折线与 Top 4 增量条的 120Hz 编舞快照
public struct DrawerKineticMetrics: Equatable, Sendable {
    public static let full = DrawerKineticMetrics(
        horizontalDividerScale: 1.0,
        verticalDividerScale: 1.0,
        contextBarFill: 1.0,
        compactLineScale: 1.0,
        quota5hBarFill: 1.0,
        quotaWeeklyBarFill: 1.0,
        trajectoryThresholdDraw: 1.0,
        trajectoryLineDraw: 1.0,
        trajectoryEndDotScale: 1.0,
        footerHandleScale: 1.0,
        kineticProgress: 1.0,
        isReducedMotion: true
    )

    public let horizontalDividerScale: CGFloat
    public let verticalDividerScale: CGFloat
    public let contextBarFill: CGFloat
    public let compactLineScale: CGFloat
    public let quota5hBarFill: CGFloat
    public let quotaWeeklyBarFill: CGFloat
    public let trajectoryThresholdDraw: CGFloat
    public let trajectoryLineDraw: CGFloat
    public let trajectoryEndDotScale: CGFloat
    public let footerHandleScale: CGFloat
    public let kineticProgress: CGFloat
    public let isReducedMotion: Bool

    public init(
        horizontalDividerScale: CGFloat,
        verticalDividerScale: CGFloat,
        contextBarFill: CGFloat,
        compactLineScale: CGFloat,
        quota5hBarFill: CGFloat,
        quotaWeeklyBarFill: CGFloat,
        trajectoryThresholdDraw: CGFloat,
        trajectoryLineDraw: CGFloat,
        trajectoryEndDotScale: CGFloat,
        footerHandleScale: CGFloat,
        kineticProgress: CGFloat,
        isReducedMotion: Bool
    ) {
        self.horizontalDividerScale = horizontalDividerScale
        self.verticalDividerScale = verticalDividerScale
        self.contextBarFill = contextBarFill
        self.compactLineScale = compactLineScale
        self.quota5hBarFill = quota5hBarFill
        self.quotaWeeklyBarFill = quotaWeeklyBarFill
        self.trajectoryThresholdDraw = trajectoryThresholdDraw
        self.trajectoryLineDraw = trajectoryLineDraw
        self.trajectoryEndDotScale = trajectoryEndDotScale
        self.footerHandleScale = footerHandleScale
        self.kineticProgress = kineticProgress
        self.isReducedMotion = isReducedMotion
    }

    /// 6 根速率波形柱从左至右波浪升起进度
    public func sparkBarFill(index: Int, count: Int) -> CGFloat {
        _ = count
        if isReducedMotion { return 1.0 }
        let start = 0.22 + CGFloat(max(0, index)) * 0.055
        return ComposerStatusBarDrawerKineticPlanner.easeOutCubic(start, start + 0.36, kineticProgress)
    }

    /// 爬坡轨迹中间节点圆点在折线笔尖扫过后弹出缩放值
    public func trajectoryPointPopScale(normalizedX: CGFloat) -> CGFloat {
        if isReducedMotion { return 1.0 }
        let clampedX = min(1.0, max(0.0, normalizedX))
        if clampedX >= 0.999 {
            return trajectoryEndDotScale
        }
        return ComposerStatusBarDrawerKineticPlanner.smoothstep(clampedX, clampedX + 0.12, trajectoryLineDraw)
    }

    /// 单步净增 Top 4 行依次上浮显隐进度
    public func topDeltaRowReveal(index: Int) -> CGFloat {
        if isReducedMotion { return 1.0 }
        let start = 0.28 + CGFloat(max(0, index)) * 0.075
        return ComposerStatusBarDrawerKineticPlanner.easeOutCubic(start, start + 0.34, kineticProgress)
    }

    /// 单步净增 Top 4 横向增量条依次右伸进度
    public func topDeltaBarFill(index: Int) -> CGFloat {
        if isReducedMotion { return 1.0 }
        let start = 0.34 + CGFloat(max(0, index)) * 0.08
        return ComposerStatusBarDrawerKineticPlanner.easeOutCubic(start, start + 0.38, kineticProgress)
    }
}

/// 抽屉双通道线条与图表 120Hz 编舞纯数学求解器（无 AppKit 副作用，可全量单测）
public enum ComposerStatusBarDrawerKineticPlanner {
    public static func resolve(
        revealProgress: CGFloat,
        kineticProgress: CGFloat,
        reduceMotion: Bool
    ) -> DrawerKineticMetrics {
        if reduceMotion {
            return .full
        }
        let r = clamp01(revealProgress)
        let k = clamp01(kineticProgress)
        return DrawerKineticMetrics(
            horizontalDividerScale: smoothstep(0.10, 0.52, r),
            verticalDividerScale: smoothstep(0.18, 0.58, r),
            contextBarFill: easeOutCubic(0.14, 0.64, k),
            compactLineScale: smoothstep(0.42, 0.70, k),
            quota5hBarFill: easeOutCubic(0.22, 0.70, k),
            quotaWeeklyBarFill: easeOutCubic(0.26, 0.74, k),
            trajectoryThresholdDraw: easeOutCubic(0.24, 0.64, k),
            trajectoryLineDraw: easeOutCubic(0.30, 0.92, k),
            trajectoryEndDotScale: smoothstep(0.84, 1.00, k),
            footerHandleScale: smoothstep(0.48, 0.92, r),
            kineticProgress: k,
            isReducedMotion: false
        )
    }

    fileprivate static func clamp01(_ value: CGFloat) -> CGFloat {
        min(1.0, max(0.0, value))
    }

    fileprivate static func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
        let span = max(0.0001, edge1 - edge0)
        let t = clamp01((x - edge0) / span)
        return t * t * (3.0 - 2.0 * t)
    }

    fileprivate static func easeOutCubic(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
        let span = max(0.0001, edge1 - edge0)
        let t = clamp01((x - edge0) / span)
        let inv = 1.0 - t
        return 1.0 - inv * inv * inv
    }
}
