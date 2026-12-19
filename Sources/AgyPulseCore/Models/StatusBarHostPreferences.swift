import Foundation

/// 可按宿主独立覆写的状态条与屋顶萌宠配置子集
public struct StatusBarHostPreferences: Codable, Equatable, Sendable {
    public var showComposerStatusBar: Bool
    public var swapComposerAndStatusBarDrop: Bool
    public var showQuotaDecimals: Bool
    public var statusBarScale: Double
    public var statusBarMotionStyle: ComposerStatusBarMotionStyle
    public var lastEnabledStatusBarMotionStyle: ComposerStatusBarMotionStyle
    public var statusBarPetCompanion: ComposerStatusBarPetCompanion
    public var lastEnabledStatusBarPetCompanion: ComposerStatusBarPetCompanion
    public var statusBarPetRenderStyle: ComposerStatusBarPetRenderStyle
    public var selectedCustomPetId: String?
    public var lastSelectedCustomPetId: String?
    public var statusBarPetCelebrationStyle: ComposerStatusBarPetCelebrationStyle
    public var statusBarPetScale: Double
    public var aobaiSleighPullMode: AobaiSleighPullMode
    public var statusBarPetSwarmEnabled: Bool
    public var contrastMode: DropletContrastMode
    public var glassIntensity: LiquidGlassIntensity

    public init(fromGlobal global: DropletDisplayPreferences) {
        self.showComposerStatusBar = global.showComposerStatusBar
        self.swapComposerAndStatusBarDrop = global.swapComposerAndStatusBarDrop
        self.showQuotaDecimals = global.showQuotaDecimals
        self.statusBarScale = DropletDisplayPreferences.clampStatusBarScale(global.statusBarScale)
        self.statusBarMotionStyle = global.statusBarMotionStyle
        self.lastEnabledStatusBarMotionStyle = global.lastEnabledStatusBarMotionStyle.isEnabled
            ? global.lastEnabledStatusBarMotionStyle
            : .defaultStyle
        self.statusBarPetCompanion = global.statusBarPetCompanion
        self.lastEnabledStatusBarPetCompanion = global.lastEnabledStatusBarPetCompanion.isEnabled
            ? global.lastEnabledStatusBarPetCompanion
            : .defaultStyle
        self.statusBarPetRenderStyle = global.statusBarPetRenderStyle
        self.selectedCustomPetId = global.selectedCustomPetId
        self.lastSelectedCustomPetId = global.lastSelectedCustomPetId
        self.statusBarPetCelebrationStyle = global.statusBarPetCelebrationStyle
        self.statusBarPetScale = DropletDisplayPreferences.clampStatusBarPetScale(global.statusBarPetScale)
        self.aobaiSleighPullMode = global.aobaiSleighPullMode
        self.statusBarPetSwarmEnabled = global.statusBarPetSwarmEnabled
        self.contrastMode = global.contrastMode
        self.glassIntensity = global.glassIntensity
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let motion = try c.decodeIfPresent(ComposerStatusBarMotionStyle.self, forKey: .statusBarMotionStyle) ?? .defaultStyle
        let rawLastMotion = try c.decodeIfPresent(
            ComposerStatusBarMotionStyle.self,
            forKey: .lastEnabledStatusBarMotionStyle
        )
        let pet = try c.decodeIfPresent(ComposerStatusBarPetCompanion.self, forKey: .statusBarPetCompanion) ?? .defaultStyle
        let rawLastPet = try c.decodeIfPresent(
            ComposerStatusBarPetCompanion.self,
            forKey: .lastEnabledStatusBarPetCompanion
        )
        let rawSel = try c.decodeIfPresent(String.self, forKey: .selectedCustomPetId)
        let rawLastSel = try c.decodeIfPresent(String.self, forKey: .lastSelectedCustomPetId)
        let validSel = rawSel.flatMap { ComposerStatusBarPetPaths.isValidPetId($0) ? $0 : nil }
        let validLastSel = rawLastSel.flatMap { ComposerStatusBarPetPaths.isValidPetId($0) ? $0 : nil } ?? validSel

        self.showComposerStatusBar = try c.decodeIfPresent(Bool.self, forKey: .showComposerStatusBar) ?? true
        self.swapComposerAndStatusBarDrop = try c.decodeIfPresent(Bool.self, forKey: .swapComposerAndStatusBarDrop) ?? false
        self.showQuotaDecimals = try c.decodeIfPresent(Bool.self, forKey: .showQuotaDecimals) ?? true
        self.statusBarScale = DropletDisplayPreferences.clampStatusBarScale(
            try c.decodeIfPresent(Double.self, forKey: .statusBarScale) ?? DropletDisplayPreferences.defaultStatusBarScale
        )
        self.statusBarMotionStyle = motion
        self.lastEnabledStatusBarMotionStyle = (rawLastMotion?.isEnabled == true ? rawLastMotion : nil)
            ?? (motion.isEnabled ? motion : .defaultStyle)
        self.statusBarPetCompanion = pet
        self.lastEnabledStatusBarPetCompanion = (rawLastPet?.isEnabled == true ? rawLastPet : nil)
            ?? (pet.isEnabled ? pet : .defaultStyle)
        self.statusBarPetRenderStyle = try c.decodeIfPresent(
            ComposerStatusBarPetRenderStyle.self,
            forKey: .statusBarPetRenderStyle
        ) ?? .defaultStyle
        self.selectedCustomPetId = validSel
        self.lastSelectedCustomPetId = validLastSel
        self.statusBarPetCelebrationStyle = try c.decodeIfPresent(
            ComposerStatusBarPetCelebrationStyle.self,
            forKey: .statusBarPetCelebrationStyle
        ) ?? .defaultStyle
        self.statusBarPetScale = DropletDisplayPreferences.clampStatusBarPetScale(
            try c.decodeIfPresent(Double.self, forKey: .statusBarPetScale)
                ?? DropletDisplayPreferences.defaultStatusBarPetScale
        )
        self.aobaiSleighPullMode = try c.decodeIfPresent(AobaiSleighPullMode.self, forKey: .aobaiSleighPullMode)
            ?? .defaultMode
        self.statusBarPetSwarmEnabled = try c.decodeIfPresent(Bool.self, forKey: .statusBarPetSwarmEnabled) ?? true
        self.contrastMode = try c.decodeIfPresent(DropletContrastMode.self, forKey: .contrastMode) ?? .auto
        self.glassIntensity = try c.decodeIfPresent(LiquidGlassIntensity.self, forKey: .glassIntensity) ?? .clear
    }

    /// 屋顶萌宠当前是否处于激活可见状态（内置激活或选中了有效自定义宠物）
    public var isPetActive: Bool {
        statusBarPetCompanion.isEnabled || selectedCustomPetId != nil
    }

    /// 将当前宿主配置覆盖写入完整 `DropletDisplayPreferences` 副本（供既有评估器直接消费）
    public func applying(to base: DropletDisplayPreferences) -> DropletDisplayPreferences {
        var copy = base
        writeFields(into: &copy)
        return copy
    }

    /// 将当前子集字段写回全局 `DropletDisplayPreferences`
    public func writeFields(into target: inout DropletDisplayPreferences) {
        target.showComposerStatusBar = showComposerStatusBar
        target.swapComposerAndStatusBarDrop = swapComposerAndStatusBarDrop
        target.showQuotaDecimals = showQuotaDecimals
        target.statusBarScale = DropletDisplayPreferences.clampStatusBarScale(statusBarScale)
        target.statusBarMotionStyle = statusBarMotionStyle
        target.lastEnabledStatusBarMotionStyle = lastEnabledStatusBarMotionStyle
        target.statusBarPetCompanion = statusBarPetCompanion
        target.lastEnabledStatusBarPetCompanion = lastEnabledStatusBarPetCompanion
        target.statusBarPetRenderStyle = statusBarPetRenderStyle
        target.selectedCustomPetId = selectedCustomPetId
        target.lastSelectedCustomPetId = lastSelectedCustomPetId
        target.statusBarPetCelebrationStyle = statusBarPetCelebrationStyle
        target.statusBarPetScale = DropletDisplayPreferences.clampStatusBarPetScale(statusBarPetScale)
        target.aobaiSleighPullMode = aobaiSleighPullMode
        target.statusBarPetSwarmEnabled = statusBarPetSwarmEnabled
        target.contrastMode = contrastMode
        target.glassIntensity = glassIntensity
    }

    /// 清洗失效或已删除的自定义宠物 ID，若当前宠物依赖该 ID 则平滑回退内置宠物
    @discardableResult
    public mutating func reconcileMissingCustomPet(validIds: Set<String>) -> Bool {
        var didChange = false
        if let lastId = lastSelectedCustomPetId, !validIds.contains(lastId) {
            lastSelectedCustomPetId = nil
            didChange = true
        }
        if let selectedId = selectedCustomPetId, !validIds.contains(selectedId) {
            selectedCustomPetId = nil
            if !statusBarPetCompanion.isEnabled {
                statusBarPetCompanion = .defaultStyle
            }
            didChange = true
        }
        return didChange
    }
}

public extension DropletDisplayPreferences {
    /// 已开启状态条/屋顶萌宠独立配置的宿主集合
    var customStatusBarOverrideHosts: Set<ComposerHostProfile> {
        Set(statusBarOverridesByHost.keys)
    }

    /// 指定宿主是否已开启状态条与屋顶萌宠独立配置
    func hasStatusBarOverride(for host: ComposerHostProfile) -> Bool {
        statusBarOverridesByHost[host] != nil
    }

    /// 解析指定宿主最终生效的状态条与屋顶萌宠配置
    func resolvedStatusBarHostPreferences(for host: ComposerHostProfile) -> StatusBarHostPreferences {
        statusBarOverridesByHost[host] ?? StatusBarHostPreferences(fromGlobal: self)
    }

    /// 解析设置页当前选中作用域展示的状态条与屋顶萌宠配置
    func resolvedStatusBarHostPreferences(for scope: HostPreferenceScope) -> StatusBarHostPreferences {
        switch scope {
        case .globalDefault:
            return StatusBarHostPreferences(fromGlobal: self)
        case .host(let host):
            return resolvedStatusBarHostPreferences(for: host)
        }
    }

    /// 生成应用指定宿主独立覆写后的完整 `DropletDisplayPreferences`（用于状态条/抽屉评估引擎）
    func resolvedPreferencesForStatusBar(host: ComposerHostProfile) -> DropletDisplayPreferences {
        resolvedStatusBarHostPreferences(for: host).applying(to: self)
    }

    /// 生成应用指定作用域独立覆写后的完整 `DropletDisplayPreferences`（用于设置页实时预览）
    func resolvedPreferencesForStatusBar(scope: HostPreferenceScope) -> DropletDisplayPreferences {
        switch scope {
        case .globalDefault:
            return self
        case .host(let host):
            return resolvedPreferencesForStatusBar(host: host)
        }
    }

    /// 为指定宿主启用状态条与屋顶萌宠独立配置（以当前全局配置为起点克隆）
    mutating func enableStatusBarOverride(for host: ComposerHostProfile) {
        guard statusBarOverridesByHost[host] == nil else { return }
        statusBarOverridesByHost[host] = StatusBarHostPreferences(fromGlobal: self)
    }

    /// 清除指定宿主的独立配置，恢复跟随全局默认
    mutating func clearStatusBarOverride(for host: ComposerHostProfile) {
        statusBarOverridesByHost.removeValue(forKey: host)
    }

    /// 在指定作用域内原地修改状态条与屋顶萌宠配置（具体宿主未独立时自动克隆全局配置分叉）
    mutating func updateStatusBar(
        for scope: HostPreferenceScope,
        _ mutate: (inout StatusBarHostPreferences) -> Void
    ) {
        switch scope {
        case .globalDefault:
            var slice = StatusBarHostPreferences(fromGlobal: self)
            mutate(&slice)
            slice.writeFields(into: &self)
        case .host(let host):
            var slice = statusBarOverridesByHost[host] ?? StatusBarHostPreferences(fromGlobal: self)
            mutate(&slice)
            statusBarOverridesByHost[host] = slice
        }
    }

    /// 窗口内交互（右键菜单）修改：已独立则仅写该宿主，否则写全局默认
    mutating func updateInteractiveStatusBar(
        for host: ComposerHostProfile,
        _ mutate: (inout StatusBarHostPreferences) -> Void
    ) {
        let scope: HostPreferenceScope = hasStatusBarOverride(for: host) ? .host(host) : .globalDefault
        updateStatusBar(for: scope, mutate)
    }

    /// 删除指定自定义宠物时同步清理全局及全部宿主覆写中的引用
    mutating func reconcileCustomPetDeletion(deletedId: String) {
        if lastSelectedCustomPetId == deletedId {
            lastSelectedCustomPetId = nil
        }
        if selectedCustomPetId == deletedId {
            selectedCustomPetId = nil
            statusBarPetCompanion = .defaultStyle
        }
        for host in Array(statusBarOverridesByHost.keys) {
            guard var slice = statusBarOverridesByHost[host] else { continue }
            var changed = false
            if slice.lastSelectedCustomPetId == deletedId {
                slice.lastSelectedCustomPetId = nil
                changed = true
            }
            if slice.selectedCustomPetId == deletedId {
                slice.selectedCustomPetId = nil
                slice.statusBarPetCompanion = .defaultStyle
                changed = true
            }
            if changed {
                statusBarOverridesByHost[host] = slice
            }
        }
    }

    /// 目录重载时同步清理全局及全部宿主覆写中已失效的自定义宠物引用
    @discardableResult
    mutating func reconcileMissingCustomPets(validIds: Set<String>) -> Bool {
        var didChange = false
        if let lastId = lastSelectedCustomPetId, !validIds.contains(lastId) {
            lastSelectedCustomPetId = nil
            didChange = true
        }
        if let selectedId = selectedCustomPetId, !validIds.contains(selectedId) {
            selectedCustomPetId = nil
            statusBarPetCompanion = .defaultStyle
            didChange = true
        }
        for host in Array(statusBarOverridesByHost.keys) {
            guard var slice = statusBarOverridesByHost[host] else { continue }
            if slice.reconcileMissingCustomPet(validIds: validIds) {
                statusBarOverridesByHost[host] = slice
                didChange = true
            }
        }
        return didChange
    }
}
