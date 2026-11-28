import Foundation

/// 相对停靠锚点持久化仓库（仅存储角落枚举与相对偏移 dx/dy，严禁存储屏幕绝对坐标）
public final class DockAnchorStore: Sendable {
    public static let defaultStorageKey = "com.agypulse.dockAnchorPosition"

    /// UserDefaults 本身具备跨线程读写安全性，允许注入测试专属 suite
    nonisolated(unsafe) private let userDefaults: UserDefaults
    public let storageKey: String

    public init(
        userDefaults: UserDefaults = .standard,
        storageKey: String = DockAnchorStore.defaultStorageKey
    ) {
        self.userDefaults = userDefaults
        self.storageKey = storageKey
    }

    /// 读取持久化的停靠位置；若尚未保存或数据损坏则返回默认右下角 (20, 20)
    public func load() -> DockAnchorPosition {
        guard let data = userDefaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(DockAnchorPosition.self, from: data) else {
            return .defaultPosition
        }
        return decoded
    }

    /// 保存拖拽更新后的相对停靠位置
    public func save(_ position: DockAnchorPosition) {
        guard let data = try? JSONEncoder().encode(position) else { return }
        userDefaults.set(data, forKey: storageKey)
    }

    /// 一键恢复默认右下角 (20, 20) 并同步更新持久化记录
    @discardableResult
    public func resetToDefault() -> DockAnchorPosition {
        let fallback = DockAnchorPosition.defaultPosition
        save(fallback)
        return fallback
    }
}
