import AgyPulseCore
import AppKit
import Foundation

/// 输入框悬停气泡避让调度状态（独立结构体保持控制器存储属性紧凑）
struct ComposerHoverAvoidanceState {
    var isPointerInHotZone = false
    var lastHoverProbeUptime: TimeInterval = 0
    var recheckTask: Task<Void, Never>?
}

/// ComposerStatusBarController 指针热区悬停探测、防误触及快速恢复扩展
extension ComposerStatusBarController {
    private static let hotZoneMoveThrottleSec: TimeInterval = 0.15
    private static let leaveHotZoneThrottleSec: TimeInterval = 0.10
    private static let hoverFirstRecheckDelayNs: UInt64 = 220_000_000
    private static let hoverSecondRecheckDelayNs: UInt64 = 300_000_000
    private static let leaveRecoveryRecheckDelayNs: UInt64 = 240_000_000

    func handleMouseMoved(at screenPoint: CGPoint) {
        if !Self.isLeftMouseButtonCurrentlyPressed && pathDropState.isExternalDragActive {
            endExternalDragTrackingIfNeeded()
        }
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
        guard lastTrackedState.isAntigravityActive || lastTrackedState.hostFrameCocoa?.contains(mouseCocoa) == true else {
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
        hoverAvoidanceState.isPointerInHotZone = true
        let now = ProcessInfo.processInfo.systemUptime
        if (now - hoverAvoidanceState.lastHoverProbeUptime) >= Self.hotZoneMoveThrottleSec {
            hoverAvoidanceState.lastHoverProbeUptime = now
            pendingForcePopupCheck = true
            scheduleCoalescedReprobe(forceRebind: false)
        }
        scheduleInsideHotZoneRechecks()
    }

    func handlePointerOutsideHotZone() {
        hoverAvoidanceState.isPointerInHotZone = false
        let now = ProcessInfo.processInfo.systemUptime
        if (now - hoverAvoidanceState.lastHoverProbeUptime) >= Self.leaveHotZoneThrottleSec {
            hoverAvoidanceState.lastHoverProbeUptime = now
            pendingForcePopupCheck = true
            scheduleCoalescedReprobe(forceRebind: false)
        }
        scheduleLeaveRecoveryRecheck()
    }

    func scheduleInsideHotZoneRechecks() {
        hoverAvoidanceState.recheckTask?.cancel()
        hoverAvoidanceState.recheckTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.hoverFirstRecheckDelayNs)
            guard !Task.isCancelled, let self, !self.isHostWindowTransitioning else { return }
            self.triggerHoverPopupCheckNow()
            guard !self.isHiddenByPopup else { return }

            try? await Task.sleep(nanoseconds: Self.hoverSecondRecheckDelayNs)
            guard !Task.isCancelled,
                  !self.isHostWindowTransitioning,
                  self.hoverAvoidanceState.isPointerInHotZone,
                  !self.isHiddenByPopup else {
                return
            }
            self.triggerHoverPopupCheckNow()
        }
    }

    func scheduleLeaveRecoveryRecheck() {
        hoverAvoidanceState.recheckTask?.cancel()
        hoverAvoidanceState.recheckTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.leaveRecoveryRecheckDelayNs)
            guard !Task.isCancelled,
                  let self,
                  !self.isHostWindowTransitioning,
                  self.isHiddenByPopup else {
                return
            }
            self.triggerHoverPopupCheckNow()
        }
    }

    func triggerHoverPopupCheckNow() {
        guard isEnabled, !isManuallyHidden, lastTrackedState.shouldShowOverlay else { return }
        hoverAvoidanceState.lastHoverProbeUptime = ProcessInfo.processInfo.systemUptime
        pendingForcePopupCheck = true
        refreshComposerPlacement(forceRebind: false)
    }
}
