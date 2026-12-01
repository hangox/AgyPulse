import AgyPulseCore
import Foundation

/// 状态条流光与屋顶萌宠伴侣偏好开关扩展（支持开关记忆恢复）
extension OverlayViewModel {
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

    /// 切换输入框顶部状态条屋顶萌宠伴侣并同步调整顶部透明跑道高度（启用伴侣同步记忆）
    func setStatusBarPetCompanion(_ companion: ComposerStatusBarPetCompanion) {
        guard dropletPreferences.statusBarPetCompanion != companion else { return }
        dropletPreferences.statusBarPetCompanion = companion
        if companion.isEnabled {
            dropletPreferences.lastEnabledStatusBarPetCompanion = companion
        }
        preferencesStore.save(dropletPreferences)
        syncComposerStatusBarState()
    }

    /// 独立开关控制屋顶萌宠显隐，关闭后再开启自动恢复上次选中的萌宠品种（默认哈士奇）
    func setStatusBarPetEnabled(_ enabled: Bool) {
        let target: ComposerStatusBarPetCompanion
        if enabled {
            guard !dropletPreferences.statusBarPetCompanion.isEnabled else { return }
            let remembered = dropletPreferences.lastEnabledStatusBarPetCompanion
            target = remembered.isEnabled ? remembered : .defaultStyle
        } else {
            guard dropletPreferences.statusBarPetCompanion.isEnabled else { return }
            dropletPreferences.lastEnabledStatusBarPetCompanion = dropletPreferences.statusBarPetCompanion
            target = .off
        }
        dropletPreferences.statusBarPetCompanion = target
        preferencesStore.save(dropletPreferences)
        syncComposerStatusBarState()
    }

    /// 切换屋顶萌宠渲染画风（3D Emoji / 原生 Emoji / 暖萌卡通 / 微像素）
    func setStatusBarPetRenderStyle(_ style: ComposerStatusBarPetRenderStyle) {
        guard dropletPreferences.statusBarPetRenderStyle != style else { return }
        dropletPreferences.statusBarPetRenderStyle = style
        preferencesStore.save(dropletPreferences)
    }

    /// 记录一次萌宠鼠标或菜单互动事件，实时同步今日摸头陪伴次数
    func recordPetInteraction(_ event: ComposerStatusBarPetInteractionEvent) {
        guard event.recordsDailyInteraction else { return }
        petDailyStats = event.isTreatEvent ? petStatsStore.recordTreat() : petStatsStore.recordPet()
    }
}
