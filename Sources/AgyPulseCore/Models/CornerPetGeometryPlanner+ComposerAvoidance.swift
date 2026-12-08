import CoreGraphics
import Foundation

public extension CornerPetGeometryPlanner {
    /// 左下角大宠物可视主体与聊天输入框之间的安全碰撞外扩边距（pt）
    static let bottomLeftComposerCollisionPaddingPt: CGFloat = 6.0

    /// 计算 `.bottomLeft` 停靠姿态下宠物真实可视机身矩形（剥离左右透明奔跑巡逻缓冲区，避免侧边栏展开时误触碰输入框）
    static func bottomLeftVisibleBodyRect(for layout: CornerPetSolvedLayout) -> CGRect {
        let baseW = layout.baseStageSize.width
        let baseH = layout.baseStageSize.height
        let ledgeScreenY = layout.petFrameCocoa.maxY - layout.ledgeLineLocalY
        return CGRect(
            x: layout.petFrameCocoa.midX - baseW * 0.5,
            y: ledgeScreenY - baseH * 0.22,
            width: baseW,
            height: baseH
        )
    }

    /// 判断 `.bottomLeft` 萌宠当前可视主体是否会遮挡宿主窗口左下角的聊天输入框
    ///
    /// 当 Antigravity 左侧边栏折叠时，输入框紧贴窗口左下方；若宠物继续停靠在 `.bottomLeft` 会直接压住输入文字与模型选择器，
    /// 此时应自动让位隐藏，待用户重新展开侧边栏或挪动窗口露出顶边/左右侧边后再原地淡入恢复。
    static func isBottomLeftObstructedByComposer(
        layout: CornerPetSolvedLayout,
        composerFrameCocoa: CGRect?,
        hostFrameCocoa: CGRect
    ) -> Bool {
        guard layout.resolvedEdge == .bottomLeft,
              let composerFrameCocoa,
              !composerFrameCocoa.isEmpty else {
            return false
        }
        let composerCenter = CGPoint(x: composerFrameCocoa.midX, y: composerFrameCocoa.midY)
        guard hostFrameCocoa.insetBy(dx: -8, dy: -8).contains(composerCenter) else {
            return false
        }
        let expandedComposer = composerFrameCocoa.insetBy(
            dx: -bottomLeftComposerCollisionPaddingPt,
            dy: -bottomLeftComposerCollisionPaddingPt
        )
        return bottomLeftVisibleBodyRect(for: layout).intersects(expandedComposer)
    }
}
