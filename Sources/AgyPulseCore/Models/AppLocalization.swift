import Foundation

/// 应用界面显示语言选项（持久化于偏好设置，默认跟随系统）
public enum AppLanguage: String, Codable, CaseIterable, Identifiable, Sendable {
    case system
    case zhHans = "zh-Hans"
    case english = "en"

    public var id: String { rawValue }

    /// 面向设置界面的选项标题
    public var displayTitle: String {
        switch self {
        case .system:
            return L10n.tr("跟随系统", en: "Follow System")
        case .zhHans:
            return "简体中文"
        case .english:
            return "English"
        }
    }
}

/// 解析后的实际界面语言（仅区分简体中文与英文）
public enum ResolvedAppLanguage: String, Equatable, Sendable {
    case zhHans = "zh-Hans"
    case english = "en"
}

/// 线程安全的应用内中英双语本地化调度中心（支持设置页热切换与单测作用域隔离）
public enum L10n {
    private final class State: @unchecked Sendable {
        let lock = NSLock()
        var preferredLanguage: AppLanguage = .system
    }

    private static let state = State()

    /// 当前用户选择的语言模式（默认 `.system`）
    public static var preferredLanguage: AppLanguage {
        state.lock.withLock { state.preferredLanguage }
    }

    /// 更新当前生效的语言模式（由 OverlayViewModel 在启动与设置变更时调用）
    public static func setPreferredLanguage(_ language: AppLanguage) {
        state.lock.withLock {
            state.preferredLanguage = language
        }
    }

    /// 根据当前偏好与 macOS 系统首选语言解析实际展示语言
    public static var resolvedLanguage: ResolvedAppLanguage {
        let mode = preferredLanguage
        switch mode {
        case .zhHans:
            return .zhHans
        case .english:
            return .english
        case .system:
            let primary = Locale.preferredLanguages.first?.lowercased() ?? "en"
            return primary.hasPrefix("zh") ? .zhHans : .english
        }
    }

    /// 当前是否处于英文界面
    public static var isEnglish: Bool {
        resolvedLanguage == .english
    }

    /// 按当前解析语言返回简体中文或英文文案
    public static func tr(_ zhHans: String, en: String) -> String {
        isEnglish ? en : zhHans
    }

    /// 临时切换语言执行闭包并在退出时恢复原设置（仅用于单元测试隔离）
    public static func withLanguage<T>(_ language: AppLanguage, _ body: () throws -> T) rethrows -> T {
        let previous = preferredLanguage
        setPreferredLanguage(language)
        defer { setPreferredLanguage(previous) }
        return try body()
    }
}
