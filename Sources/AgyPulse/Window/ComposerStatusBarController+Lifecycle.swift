import AgyPulseCore
import AppKit
import Foundation

/// ComposerStatusBarController 生命周期清理、AX 位移直检与快捷键过滤扩展（控制单文件行数在 400 行内）
extension ComposerStatusBarController {
    /// 过滤带 Control/Command/Option 修饰符的系统快捷键事件，仅判定修饰位绝不读取键码或字符
    nonisolated static func shouldIgnoreKeyEventForComposerHotTracking(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        return !modifiers.isDisjoint(with: [.control, .command, .option])
    }

    /// 响应宿主窗口滚轮事件，使消息区向上滚动露出 ↓ 回底球时状态条能即时动态裂开
    func handleGlobalScrollWheel() {
        guard isEnabled, !isManuallyHidden, lastTrackedState.shouldShowOverlay, !isHostWindowTransitioning else { return }
        let pointer = NSEvent.mouseLocation
        let inHostFrame = lastTrackedState.hostFrameCocoa?.contains(pointer) == true
        guard lastTrackedState.isAntigravityActive || inHostFrame else { return }

        let now = ProcessInfo.processInfo.systemUptime
        guard (now - lastScrollBoostUptime) >= 0.06 else { return }
        lastScrollBoostUptime = now
        pendingForceFloatingControlCheck = true
        boostHotTracking(duration: 0.7)
        scheduleCoalescedReprobe(forceRebind: false)
    }

    /// 收到宿主 AX 位移或缩放通知时绕过 180ms 缓存直检几何变化，变化则立即触发沉降过渡防闪烁
    func handleHostMoveOrResizeAXNotification() {
        guard let hostWindowID = lastTrackedState.hostWindowID,
              let liveHostFrame = readLiveHostFrameCocoa(windowID: hostWindowID, bypassCache: true) else {
            return
        }
        if let stable = stableHostFrameCocoa, hasSignificantChange(stable, liveHostFrame) {
            stableHostFrameCocoa = liveHostFrame
            beginHostWindowTransition(isMousePressed: Self.isLeftMouseButtonCurrentlyPressed)
            requestHostTrackerSyncAsync()
            return
        }
        boostHotTracking(duration: Self.hotWindowDurationSec)
        scheduleCoalescedReprobe(forceRebind: false)
    }

    func tearDownActiveTrackingAndHide() {
        scalePreviewController.dismiss()
        cancelAllTrackingTasksAndTimers()
        resetTrackingStateOnTearDown()
        resetPresentationToAttachedNormal()
        detachAXObserver()
        removeMonitors()
        geometryProbe.resetCache()
        stopRevealAnimator()
        hidePanelKeepingState()
    }

    func cancelAllTrackingTasksAndTimers() {
        hostSettleTask?.cancel()
        hostSettleTask = nil
        popupRecheckTask?.cancel()
        popupRecheckTask = nil
        floatingControlClearDebounceTask?.cancel()
        floatingControlClearDebounceTask = nil
        cancelHoverAvoidanceRecheck()
        pollTimer?.invalidate()
        pollTimer = nil
    }

    func resetTrackingStateOnTearDown() {
        resetHoverAvoidanceState()
        currentPollCadence = nil
        reprobeQueued = false
        pendingForceRebind = false
        pendingForcePopupCheck = false
        pendingForceFloatingControlCheck = false
        lastLayoutEventReprobeUptime = 0
        lastScrollBoostUptime = 0
        isHostWindowTransitioning = false
        isHiddenByPopup = false
        pendingRevealWithFade = false
        isFadingOutForTransition = false
        stableHostFrameCocoa = nil
        lastComposerFrameCocoa = nil
        reportComposerFrameIfChanged(nil)
        activeFloatingControlFrameCocoa = nil
        updateReportedSplitGap(nil)
        currentLayout = nil
        trackedHostPID = 0
        trackedHostWindowID = nil
    }

    func reportComposerFrameIfChanged(_ nextFrame: CGRect?) {
        switch (lastReportedComposerFrameCocoa, nextFrame) {
        case (nil, nil):
            return
        case let (prev?, next?) where abs(prev.minX - next.minX) <= 1.0
            && abs(prev.maxX - next.maxX) <= 1.0
            && abs(prev.minY - next.minY) <= 1.0
            && abs(prev.maxY - next.maxY) <= 1.0:
            return
        default:
            lastReportedComposerFrameCocoa = nextFrame
            onComposerFrameChanged?(nextFrame)
        }
    }
}
