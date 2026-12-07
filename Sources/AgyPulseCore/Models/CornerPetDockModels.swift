import Foundation

/// 萌宠停靠位置用户偏好（支持自动在全屏/贴顶时切至默认或指定回退方位）
public enum CornerPetDockPosition: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto
    case bottomLeft = "bottom-left"
    case leftEdge = "left-edge"
    case rightEdge = "right-edge"
    case topRight = "top-right"

    public var id: String { rawValue }

    /// 面向界面的本地化停靠名称
    public var displayTitle: String {
        switch self {
        case .auto:
            return L10n.tr("自动（顶沿无空间时回退）", en: "Auto (Fallback When Top Tight)")
        case .bottomLeft:
            return L10n.tr("左下角（设置上方）", en: "Bottom Left (Above Settings)")
        case .leftEdge:
            return L10n.tr("左侧边探头", en: "Left Edge")
        case .rightEdge:
            return L10n.tr("右侧边探头", en: "Right Edge")
        case .topRight:
            return L10n.tr("窗口顶沿", en: "Top Edge")
        }
    }

    /// 对应菜单图标
    public var symbolName: String {
        switch self {
        case .auto:
            return "sparkles.rectangle.stack"
        case .bottomLeft:
            return "rectangle.inset.bottomleft.filled"
        case .leftEdge:
            return "sidebar.left"
        case .rightEdge:
            return "sidebar.right"
        case .topRight:
            return "dock.rectangle"
        }
    }
}

/// 顶沿空间不足（全屏或贴顶）时 `.auto` 模式自动回退的目标停靠位
public enum CornerPetAutoFallbackEdge: String, Codable, CaseIterable, Identifiable, Sendable {
    case bottomLeft = "bottom-left"
    case leftEdge = "left-edge"
    case rightEdge = "right-edge"

    public var id: String { rawValue }

    /// 面向设置的本地化显示文案
    public var displayTitle: String {
        switch self {
        case .bottomLeft:
            return L10n.tr("左下角（设置上方）[默认]", en: "Bottom Left (Above Settings) [Default]")
        case .leftEdge:
            return L10n.tr("左侧边", en: "Left Edge")
        case .rightEdge:
            return L10n.tr("右侧边", en: "Right Edge")
        }
    }

    /// 对应菜单图标
    public var symbolName: String {
        switch self {
        case .bottomLeft:
            return "rectangle.inset.bottomleft.filled"
        case .leftEdge:
            return "sidebar.left"
        case .rightEdge:
            return "sidebar.right"
        }
    }

    /// 映射为实际解析出的贴边方位
    public var resolvedDockEdge: CornerPetResolvedDockEdge {
        switch self {
        case .bottomLeft:
            return .bottomLeft
        case .leftEdge:
            return .leftEdge
        case .rightEdge:
            return .rightEdge
        }
    }

    /// 映射为等价的显式停靠位偏好
    public var dockPosition: CornerPetDockPosition {
        switch self {
        case .bottomLeft:
            return .bottomLeft
        case .leftEdge:
            return .leftEdge
        case .rightEdge:
            return .rightEdge
        }
    }
}

/// 经布局求解后当前实际生效的宿主贴边方位
public enum CornerPetResolvedDockEdge: String, Codable, Equatable, Sendable {
    case topRight = "top-right"
    case bottomLeft = "bottom-left"
    case rightEdge = "right-edge"
    case leftEdge = "left-edge"

    /// 是否贴靠在左右侧边垂直窗沿
    public var isSideEdge: Bool {
        self == .leftEdge || self == .rightEdge
    }

    /// 是否复用顶沿正面朝上趴沿资产（顶沿与左下角设置上方均使用正面管线）
    public var usesHorizontalLedgeArtwork: Bool {
        self == .topRight || self == .bottomLeft
    }

    /// 映射为等价的显式停靠位选项
    public var dockPosition: CornerPetDockPosition {
        switch self {
        case .topRight:
            return .topRight
        case .bottomLeft:
            return .bottomLeft
        case .rightEdge:
            return .rightEdge
        case .leftEdge:
            return .leftEdge
        }
    }

    /// 若属于自动回退候选位则返回对应枚举，`.topRight` 返回 nil
    public var autoFallbackEdge: CornerPetAutoFallbackEdge? {
        switch self {
        case .bottomLeft:
            return .bottomLeft
        case .leftEdge:
            return .leftEdge
        case .rightEdge:
            return .rightEdge
        case .topRight:
            return nil
        }
    }
}

/// 窗口停靠方位与侧边垂直位置配置参数（支持自动回退默认左下角与左右边独立高度记忆）
public struct CornerPetDockLayoutOptions: Equatable, Sendable {
    public var dockPosition: CornerPetDockPosition
    public var autoFallbackEdge: CornerPetAutoFallbackEdge
    public var sideEdgeNormalizedY: Double
    public var leftEdgeNormalizedY: Double
    public var rightEdgeNormalizedY: Double

    public init(
        dockPosition: CornerPetDockPosition = .auto,
        autoFallbackEdge: CornerPetAutoFallbackEdge = .bottomLeft,
        sideEdgeNormalizedY: Double = CornerPetPreferences.defaultSideEdgeNormalizedY,
        leftEdgeNormalizedY: Double? = nil,
        rightEdgeNormalizedY: Double? = nil
    ) {
        self.dockPosition = dockPosition
        self.autoFallbackEdge = autoFallbackEdge
        let clampedSideY = CornerPetPreferences.clampSideEdgeNormalizedY(sideEdgeNormalizedY)
        self.sideEdgeNormalizedY = clampedSideY
        self.leftEdgeNormalizedY = CornerPetPreferences.clampSideEdgeNormalizedY(leftEdgeNormalizedY ?? clampedSideY)
        self.rightEdgeNormalizedY = CornerPetPreferences.clampSideEdgeNormalizedY(rightEdgeNormalizedY ?? clampedSideY)
    }

    public init(preferences: CornerPetPreferences) {
        self.init(
            dockPosition: preferences.dockPosition,
            autoFallbackEdge: preferences.autoFallbackEdge,
            sideEdgeNormalizedY: preferences.effectiveSideEdgeNormalizedY,
            leftEdgeNormalizedY: preferences.effectiveNormalizedY(for: .leftEdge),
            rightEdgeNormalizedY: preferences.effectiveNormalizedY(for: .rightEdge)
        )
    }

    /// 读取指定侧边对应的垂直归一化高度
    public func effectiveNormalizedY(for edge: CornerPetResolvedDockEdge) -> Double {
        switch edge {
        case .leftEdge:
            return leftEdgeNormalizedY
        case .rightEdge:
            return rightEdgeNormalizedY
        case .topRight, .bottomLeft:
            return sideEdgeNormalizedY
        }
    }
}

/// 左右侧边垂直拖拽与布局共享轨道（作为跟手计算与落点求解的唯一真源）
public struct CornerPetSideEdgeVerticalTrack: Equatable, Sendable {
    public let bottomLimitY: CGFloat
    public let topLimitY: CGFloat
    public var span: CGFloat { max(0, topLimitY - bottomLimitY) }

    public init(bottomLimitY: CGFloat, topLimitY: CGFloat) {
        self.bottomLimitY = bottomLimitY
        self.topLimitY = topLimitY
    }

    /// 根据归一化比例 [0.14...0.85] 求解宠物在 Cocoa 坐标系中的垂直中心 Y
    public func centerY(forNormalizedY normalizedY: Double) -> CGFloat {
        let clamped = CGFloat(CornerPetPreferences.clampSideEdgeNormalizedY(normalizedY))
        return topLimitY - span * clamped
    }
}
