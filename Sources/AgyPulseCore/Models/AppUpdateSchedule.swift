import Foundation

/// Sparkle 2 与 AgyPulse 更新偏好在 UserDefaults / Info.plist 中的标准键名
public enum SparkleUserDefaultsKeys {
    public static let automaticallyChecks = "SUEnableAutomaticChecks"
    public static let automaticallyDownloads = "SUAutomaticallyUpdate"
    public static let scheduledCheckInterval = "SUScheduledCheckInterval"
    public static let lastCheckTime = "SULastCheckTime"
    /// 仅用于读取 Info.plist 是否允许开启自动下载更新
    public static let allowsAutomaticUpdates = "SUAllowsAutomaticUpdates"
    /// 是否在每次应用冷启动（完成引导 20 秒后）附加触发一次后台静默检查
    public static let checkOnEveryLaunch = "com.hangox.AgyPulse.updateCheckOnEveryLaunch"
    /// 用户点击「×」暂不提示的内嵌更新版本号键（格式 `<shortVersion>#<buildNumber>`）
    public static let dismissedInlineUpdateVersion = "com.hangox.AgyPulse.dismissedInlineUpdateVersion"
}

/// 可选的软件自动检查更新频率档位
public enum AppUpdateCheckFrequency: String, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
    case everyLaunch
    case everySixHours
    case daily
    case weekly

    public var id: String {
        rawValue
    }

    /// 设置页下拉菜单展示的本地化标题
    public var displayTitle: String {
        switch self {
        case .everyLaunch:
            return L10n.tr("每次启动", en: "Every Launch")
        case .everySixHours:
            return L10n.tr("每 6 小时", en: "Every 6 Hours")
        case .daily:
            return L10n.tr("每天", en: "Daily")
        case .weekly:
            return L10n.tr("每周", en: "Weekly")
        }
    }

    /// 同步写入 Sparkle `updateCheckInterval` 的周期秒数（每次启动档位在长期常驻期间按天兜底）
    public var sparkleCheckIntervalSeconds: TimeInterval {
        switch self {
        case .everyLaunch, .daily:
            return 86_400
        case .everySixHours:
            return 21_600
        case .weekly:
            return 604_800
        }
    }

    /// 是否需要在冷启动调度器就绪时执行一次启动后台检查
    public var checksOnEveryLaunch: Bool {
        self == .everyLaunch
    }

    /// 根据启动检查标志与 Sparkle 间隔秒数反推出当前频率档位（兼容历史/外部自定义值）
    public static func resolve(checkOnEveryLaunch: Bool, intervalSeconds: TimeInterval) -> AppUpdateCheckFrequency {
        if checkOnEveryLaunch {
            return .everyLaunch
        }
        guard intervalSeconds.isFinite, intervalSeconds > 0 else {
            return .daily
        }
        if intervalSeconds <= 43_200 {
            return .everySixHours
        }
        if intervalSeconds <= 259_200 {
            return .daily
        }
        return .weekly
    }
}

/// 冷启动前 20 秒内从 UserDefaults 与 Info.plist 预读得到的更新偏好快照
public struct AppUpdatePreferencesSnapshot: Equatable, Sendable {
    public let automaticallyChecksForUpdates: Bool
    public let automaticallyDownloadsUpdates: Bool
    public let checkFrequency: AppUpdateCheckFrequency
    public let lastCheckedAt: Date?

    public init(
        automaticallyChecksForUpdates: Bool,
        automaticallyDownloadsUpdates: Bool,
        checkFrequency: AppUpdateCheckFrequency,
        lastCheckedAt: Date?
    ) {
        self.automaticallyChecksForUpdates = automaticallyChecksForUpdates
        self.automaticallyDownloadsUpdates = automaticallyDownloadsUpdates
        self.checkFrequency = checkFrequency
        self.lastCheckedAt = lastCheckedAt
    }
}

/// 纯逻辑更新偏好预读与启动后台检查守卫（遵循 Sparkle `UserDefaults -> Info.plist -> 默认值` 优先级）
public enum AppUpdatePreferencesReader {
    /// 预读当前配置与上次检查时间，消除冷启动前 20 秒内 Sparkle 尚未初始化时的设置页空白期
    public static func readPreloadedSnapshot(
        userDefaults: UserDefaults = .standard,
        infoDictionary: [String: Any]? = nil
    ) -> AppUpdatePreferencesSnapshot {
        let automaticallyChecks = readBoolSetting(
            key: SparkleUserDefaultsKeys.automaticallyChecks,
            userDefaults: userDefaults,
            infoDictionary: infoDictionary
        ) ?? true
        let allowsAutoDownload = boolValue(infoDictionary?[SparkleUserDefaultsKeys.allowsAutomaticUpdates]) ?? true
        let rawAutoDownload = readBoolSetting(
            key: SparkleUserDefaultsKeys.automaticallyDownloads,
            userDefaults: userDefaults,
            infoDictionary: infoDictionary
        ) ?? true
        let automaticallyDownloads = (automaticallyChecks && allowsAutoDownload) ? rawAutoDownload : false

        let intervalSeconds = intervalValue(userDefaults.object(forKey: SparkleUserDefaultsKeys.scheduledCheckInterval))
            ?? intervalValue(infoDictionary?[SparkleUserDefaultsKeys.scheduledCheckInterval])
            ?? AppUpdatePolicyEvaluator.defaultCheckIntervalSeconds
        let checkOnEveryLaunch = resolvedCheckOnEveryLaunch(
            userDefaults: userDefaults,
            infoDictionary: infoDictionary
        )
        let checkFrequency = AppUpdateCheckFrequency.resolve(
            checkOnEveryLaunch: checkOnEveryLaunch,
            intervalSeconds: intervalSeconds
        )
        let lastCheckedAt = userDefaults.object(forKey: SparkleUserDefaultsKeys.lastCheckTime) as? Date

        return AppUpdatePreferencesSnapshot(
            automaticallyChecksForUpdates: automaticallyChecks,
            automaticallyDownloadsUpdates: automaticallyDownloads,
            checkFrequency: checkFrequency,
            lastCheckedAt: lastCheckedAt
        )
    }

    /// 判定当前是否启用「每次启动附加检查 + 每天兜底」（尊重已手动设置过频率或周期的用户）
    public static func resolvedCheckOnEveryLaunch(
        userDefaults: UserDefaults = .standard,
        infoDictionary: [String: Any]? = nil
    ) -> Bool {
        if let explicit = boolValue(userDefaults.object(forKey: SparkleUserDefaultsKeys.checkOnEveryLaunch)) {
            return explicit
        }
        if intervalValue(userDefaults.object(forKey: SparkleUserDefaultsKeys.scheduledCheckInterval)) != nil {
            return false
        }
        if let infoInterval = intervalValue(infoDictionary?[SparkleUserDefaultsKeys.scheduledCheckInterval]),
           abs(infoInterval - AppUpdatePolicyEvaluator.defaultCheckIntervalSeconds) > 0.5 {
            return false
        }
        return true
    }

    private static func readBoolSetting(
        key: String,
        userDefaults: UserDefaults,
        infoDictionary: [String: Any]?
    ) -> Bool? {
        boolValue(userDefaults.object(forKey: key)) ?? boolValue(infoDictionary?[key])
    }

    /// 判定在启动 Sparkle 调度器时是否需要附加触发一次静默后台检查
    public static func shouldTriggerLaunchBackgroundCheck(
        isUpdateSupported: Bool,
        isOnboardingCompleted: Bool,
        automaticallyChecksForUpdates: Bool,
        checkFrequency: AppUpdateCheckFrequency,
        triggerLaunchCheckIfNeeded: Bool
    ) -> Bool {
        isUpdateSupported
            && isOnboardingCompleted
            && automaticallyChecksForUpdates
            && checkFrequency.checksOnEveryLaunch
            && triggerLaunchCheckIfNeeded
    }

    private static func boolValue(_ rawValue: Any?) -> Bool? {
        if let value = rawValue as? Bool {
            return value
        }
        if let number = rawValue as? NSNumber {
            return number.boolValue
        }
        if let text = rawValue as? String {
            switch text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "1", "true", "yes":
                return true
            case "0", "false", "no":
                return false
            default:
                return nil
            }
        }
        return nil
    }

    private static func intervalValue(_ rawValue: Any?) -> TimeInterval? {
        if let value = rawValue as? TimeInterval {
            return value
        }
        if let value = rawValue as? Int {
            return TimeInterval(value)
        }
        if let number = rawValue as? NSNumber {
            return number.doubleValue
        }
        if let text = rawValue as? String {
            return TimeInterval(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }
}
