import CoreGraphics
import Foundation

/// 停靠浮标与固定尺寸透明 NSPanel 包络容器的几何求解输出
public struct SolvedDockLayout: Equatable, Sendable {
    /// 停靠锚点元素（胶囊或圆点）在 Cocoa 全局屏幕坐标系中的矩形
    public var anchorFrame: CGRect
    /// 固定包络尺寸透明 NSPanel 在 Cocoa 全局屏幕坐标系中的矩形
    public var panelEnvelopeFrame: CGRect
    /// 停靠锚点元素在 NSPanel 内容视图局部坐标系（左下角原点）中的矩形
    public var anchorFrameInPanel: CGRect
    /// 当前停靠角落对应的无裁切展开方向
    public var expandDirection: HUDExpandDirection

    public init(
        anchorFrame: CGRect,
        panelEnvelopeFrame: CGRect,
        anchorFrameInPanel: CGRect,
        expandDirection: HUDExpandDirection
    ) {
        self.anchorFrame = anchorFrame
        self.panelEnvelopeFrame = panelEnvelopeFrame
        self.anchorFrameInPanel = anchorFrameInPanel
        self.expandDirection = expandDirection
    }
}

/// 浮窗相对锚点、8px 安全夹紧、≤16px 边缘磁吸与四角翻转核心几何求解器
public enum DockAnchorCalculator {
    /// 四边透明阴影出血留白（确保 radius=20, y=8 的柔和投影在 NSPanel 纹理边缘绝不被一刀切断）
    public static let panelShadowBleed: CGFloat = 28
    /// 透明包络 NSPanel 恒定尺寸（380×536 最大内容栈 + 四周各 28pt 阴影出血余量 = 440×600）
    public static let defaultPanelEnvelopeSize = CGSize(width: 440, height: 600)
    /// 3D 透明水滴极简圆点正圆尺寸（42×42，外圈留有 28pt 透明阴影与焦散余量）
    public static let miniDotSize = CGSize(width: 42, height: 42)
    /// 展开详情 HUD 尺寸（380×492，在 440×600 包络内与 42×42 水滴及 8pt 桥接区配合四边留足 >=28pt 光晕余量）
    public static let expandedHudSize = CGSize(width: 380, height: 492)

    /// 按指定等比缩放倍率与逻辑基准高度计算大浮窗整体显示尺寸（四舍五入取整）
    public static func scaledHudSize(
        for scale: Double,
        baseHeight: Double = DropletDisplayPreferences.defaultHudHeight
    ) -> CGSize {
        let clampedScale = CGFloat(DropletDisplayPreferences.clampHudScale(scale))
        let clampedHeight = CGFloat(DropletDisplayPreferences.clampHudHeight(baseHeight))
        return CGSize(
            width: (expandedHudSize.width * clampedScale).rounded(),
            height: (clampedHeight * clampedScale).rounded()
        )
    }

    /// 按当前大浮窗缩放倍率与基准高度动态求解保证四边 28pt 阴影出血的透明 NSPanel 包络尺寸
    public static func panelEnvelopeSize(
        forHudScale scale: Double,
        hudHeight: Double = DropletDisplayPreferences.defaultHudHeight
    ) -> CGSize {
        let clampedScale = DropletDisplayPreferences.clampHudScale(scale)
        let clampedHeight = DropletDisplayPreferences.clampHudHeight(hudHeight)
        if abs(clampedScale - 1.0) < 0.001
            && abs(clampedHeight - DropletDisplayPreferences.defaultHudHeight) < 0.5 {
            return defaultPanelEnvelopeSize
        }
        let hud = scaledHudSize(for: clampedScale, baseHeight: clampedHeight)
        let width = max(hud.width, miniDotSize.width) + panelShadowBleed * 2 + 4
        let height = hud.height + 8 + miniDotSize.height + panelShadowBleed * 2 + 2
        return CGSize(width: width, height: height)
    }

    /// 根据起始逻辑高度、垂直鼠标位移（Cocoa 坐标系 y 向上为正）、缩放倍率与展开方向，计算自由边拖拽后的新高度
    public static func hudHeightAfterEdgeDrag(
        startHeight: Double,
        screenDeltaY: CGFloat,
        hudScale: Double,
        expandDirection: HUDExpandDirection,
        maxAvailableScaledHeight: CGFloat? = nil
    ) -> Double {
        let clampedScale = DropletDisplayPreferences.clampHudScale(hudScale)
        let growY: CGFloat
        switch expandDirection {
        case .topLeft, .topRight:
            growY = screenDeltaY
        case .bottomLeft, .bottomRight:
            growY = -screenDeltaY
        }
        let deltaLogical = Double(growY) / max(clampedScale, 0.1)
        var nextHeight = DropletDisplayPreferences.clampHudHeight(startHeight + deltaLogical)
        if let maxScaled = maxAvailableScaledHeight, maxScaled.isFinite, maxScaled > 0 {
            let maxLogical = Double(maxScaled) / clampedScale
            let effectiveMax = max(
                DropletDisplayPreferences.minHudHeight,
                min(DropletDisplayPreferences.maxHudHeight, maxLogical)
            )
            nextHeight = min(nextHeight, effectiveMax)
        }
        return DropletDisplayPreferences.clampHudHeight(nextHeight)
    }

    /// 根据起始倍率、全局鼠标位移（Cocoa 坐标系 y 向上为正）与展开方向，计算外角拖拽后的新缩放倍率
    public static func hudScaleAfterCornerDrag(
        startScale: Double,
        screenDelta: CGPoint,
        expandDirection: HUDExpandDirection
    ) -> Double {
        let growX: CGFloat
        let growY: CGFloat
        switch expandDirection {
        case .topLeft:
            growX = -screenDelta.x
            growY = screenDelta.y
        case .topRight:
            growX = screenDelta.x
            growY = screenDelta.y
        case .bottomLeft:
            growX = -screenDelta.x
            growY = -screenDelta.y
        case .bottomRight:
            growX = screenDelta.x
            growY = -screenDelta.y
        }
        let deltaScale = ((Double(growX) / Double(expandedHudSize.width))
            + (Double(growY) / Double(expandedHudSize.height))) * 0.5
        return DropletDisplayPreferences.clampHudScale(startScale + deltaScale)
    }

    /// 将目标元素左下角坐标夹紧在宿主窗口四边安全留白内；若宿主窗口极小则居中兜底绝不崩溃
    public static func clampOrigin(
        _ origin: CGPoint,
        itemSize: CGSize,
        in hostFrame: CGRect,
        padding: CGFloat = CGFloat(AgyMotion.edgePaddingPx)
    ) -> CGPoint {
        let clampedX = clampAxis(
            value: origin.x,
            itemLength: itemSize.width,
            containerMin: hostFrame.minX,
            containerMax: hostFrame.maxX,
            padding: padding
        )
        let clampedY = clampAxis(
            value: origin.y,
            itemLength: itemSize.height,
            containerMin: hostFrame.minY,
            containerMax: hostFrame.maxY,
            padding: padding
        )
        return CGPoint(x: clampedX, y: clampedY)
    }

    /// 根据持久化的相对角落锚点，求解浮标全局 Frame 与固定尺寸包络 NSPanel 的位置（不修改原 anchor）
    public static func solvePanelAndAnchorLayout(
        hostFrame: CGRect,
        anchorSize: CGSize,
        panelSize: CGSize = defaultPanelEnvelopeSize,
        anchor: DockAnchorPosition,
        visibleScreenFrame: CGRect? = nil
    ) -> SolvedDockLayout {
        let rawOrigin = rawAnchorOrigin(
            anchor: anchor,
            anchorSize: anchorSize,
            hostFrame: hostFrame
        )
        let clampedAnchorOrigin = clampOrigin(
            rawOrigin,
            itemSize: anchorSize,
            in: hostFrame
        )
        let anchorFrame = CGRect(origin: clampedAnchorOrigin, size: anchorSize)
        return envelope(around: anchorFrame, direction: anchor.preferredExpandDirection, size: panelSize)
    }

    /// 切档只改变画布，不重新夹紧或吸附锚点。
    public static func envelope(
        around anchorFrame: CGRect, direction expandDirection: HUDExpandDirection, size panelSize: CGSize
    ) -> SolvedDockLayout {
        let anchorSize = anchorFrame.size
        let panelOrigin = alignedPanelOrigin(
            for: anchorFrame,
            panelSize: panelSize,
            expandDirection: expandDirection,
            shadowBleed: panelShadowBleed
        )

        let panelEnvelopeFrame = CGRect(origin: panelOrigin, size: panelSize)
        let anchorInPanel = CGRect(
            x: anchorFrame.minX - panelEnvelopeFrame.minX,
            y: anchorFrame.minY - panelEnvelopeFrame.minY,
            width: anchorSize.width,
            height: anchorSize.height
        )

        return SolvedDockLayout(
            anchorFrame: anchorFrame,
            panelEnvelopeFrame: panelEnvelopeFrame,
            anchorFrameInPanel: anchorInPanel,
            expandDirection: expandDirection
        )
    }

    /// 拖拽松手后依次执行：8px 边界夹紧 -> ≤16px 边缘轻磁吸 -> 最近象限角落判定 -> 相对偏移换算
    public static func anchorPositionAfterDrag(
        draggedOrigin: CGPoint,
        anchorSize: CGSize,
        hostFrame: CGRect
    ) -> DockAnchorPosition {
        let edgePadding = CGFloat(AgyMotion.edgePaddingPx)
        let snapThreshold = CGFloat(AgyMotion.snapThresholdPx)

        let clamped = clampOrigin(
            draggedOrigin,
            itemSize: anchorSize,
            in: hostFrame,
            padding: edgePadding
        )
        let snapped = applyMagneticEdgeSnap(
            origin: clamped,
            anchorSize: anchorSize,
            hostFrame: hostFrame,
            edgePadding: edgePadding,
            snapThreshold: snapThreshold
        )
        let corner = nearestCorner(
            for: CGRect(origin: snapped, size: anchorSize),
            in: hostFrame
        )
        return relativeOffsets(
            for: snapped,
            anchorSize: anchorSize,
            in: hostFrame,
            corner: corner
        )
    }
}

// MARK: - 内部几何轴计算辅助扩展

private extension DockAnchorCalculator {
    static func clampAxis(
        value: CGFloat,
        itemLength: CGFloat,
        containerMin: CGFloat,
        containerMax: CGFloat,
        padding: CGFloat
    ) -> CGFloat {
        let paddedMin = containerMin + padding
        let paddedMax = containerMax - padding - itemLength
        if paddedMin <= paddedMax {
            return min(max(value, paddedMin), paddedMax)
        }
        // 宿主窗口小于带安全边距尺寸，退化为紧贴窗口内壁；若比元素本身还窄则居中
        let tightMax = containerMax - itemLength
        if containerMin <= tightMax {
            return min(max(value, containerMin), tightMax)
        }
        return (containerMin + containerMax - itemLength) / 2.0
    }

    static func rawAnchorOrigin(
        anchor: DockAnchorPosition,
        anchorSize: CGSize,
        hostFrame: CGRect
    ) -> CGPoint {
        let dx = CGFloat(anchor.dx)
        let dy = CGFloat(anchor.dy)
        switch anchor.corner {
        case .bottomRight:
            return CGPoint(
                x: hostFrame.maxX - dx - anchorSize.width,
                y: hostFrame.minY + dy
            )
        case .bottomLeft:
            return CGPoint(
                x: hostFrame.minX + dx,
                y: hostFrame.minY + dy
            )
        case .topRight:
            return CGPoint(
                x: hostFrame.maxX - dx - anchorSize.width,
                y: hostFrame.maxY - dy - anchorSize.height
            )
        case .topLeft:
            return CGPoint(
                x: hostFrame.minX + dx,
                y: hostFrame.maxY - dy - anchorSize.height
            )
        }
    }

    static func alignedPanelOrigin(
        for anchorFrame: CGRect,
        panelSize: CGSize,
        expandDirection: HUDExpandDirection,
        shadowBleed: CGFloat
    ) -> CGPoint {
        switch expandDirection {
        case .topLeft:
            return CGPoint(
                x: anchorFrame.maxX + shadowBleed - panelSize.width,
                y: anchorFrame.minY - shadowBleed
            )
        case .topRight:
            return CGPoint(
                x: anchorFrame.minX - shadowBleed,
                y: anchorFrame.minY - shadowBleed
            )
        case .bottomLeft:
            return CGPoint(
                x: anchorFrame.maxX + shadowBleed - panelSize.width,
                y: anchorFrame.maxY + shadowBleed - panelSize.height
            )
        case .bottomRight:
            return CGPoint(
                x: anchorFrame.minX - shadowBleed,
                y: anchorFrame.maxY + shadowBleed - panelSize.height
            )
        }
    }

    static func applyMagneticEdgeSnap(
        origin: CGPoint,
        anchorSize: CGSize,
        hostFrame: CGRect,
        edgePadding: CGFloat,
        snapThreshold: CGFloat
    ) -> CGPoint {
        var snappedX = origin.x
        var snappedY = origin.y

        if hostFrame.width >= anchorSize.width + edgePadding * 2 {
            let leftGap = origin.x - hostFrame.minX
            let rightGap = hostFrame.maxX - (origin.x + anchorSize.width)
            if leftGap <= rightGap && leftGap <= snapThreshold {
                snappedX = hostFrame.minX + edgePadding
            } else if rightGap < leftGap && rightGap <= snapThreshold {
                snappedX = hostFrame.maxX - edgePadding - anchorSize.width
            }
        }

        if hostFrame.height >= anchorSize.height + edgePadding * 2 {
            let bottomGap = origin.y - hostFrame.minY
            let topGap = hostFrame.maxY - (origin.y + anchorSize.height)
            if bottomGap <= topGap && bottomGap <= snapThreshold {
                snappedY = hostFrame.minY + edgePadding
            } else if topGap < bottomGap && topGap <= snapThreshold {
                snappedY = hostFrame.maxY - edgePadding - anchorSize.height
            }
        }

        return CGPoint(x: snappedX, y: snappedY)
    }

    static func nearestCorner(for itemFrame: CGRect, in hostFrame: CGRect) -> AnchorCorner {
        let isRightHalf = itemFrame.midX >= hostFrame.midX
        let isBottomHalf = itemFrame.midY <= hostFrame.midY
        switch (isRightHalf, isBottomHalf) {
        case (true, true):
            return .bottomRight
        case (false, true):
            return .bottomLeft
        case (true, false):
            return .topRight
        case (false, false):
            return .topLeft
        }
    }

    static func relativeOffsets(
        for origin: CGPoint,
        anchorSize: CGSize,
        in hostFrame: CGRect,
        corner: AnchorCorner
    ) -> DockAnchorPosition {
        let rawDx: CGFloat
        let rawDy: CGFloat
        switch corner {
        case .bottomRight:
            rawDx = hostFrame.maxX - (origin.x + anchorSize.width)
            rawDy = origin.y - hostFrame.minY
        case .bottomLeft:
            rawDx = origin.x - hostFrame.minX
            rawDy = origin.y - hostFrame.minY
        case .topRight:
            rawDx = hostFrame.maxX - (origin.x + anchorSize.width)
            rawDy = hostFrame.maxY - (origin.y + anchorSize.height)
        case .topLeft:
            rawDx = origin.x - hostFrame.minX
            rawDy = hostFrame.maxY - (origin.y + anchorSize.height)
        }
        return DockAnchorPosition(
            corner: corner,
            dx: Double(max(0, rawDx)),
            dy: Double(max(0, rawDy))
        )
    }
}
