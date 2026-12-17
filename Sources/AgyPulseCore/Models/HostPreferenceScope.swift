import Foundation

/// 偏好设置的作用域选择：全部默认（同步应用到所有宿主）或指定单个宿主独立配置
public enum HostPreferenceScope: Hashable, Sendable, Identifiable, CaseIterable {
    case globalDefault
    case host(ComposerHostProfile)

    public static let allCases: [HostPreferenceScope] = [
        .globalDefault,
        .host(.antigravity),
        .host(.codex),
    ]

    public var id: String {
        switch self {
        case .globalDefault:
            return "globalDefault"
        case .host(let profile):
            return "host.\(profile.rawValue)"
        }
    }

    /// 若为具体宿主作用域则返回对应宿主档案；全局默认返回 nil
    public var hostProfile: ComposerHostProfile? {
        switch self {
        case .globalDefault:
            return nil
        case .host(let profile):
            return profile
        }
    }

    /// 本地化显示名称（全部默认 / Antigravity / ChatGPT）
    public var displayTitle: String {
        switch self {
        case .globalDefault:
            return L10n.tr("全部默认", en: "All (Default)")
        case .host(let profile):
            return profile.displayName
        }
    }
}
