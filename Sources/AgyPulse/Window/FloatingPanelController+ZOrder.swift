import AgyPulseCore
import AppKit

/// FloatingPanelController 动态层级、同层 Z-Order 贴附、遮挡点数探针与点击防压底重排扩展
extension FloatingPanelController {
    /// 同步伴随面板的目标窗口层级与追踪宿主窗口 ID（前台/裸露悬停抬升 normal+1；失焦或遮挡降回 .normal；全局常显为 .floating）
    func syncPanelPresentationMode(hostWindowID: Int?, elevationMode nextMode: CompanionWindowElevationMode) {
        let targetLevel = FloatingCompanionPanel.windowLevel(for: nextMode)
        let modeChanged = panel.level != targetLevel || elevationMode != nextMode
        let hostChanged = trackedHostWindowID != hostWindowID

        elevationMode = nextMode
        trackedHostWindowID = hostWindowID
        if panel.level != targetLevel {
            panel.level = targetLevel
        }
        if panel.isVisible && !isHostWindowTransitioning && (modeChanged || (nextMode == .attachedNormal && hostChanged)) {
            orderPanelForCurrentMode()
        }
    }

    /// 激活快路径抢在跨进程 AX 遍历前同步前置提层，避免切回瞬间被宿主置顶压底
    public func applyPreemptiveElevation(hostWindowID: Int, mode: CompanionWindowElevationMode) {
        guard !isManuallyHidden,
              !isHostWindowTransitioning,
              panel.isVisible,
              trackedHostWindowID == hostWindowID else {
            return
        }
        syncPanelPresentationMode(hostWindowID: hostWindowID, elevationMode: mode)
    }

    /// 按当前模式将面板排序上屏（全局常显或活跃/悬停防压底模式置前，同层附着模式紧贴宿主正上方）
    func orderPanelForCurrentMode() {
        panel.orderForCompanionMode(elevationMode, hostWindowID: trackedHostWindowID)
    }

    /// 当追踪器检测到宿主窗口跑到伴随面板上方（或中间夹杂其他窗口）时立即贴回宿主正上方
    public func reassertOrderAboveHost(windowID: Int) {
        guard !isManuallyHidden,
              !isHostWindowTransitioning,
              elevationMode == .attachedNormal,
              panel.isVisible,
              trackedHostWindowID == windowID,
              windowID > 0 else {
            return
        }
        panel.order(.above, relativeTo: windowID)
    }

    /// 判断给定屏幕坐标点是否已被本应用其他窗口或 Z-Order 中排在宿主前方的外部窗口遮挡
    func isCoveredByFrontWindow(_ screenPoint: CGPoint) -> Bool {
        if isPointInsideOtherOwnWindow(screenPoint) {
            return true
        }
        return isPointOccludedProvider?(screenPoint) ?? false
    }

    /// 全局左键按下时立刻处理悬停预抬升（点外部窗即时降级 / 点宿主维持），同层命中宿主时同步纠偏 Z-Order
    func handleGlobalMouseDownElevationAndZOrder(at screenPoint: CGPoint) {
        onPointerHoverElevationCheck?(screenPoint, NSEvent.pressedMouseButtons, true)
        guard panel.isVisible else {
            return
        }
        onHostInteractionDetected?()
        guard elevationMode == .attachedNormal else {
            return
        }
        let hitWindowID = NSWindow.windowNumber(at: screenPoint, belowWindowWithWindowNumber: 0)
        if let hostID = trackedHostWindowID, hostID > 0, hitWindowID == hostID {
            onHostZOrderCheckRequested?()
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel.isVisible, self.elevationMode == .attachedNormal else {
                return
            }
            self.onHostZOrderCheckRequested?()
        }
    }

    /// 隐藏或脱离宿主追踪时把层级复位回同层正常级别，防止隐藏态残留 `normal + 1`
    func resetPresentationToAttachedNormal() {
        trackedHostWindowID = nil
        elevationMode = .attachedNormal
        if panel.level != .normal {
            panel.level = .normal
        }
    }
}
