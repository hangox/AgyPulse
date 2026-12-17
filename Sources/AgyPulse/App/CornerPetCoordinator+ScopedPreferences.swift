import AgyPulseCore
import Foundation

/// CornerPetCoordinator 的「全局默认 + 按宿主可选独立配置」读写与作用域分发扩展
extension CornerPetCoordinator {
    /// 解析指定宿主当前生效的大宠物配置
    public func resolvedPreferences(for host: ComposerHostProfile) -> CornerPetPreferences {
        scopedPreferences.resolved(for: host)
    }

    /// 解析设置页当前选中作用域展示的大宠物配置
    public func preferences(for scope: HostPreferenceScope) -> CornerPetPreferences {
        scopedPreferences.resolved(for: scope)
    }

    /// 指定宿主是否已开启窗口大宠物独立配置
    public func hasCustomOverride(for host: ComposerHostProfile) -> Bool {
        scopedPreferences.hasCustomOverride(for: host)
    }

    /// 所有已开启独立配置的宿主集合
    public var customOverrideHosts: Set<ComposerHostProfile> {
        scopedPreferences.customOverrideHosts
    }

    /// 为指定宿主启用独立配置（以当前全局默认为克隆起点）
    public func enableCustomOverride(for host: ComposerHostProfile) {
        var next = scopedPreferences
        next.enableOverride(for: host)
        applyScopedPreferences(next, persist: true, forceSyncPool: false)
    }

    /// 清除指定宿主的独立配置并恢复跟随全局默认
    public func clearCustomOverride(for host: ComposerHostProfile) {
        let prevEnabled = scopedPreferences.resolved(for: host).isEnabled
        var next = scopedPreferences
        next.clearOverride(for: host)
        let nextEnabled = next.resolved(for: host).isEnabled
        applyScopedPreferences(next, persist: true, forceSyncPool: prevEnabled != nextEnabled)
    }

    /// 切换大宠物启停开关（支持全局或按宿主单独开关）
    public func setEnabled(_ enabled: Bool, for scope: HostPreferenceScope = .globalDefault) {
        guard preferences(for: scope).isEnabled != enabled else { return }
        mutatePreferences(for: scope, persist: true) { $0.isEnabled = enabled }
    }

    /// 切换选中萌宠形象
    public func setSelectedPet(_ pet: CornerPetKind, for scope: HostPreferenceScope = .globalDefault) {
        guard preferences(for: scope).selectedPet != pet else { return }
        mutatePreferences(for: scope, persist: true) { $0.selectedPet = pet }
    }

    /// 切换预设尺寸档位
    public func setSizePreset(_ preset: CornerPetSizePreset, for scope: HostPreferenceScope = .globalDefault) {
        setScale(preset.scaleFactor, persist: true, for: scope)
    }

    /// 连续调整 2.5D 窗口萌宠大小（拖拽滑块时传 `persist: false` 实现零延迟实时预览，松手后再落盘）
    public func setScale(
        _ scale: Double,
        persist: Bool = true,
        for scope: HostPreferenceScope = .globalDefault
    ) {
        let clamped = CornerPetPreferences.clampScale(scale)
        let nearestPreset = CornerPetSizePreset.nearest(forScale: clamped)
        let current = preferences(for: scope)
        guard abs(current.scale - clamped) > 0.0005 || current.sizePreset != nearestPreset else {
            if persist { preferencesStore.saveScoped(scopedPreferences) }
            return
        }
        mutatePreferences(for: scope, persist: persist) { prefs in
            prefs.scale = clamped
            prefs.sizePreset = nearestPreset
        }
    }

    /// 重置指定作用域下的萌宠大小为 100%
    public func resetScale(for scope: HostPreferenceScope = .globalDefault) {
        setScale(CornerPetPreferences.defaultScale, persist: true, for: scope)
    }

    /// 切换鼠标靠近缩回避让开关
    public func setAvoidWindowCornerControls(_ avoid: Bool, for scope: HostPreferenceScope = .globalDefault) {
        guard preferences(for: scope).avoidWindowCornerControls != avoid else { return }
        mutatePreferences(for: scope, persist: true) { $0.avoidWindowCornerControls = avoid }
    }

    /// 切换眼神追踪开关
    public func setEyeTrackingEnabled(_ enabled: Bool, for scope: HostPreferenceScope = .globalDefault) {
        guard preferences(for: scope).eyeTrackingEnabled != enabled else { return }
        mutatePreferences(for: scope, persist: true) { $0.eyeTrackingEnabled = enabled }
    }

    /// 切换打字互动开关
    public func setTypingReactionEnabled(_ enabled: Bool, for scope: HostPreferenceScope = .globalDefault) {
        guard preferences(for: scope).typingReactionEnabled != enabled else { return }
        mutatePreferences(for: scope, persist: true) { $0.typingReactionEnabled = enabled }
    }

    /// 切换窗口停靠方位
    public func setDockPosition(
        _ dockPosition: CornerPetDockPosition,
        for scope: HostPreferenceScope = .globalDefault
    ) {
        guard preferences(for: scope).dockPosition != dockPosition else { return }
        mutatePreferences(for: scope, persist: true) { $0.dockPosition = dockPosition }
    }

    /// 在指定作用域对应宿主（或当前主宿主）触发摸头反应
    public func patHead(for scope: HostPreferenceScope = .globalDefault) {
        let controller = targetController(for: scope)
        controller?.engine.triggerPetting()
        isSleeping = controller?.engine.isSleeping ?? false
    }

    /// 在指定作用域对应宿主（或当前主宿主）试看完成庆祝
    public func triggerCompletedPatrol(for scope: HostPreferenceScope = .globalDefault) {
        let controller = targetController(for: scope)
        controller?.engine.triggerCompletedPatrol()
        isSleeping = controller?.engine.isSleeping ?? false
    }

    /// 在指定作用域对应宿主（或当前主宿主）切换哄睡/唤醒状态
    public func toggleSleep(for scope: HostPreferenceScope = .globalDefault) {
        let controller = targetController(for: scope)
        controller?.engine.toggleSleep()
        isSleeping = controller?.engine.isSleeping ?? false
    }

    private func targetController(for scope: HostPreferenceScope) -> CornerPetPanelController? {
        if case .host(let host) = scope {
            if let primaryID = hostSources[host]?.trackedWindowState.hostWindowID,
               let controller = panelControllers[primaryID] {
                return controller
            }
            if let matchedID = sourceIdByHostWindowID.first(where: { $0.value == host })?.key,
               let controller = panelControllers[matchedID] {
                return controller
            }
        }
        return activePrimaryController
    }

    private func mutatePreferences(
        for scope: HostPreferenceScope,
        persist: Bool,
        _ mutate: (inout CornerPetPreferences) -> Void
    ) {
        var next = scopedPreferences
        next.update(for: scope, mutate)
        applyScopedPreferences(next, persist: persist, forceSyncPool: false)
    }

    func applyScopedPreferences(
        _ next: CornerPetScopedPreferences,
        persist: Bool,
        forceSyncPool: Bool,
        excludingHostID: Int? = nil
    ) {
        let prevAntigravityEnabled = scopedPreferences.resolved(for: .antigravity).isEnabled
        let prevCodexEnabled = scopedPreferences.resolved(for: .codex).isEnabled
        let nextAntigravityEnabled = next.resolved(for: .antigravity).isEnabled
        let nextCodexEnabled = next.resolved(for: .codex).isEnabled

        scopedPreferences = next
        preferences = next.globalDefault
        if persist {
            preferencesStore.saveScoped(next)
        }
        broadcastScopedPreferencesToPool(excludingHostID: excludingHostID)
        if prevCodexEnabled != nextCodexEnabled {
            CodexCompanionCoordinator.shared.syncFeatureActivationFromViewModel()
        }
        let anyEnabledChanged = (prevAntigravityEnabled != nextAntigravityEnabled) || (prevCodexEnabled != nextCodexEnabled)
        if anyEnabledChanged || forceSyncPool || (next.isEnabledForAnyHost && panelControllers.isEmpty) {
            syncAllFromViewModel()
        }
    }
}
