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

/// 抽屉中段摘要流可见列组合（支持在无 5h 限额时自动隐藏 5h 列并顺位提列）
public struct SummaryColumnVisibility: Equatable, Sendable {
    public let shows5hColumn: Bool
    public let showsSessionColumn: Bool
    public let showsTodayColumn: Bool

    /// 当前实际渲染的列总数（周用量与生成速率恒显示）
    public var visibleColumnCount: Int {
        2 + (shows5hColumn ? 1 : 0) + (showsSessionColumn ? 1 : 0) + (showsTodayColumn ? 1 : 0)
    }

    public init(shows5hColumn: Bool = true, showsSessionColumn: Bool, showsTodayColumn: Bool) {
        self.shows5hColumn = shows5hColumn
        self.showsSessionColumn = showsSessionColumn
        self.showsTodayColumn = showsTodayColumn
    }
}

/// 一体式状态条展开抽屉的纯几何求解器与穿透判定（无 AppKit 副作用，可全量单测）
public enum ComposerStatusBarDrawerLayoutPlanner {
    /// 抽屉展开态顶部主圆角半径（与主视觉玻璃大面板保持流畅柔和弧度）
    public static let expandedCornerRadius: CGFloat = 20
    /// 方案 1 展开态底缘收起微栏基础高度
    public static let expandedFooterBarHeight: CGFloat = 22
    /// 抽屉底栏上方内嵌更新提醒行高度（含 0.5pt 分割线）
    public static let updateBannerHeight: CGFloat = 32
    /// 抽屉无双栏诊断区时的基础理想总高度（含底缘状态条与周用量日降幅行）
    public static let compactIdealTotalHeight: CGFloat = 246
    /// 抽屉含双栏上下文诊断区时的完整理想总高度（含底缘状态条）
    public static let fullIdealTotalHeight: CGFloat = 362
    /// 抽屉中段摘要流允许展示 4 列（含「本会话」）的最小状态条宽度阈值
    public static let fourColumnMinWidth: CGFloat = 620
    /// 抽屉中段摘要流允许展示 5 列（同时含「本会话」与「今日消耗」）的最小状态条宽度阈值
    public static let fiveColumnMinWidth: CGFloat = 760
    /// 空间受限下仍允许打开的最小抽屉高度阈值（包含底缘状态条与可滚动回退区）
    public static let minimumReadableTotalHeight: CGFloat = 132

    /// 根据抽屉宽度与是否缺省 5h 限额求解摘要流可见列组合
    public static func resolveSummaryColumns(
        drawerWidth: CGFloat,
        omits5hQuotaColumn: Bool
    ) -> SummaryColumnVisibility {
        if !omits5hQuotaColumn {
            return SummaryColumnVisibility(
                shows5hColumn: true,
                showsSessionColumn: drawerWidth >= fourColumnMinWidth,
                showsTodayColumn: drawerWidth >= fiveColumnMinWidth
            )
        }
        return SummaryColumnVisibility(
            shows5hColumn: false,
            showsSessionColumn: true,
            showsTodayColumn: drawerWidth >= fourColumnMinWidth
        )
    }

    /// 按状态条 UI 缩放计算展开态底缘收起微栏实际高度（供布局规划器与视图共享，避免高度口径漂移）
    public static func footerBarHeight(forUIScale uiScale: CGFloat) -> CGFloat {
        let footerScale = min(1.2, max(0.9, uiScale))
        return roundToHalfPoint(expandedFooterBarHeight * footerScale)
    }

    /// 根据是否有诊断区、更新横幅与 UI 缩放计算理想抽屉总高度（抽屉正文采用固定字号不随 uiScale 缩小，仅底缘微栏随缩放变化）
    public static func idealTotalHeight(
        hasDiagnostics: Bool,
        hasUpdateBanner: Bool = false,
        barHeight: CGFloat,
        uiScale: CGFloat
    ) -> CGFloat {
        let footerHeight = footerBarHeight(forUIScale: uiScale)
        let baseBodyHeight = hasDiagnostics
            ? (fullIdealTotalHeight - expandedFooterBarHeight)
            : (compactIdealTotalHeight - expandedFooterBarHeight)
        let bannerExtra = hasUpdateBanner ? updateBannerHeight : 0
        return max(barHeight, roundToHalfPoint(baseBodyHeight + bannerExtra + footerHeight))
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
        let maxIdeal = idealTotalHeight(
            hasDiagnostics: true,
            hasUpdateBanner: true,
            barHeight: barHeight,
            uiScale: uiScale
        )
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
        hasUpdateBanner: Bool = false,
        barFrameCocoa: CGRect,
        hostFrameCocoa: CGRect,
        visibleScreenFrame: CGRect?,
        uiScale: CGFloat,
        petRoofHeight: CGFloat = 0
    ) -> (totalHeight: CGFloat, needsScrollFallback: Bool) {
        let ideal = idealTotalHeight(
            hasDiagnostics: hasDiagnostics,
            hasUpdateBanner: hasUpdateBanner,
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

public extension ComposerStatusBarDrawerLayoutPlanner {
    static let trajectoryCanvasHeight: CGFloat = 54
    static let trajectoryInsetY: CGFloat = 4
    static let thresholdLabelHeight: CGFloat = 11

    private struct ThresholdCandidate {
        let placement: TrajectoryThresholdLabelPlacement
        let topY: CGFloat
        let band: ClosedRange<CGFloat>?
    }

    private struct ScoredThresholdCandidate {
        let placement: TrajectoryThresholdLabelPlacement
        let topY: CGFloat
        let clearance: CGFloat
    }

    /// 智能求解自动压缩线标签槽位，避开爬坡折线与末端高点（优先右上 → 左上 → 右下 → 左下）
    static func resolveThresholdLabelLayout(
        points: [ComposerStatusBarDrawerTrajectoryPoint],
        autoCompactLineYRatio: Double,
        canvasHeight: CGFloat = trajectoryCanvasHeight
    ) -> TrajectoryThresholdLabelLayout {
        let insetY = trajectoryInsetY
        let drawableH = max(4, canvasHeight - insetY * 2)
        let clampedLineRatio = min(1.0, max(0.0, autoCompactLineYRatio))
        let compactY = insetY + drawableH * CGFloat(1.0 - clampedLineRatio)

        let maxTopOffset = max(0, canvasHeight - thresholdLabelHeight)
        let aboveTopY = max(0, min(maxTopOffset, roundToHalfPoint(compactY - thresholdLabelHeight - 1)))
        let belowTopY = max(0, min(maxTopOffset, roundToHalfPoint(compactY + 2)))

        let trailingCurveBand = sampleCurveYBand(
            points: points, xRange: 0.72...1.0, insetY: insetY, drawableH: drawableH
        )
        let leadingCurveBand = sampleCurveYBand(
            points: points, xRange: 0.0...0.28, insetY: insetY, drawableH: drawableH
        )

        let candidates = [
            ThresholdCandidate(placement: .topTrailing, topY: aboveTopY, band: trailingCurveBand),
            ThresholdCandidate(placement: .topLeading, topY: aboveTopY, band: leadingCurveBand),
            ThresholdCandidate(placement: .bottomTrailing, topY: belowTopY, band: trailingCurveBand),
            ThresholdCandidate(placement: .bottomLeading, topY: belowTopY, band: leadingCurveBand),
        ]

        let safeClearance: CGFloat = 4.0
        let scored = candidates.map { candidate -> ScoredThresholdCandidate in
            let slotBand = candidate.topY...(candidate.topY + thresholdLabelHeight)
            let clearance = candidate.band.map { verticalClearance(slotBand: slotBand, curveBand: $0) } ?? 99.0
            return ScoredThresholdCandidate(placement: candidate.placement, topY: candidate.topY, clearance: clearance)
        }

        if let firstSafe = scored.first(where: { $0.clearance >= safeClearance }) {
            return TrajectoryThresholdLabelLayout(
                placement: firstSafe.placement,
                topOffsetPt: firstSafe.topY,
                needsBackdropShield: false
            )
        }

        let best = scored.max(by: { $0.clearance < $1.clearance })
            ?? ScoredThresholdCandidate(placement: .topTrailing, topY: aboveTopY, clearance: 0)
        return TrajectoryThresholdLabelLayout(
            placement: best.placement,
            topOffsetPt: best.topY,
            needsBackdropShield: best.clearance < safeClearance
        )
    }

    private static func sampleCurveYBand(
        points: [ComposerStatusBarDrawerTrajectoryPoint],
        xRange: ClosedRange<Double>,
        insetY: CGFloat,
        drawableH: CGFloat
    ) -> ClosedRange<CGFloat>? {
        guard points.count >= 2 else { return nil }
        let lastIndex = Double(points.count - 1)
        var minY = CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude
        let dotPadding: CGFloat = 3.0

        for i in 0..<(points.count - 1) {
            let x0 = Double(i) / lastIndex
            let x1 = Double(i + 1) / lastIndex
            guard x1 >= xRange.lowerBound, x0 <= xRange.upperBound, x1 > x0 else { continue }

            let y0 = insetY + drawableH * CGFloat(1.0 - points[i].ratioToScaleMax)
            let y1 = insetY + drawableH * CGFloat(1.0 - points[i + 1].ratioToScaleMax)
            let t0 = max(0.0, (xRange.lowerBound - x0) / (x1 - x0))
            let t1 = min(1.0, (xRange.upperBound - x0) / (x1 - x0))
            let clippedY0 = y0 + (y1 - y0) * CGFloat(t0)
            let clippedY1 = y0 + (y1 - y0) * CGFloat(t1)

            minY = min(minY, clippedY0, clippedY1)
            maxY = max(maxY, clippedY0, clippedY1)
        }
        guard minY <= maxY else { return nil }
        return (minY - dotPadding)...(maxY + dotPadding)
    }

    private static func verticalClearance(
        slotBand: ClosedRange<CGFloat>,
        curveBand: ClosedRange<CGFloat>
    ) -> CGFloat {
        if slotBand.upperBound < curveBand.lowerBound {
            return curveBand.lowerBound - slotBand.upperBound
        }
        if slotBand.lowerBound > curveBand.upperBound {
            return slotBand.lowerBound - curveBand.upperBound
        }
        return -min(slotBand.upperBound - curveBand.lowerBound, curveBand.upperBound - slotBand.lowerBound)
    }
}
