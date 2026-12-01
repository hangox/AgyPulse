import AgyPulseCore
import AppKit
import QuartzCore

/// FloatingPanelController 水滴独立显隐开关、按需淡入淡出与状态收敛隐藏扩展
extension FloatingPanelController {
    /// 当前状态下是否应保持水滴/详情面板 NSPanel 可见（水滴关闭时仅在展开详情面板期间临时上屏）
    var shouldPresentPanelForCurrentState: Bool {
        !isManuallyHidden && (isDropletEnabled || stateMachine.isExpanded)
    }

    /// 根据窗口追踪器最新状态同步显隐、层级/Z-Order 贴附、延迟跟随/物理弹簧定位及内核穿透态
    public func applyTrackedWindowState(_ tracked: TrackedWindowState) {
        lastTrackedState = tracked
        latestHostFrame = tracked.hostFrameCocoa
        guard shouldPresentPanelForCurrentState, tracked.shouldShowOverlay, let hostFrame = tracked.hostFrameCocoa else {
            let reason = AgyPulseLog.resolveHideReason(
                isManuallyHidden: isManuallyHidden,
                isDropletEnabled: isDropletEnabled,
                tracked: tracked
            )
            resetTrackingStateAndHidePanel(reason: reason)
            return
        }
        isFadingOutForCollapsedDroplet = false
        syncPanelPresentationMode(
            hostWindowID: tracked.hostWindowID,
            elevationMode: tracked.companionElevationMode
        )
        let forceCommit = commitNextTrackedWindowUpdateImmediately
        commitNextTrackedWindowUpdateImmediately = false
        applyWindowFollowUpdate(hostFrame: hostFrame, forceCommitDeferred: forceCommit)
    }

    /// 供菜单栏或设置页单独切换水滴悬浮球常驻显示开关
    public func setDropletEnabled(_ enabled: Bool, tracked: TrackedWindowState) {
        isDropletEnabled = enabled
        lastTrackedState = tracked
        applyTrackedWindowState(tracked)
    }

    /// 供菜单栏快速手动隐藏或恢复浮窗显示
    public func setManuallyHidden(_ hidden: Bool, tracked: TrackedWindowState) {
        isManuallyHidden = hidden
        applyTrackedWindowState(tracked)
    }

    /// 状态收起后若当前不允许保持面板可见，执行即时隐藏或柔和淡出隐藏
    func hidePanelAfterStateCollapse() {
        if panel.isVisible, !isDropletEnabled, !isManuallyHidden, lastTrackedState.shouldShowOverlay {
            fadeOutAndHideCollapsedPanel(reason: "dropletDisabled")
        } else {
            let reason = AgyPulseLog.resolveHideReason(
                isManuallyHidden: isManuallyHidden,
                isDropletEnabled: isDropletEnabled,
                tracked: lastTrackedState
            )
            resetTrackingStateAndHidePanel(reason: reason)
        }
    }

    /// 水滴关闭模式下从临时展开态收起时，立即穿透并柔和淡出后隐藏 NSPanel
    func fadeOutAndHideCollapsedPanel(reason: String) {
        hoverDelayTask?.cancel()
        hoverExitTask?.cancel()
        followAnimator.stop()
        if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
        isPointerInsideInteractiveZone = false
        syncHoveredResizeZone(pointInPanel: nil, shouldCapture: false)
        syncPointerNearTaskHint(pointInPanel: nil)

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            resetTrackingStateAndHidePanel(reason: reason)
            return
        }

        hostTransitionGeneration &+= 1
        let generation = hostTransitionGeneration
        isFadingOutForCollapsedDroplet = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = AgyMotion.hoverHideDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self,
                      self.hostTransitionGeneration == generation,
                      self.isFadingOutForCollapsedDroplet,
                      !self.shouldPresentPanelForCurrentState else {
                    return
                }
                self.isFadingOutForCollapsedDroplet = false
                self.resetTrackingStateAndHidePanel(reason: reason)
            }
        }
    }

    func handleHoverSignal(_ isHovering: Bool) {
        guard !isMenuTrackingActive, !followAnimator.isAnimating else {
            return
        }
        hoverDelayTask?.cancel()
        hoverExitTask?.cancel()

        if isHovering {
            if stateMachine.isExpanded {
                mutateState { $0.onHoverChanged(true) }
                return
            }
            let delayNs = UInt64(AgyMotion.hoverTriggerDelayMs) * 1_000_000
            hoverDelayTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: delayNs)
                guard !Task.isCancelled, let self else { return }
                self.mutateState { $0.onHoverChanged(true) }
            }
        } else {
            let exitNs = UInt64(AgyMotion.hoverExitGraceMs) * 1_000_000
            hoverExitTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: exitNs)
                guard !Task.isCancelled, let self else { return }
                self.mutateState { $0.onHoverChanged(false) }
            }
        }
    }
}
