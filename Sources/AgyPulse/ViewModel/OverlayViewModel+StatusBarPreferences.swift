import AgyPulseCore
import Foundation

/// 状态条流光、屋顶萌宠伴侣、开放式自定义宠物目录协调与开关记忆扩展
extension OverlayViewModel {
    /// 当前生效的自定义宠物定义（仅在开启宠物且目录中存在匹配 ID 时生效）
    public var activeCustomPet: CustomPetDefinition? {
        guard dropletPreferences.statusBarPetCompanion.isEnabled,
              let selectedId = dropletPreferences.selectedCustomPetId else {
            return nil
        }
        return customPets.first(where: { $0.id == selectedId })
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
        if let selectedId = dropletPreferences.selectedCustomPetId,
           !customPets.contains(where: { $0.id == selectedId }) {
            dropletPreferences.selectedCustomPetId = nil
            preferencesStore.save(dropletPreferences)
        }
    }

    /// 调整输入框顶部状态条整体大小缩放倍率并立即生效（可选是否立即写盘）
    func setStatusBarScale(_ scale: Double, persist: Bool = true) {
        let clamped = DropletDisplayPreferences.clampStatusBarScale(scale)
        let changed = abs(dropletPreferences.statusBarScale - clamped) > 0.001
        if changed {
            dropletPreferences.statusBarScale = clamped
            refreshComposerStatusBarDisplayModel()
        }
        if persist {
            preferencesStore.save(dropletPreferences)
        }
    }

    /// 重置输入框顶部状态条整体大小为默认 100%
    func resetStatusBarScale() {
        setStatusBarScale(DropletDisplayPreferences.defaultStatusBarScale, persist: true)
    }

    /// 调整屋顶萌宠独立缩放倍率并立即生效（可选是否立即写盘）
    func setStatusBarPetScale(_ scale: Double, persist: Bool = true) {
        let clamped = DropletDisplayPreferences.clampStatusBarPetScale(scale)
        let changed = abs(dropletPreferences.statusBarPetScale - clamped) > 0.001
        if changed {
            dropletPreferences.statusBarPetScale = clamped
            refreshComposerStatusBarDisplayModel()
        }
        if persist {
            preferencesStore.save(dropletPreferences)
        }
    }

    /// 重置屋顶萌宠独立大小为默认 100%
    func resetStatusBarPetScale() {
        setStatusBarPetScale(DropletDisplayPreferences.defaultStatusBarPetScale, persist: true)
    }

    /// 显式将当前状态条与萌宠偏好保存至本地存储（供滑块松手时落盘）
    func persistStatusBarPreferences() {
        preferencesStore.save(dropletPreferences)
    }

    /// 切换输入框顶部状态条的运行态光学动画样式并持久化（启用档位同步记忆）
    func setStatusBarMotionStyle(_ style: ComposerStatusBarMotionStyle) {
        guard dropletPreferences.statusBarMotionStyle != style else { return }
        dropletPreferences.statusBarMotionStyle = style
        if style.isEnabled {
            dropletPreferences.lastEnabledStatusBarMotionStyle = style
        }
        preferencesStore.save(dropletPreferences)
    }

    /// 独立开关控制状态条流光动画显隐，关闭后再开启自动恢复上次选中的流光档位
    func setStatusBarMotionEnabled(_ enabled: Bool) {
        let target: ComposerStatusBarMotionStyle
        if enabled {
            guard !dropletPreferences.statusBarMotionStyle.isEnabled else { return }
            let remembered = dropletPreferences.lastEnabledStatusBarMotionStyle
            target = remembered.isEnabled ? remembered : .defaultStyle
        } else {
            guard dropletPreferences.statusBarMotionStyle.isEnabled else { return }
            dropletPreferences.lastEnabledStatusBarMotionStyle = dropletPreferences.statusBarMotionStyle
            target = .off
        }
        dropletPreferences.statusBarMotionStyle = target
        preferencesStore.save(dropletPreferences)
    }

    /// 切换内置屋顶萌宠伴侣并清空自定义宠物选中态
    func setStatusBarPetCompanion(_ companion: ComposerStatusBarPetCompanion) {
        let changed = dropletPreferences.statusBarPetCompanion != companion
            || dropletPreferences.selectedCustomPetId != nil
        guard changed else { return }
        dropletPreferences.statusBarPetCompanion = companion
        if companion.isEnabled {
            dropletPreferences.lastEnabledStatusBarPetCompanion = companion
            dropletPreferences.selectedCustomPetId = nil
            dropletPreferences.lastSelectedCustomPetId = nil
        }
        preferencesStore.save(dropletPreferences)
        syncComposerStatusBarState()
    }

    /// 选中开放式自定义宠物并激活屋顶宠物开关
    func selectCustomPet(id: String) {
        guard ComposerStatusBarPetPaths.isValidPetId(id),
              let target = customPets.first(where: { $0.id == id }) else {
            return
        }
        let fallbackCompanion: ComposerStatusBarPetCompanion = target.species == .dog ? .husky : .orangeCat
        dropletPreferences.statusBarPetCompanion = fallbackCompanion
        dropletPreferences.lastEnabledStatusBarPetCompanion = fallbackCompanion
        dropletPreferences.selectedCustomPetId = id
        dropletPreferences.lastSelectedCustomPetId = id
        preferencesStore.save(dropletPreferences)
        syncComposerStatusBarState()
    }

    /// 独立开关控制屋顶萌宠显隐，关闭后再开启优先恢复记忆的自定义或内置宠物
    func setStatusBarPetEnabled(_ enabled: Bool) {
        if enabled {
            guard !dropletPreferences.statusBarPetCompanion.isEnabled else { return }
            if let lastCustomId = dropletPreferences.lastSelectedCustomPetId,
               let target = customPets.first(where: { $0.id == lastCustomId }) {
                let base: ComposerStatusBarPetCompanion = target.species == .dog ? .husky : .orangeCat
                dropletPreferences.statusBarPetCompanion = base
                dropletPreferences.selectedCustomPetId = lastCustomId
            } else {
                let remembered = dropletPreferences.lastEnabledStatusBarPetCompanion
                dropletPreferences.statusBarPetCompanion = remembered.isEnabled ? remembered : .defaultStyle
                dropletPreferences.selectedCustomPetId = nil
            }
        } else {
            guard dropletPreferences.statusBarPetCompanion.isEnabled else { return }
            if let activeId = dropletPreferences.selectedCustomPetId {
                dropletPreferences.lastSelectedCustomPetId = activeId
            } else {
                dropletPreferences.lastEnabledStatusBarPetCompanion = dropletPreferences.statusBarPetCompanion
            }
            dropletPreferences.selectedCustomPetId = nil
            dropletPreferences.statusBarPetCompanion = .off
        }
        preferencesStore.save(dropletPreferences)
        syncComposerStatusBarState()
    }

    /// 切换 Swarm 多宠同屏互动开关并立即持久化
    func setStatusBarPetSwarmEnabled(_ enabled: Bool) {
        guard dropletPreferences.statusBarPetSwarmEnabled != enabled else { return }
        dropletPreferences.statusBarPetSwarmEnabled = enabled
        preferencesStore.save(dropletPreferences)
        syncComposerStatusBarState()
    }

    /// 切换屋顶萌宠渲染画风（3D Emoji / 原生 Emoji / 暖萌卡通 / 微像素）
    func setStatusBarPetRenderStyle(_ style: ComposerStatusBarPetRenderStyle) {
        guard dropletPreferences.statusBarPetRenderStyle != style else { return }
        dropletPreferences.statusBarPetRenderStyle = style
        preferencesStore.save(dropletPreferences)
    }

    /// 切换全局任务完成庆祝动作风格
    func setStatusBarPetCelebrationStyle(_ style: ComposerStatusBarPetCelebrationStyle) {
        guard dropletPreferences.statusBarPetCelebrationStyle != style else { return }
        dropletPreferences.statusBarPetCelebrationStyle = style
        preferencesStore.save(dropletPreferences)
    }

    /// 实时热切中国鳌拜拉雪橇牵引模式（瑞兽拉车 / 勇士亲拉）并持久化
    func setAobaiSleighPullMode(_ mode: AobaiSleighPullMode) {
        guard dropletPreferences.aobaiSleighPullMode != mode else { return }
        dropletPreferences.aobaiSleighPullMode = mode
        preferencesStore.save(dropletPreferences)
    }

    func saveCustomPet(_ pet: CustomPetDefinition, selectImmediately: Bool = true) throws {
        try customPetCoordinator?.savePet(pet)
        if let coordinator = customPetCoordinator {
            customPets = coordinator.pets
            customPetIssues = coordinator.issues
            customPetCatalogRevision = coordinator.catalogRevision
        }
        if selectImmediately {
            selectCustomPet(id: pet.id)
        }
    }

    func deleteCustomPet(id: String) throws {
        try customPetCoordinator?.deletePet(id: id)
        if dropletPreferences.lastSelectedCustomPetId == id {
            dropletPreferences.lastSelectedCustomPetId = nil
        }
        if dropletPreferences.selectedCustomPetId == id {
            dropletPreferences.selectedCustomPetId = nil
            dropletPreferences.statusBarPetCompanion = .defaultStyle
        }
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
