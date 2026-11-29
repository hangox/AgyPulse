import AgyPulseCore
import Foundation

/// OverlayViewModel 的应用语言切换与全界面热刷新扩展
public extension OverlayViewModel {
    /// 切换应用界面显示语言（跟随系统 / 简体中文 / English），持久化并立即无重启刷新全部界面
    func setAppLanguage(_ language: AppLanguage) {
        guard dropletPreferences.appLanguage != language else { return }
        dropletPreferences.appLanguage = language
        preferencesStore.save(dropletPreferences)
        applyActiveLanguageRefresh()
    }

    /// 同步语言引擎、递增 SwiftUI 刷新令牌并重算全部依赖语言的派生文案状态
    func applyActiveLanguageRefresh() {
        L10n.setPreferredLanguage(dropletPreferences.appLanguage)
        languageRevision &+= 1
        lastTimelineSyncStats = nil
        if snapshot.conversationId.isEmpty {
            snapshot.conversationTitle = L10n.tr("自动跟随活跃会话", en: "Following active session")
        }
        syncDerivedHudSlices(forceTimelineRebuild: true)
        refreshComposerStatusBarDisplayModel()
        syncTaskHintDisplay()
        onAppLanguageChanged?()
    }
}
