import AgyPulseCore
import AppKit
import Foundation

/// AntigravityWindowTracker 全屏 Space 滑动切换过渡抑制与宿主重现稳态守卫扩展
extension AntigravityWindowTracker {
    /// 收到系统活跃 Space 切换通知时绕过缓存实测宿主状态，避免已停稳显示的浮窗被迟到落地通知打灭抖动
    func handleActiveSpaceDidChange() {
        guard isRunning else { return }
        cancelOcclusionRead()
        let trusted = permissionManager.isTrusted()
        let frontApp = NSWorkspace.shared.frontmostApplication
        let isFrontAntigravity = frontApp?.bundleIdentifier == targetBundleIdentifier
        let isFrontSelf = frontApp?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        let isSettingsPreviewActive = isSettingsWindowOpen && isFrontSelf

        guard let app = findRunningAntigravityApplication(preferredFrontApp: frontApp) else {
            resetTrackingToNoHost(trusted: trusted)
            return
        }

        let pid = app.processIdentifier
        trackedHostPID = pid
        let onScreenWindows = WindowGeometryProbe.readOnScreenWindowsFrontToBack(maxAgeNs: 0)
        if handleSystemOverviewGuardIfNeeded(
            onScreenWindows: onScreenWindows,
            isAntigravityActive: isFrontAntigravity,
            trusted: trusted,
            isSettingsPreviewActive: isSettingsPreviewActive
        ) {
            return
        }

        let batch = probeHostBatch(
            pid: pid, onScreenWindows: onScreenWindows,
            trusted: trusted, isFrontAntigravity: isFrontAntigravity
        )
        let input = makeSpaceStabilityInput(snapshot: batch.primarySnapshot)
        switch spaceTransitionGuard.evaluateSpaceDidChangeNotification(input) {
        case let .suppress(delayNs):
            publishSpaceTransitionSuppressedState(
                hasVisibleSnapshot: batch.primarySnapshot?.windowID != nil && batch.primarySnapshot?.frameCocoa != nil,
                isAntigravityActive: isFrontAntigravity, trusted: trusted,
                isSettingsPreviewActive: isSettingsPreviewActive
            )
            scheduleSpaceTransitionRecheck(afterNs: delayNs)
        case .allow:
            spaceTransitionRecheckTask?.cancel()
            spaceTransitionRecheckTask = nil
            performPreemptiveZOrderOrElevationIfNeeded(
                isFrontAntigravity: isFrontAntigravity, hostPID: pid, windows: onScreenWindows
            )
            publishSnapshotAndSyncZOrder(
                batch: batch, pid: pid, onScreenWindows: onScreenWindows,
                isFrontAntigravity: isFrontAntigravity, isSettingsPreviewActive: isSettingsPreviewActive
            )
        }
    }

    /// 评估当前采样帧是否仍处于 Space 过渡期或半截离屏态；返回 true 表示本次抑制并已安排复检
    func applySpaceTransitionGuardIfNeeded(
        snapshot: WindowGeometrySnapshot?,
        isAntigravityActive: Bool,
        trusted: Bool,
        isSettingsPreviewActive: Bool
    ) -> Bool {
        let input = makeSpaceStabilityInput(snapshot: snapshot)
        switch spaceTransitionGuard.evaluate(input) {
        case let .suppress(delayNs):
            publishSpaceTransitionSuppressedState(
                hasVisibleSnapshot: snapshot?.windowID != nil && snapshot?.frameCocoa != nil,
                isAntigravityActive: isAntigravityActive,
                trusted: trusted,
                isSettingsPreviewActive: isSettingsPreviewActive
            )
            scheduleSpaceTransitionRecheck(afterNs: delayNs)
            return true
        case .allow:
            spaceTransitionRecheckTask?.cancel()
            spaceTransitionRecheckTask = nil
            return false
        }
    }

    func scheduleSpaceTransitionRecheck(afterNs delayNs: UInt64) {
        spaceTransitionRecheckTask?.cancel()
        spaceTransitionRecheckTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled, let self, self.isRunning else { return }
            self.spaceTransitionRecheckTask = nil
            self.refreshWindowStateFromActiveChannel(bypassWindowListCache: true)
        }
    }

    func resetSpaceTransitionGuard() {
        spaceTransitionRecheckTask?.cancel()
        spaceTransitionRecheckTask = nil
        spaceTransitionGuard.reset()
    }

    private func makeSpaceStabilityInput(snapshot: WindowGeometrySnapshot?) -> HostWindowStabilityInput {
        HostWindowStabilityInput(
            snapshotWindowID: snapshot?.windowID,
            snapshotFrameCocoa: snapshot?.frameCocoa,
            screenFramesCocoa: NSScreen.screens.map(\.frame),
            wasOverlayShowingHost: state.isHostWindowOnScreen && !state.isSpaceTransitionActive,
            isLeftMouseButtonPressed: (NSEvent.pressedMouseButtons & 1) != 0,
            nowNs: DispatchTime.now().uptimeNanoseconds
        )
    }

    private func publishSpaceTransitionSuppressedState(
        hasVisibleSnapshot: Bool,
        isAntigravityActive: Bool,
        trusted: Bool,
        isSettingsPreviewActive: Bool
    ) {
        var suppressed = state
        suppressed.isAntigravityActive = isAntigravityActive
        suppressed.isAccessibilityTrusted = trusted
        suppressed.isSettingsPreviewActive = isSettingsPreviewActive
        suppressed.isSpaceTransitionActive = true
        if !hasVisibleSnapshot {
            suppressed.hostWindowID = nil
            suppressed.hostFrameCocoa = nil
            suppressed.windowTitle = nil
            suppressed.hostRouteSignal = nil
            suppressed.visibleHostWindows = []
        }
        publishIfChanged(suppressed)
    }
}
