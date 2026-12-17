import AgyPulseCore
import Foundation

/// OverlayViewModel 的求 Star 切回宿主窗口庆祝彩蛋联动扩展
extension OverlayViewModel {
    /// 当用户点击「去点 Star」后在有效期内切回 Antigravity 前台时，延迟触发一次桌宠星星庆祝彩蛋
    func handleAntigravityFrontSwitchForStarThanks() {
        guard starPromptManager.consumePendingThanksIfEligible(
            switchedToAntigravityFront: true,
            isManuallyHidden: isManuallyHidden
        ) else {
            return
        }
        pendingStarThanksTask?.cancel()
        pendingStarThanksTask = Task { @MainActor [weak self] in
            // 略微缓冲 350ms，等待切换焦点后宿主状态条与角落萌宠面板稳定上屏
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled, let self else { return }
            self.pendingStarThanksTask = nil
            guard self.trackedWindow.isAntigravityActive, !self.isManuallyHidden else { return }

            let antigravityBar = self.resolvedStatusBarPreferences(for: .antigravity)
            let hasStatusBarPet = antigravityBar.showComposerStatusBar
                && (antigravityBar.statusBarPetCompanion.isEnabled || self.activeCustomPet(for: .antigravity) != nil)
            if hasStatusBarPet {
                let thanksBubble = L10n.tr("谢谢支持 ⭐", en: "Thanks! ⭐")
                self.statusBarPetBridge(forHostWindowID: self.trackedWindow.hostWindowID)
                    .dispatch(.starThanksCelebration(bubbleText: thanksBubble))
            }
            if CornerPetCoordinator.shared.resolvedPreferences(for: .antigravity).isEnabled {
                CornerPetCoordinator.shared.triggerStarThanksCelebration()
            }
        }
    }
}
