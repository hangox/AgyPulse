import Foundation

/// 多设备今日消耗同步（iCloud Drive 按设备固定单文件分片）的用户偏好设置
public struct DailyUsageSyncPreferences: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var deviceId: String
    public var deviceDisplayName: String
    public var customSyncDirectoryPath: String?

    public init(
        isEnabled: Bool = false,
        deviceId: String,
        deviceDisplayName: String,
        customSyncDirectoryPath: String? = nil
    ) {
        self.isEnabled = isEnabled
        self.deviceId = deviceId
        self.deviceDisplayName = deviceDisplayName
        self.customSyncDirectoryPath = customSyncDirectoryPath
    }

    /// 默认 iCloud Drive 同步目录：`~/Library/Mobile Documents/com~apple~CloudDocs/AgyPulse/sync/devices`
    public static func defaultICloudSyncDirectoryURL(
        homeDir: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        homeDir
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
            .appendingPathComponent("AgyPulse/sync/devices", isDirectory: true)
    }

    /// 检查当前 Mac 是否已挂载 iCloud Drive 根目录
    public static func isICloudDriveAvailable(
        homeDir: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default
    ) -> Bool {
        let root = homeDir.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        var isDir: ObjCBool = false
        return fileManager.fileExists(atPath: root.path, isDirectory: &isDir) && isDir.boolValue
    }

    /// 解析当前生效的同步文件夹路径（自定义目录优先，否则走 iCloud Drive）
    public func resolvedSyncDirectoryURL(
        homeDir: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        if let custom = customSyncDirectoryPath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        return Self.defaultICloudSyncDirectoryURL(homeDir: homeDir)
    }

    /// 归一化后的设备展示名（空白时回退主机名）
    public var effectiveDeviceDisplayName: String {
        let trimmed = deviceDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? Self.defaultDeviceDisplayName() : trimmed
    }

    public static func defaultDeviceDisplayName() -> String {
        let raw = Host.current().localizedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !raw.isEmpty { return raw }
        let proc = ProcessInfo.processInfo.hostName.replacingOccurrences(of: ".local", with: "")
        return proc.isEmpty ? "Mac" : proc
    }
}

/// 持久化多设备同步偏好与稳定设备 ID 的 UserDefaults 存储
public final class DailyUsageSyncPreferencesStore: @unchecked Sendable {
    private static let enabledKey = "agypulse.dailyUsageSync.enabled"
    private static let deviceIdKey = "agypulse.dailyUsageSync.deviceId"
    private static let deviceNameKey = "agypulse.dailyUsageSync.deviceName"
    private static let customDirKey = "agypulse.dailyUsageSync.customDir"

    private let defaults: UserDefaults
    private let lock = NSLock()

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> DailyUsageSyncPreferences {
        lock.lock()
        defer { lock.unlock() }

        let storedId = defaults.string(forKey: Self.deviceIdKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let deviceId: String
        if storedId.isEmpty {
            let generated = "mac-\(UUID().uuidString.prefix(8).lowercased())"
            defaults.set(generated, forKey: Self.deviceIdKey)
            deviceId = generated
        } else {
            deviceId = storedId
        }

        let storedName = defaults.string(forKey: Self.deviceNameKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let deviceName = storedName.isEmpty ? DailyUsageSyncPreferences.defaultDeviceDisplayName() : storedName
        let customDir = defaults.string(forKey: Self.customDirKey)
        let isEnabled = defaults.bool(forKey: Self.enabledKey)

        return DailyUsageSyncPreferences(
            isEnabled: isEnabled,
            deviceId: deviceId,
            deviceDisplayName: deviceName,
            customSyncDirectoryPath: customDir
        )
    }

    public func save(_ preferences: DailyUsageSyncPreferences) {
        lock.lock()
        defer { lock.unlock() }

        defaults.set(preferences.isEnabled, forKey: Self.enabledKey)
        defaults.set(preferences.deviceId, forKey: Self.deviceIdKey)
        defaults.set(preferences.deviceDisplayName, forKey: Self.deviceNameKey)
        if let custom = preferences.customSyncDirectoryPath, !custom.isEmpty {
            defaults.set(custom, forKey: Self.customDirKey)
        } else {
            defaults.removeObject(forKey: Self.customDirKey)
        }
    }
}
