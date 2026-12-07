import CoreGraphics
import Foundation

/// 展开大面板当前命中或正在拖拽的尺寸调整热区
public enum HudResizeZone: Equatable, Sendable {
    /// 远离水滴的自由水平边（调整大面板逻辑高度）
    case verticalEdge(HUDExpandDirection)
    /// 远离水滴的自由外角（等比缩放整体大小）
    case corner(HUDExpandDirection)
}

/// 外部点击触发面板收起时的环境上下文（纯值类型，便于确定性单测）
public struct OutsideClickContext: Equatable, Sendable {
    public let isPanelVisible: Bool
    public let isResizingHud: Bool
    public let isInsideOtherOwnWindow: Bool
    public let isControlCenterVisible: Bool
    public let elapsedSinceControlCenterDismissNs: UInt64?

    public init(
        isPanelVisible: Bool,
        isResizingHud: Bool,
        isInsideOtherOwnWindow: Bool,
        isControlCenterVisible: Bool,
        elapsedSinceControlCenterDismissNs: UInt64?
    ) {
        self.isPanelVisible = isPanelVisible
        self.isResizingHud = isResizingHud
        self.isInsideOtherOwnWindow = isInsideOtherOwnWindow
        self.isControlCenterVisible = isControlCenterVisible
        self.elapsedSinceControlCenterDismissNs = elapsedSinceControlCenterDismissNs
    }
}

/// 透明伴随面板（440×600）与下层宿主应用的内核级事件穿透与桥接热区判定策略
public enum FloatingPointerPassthroughPolicy {
    /// 菜单栏控制中心关闭后的外部点击保护宽限期（150ms，屏蔽关窗与全局监听派发时序差）
    public static let controlCenterDismissGraceNs: UInt64 = 150_000_000
    /// 指针已在交互区内微动时复用遮挡判定结果的时间窗口（50ms）与曼哈顿位移阈值（6pt）
    public static let occlusionCheckThrottleNs: UInt64 = 50_000_000
    public static let occlusionCheckReuseDistancePt: CGFloat = 6.0

    /// 判断面板内部指针微动时是否可直接复用近期遮挡判定结果，避免滚动伴随手抖触发 120Hz WindowServer 同步 IPC
    public static func shouldReuseCachedOcclusion(
        isActivelyCapturing: Bool,
        previousPoint: CGPoint?,
        currentPoint: CGPoint,
        elapsedNs: UInt64,
        maxAgeNs: UInt64 = occlusionCheckThrottleNs,
        maxManhattanDistancePt: CGFloat = occlusionCheckReuseDistancePt
    ) -> Bool {
        guard isActivelyCapturing,
              let previousPoint,
              elapsedNs < maxAgeNs else {
            return false
        }
        let manhattanDistance = abs(currentPoint.x - previousPoint.x) + abs(currentPoint.y - previousPoint.y)
        return manhattanDistance < maxManhattanDistancePt
    }

    /// 判断指定面板局部坐标（左下角原点）是否应当由 AgyPulse 捕获鼠标事件（false 时整窗切为内核穿透）
    public static func shouldCapturePointer(
        pointInPanel: CGPoint,
        interactiveRects: [CGRect],
        isDraggingOrPressed: Bool
    ) -> Bool {
        if isDraggingOrPressed {
            return true
        }
        return interactiveRects.contains { $0.contains(pointInPanel) }
    }

    /// 判断当前鼠标按下事件是否应当收敛瞬时展开态面板（排除内部交互区、本应用其他窗口及控台关闭宽限期）
    public static func shouldTriggerOutsideClick(
        context: OutsideClickContext,
        pointInPanel: CGPoint,
        interactiveRects: [CGRect]
    ) -> Bool {
        guard context.isPanelVisible, !context.isResizingHud else {
            return false
        }
        guard !context.isInsideOtherOwnWindow, !context.isControlCenterVisible else {
            return false
        }
        if let elapsed = context.elapsedSinceControlCenterDismissNs,
           elapsed < controlCenterDismissGraceNs {
            return false
        }
        return !interactiveRects.contains { $0.contains(pointInPanel) }
    }

    /// 精确计算锚点控件与展开卡片之间的窄桥接矩形（避免 union 吞噬大块透明空白空角）
    public static func hoverBridgeRect(
        between anchorRect: CGRect,
        and cardRect: CGRect
    ) -> CGRect? {
        let overlapMinX = max(anchorRect.minX, cardRect.minX)
        let overlapMaxX = min(anchorRect.maxX, cardRect.maxX)
        let overlapWidth = overlapMaxX - overlapMinX
        guard overlapWidth > 0 else {
            return nil
        }

        if cardRect.minY > anchorRect.maxY {
            return CGRect(
                x: overlapMinX,
                y: anchorRect.maxY,
                width: overlapWidth,
                height: cardRect.minY - anchorRect.maxY
            )
        }
        if anchorRect.minY > cardRect.maxY {
            return CGRect(
                x: overlapMinX,
                y: cardRect.maxY,
                width: overlapWidth,
                height: anchorRect.minY - cardRect.maxY
            )
        }
        return nil
    }

    /// 展开大面板外角等比缩放热区边长（右上方向为 16pt 以避让顶栏圆形按钮，其余方向 24pt）
    public static func cornerResizeHitSize(for direction: HUDExpandDirection) -> CGFloat {
        direction == .topRight ? 16 : 24
    }

    /// 命中测试：判定面板局部坐标（左下角原点）是否位于缩放外角或高度拖拽水平边
    public static func hitTestHudResizeZone(
        pointInPanel: CGPoint,
        hudRectInPanel: CGRect,
        direction: HUDExpandDirection
    ) -> HudResizeZone? {
        guard hudRectInPanel.width > 0, hudRectInPanel.height > 0 else {
            return nil
        }

        let cornerSize = cornerResizeHitSize(for: direction)
        let cornerX = (direction == .topLeft || direction == .bottomLeft)
            ? hudRectInPanel.minX
            : (hudRectInPanel.maxX - cornerSize)
        let cornerY = (direction == .topLeft || direction == .topRight)
            ? (hudRectInPanel.maxY - cornerSize)
            : hudRectInPanel.minY
        let cornerRect = CGRect(x: cornerX, y: cornerY, width: cornerSize, height: cornerSize)
        if cornerRect.contains(pointInPanel) {
            return .corner(direction)
        }

        let edgeWidth = max(0, hudRectInPanel.width - 56)
        let isTopEdge = direction == .topLeft || direction == .topRight
        let edgeY = isTopEdge ? (hudRectInPanel.maxY - 14) : hudRectInPanel.minY
        let edgeRect = CGRect(
            x: hudRectInPanel.minX + 28,
            y: edgeY,
            width: edgeWidth,
            height: 14
        )
        if edgeRect.contains(pointInPanel) {
            return .verticalEdge(direction)
        }
        return nil
    }

    /// 判定收起态下指针靠近水滴头顶卡片时是否应触发半透明避让（指针落在/靠近卡片自身的 `×` 关闭热区时暂停虚化，防止“幽灵躲鼠标”）
    public static func shouldGhostTaskHint(
        pointInPanel: CGPoint,
        taskHintRect: CGRect,
        interactiveRects: [CGRect],
        anchorHitRect: CGRect
    ) -> Bool {
        let isNearDismissControl = interactiveRects.contains { zone in
            zone != anchorHitRect
                && taskHintRect.insetBy(dx: -8, dy: -8).intersects(zone)
                && zone.insetBy(dx: -6, dy: -6).contains(pointInPanel)
        }
        guard !isNearDismissControl else {
            return false
        }
        return taskHintRect.insetBy(dx: -14, dy: -14).contains(pointInPanel)
    }
}
