import Foundation

/// 抽屉内四类悬停明细浮层的统一标识
public enum DrawerTooltipKind: String, CaseIterable, Equatable, Hashable, Sendable {
    case context
    case weekly
    case session
    case today
}

/// 悬停状态机输出给视图层的定时器调度指令
public enum DrawerTooltipHoverCommand: Equatable, Sendable {
    case none
    case cancelPendingDismiss
    case scheduleDismiss(generation: UInt64, delaySec: TimeInterval)
}

/// 抽屉明细浮层（触发区 + 大浮窗双区域）悬停状态机：
/// 鼠标移出触发区后保留短宽限期以过渡至浮窗，并在浮窗内移动期间保持常驻不消失
public struct DrawerTooltipHoverStateMachine: Equatable, Sendable {
    public static let triggerLeaveGraceSec: TimeInterval = 0.22
    public static let cardLeaveGraceSec: TimeInterval = 0.12

    public private(set) var activeTooltip: DrawerTooltipKind?
    public private(set) var hoveredTriggers: Set<DrawerTooltipKind> = []
    public private(set) var hoveredCards: Set<DrawerTooltipKind> = []
    public private(set) var dismissGeneration: UInt64 = 0

    public init() {}

    public mutating func setTriggerHovered(_ kind: DrawerTooltipKind, isHovered: Bool) -> DrawerTooltipHoverCommand {
        if isHovered {
            hoveredTriggers.insert(kind)
            activeTooltip = kind
            dismissGeneration &+= 1
            return .cancelPendingDismiss
        }

        hoveredTriggers.remove(kind)
        guard activeTooltip == kind else { return .none }
        if hoveredCards.contains(kind) {
            return .none
        }
        if let nextTrigger = firstHoveredTrigger() {
            activeTooltip = nextTrigger
            dismissGeneration &+= 1
            return .cancelPendingDismiss
        }
        dismissGeneration &+= 1
        return .scheduleDismiss(generation: dismissGeneration, delaySec: Self.triggerLeaveGraceSec)
    }

    public mutating func setCardHovered(_ kind: DrawerTooltipKind, isHovered: Bool) -> DrawerTooltipHoverCommand {
        if isHovered {
            guard activeTooltip == kind else { return .none }
            hoveredCards.insert(kind)
            dismissGeneration &+= 1
            return .cancelPendingDismiss
        }

        hoveredCards.remove(kind)
        guard activeTooltip == kind else { return .none }
        if hoveredTriggers.contains(kind) {
            return .none
        }
        if let nextTrigger = firstHoveredTrigger() {
            activeTooltip = nextTrigger
            dismissGeneration &+= 1
            return .cancelPendingDismiss
        }
        dismissGeneration &+= 1
        return .scheduleDismiss(generation: dismissGeneration, delaySec: Self.cardLeaveGraceSec)
    }

    @discardableResult
    public mutating func fireScheduledDismiss(generation: UInt64) -> Bool {
        guard generation == dismissGeneration,
              let current = activeTooltip,
              !hoveredTriggers.contains(current),
              !hoveredCards.contains(current) else {
            return false
        }
        activeTooltip = nil
        return true
    }

    public mutating func reset() {
        activeTooltip = nil
        hoveredTriggers.removeAll()
        hoveredCards.removeAll()
        dismissGeneration &+= 1
    }

    private func firstHoveredTrigger() -> DrawerTooltipKind? {
        DrawerTooltipKind.allCases.first { hoveredTriggers.contains($0) }
    }
}
