import AgyPulseCore
import SwiftUI

/// 将纯水滴 3 态切换路径精确映射到 AgyMotion 定义的 120Hz 物理弹簧与缓动参数
enum OverlayAnimationPolicy {
    static func animation(from oldPhase: OverlayPhase, to newPhase: OverlayPhase) -> Animation {
        guard oldPhase != newPhase else {
            return .easeOut(duration: AgyMotion.hoverHideDuration)
        }
        // 指向或点击水滴直接撑开完整详情 HUD
        if newPhase == .expandedTransient || newPhase == .expandedPinned {
            return .spring(
                duration: AgyMotion.expandHudDuration,
                bounce: AgyMotion.expandHudBounce
            )
        }
        // 从详情大面板收起回 3D 水滴
        if oldPhase == .expandedTransient || oldPhase == .expandedPinned {
            return .easeInOut(duration: AgyMotion.collapseHudDuration)
        }
        return .easeOut(duration: AgyMotion.hoverHideDuration)
    }

    /// 随停靠角落展开方向自适应计算缩放锚点 UnitPoint
    static func scaleAnchor(for direction: HUDExpandDirection) -> UnitPoint {
        switch direction {
        case .topLeft:
            return .bottomTrailing
        case .topRight:
            return .bottomLeading
        case .bottomLeft:
            return .topTrailing
        case .bottomRight:
            return .topLeading
        }
    }
}
