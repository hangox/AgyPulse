import AgyPulseCore
import Foundation

/// 状态条流光、屋顶萌宠伴侣、开放式自定义宠物目录协调与开关记忆扩展
extension OverlayViewModel {
    /// 全局默认作用域下生效的自定义宠物定义（兼容旧调用点；分宿主渲染请使用 `activeCustomPet(for:)`）
    public var activeCustomPet: CustomPetDefinition? {
        activeCustomPet(for: .globalDefault)
    }

    func startCustomPetCatalogCoordinator() {
        let coordinator = CustomPetCatalogCoordinator()
        coordinator.onCatalogChanged = { [weak self, weak coordinator] in
            guard let self, let coordinator else { return }
            self.customPets = coordinator.pets
            self.customPetIssues = coordinator.issues
            self.customPetCatalogRevision = coordinator.catalogRevision
            self.reconcileSelectedCustomPetIfMissing()
        }
        customPetCoordinator = coordinator
        coordinator.start()
        customPets = coordinator.pets
        customPetIssues = coordinator.issues
        customPetCatalogRevision = coordinator.catalogRevision
        reconcileSelectedCustomPetIfMissing()
    }

    func stopCustomPetCatalogCoordinator() {
        customPetCoordinator?.stop()
        customPetCoordinator = nil
    }

    private func reconcileSelectedCustomPetIfMissing() {
        reconcileCustomPetReferencesForAllScopes()
    }

    /// 切换是否同时在 ChatGPT (Codex) 桌面版输入框正上方显示动态统计状态条
    func setEnableCodexStatusBar(_ enabled: Bool) {
        guard dropletPreferences.enableCodexStatusBar != enabled else { return }
        dropletPreferences.enableCodexStatusBar = enabled
        preferencesStore.save(dropletPreferences)
    }

    /// 调整输入框顶部状态条整体大小缩放倍率并立即生效（可选是否立即写盘）
    func setStatusBarScale(
        _ scale: Double,
        persist: Bool = true,
        for scope: HostPreferenceScope = .globalDefault
    ) {
        let clamped = DropletDisplayPreferences.clampStatusBarScale(scale)
        let changed = abs(resolvedStatusBarPreferences(for: scope).statusBarScale - clamped) > 0.001
        guard changed || persist else { return }
        updateStatusBarSlice(for: scope, persist: persist, syncPool: false) { slice in
            slice.statusBarScale = clamped
        }
    }

    /// 重置输入框顶部状态条整体大小为默认 100%
    func resetStatusBarScale(for scope: HostPreferenceScope = .globalDefault) {
        setStatusBarScale(DropletDisplayPreferences.defaultStatusBarScale, persist: true, for: scope)
    }

    /// 调整屋顶萌宠独立缩放倍率并立即生效（可选是否立即写盘）
    func setStatusBarPetScale(
        _ scale: Double,
        persist: Bool = true,
        for scope: HostPreferenceScope = .globalDefault
    ) {
        let clamped = DropletDisplayPreferences.clampStatusBarPetScale(scale)
        let changed = abs(resolvedStatusBarPreferences(for: scope).statusBarPetScale - clamped) > 0.001
        guard changed || persist else { return }
        updateStatusBarSlice(for: scope, persist: persist, syncPool: false) { slice in
            slice.statusBarPetScale = clamped
        }
    }

    /// 重置屋顶萌宠独立大小为默认 100%
    func resetStatusBarPetScale(for scope: HostPreferenceScope = .globalDefault) {
        setStatusBarPetScale(DropletDisplayPreferences.defaultStatusBarPetScale, persist: true, for: scope)
    }

    /// 显式将当前状态条与萌宠偏好保存至本地存储（供滑块松手时落盘）
    func persistStatusBarPreferences() {
        preferencesStore.save(dropletPreferences)
    }

    /// 切换输入框顶部状态条的运行态光学动画样式并持久化（启用档位同步记忆）
    func setStatusBarMotionStyle(
        _ style: ComposerStatusBarMotionStyle,
        for scope: HostPreferenceScope = .globalDefault
    ) {
        guard resolvedStatusBarPreferences(for: scope).statusBarMotionStyle != style else { return }
        updateStatusBarSlice(for: scope, persist: true, syncPool: false) { slice in
            slice.statusBarMotionStyle = style
            if style.isEnabled {
                slice.lastEnabledStatusBarMotionStyle = style
            }
        }
    }

    /// 独立开关控制状态条流光动画显隐，关闭后再开启自动恢复上次选中的流光档位
    func setStatusBarMotionEnabled(_ enabled: Bool, for scope: HostPreferenceScope = .globalDefault) {
        let current = resolvedStatusBarPreferences(for: scope)
        if enabled {
            guard !current.statusBarMotionStyle.isEnabled else { return }
            let remembered = current.lastEnabledStatusBarMotionStyle
            let target: ComposerStatusBarMotionStyle = remembered.isEnabled ? remembered : .defaultStyle
            updateStatusBarSlice(for: scope, persist: true, syncPool: false) { $0.statusBarMotionStyle = target }
        } else {
            guard current.statusBarMotionStyle.isEnabled else { return }
            updateStatusBarSlice(for: scope, persist: true, syncPool: false) { slice in
                slice.lastEnabledStatusBarMotionStyle = slice.statusBarMotionStyle
                slice.statusBarMotionStyle = .off
            }
        }
    }

    /// 切换内置屋顶萌宠伴侣并清空自定义宠物选中态
    func setStatusBarPetCompanion(
        _ companion: ComposerStatusBarPetCompanion,
        for scope: HostPreferenceScope = .globalDefault
    ) {
        let current = resolvedStatusBarPreferences(for: scope)
        guard current.statusBarPetCompanion != companion || current.selectedCustomPetId != nil else { return }
        updateStatusBarSlice(for: scope, persist: true, syncPool: false) { slice in
            slice.statusBarPetCompanion = companion
            if companion.isEnabled {
                slice.lastEnabledStatusBarPetCompanion = companion
                slice.selectedCustomPetId = nil
                slice.lastSelectedCustomPetId = nil
            }
        }
    }

    /// 选中开放式自定义宠物并激活屋顶宠物开关
    func selectCustomPet(id: String, for scope: HostPreferenceScope = .globalDefault) {
        guard ComposerStatusBarPetPaths.isValidPetId(id),
              let target = customPets.first(where: { $0.id == id }) else {
            return
        }
        let fallbackCompanion: ComposerStatusBarPetCompanion = target.species == .dog ? .husky : .orangeCat
        updateStatusBarSlice(for: scope, persist: true, syncPool: false) { slice in
            slice.statusBarPetCompanion = fallbackCompanion
            slice.lastEnabledStatusBarPetCompanion = fallbackCompanion
            slice.selectedCustomPetId = id
            slice.lastSelectedCustomPetId = id
        }
    }

    /// 独立开关控制屋顶萌宠显隐，关闭后再开启优先恢复记忆的自定义或内置宠物
    func setStatusBarPetEnabled(_ enabled: Bool, for scope: HostPreferenceScope = .globalDefault) {
        let current = resolvedStatusBarPreferences(for: scope)
        if enabled {
            guard !current.statusBarPetCompanion.isEnabled else { return }
            updateStatusBarSlice(for: scope, persist: true, syncPool: false) { slice in
                if let lastCustomId = slice.lastSelectedCustomPetId,
                   let target = self.customPets.first(where: { $0.id == lastCustomId }) {
                    slice.statusBarPetCompanion = target.species == .dog ? .husky : .orangeCat
                    slice.selectedCustomPetId = lastCustomId
                } else {
                    let remembered = slice.lastEnabledStatusBarPetCompanion
                    slice.statusBarPetCompanion = remembered.isEnabled ? remembered : .defaultStyle
                    slice.selectedCustomPetId = nil
                }
            }
        } else {
            guard current.statusBarPetCompanion.isEnabled else { return }
            updateStatusBarSlice(for: scope, persist: true, syncPool: false) { slice in
                if let activeId = slice.selectedCustomPetId {
                    slice.lastSelectedCustomPetId = activeId
                } else {
                    slice.lastEnabledStatusBarPetCompanion = slice.statusBarPetCompanion
                }
                slice.selectedCustomPetId = nil
                slice.statusBarPetCompanion = .off
            }
        }
    }

    /// 切换 Swarm 多宠同屏互动开关并立即持久化
    func setStatusBarPetSwarmEnabled(_ enabled: Bool, for scope: HostPreferenceScope = .globalDefault) {
        guard resolvedStatusBarPreferences(for: scope).statusBarPetSwarmEnabled != enabled else { return }
        updateStatusBarSlice(for: scope, persist: true, syncPool: false) { slice in
            slice.statusBarPetSwarmEnabled = enabled
        }
    }

    /// 切换屋顶萌宠渲染画风（3D Emoji / 原生 Emoji / 暖萌卡通 / 微像素）
    func setStatusBarPetRenderStyle(
        _ style: ComposerStatusBarPetRenderStyle,
        for scope: HostPreferenceScope = .globalDefault
    ) {
        guard resolvedStatusBarPreferences(for: scope).statusBarPetRenderStyle != style else { return }
        updateStatusBarSlice(for: scope, persist: true, syncPool: false) { slice in
            slice.statusBarPetRenderStyle = style
        }
    }

    /// 切换任务完成庆祝动作风格
    func setStatusBarPetCelebrationStyle(
        _ style: ComposerStatusBarPetCelebrationStyle,
        for scope: HostPreferenceScope = .globalDefault
    ) {
        guard resolvedStatusBarPreferences(for: scope).statusBarPetCelebrationStyle != style else { return }
        updateStatusBarSlice(for: scope, persist: true, syncPool: false) { slice in
            slice.statusBarPetCelebrationStyle = style
        }
    }

    /// 实时热切中国鳌拜拉雪橇牵引模式（瑞兽拉车 / 勇士亲拉）并持久化
    func setAobaiSleighPullMode(
        _ mode: AobaiSleighPullMode,
        for scope: HostPreferenceScope = .globalDefault
    ) {
        guard resolvedStatusBarPreferences(for: scope).aobaiSleighPullMode != mode else { return }
        updateStatusBarSlice(for: scope, persist: true, syncPool: false) { slice in
            slice.aobaiSleighPullMode = mode
        }
    }

    func saveCustomPet(
        _ pet: CustomPetDefinition,
        selectImmediately: Bool = true,
        for scope: HostPreferenceScope = .globalDefault
    ) throws {
        try customPetCoordinator?.savePet(pet)
        if let coordinator = customPetCoordinator {
            customPets = coordinator.pets
            customPetIssues = coordinator.issues
            customPetCatalogRevision = coordinator.catalogRevision
        }
        if selectImmediately {
            selectCustomPet(id: pet.id, for: scope)
        }
    }

    func deleteCustomPet(id: String) throws {
        try customPetCoordinator?.deletePet(id: id)
        dropletPreferences.reconcileCustomPetDeletion(deletedId: id)
        preferencesStore.save(dropletPreferences)
        customPetCoordinator?.reloadNow()
        if let coordinator = customPetCoordinator {
            customPets = coordinator.pets
            customPetIssues = coordinator.issues
            customPetCatalogRevision = coordinator.catalogRevision
        }
        syncComposerStatusBarState()
    }

    func openCustomPetsDirectory() {
        customPetCoordinator?.openDirectory()
    }

    func reloadCustomPets() {
        customPetCoordinator?.reloadNow()
    }

    func copyCustomPetAIPrompt() {
        _ = try? CustomPetDirectoryLoader.ensureDirectoryAndGuideIfNeeded()
        copyStringToPasteboard(ComposerStatusBarPetTemplates.copyableAIPrompt(), toastLabel: "Toast · AI Pet Prompt")
    }

    /// 记录一次萌宠鼠标或菜单互动事件，实时同步今日摸头陪伴次数
    func recordPetInteraction(_ event: ComposerStatusBarPetInteractionEvent) {
        guard event.recordsDailyInteraction else { return }
        petDailyStats = event.isTreatEvent ? petStatsStore.recordTreat() : petStatsStore.recordPet()
    }
}
