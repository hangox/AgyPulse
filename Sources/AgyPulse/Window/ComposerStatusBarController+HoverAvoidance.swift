import AgyPulseCore
import AppKit
import Foundation

/// 输入框悬停气泡避让调度状态（独立结构体保持控制器存储属性紧凑）
struct ComposerHoverAvoidanceState {
    var isPointerInHotZone = false
    var lastHoverProbeUptime: TimeInterval = 0
    var recheckDeadline: TimeInterval = 0
    var needsSecondCheck = false
    var recheckTask: Task<Void, Never>?
}

/// ComposerStatusBarController 指针热区悬停探测、防误触及快速恢复扩展
extension ComposerStatusBarController {
    private static let leaveHotZoneThrottleSec: TimeInterval = 0.10
    private static let hoverFirstRecheckDelayNs: UInt64 = 220_000_000
    private static let hoverSecondRecheckDelayNs: UInt64 = 300_000_000
    private static let leaveRecoveryRecheckDelayNs: UInt64 = 240_000_000

    func handleMouseMoved(at screenPoint: CGPoint) {
        syncMousePassthrough(at: screenPoint)
        guard isEnabled,
              !isManuallyHidden,
              lastTrackedState.shouldShowOverlay,
              lastTrackedState.isAccessibilityTrusted,
              !isHostWindowTransitioning else {
            return
        }
        guard lastTrackedState.isAntigravityActive || lastTrackedState.hostFrameCocoa?.contains(screenPoint) == true else {
            return
        }
        if !isHiddenByPopup && containsInteractiveScreenPoint(screenPoint) {
            hoverAvoidanceState.isPointerInHotZone = false
            cancelHoverAvoidanceRecheck()
            return
        }

        let inHotZone = isPointInsideHoverAvoidanceHotZone(screenPoint)
        if inHotZone {
            handlePointerInsideHotZone()
        } else if hoverAvoidanceState.isPointerInHotZone || isHiddenByPopup {
            handlePointerOutsideHotZone()
        }
    }

    func currentPointerProbeContext() -> (pointerQuartz: CGPoint?, isPointerOnStatusBar: Bool) {
        let mouseCocoa = NSEvent.mouseLocation
        guard isPointInsideHoverAvoidanceHotZone(mouseCocoa) else {
            return (nil, false)
        }
        let pointerQuartz = ScreenCoordinateConverter.cocoaToQuartz(
            point: mouseCocoa,
            primaryScreenHeight: WindowGeometryProbe.primaryScreenHeight()
        )
        let isOnBar = containsInteractiveScreenPoint(mouseCocoa)
        return (pointerQuartz, isOnBar)
    }

    func cancelHoverAvoidanceRecheck() {
        hoverAvoidanceState.recheckTask?.cancel()
        hoverAvoidanceState.recheckTask = nil
    }

    func resetHoverAvoidanceState() {
        cancelHoverAvoidanceRecheck()
        hoverAvoidanceState.isPointerInHotZone = false
        hoverAvoidanceState.lastHoverProbeUptime = 0
    }
}

private extension ComposerStatusBarController {
    func isPointInsideHoverAvoidanceHotZone(_ screenPoint: CGPoint) -> Bool {
        let anchorFrame = lastComposerFrameCocoa ?? currentBarScreenFrameCocoa
        guard let anchorFrame else { return false }
        let hotZone = ComposerPopupOverlapGeometry.hoverAvoidanceHotZoneCocoa(
            composerFrameCocoa: anchorFrame,
            barScreenFrameCocoa: lastComposerFrameCocoa != nil ? currentBarScreenFrameCocoa : nil
        )
        return hotZone.contains(screenPoint)
    }

    func handlePointerInsideHotZone() {
        // 移动期间只续期停留检查。进入时保留首查，弹窗已经遮挡时仍按恢复节奏检查。
        let entered = !hoverAvoidanceState.isPointerInHotZone
        if entered { cancelHoverAvoidanceRecheck() }
        hoverAvoidanceState.isPointerInHotZone = true
        let now = ProcessInfo.processInfo.systemUptime
        if entered || (isHiddenByPopup && now - hoverAvoidanceState.lastHoverProbeUptime >= 0.3) {
            hoverAvoidanceState.lastHoverProbeUptime = now
            pendingForcePopupCheck = true
            scheduleCoalescedReprobe(forceRebind: false)
        }
        scheduleHoverRecheck(after: Self.hoverFirstRecheckDelayNs)
    }

    func handlePointerOutsideHotZone() {
        if hoverAvoidanceState.isPointerInHotZone { cancelHoverAvoidanceRecheck() }
        hoverAvoidanceState.isPointerInHotZone = false
        let now = ProcessInfo.processInfo.systemUptime
        if (now - hoverAvoidanceState.lastHoverProbeUptime) >= Self.leaveHotZoneThrottleSec {
            hoverAvoidanceState.lastHoverProbeUptime = now
            pendingForcePopupCheck = true
            scheduleCoalescedReprobe(forceRebind: false)
        }
        scheduleHoverRecheck(after: Self.leaveRecoveryRecheckDelayNs)
    }

    /// 连续移动只更新截止时间，避免为每个鼠标事件创建并取消休眠任务。
    func scheduleHoverRecheck(after delayNs: UInt64) {
        hoverAvoidanceState.needsSecondCheck = delayNs == Self.hoverFirstRecheckDelayNs
        hoverAvoidanceState.recheckDeadline = ProcessInfo.processInfo.systemUptime + Double(delayNs) / 1e9
        guard hoverAvoidanceState.recheckTask == nil else { return }
        hoverAvoidanceState.recheckTask = Task { @MainActor [weak self] in
            while let deadline = self?.hoverAvoidanceState.recheckDeadline {
                let remaining = deadline - ProcessInfo.processInfo.systemUptime
                if remaining <= 0 { break }
                try? await Task.sleep(for: .seconds(remaining))
                guard !Task.isCancelled else { return }
            }
            guard !Task.isCancelled, let self else { return }
            self.hoverAvoidanceState.recheckTask = nil
            guard !self.isHostWindowTransitioning else { return }
            if self.hoverAvoidanceState.isPointerInHotZone {
                self.triggerHoverPopupCheckNow()
                if !self.isHiddenByPopup && self.hoverAvoidanceState.needsSecondCheck {
                    self.scheduleHoverRecheck(after: Self.hoverSecondRecheckDelayNs)
                }
            } else if self.isHiddenByPopup {
                self.triggerHoverPopupCheckNow()
            }
        }
    }

    func triggerHoverPopupCheckNow() {
        guard isEnabled, !isManuallyHidden, lastTrackedState.shouldShowOverlay else { return }
        hoverAvoidanceState.lastHoverProbeUptime = ProcessInfo.processInfo.systemUptime
        requestPopupCheck(.hover)
        refreshComposerPlacement(forceRebind: false)
    }
}
