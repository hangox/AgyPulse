import AgyPulseCore
import Foundation

/// OverlayViewModel 的 Antigravity 状态条路径拖放悬停与确认态桥接扩展
extension OverlayViewModel {
    /// 获取指定宿主窗口状态条当前的路径拖拽悬停或确认反馈状态
    public func statusBarDropHoverState(forHostWindowID hostWindowID: Int?) -> ComposerDropHoverState {
        guard let hostWindowID else { return .inactive }
        return composerStatusBarDropHoverStatesByHost[hostWindowID] ?? .inactive
    }

    func bindStatusBarPathDropCallbacks(
        to controller: ComposerStatusBarController,
        hostWindowID: Int
    ) {
        guard controller.supportsComposerPathDrop else { return }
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
