import Foundation

/// AgyPulseCore 模块元信息与全局命名空间入口
public enum AgyPulseCoreInfo {
    /// 脱离 .app 运行（如单元测试）时的回退语义化版本号
    public static let fallbackVersion = "1.1.1"
    /// 脱离 .app 运行（如单元测试）时的回退单调构建号
    public static let fallbackBuildNumber = "25"
    /// 应用显示名称
    public static let appName = "AgyPulse"
    /// 面向界面展示的本地化应用名称（简体中文为「反反重力条」，英文保持「AgyPulse」）
    public static var localizedDisplayName: String {
        L10n.tr("反反重力条", en: appName)
    }
    /// 开源主仓地址
    public static let repositoryURL = "https://github.com/hangox/AgyPulse"
    /// 问题反馈与功能建议页面地址
    public static let issuesPageURL = "https://github.com/hangox/AgyPulse/issues"
    /// 正式版（Stable）Sparkle Appcast 订阅地址
    public static let stableUpdateFeedURL = "https://github.com/hangox/AgyPulse/releases/latest/download/appcast.xml"
    /// 对外发布说明页面地址
    public static let releasesPageURL = "https://github.com/hangox/AgyPulse/releases"

    /// 当前运行版本描述（单一真源：优先读取主应用包 Info.plist，测试态自动回退）
    public static var currentVersion: AppVersionDescriptor {
        AppVersionDescriptor.fromBundle(
            .main,
            fallbackShortVersion: fallbackVersion,
            fallbackBuildNumber: fallbackBuildNumber
        )
    }

    /// 当前语义化版本号（兼容历史调用点）
    public static var version: String {
        currentVersion.shortVersion
    }

    /// 当前构建号（CFBundleVersion）
    public static var buildNumber: String {
        currentVersion.buildNumber
    }
}
