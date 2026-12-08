import CoreGraphics
import Foundation

/// 大宠物左右外侧 1:1 跟手垂向拖拽与常用高度柔和磁吸纯逻辑策略（零 AppKit 依赖）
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

    /// 侧边垂直拖拽松手后更新左右各自独立记忆的垂直归一化高度（不修改停靠模式）
    public static func preferencesAfterSideDrag(
        current preferences: CornerPetPreferences,
        edge: CornerPetResolvedDockEdge,
        snappedNormalizedY: Double?
    ) -> CornerPetPreferences {
        var next = preferences
        if edge.isSideEdge, let snappedY = snappedNormalizedY {
            next.setNormalizedY(snappedY, for: edge)
        }
        return next
    }
}
