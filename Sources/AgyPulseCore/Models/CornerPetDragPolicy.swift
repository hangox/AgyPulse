import CoreGraphics
import Foundation

/// 拖拽松手时跨边换边判定的纯输入上下文
public struct CornerPetDragDropContext: Equatable, Sendable {
    public let dropPointCocoa: CGPoint
    public let hostFrameCocoa: CGRect
    public let currentEdge: CornerPetResolvedDockEdge
    public let topEdgeAvailable: Bool

    public init(
        dropPointCocoa: CGPoint,
        hostFrameCocoa: CGRect,
        currentEdge: CornerPetResolvedDockEdge,
        topEdgeAvailable: Bool
    ) {
        self.dropPointCocoa = dropPointCocoa
        self.hostFrameCocoa = hostFrameCocoa
        self.currentEdge = currentEdge
        self.topEdgeAvailable = topEdgeAvailable
    }
}

/// 大宠物边缘 1:1 跟手拖拽、常用高度磁吸与跨边自动换边纯逻辑策略（零 AppKit 依赖）
public enum CornerPetDragPolicy {
    /// 区分「单击摸摸头」与「开始拖拽」的最小位移阈值（pt）
    public static let dragActivationThresholdPt: CGFloat = 6.0
    /// 左右侧边常用高度柔和吸附锚点（顶部/居中/偏下）
    public static let snapAnchorNormalizedYs: [Double] = [0.22, 0.50, 0.80]
    /// 常用高度吸附容差窗口
    public static let snapThresholdNormalizedY: Double = 0.026

    /// 根据当前未吸附原始高度与屏幕 Y 增量计算 1:1 跟手后的新原始归一化高度
    public static func nextRawNormalizedY(
        currentRawNormalizedY: Double,
        deltaScreenY: CGFloat,
        track: CornerPetSideEdgeVerticalTrack
    ) -> Double {
        guard track.span > 1.0 else {
            return CornerPetPreferences.clampSideEdgeNormalizedY(currentRawNormalizedY)
        }
        let deltaNorm = Double(deltaScreenY / track.span)
        return CornerPetPreferences.clampSideEdgeNormalizedY(currentRawNormalizedY - deltaNorm)
    }

    /// 对原始归一化高度应用常用高度柔和磁吸（接近 0.22 / 0.50 / 0.80 时轻吸，远离后平滑脱离）
    public static func snappedSideNormalizedY(forRaw rawNormalizedY: Double) -> Double {
        let clamped = CornerPetPreferences.clampSideEdgeNormalizedY(rawNormalizedY)
        for anchor in snapAnchorNormalizedYs where abs(clamped - anchor) <= snapThresholdNormalizedY {
            return anchor
        }
        return clamped
    }

    /// 判定鼠标拖拽松手落点对应的目标停靠方位（支持左右跨中线、拖至顶沿及拖入/拖出左下角）
    public static func resolveDropTarget(_ context: CornerPetDragDropContext) -> CornerPetResolvedDockEdge {
        let host = context.hostFrameCocoa
        guard host.width > 1, host.height > 1 else {
            return context.currentEdge
        }
        let point = context.dropPointCocoa
        let bottomLeftMaxX = host.minX + min(260.0, host.width * 0.30)
        let bottomLeftMaxY = host.minY + 96.0
        let inBottomLeftZone = point.x <= bottomLeftMaxX && point.y <= bottomLeftMaxY

        if inBottomLeftZone {
            return .bottomLeft
        }
        if point.y >= host.maxY - 48.0, context.topEdgeAvailable {
            return .topRight
        }
        if context.currentEdge == .leftEdge || context.currentEdge == .bottomLeft,
           point.x > host.minX + host.width * 0.55 {
            return .rightEdge
        }
        if context.currentEdge == .rightEdge,
           point.x < host.minX + host.width * 0.45 {
            return .leftEdge
        }
        if context.currentEdge == .bottomLeft {
            return .leftEdge
        }
        return context.currentEdge
    }

    /// 根据松手屏幕 Y 坐标与目标边垂直轨道计算并吸附目标侧边的归一化高度
    public static func snappedNormalizedY(
        forScreenPointY screenPointY: CGFloat,
        track: CornerPetSideEdgeVerticalTrack
    ) -> Double {
        guard track.span > 1.0 else {
            return CornerPetPreferences.defaultSideEdgeNormalizedY
        }
        let raw = Double((track.topLimitY - screenPointY) / track.span)
        return snappedSideNormalizedY(forRaw: raw)
    }

    /// 拖拽松手后同步停靠偏好、自动回退目标并无污染更新目标侧边记忆高度
    public static func preferencesAfterDrop(
        current preferences: CornerPetPreferences,
        origin: CornerPetDragOriginState,
        target: CornerPetDragDropTargetState
    ) -> CornerPetPreferences {
        var next = preferences
        if target.edge == origin.edge {
            if target.edge.isSideEdge, let targetY = target.sideNormalizedY {
                next.setNormalizedY(targetY, for: target.edge)
            }
            return next
        }
        // 跨边松手：先恢复来源侧边初始高度避免中途污染，再写入目标侧边落点高度
        if origin.edge.isSideEdge, let originY = origin.sideNormalizedY {
            next.setNormalizedY(originY, for: origin.edge)
        }
        if target.edge.isSideEdge, let targetY = target.sideNormalizedY {
            next.setNormalizedY(targetY, for: target.edge)
        }
        if next.dockPosition == .auto {
            if let fallback = target.edge.autoFallbackEdge {
                next.autoFallbackEdge = fallback
                if target.topEdgeAvailable {
                    next.dockPosition = target.edge.dockPosition
                }
            }
        } else {
            next.dockPosition = target.edge.dockPosition
        }
        return next
    }

    /// 拖拽松手后同步停靠偏好、自动回退目标与当前侧边记忆高度（兼容旧签名）
    public static func preferencesAfterDrop(
        current preferences: CornerPetPreferences,
        fromEdge: CornerPetResolvedDockEdge,
        targetEdge: CornerPetResolvedDockEdge,
        snappedSideNormalizedY: Double?,
        topEdgeAvailable: Bool
    ) -> CornerPetPreferences {
        preferencesAfterDrop(
            current: preferences,
            origin: CornerPetDragOriginState(edge: fromEdge, sideNormalizedY: nil),
            target: CornerPetDragDropTargetState(
                edge: targetEdge,
                sideNormalizedY: snappedSideNormalizedY,
                topEdgeAvailable: topEdgeAvailable
            )
        )
    }
}

/// 拖拽起点的侧边状态（用于跨边松手时还原来源边记忆高度，避免拖拽途中污染）
public struct CornerPetDragOriginState: Equatable, Sendable {
    public let edge: CornerPetResolvedDockEdge
    public let sideNormalizedY: Double?

    public init(edge: CornerPetResolvedDockEdge, sideNormalizedY: Double?) {
        self.edge = edge
        self.sideNormalizedY = sideNormalizedY
    }
}

/// 拖拽落点的目标停靠与高度状态
public struct CornerPetDragDropTargetState: Equatable, Sendable {
    public let edge: CornerPetResolvedDockEdge
    public let sideNormalizedY: Double?
    public let topEdgeAvailable: Bool

    public init(edge: CornerPetResolvedDockEdge, sideNormalizedY: Double?, topEdgeAvailable: Bool) {
        self.edge = edge
        self.sideNormalizedY = sideNormalizedY
        self.topEdgeAvailable = topEdgeAvailable
    }
}
