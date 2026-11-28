import Foundation

/// 3D 水滴显示偏好持久化仓库
public final class DropletPreferencesStore: Sendable {
    public static let defaultStorageKey = "agypulse.droplet.preferences.v1"

    /// UserDefaults 本身支持跨线程安全访问，允许测试注入独立 suite
    nonisolated(unsafe) private let userDefaults: UserDefaults
    public let storageKey: String

    public init(
        userDefaults: UserDefaults = .standard,
        storageKey: String = DropletPreferencesStore.defaultStorageKey
    ) {
        self.userDefaults = userDefaults
        self.storageKey = storageKey
    }

    /// 读取持久化的水滴显示偏好；未配置或损坏时返回默认设置（1.0pt 外环 + 自动反色 + .clear 液态玻璃）
    public func load() -> DropletDisplayPreferences {
        guard let data = userDefaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(DropletDisplayPreferences.self, from: data) else {
            return .defaultPreferences
        }
        return decoded
    }

    /// 保存水滴显示偏好
    public func save(_ preferences: DropletDisplayPreferences) {
        guard let data = try? JSONEncoder().encode(preferences) else { return }
        userDefaults.set(data, forKey: storageKey)
    }

    /// 重置为默认水滴显示偏好并持久化
    @discardableResult
    public func resetToDefault() -> DropletDisplayPreferences {
        let fallback = DropletDisplayPreferences.defaultPreferences
        save(fallback)
        return fallback
    }
}
