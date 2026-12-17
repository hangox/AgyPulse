import Foundation

/// 窗口大宠物的「全局默认 + 按宿主可选独立覆写」组合偏好模型
public struct CornerPetScopedPreferences: Codable, Equatable, Sendable {
    public var globalDefault: CornerPetPreferences
    public var overridesByHost: [ComposerHostProfile: CornerPetPreferences]

    public static let defaultScoped = CornerPetScopedPreferences(
        globalDefault: .defaultPreferences,
        overridesByHost: [:]
    )

    public init(
        globalDefault: CornerPetPreferences = .defaultPreferences,
        overridesByHost: [ComposerHostProfile: CornerPetPreferences] = [:]
    ) {
        self.globalDefault = globalDefault
        self.overridesByHost = overridesByHost
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.globalDefault = try container.decodeIfPresent(CornerPetPreferences.self, forKey: .globalDefault)
            ?? .defaultPreferences
        self.overridesByHost = try container.decodeIfPresent(
            [ComposerHostProfile: CornerPetPreferences].self,
            forKey: .overridesByHost
        ) ?? [:]
    }

    /// 解析指定宿主的最终有效配置（有独立覆写用独立配置，否则继承全局默认）
    public func resolved(for host: ComposerHostProfile) -> CornerPetPreferences {
        overridesByHost[host] ?? globalDefault
    }

    /// 解析指定作用域在设置页中展示和编辑的配置
    public func resolved(for scope: HostPreferenceScope) -> CornerPetPreferences {
        switch scope {
        case .globalDefault:
            return globalDefault
        case .host(let host):
            return resolved(for: host)
        }
    }

    /// 指定宿主是否已开启独立配置
    public func hasCustomOverride(for host: ComposerHostProfile) -> Bool {
        overridesByHost[host] != nil
    }

    /// 所有已开启独立配置的宿主集合
    public var customOverrideHosts: Set<ComposerHostProfile> {
        Set(overridesByHost.keys)
    }

    /// 是否至少在一个宿主上启用了窗口大宠物
    public var isEnabledForAnyHost: Bool {
        ComposerHostProfile.allCases.contains { resolved(for: $0).isEnabled }
    }

    /// 为指定宿主开启独立配置（以当前全局默认为克隆起点）
    public mutating func enableOverride(for host: ComposerHostProfile) {
        guard overridesByHost[host] == nil else { return }
        overridesByHost[host] = globalDefault
    }

    /// 清除指定宿主的独立配置，恢复跟随全局默认
    public mutating func clearOverride(for host: ComposerHostProfile) {
        overridesByHost.removeValue(forKey: host)
    }

    /// 在指定作用域内原地修改偏好；若在具体宿主 Tab 下改动，尚未独立时自动克隆全局配置分叉
    public mutating func update(
        for scope: HostPreferenceScope,
        _ mutate: (inout CornerPetPreferences) -> Void
    ) {
        switch scope {
        case .globalDefault:
            mutate(&globalDefault)
        case .host(let host):
            var next = overridesByHost[host] ?? globalDefault
            mutate(&next)
            overridesByHost[host] = next
        }
    }

    /// 窗口内交互（右键菜单/拖拽）修改：已独立则仅更新该宿主，否则更新全局默认
    public mutating func updateInteractiveHost(
        _ host: ComposerHostProfile,
        _ mutate: (inout CornerPetPreferences) -> Void
    ) {
        if var override = overridesByHost[host] {
            mutate(&override)
            overridesByHost[host] = override
        } else {
            mutate(&globalDefault)
        }
    }

    /// 同时清洗全局与各宿主覆写中已失效/被删除的宠物皮肤 ID
    @discardableResult
    public mutating func replaceRetiredOrInvalidPets(
        validIDs: Set<String>,
        fallback: CornerPetKind = .goldenCat
    ) -> Bool {
        var didChange = false
        if !validIDs.contains(globalDefault.selectedPet.rawValue) {
            globalDefault.selectedPet = fallback
            didChange = true
        }
        for host in Array(overridesByHost.keys) {
            if var prefs = overridesByHost[host], !validIDs.contains(prefs.selectedPet.rawValue) {
                prefs.selectedPet = fallback
                overridesByHost[host] = prefs
                didChange = true
            }
        }
        return didChange
    }
}

/// CornerPetPreferencesStore 的按宿主独立配置存储扩展（保持原有 `cornerPet.*` 键 100% 向后兼容）
public extension CornerPetPreferencesStore {
    static let overridesByHostKey = "\(keyPrefix)overridesByHost.v1"

    /// 读取全局配置与各宿主覆写映射
    func loadScoped() -> CornerPetScopedPreferences {
        let global = load()
        let key = storageKey("overridesByHost.v1")
        guard let data = userDefaults.data(forKey: key),
              var decoded = try? JSONDecoder().decode(
                  [ComposerHostProfile: CornerPetPreferences].self,
                  from: data
              ) else {
            return CornerPetScopedPreferences(globalDefault: global, overridesByHost: [:])
        }
        let retiredIDs: Set<String> = ["corgi-dog", "corgi-tricolor-geek"]
        for (host, prefs) in decoded where retiredIDs.contains(prefs.selectedPet.rawValue) {
            var sanitized = prefs
            sanitized.selectedPet = .goldenCat
            decoded[host] = sanitized
        }
        return CornerPetScopedPreferences(globalDefault: global, overridesByHost: decoded)
    }

    /// 持久化保存全局配置与宿主覆写映射
    func saveScoped(_ scoped: CornerPetScopedPreferences) {
        save(scoped.globalDefault)
        let key = storageKey("overridesByHost.v1")
        if scoped.overridesByHost.isEmpty {
            userDefaults.removeObject(forKey: key)
            return
        }
        if let data = try? JSONEncoder().encode(scoped.overridesByHost) {
            userDefaults.set(data, forKey: key)
        }
    }

    /// 重置全部全局与宿主独立配置
    @discardableResult
    func resetScopedToDefault() -> CornerPetScopedPreferences {
        let fallback = resetToDefault()
        userDefaults.removeObject(forKey: storageKey("overridesByHost.v1"))
        return CornerPetScopedPreferences(globalDefault: fallback, overridesByHost: [:])
    }
}
