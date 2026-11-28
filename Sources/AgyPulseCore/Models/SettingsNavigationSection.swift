import Foundation

/// 设置窗口左侧边栏的导航栏目定义（遵循 macOS 系统设置分栏结构）
public enum SettingsNavigationSection: String, CaseIterable, Identifiable, Codable, Sendable {
    case general
    case droplet
    case panel
    case statusBar
    case permissions

    public var id: String { rawValue }

    /// 面向用户的中文栏目标题
    public var displayTitle: String {
        switch self {
        case .general:
            return "通用"
        case .droplet:
            return "水滴悬浮球"
        case .panel:
            return "展开面板"
        case .statusBar:
            return "状态条"
        case .permissions:
            return "权限与数据"
        }
    }

    /// 对应的系统 SF Symbol 图标名
    public var symbolName: String {
        switch self {
        case .general:
            return "gearshape.fill"
        case .droplet:
            return "drop.fill"
        case .panel:
            return "rectangle.stack.fill"
        case .statusBar:
            return "rectangle.topthird.inset.filled"
        case .permissions:
            return "checkmark.shield.fill"
        }
    }
}

/// 设置窗口上次停留栏目的持久化仓库（遵循 Apple HIG 状态记忆原则）
public final class SettingsNavigationStore: Sendable {
    public static let defaultStorageKey = "agypulse.settings.lastSection.v1"

    /// UserDefaults 本身支持跨线程安全访问，允许测试注入独立 suite
    nonisolated(unsafe) private let userDefaults: UserDefaults
    public let storageKey: String

    public init(
        userDefaults: UserDefaults = .standard,
        storageKey: String = SettingsNavigationStore.defaultStorageKey
    ) {
        self.userDefaults = userDefaults
        self.storageKey = storageKey
    }

    /// 读取上次停留的设置栏目；未配置或无效值时默认进入「水滴悬浮球」
    public func load() -> SettingsNavigationSection {
        guard let raw = userDefaults.string(forKey: storageKey),
              let section = SettingsNavigationSection(rawValue: raw) else {
            return .droplet
        }
        return section
    }

    /// 持久化保存当前选中的设置栏目
    public func save(_ section: SettingsNavigationSection) {
        userDefaults.set(section.rawValue, forKey: storageKey)
    }
}
