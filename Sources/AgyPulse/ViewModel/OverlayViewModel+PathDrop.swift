import AgyPulseCore
import Foundation

/// OverlayViewModel 的 Antigravity 输入框与状态条拖放职责互换开关、悬停与确认态桥接扩展
extension OverlayViewModel {
    /// 获取指定宿主窗口状态条当前的路径拖拽悬停或确认反馈状态
    public func statusBarDropHoverState(forHostWindowID hostWindowID: Int?) -> ComposerDropHoverState {
        guard let hostWindowID else { return .inactive }
        return composerStatusBarDropHoverStatesByHost[hostWindowID] ?? .inactive
    }

    /// 切换指定作用域下的 Antigravity 输入框与状态条拖放互换开关并立即持久化
    func setSwapComposerAndStatusBarDrop(
        _ swapped: Bool,
        for scope: HostPreferenceScope = .globalDefault
    ) {
        guard resolvedStatusBarPreferences(for: scope).swapComposerAndStatusBarDrop != swapped else {
            return
        }
        updateStatusBarSlice(for: scope, persist: true, syncPool: false) { slice in
            slice.swapComposerAndStatusBarDrop = swapped
        }
        for controller in composerStatusBarControllers.values {
            controller.resetPathDropState()
        }
        composerStatusBarDropHoverStatesByHost.removeAll()
    }

    /// 绑定拖放互换开关与悬停/确认回调至指定宿主状态条控制器
    func bindStatusBarPathDropCallbacks(
        to controller: ComposerStatusBarController,
        hostWindowID: Int
    ) {
        guard controller.supportsComposerPathDrop else { return }
        controller.isSwapComposerDropProvider = { [weak self] in
            self?.resolvedStatusBarPreferences(for: .antigravity).swapComposerAndStatusBarDrop ?? false
        }
        controller.onToggleSwapComposerDrop = { [weak self] swapped in
            guard let self else { return }
            self.setSwapComposerAndStatusBarDrop(swapped, for: self.interactiveStatusBarScope(for: .antigravity))
        }
        controller.onDropHoverStateChanged = { [weak self] nextState in
            guard let self else { return }
            if nextState == .inactive {
                self.composerStatusBarDropHoverStatesByHost.removeValue(forKey: hostWindowID)
            } else {
                self.composerStatusBarDropHoverStatesByHost[hostWindowID] = nextState
            }
        }
    }

    /// 清理已关闭宿主窗口残留的路径拖拽状态
    func removeStatusBarDropHoverState(forHostWindowID hostWindowID: Int) {
        composerStatusBarDropHoverStatesByHost.removeValue(forKey: hostWindowID)
    }
}
