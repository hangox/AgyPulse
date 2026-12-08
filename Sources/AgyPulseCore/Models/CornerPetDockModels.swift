import Foundation

/// 萌宠停靠位置用户偏好（仅保留「四级自动外侧选边」与「固定左下角」两项极简选项）
public enum CornerPetDockPosition: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto
    case bottomLeft = "bottom-left"

    public var id: String { rawValue }

    /// 向后兼容解码：保留 `"bottom-left"`，其余历史方位（`"top-right"`/`"right-edge"`/`"left-edge"`/`"auto"`）平滑迁移为 `.auto`
    public static func fromStoredRawValue(_ rawValue: String?) -> CornerPetDockPosition {
        if rawValue == Self.bottomLeft.rawValue {
            return .bottomLeft
        }
        return .auto
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try? container.decode(String.self)
        self = Self.fromStoredRawValue(raw)
    }

    /// 面向界面的本地化停靠名称
    public var displayTitle: String {
        switch self {
        case .auto:
            return L10n.tr("自动（顶沿 → 右侧 → 左侧 → 左下）", en: "Auto (Top → Right → Left → Bottom)")
        case .bottomLeft:
            return L10n.tr("固定在底部（左下角）", en: "Fixed Bottom-Left")
        }
    }

    /// 对应菜单图标
    public var symbolName: String {
        switch self {
        case .auto:
            return "sparkles.rectangle.stack"
        case .bottomLeft:
            return "rectangle.inset.bottomleft.filled"
        }
    }
}

/// 经布局求解后当前实际生效的宿主贴边方位
public enum CornerPetResolvedDockEdge: String, Codable, Equatable, Sendable {
    case topRight = "top-right"
    case bottomLeft = "bottom-left"
    case rightEdge = "right-edge"
    case leftEdge = "left-edge"

    /// 是否贴靠在左右侧边垂直外窗沿
    public var isSideEdge: Bool {
        self == .leftEdge || self == .rightEdge
    }

    /// 是否复用顶沿正面朝上趴沿资产（顶沿与左下角设置上方均使用正面管线）
    public var usesHorizontalLedgeArtwork: Bool {
        self == .topRight || self == .bottomLeft
    }

    /// 映射为对应停靠策略选项（仅 `.bottomLeft` 为固定底部，其余方位均归属 `.auto` 四级选边）
    public var dockPosition: CornerPetDockPosition {
        switch self {
        case .bottomLeft:
            return .bottomLeft
        case .topRight, .rightEdge, .leftEdge:
            return .auto
        }
    }
}

/// 窗口停靠方位与侧边垂直位置配置参数（支持左右边独立高度记忆）
public struct CornerPetDockLayoutOptions: Equatable, Sendable {
    public var dockPosition: CornerPetDockPosition
    public var sideEdgeNormalizedY: Double
    public var leftEdgeNormalizedY: Double
    public var rightEdgeNormalizedY: Double

    public init(
        dockPosition: CornerPetDockPosition = .auto,
        sideEdgeNormalizedY: Double = CornerPetPreferences.defaultSideEdgeNormalizedY,
        leftEdgeNormalizedY: Double? = nil,
        rightEdgeNormalizedY: Double? = nil
    ) {
        self.dockPosition = dockPosition
        let clampedSideY = CornerPetPreferences.clampSideEdgeNormalizedY(sideEdgeNormalizedY)
        self.sideEdgeNormalizedY = clampedSideY
        self.leftEdgeNormalizedY = CornerPetPreferences.clampSideEdgeNormalizedY(leftEdgeNormalizedY ?? clampedSideY)
        self.rightEdgeNormalizedY = CornerPetPreferences.clampSideEdgeNormalizedY(rightEdgeNormalizedY ?? clampedSideY)
    }

    public init(preferences: CornerPetPreferences) {
        self.init(
            dockPosition: preferences.dockPosition,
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
