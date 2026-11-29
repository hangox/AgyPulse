import Foundation

/// 浮窗相对于 Antigravity 宿主窗口的角落锚点
public enum AnchorCorner: String, Codable, Equatable, Sendable, CaseIterable {
    case bottomRight
    case bottomLeft
    case topRight
    case topLeft

    /// 面向用户的角落本地化名称
    public var displayTitle: String {
        switch self {
        case .bottomRight:
            return L10n.tr("右下角", en: "Bottom Right")
        case .bottomLeft:
            return L10n.tr("左下角", en: "Bottom Left")
        case .topRight:
            return L10n.tr("右上角", en: "Top Right")
        case .topLeft:
            return L10n.tr("左上角", en: "Top Left")
        }
    }
}

/// 预览卡与展开浮窗相对胶囊的自适应生长方向
public enum HUDExpandDirection: String, Codable, Equatable, Sendable {
    /// 停靠右下角时，向左上角展开（最常见默认方向）
    case topLeft
    /// 停靠左下角时，向右上角展开
    case topRight
    /// 停靠右上角时，向左下角展开
    case bottomLeft
    /// 停靠左上角时，向右下角展开
    case bottomRight
}

/// 持久化到 UserDefaults 的相对锚点位置（禁止保存屏幕绝对坐标）
public struct DockAnchorPosition: Codable, Equatable, Sendable {
    /// 当前吸附的宿主窗口角落
    public var corner: AnchorCorner
    /// 相对所选角落水平内边距（单位：pt）
    public var dx: Double
    /// 相对所选角落垂直内边距（单位：pt）
    public var dy: Double

    /// 默认初始位置：贴合 Antigravity 窗口右下角 (20, 20)
    public static let defaultPosition = DockAnchorPosition(
        corner: .bottomRight,
        dx: 20.0,
        dy: 20.0
    )

    public init(corner: AnchorCorner, dx: Double, dy: Double) {
        self.corner = corner
        self.dx = dx
        self.dy = dy
    }

    /// 根据当前停靠角落推导出保证不裁切出屏的展开方向
    public var preferredExpandDirection: HUDExpandDirection {
        switch corner {
        case .bottomRight:
            return .topLeft
        case .bottomLeft:
            return .topRight
        case .topRight:
            return .bottomLeft
        case .topLeft:
            return .bottomRight
        }
    }
}
