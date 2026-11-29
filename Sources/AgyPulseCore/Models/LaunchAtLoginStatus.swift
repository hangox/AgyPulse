import Foundation

/// 开机自启状态枚举（脱离 ServiceManagement UI 副作用，100% 可单测）
public enum LaunchAtLoginState: String, Codable, Equatable, Sendable, CaseIterable {
    /// 已注册并启用开机自启
    case enabled
    /// 未启用开机自启
    case disabled
    /// 已提交注册，需用户在「系统设置 -> 通用 -> 登录项」中批准
    case requiresApproval
    /// 当前以裸二进制（如 swift run）运行而非标准 .app 包，不支持注册登录项
    case unavailableInDevMode
}

/// 开机自启环境校验与状态文案纯函数评估器
public enum LaunchAtLoginEvaluator {
    /// 判断当前运行载体是否为具备合法 Bundle ID 的标准 `.app` 应用包
    public static func isValidAppBundle(
        bundleURL: URL,
        bundleIdentifier: String?
    ) -> Bool {
        guard bundleURL.pathExtension.lowercased() == "app" else {
            return false
        }
        guard let trimmedId = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmedId.isEmpty else {
            return false
        }
        return true
    }

    /// 将 SMAppService.Status 原始枚举整数映射为领域状态（0: notRegistered, 1: enabled, 2: requiresApproval, 3: notFound）
    public static func mapServiceStatusRawValue(
        _ rawStatus: Int,
        isAppBundle: Bool
    ) -> LaunchAtLoginState {
        guard isAppBundle else { return .unavailableInDevMode }
        switch rawStatus {
        case 1:
            return .enabled
        case 2:
            return .requiresApproval
        default:
            return .disabled
        }
    }

    /// 生成菜单栏或右键菜单展示文案
    public static func menuTitle(for state: LaunchAtLoginState) -> String {
        switch state {
        case .enabled:
            return L10n.tr("开机自启（已开启）", en: "Launch at Login (On)")
        case .disabled:
            return L10n.tr("开机自启", en: "Launch at Login")
        case .requiresApproval:
            return L10n.tr("开机自启（待系统设置批准）", en: "Launch at Login (Approval Required)")
        case .unavailableInDevMode:
            return L10n.tr("开机自启（需从 .app 启动）", en: "Launch at Login (Requires .app)")
        }
    }

    /// 生成副标题或错误回退说明文案
    public static func statusDetail(
        for state: LaunchAtLoginState,
        lastNotice: String? = nil
    ) -> String {
        if let lastNotice, !lastNotice.isEmpty {
            return lastNotice
        }
        switch state {
        case .enabled:
            return L10n.tr(
                "登录 macOS 时自动在后台启动 AgyPulse",
                en: "Automatically starts AgyPulse in the background at login"
            )
        case .disabled:
            return L10n.tr("未开启开机自动启动", en: "Launch at login is disabled")
        case .requiresApproval:
            return L10n.tr(
                "请在「系统设置 -> 通用 -> 登录项」中允许 AgyPulse",
                en: "Allow AgyPulse in System Settings -> General -> Login Items"
            )
        case .unavailableInDevMode:
            return L10n.tr(
                "当前为命令行调试模式，打包为 AgyPulse.app 后可启用开机自启",
                en: "Running in CLI debug mode; package as AgyPulse.app to enable Launch at Login"
            )
        }
    }
}
