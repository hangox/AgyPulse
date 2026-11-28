import AgyPulseCore
import AppKit

/// AccessibilityGuideWindowController 松手 120Hz 物理弹簧追随、系统接管态退避与事件监听扩展
extension AccessibilityGuideWindowController {
    private static var isLeftMouseButtonCurrentlyPressed: Bool {
        (NSEvent.pressedMouseButtons & 1) != 0
    }

    /// 刷新一次系统设置窗口位置并按选项 B（拖动不动、松手 120Hz 弹簧追随）驱动伴随卡落位；返回 false 表示应停止追踪并收起
    @discardableResult
    func refreshTracking(forceCommitDeferred: Bool) -> Bool {
        guard isSessionActive else { return false }
        let onScreenWindows = WindowGeometryProbe.readOnScreenWindowsFrontToBack()
        if handleSystemOverviewGuardIfNeeded(in: onScreenWindows) {
            return true
        }

        let snapshot = resolveSystemSettingsWindowSnapshot(in: onScreenWindows)
        latestSettingsSnapshot = snapshot

        if let snapshot {
            hadDockedToSystemSettings = true
            missingSettingsTicks = 0
            applyWindowFollowUpdate(settingsSnapshot: snapshot, forceCommitDeferred: forceCommitDeferred)
            syncPresentationOrder(for: snapshot, windowsFrontToBack: onScreenWindows)
            return true
        }

        if hadDockedToSystemSettings {
            missingSettingsTicks += 1
            if missingSettingsTicks >= Self.missingSettingsThreshold {
                closeWindow()
                return false
            }
            return true
        }

        applyWindowFollowUpdate(settingsSnapshot: nil, forceCommitDeferred: forceCommitDeferred)
        syncFallbackPresentationOrder()
        return true
    }

    func handleIconDragStateChanged(_ isDragging: Bool) {
        isDraggingAppIcon = isDragging
        if isDragging {
            followDebounceTask?.cancel()
            followDebounceTask = nil
            mouseUpRecheckTask?.cancel()
            mouseUpRecheckTask = nil
            return
        }

        if permissionManager.refreshStatus(for: dockState.permissionKind) {
            scheduleAutoDismissAfterGranted()
            return
        }
        guard isSessionActive else { return }
        _ = refreshTracking(forceCommitDeferred: true)
    }

    func handleSpringSettled(at finalTarget: CGPoint) {
        guard let targetPanel = panel, targetPanel.isVisible, !isHiddenForSystemOverview else { return }
        if hypot(targetPanel.frame.origin.x - finalTarget.x, targetPanel.frame.origin.y - finalTarget.y) > 0.5 {
            targetPanel.setFrameOrigin(finalTarget)
        }
        lastTargetOrigin = finalTarget
        syncCurrentSettingsZOrderIfNeeded()
    }

    func installTrackingMonitorsAndObservers() {
        removeTrackingMonitorsAndObservers()
        installMouseMonitors()
        installWorkspaceAndScreenObservers()
    }

    func removeTrackingMonitorsAndObservers() {
        let monitors: [Any?] = [
            globalMouseUpMonitor,
            localMouseUpMonitor,
            globalMouseDownMonitor,
            localMouseDownMonitor,
        ]
        monitors.compactMap { $0 }.forEach { NSEvent.removeMonitor($0) }
        globalMouseUpMonitor = nil
        localMouseUpMonitor = nil
        globalMouseDownMonitor = nil
        localMouseDownMonitor = nil

        let wsCenter = NSWorkspace.shared.notificationCenter
        for token in workspaceAndScreenObservers {
            wsCenter.removeObserver(token)
            NotificationCenter.default.removeObserver(token)
        }
        workspaceAndScreenObservers.removeAll()
    }
}

private extension AccessibilityGuideWindowController {
    func handleSystemOverviewGuardIfNeeded(in onScreenWindows: [ScreenWindowEntry]) -> Bool {
        let nowNs = DispatchTime.now().uptimeNanoseconds
        if WindowGeometryProbe.isSystemDesktopOverviewActive(in: onScreenWindows) {
            enterSystemOverviewSuppression()
            return true
        }
        if isHiddenForSystemOverview {
            if overviewExitCooldownUntilNs == 0 {
                overviewExitCooldownUntilNs = nowNs + Self.overviewExitCooldownNs
                scheduleOverviewExitRecheck()
                return true
            }
            if nowNs < overviewExitCooldownUntilNs {
                return true
            }
            isHiddenForSystemOverview = false
            overviewExitCooldownUntilNs = 0
            overviewRecheckTask?.cancel()
            overviewRecheckTask = nil
        }
        return false
    }

    func enterSystemOverviewSuppression() {
        overviewExitCooldownUntilNs = 0
        overviewRecheckTask?.cancel()
        overviewRecheckTask = nil
        guard !isHiddenForSystemOverview else { return }
        isHiddenForSystemOverview = true
        followAnimator?.stop()
        followDebounceTask?.cancel()
        followDebounceTask = nil
        mouseUpRecheckTask?.cancel()
        mouseUpRecheckTask = nil
        hasDeferredSettingsFrame = false
        lastOrderedHostWindowID = nil
        panel?.orderOut(nil)
    }

    func scheduleOverviewExitRecheck() {
        overviewRecheckTask?.cancel()
        let delayNs = Self.overviewExitCooldownNs + 15_000_000
        overviewRecheckTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled, let self, self.isSessionActive, !self.isDraggingAppIcon else { return }
            _ = self.refreshTracking(forceCommitDeferred: false)
        }
    }

    func installMouseMonitors() {
        globalMouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleGlobalLeftMouseUp()
            }
        }
        localMouseUpMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handleGlobalLeftMouseUp()
            }
            return event
        }
        globalMouseDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.schedulePostClickZOrderRecheck()
            }
        }
        localMouseDownMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            MainActor.assumeIsolated {
                self?.schedulePostClickZOrderRecheck()
            }
            return event
        }
    }

    func installWorkspaceAndScreenObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        let wsNames: [Notification.Name] = [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.activeSpaceDidChangeNotification,
        ]
        for name in wsNames {
            let token = wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                let notifName = notification.name
                let activated = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let activatedBundleId = activated?.bundleIdentifier
                MainActor.assumeIsolated {
                    self?.handleWorkspaceNotification(name: notifName, activatedBundleId: activatedBundleId)
                }
            }
            workspaceAndScreenObservers.append(token)
        }

        let screenToken = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self,
                      self.isSessionActive,
                      !self.isHiddenForSystemOverview,
                      self.panel?.isVisible == true,
                      !self.isDraggingAppIcon else {
                    return
                }
                _ = self.refreshTracking(forceCommitDeferred: true)
            }
        }
        workspaceAndScreenObservers.append(screenToken)
    }

    func applyWindowFollowUpdate(
        settingsSnapshot: SystemSettingsWindowSnapshot?,
        forceCommitDeferred: Bool
    ) {
        guard let targetPanel = panel,
              let screenFrame = preferredScreenVisibleFrame(for: settingsSnapshot?.frameCocoa) else {
            return
        }

        let placement = AccessibilityGrantEvaluator.resolveDockedPlacement(
            windowSize: Self.companionSize,
            settingsFrameCocoa: settingsSnapshot?.frameCocoa,
            visibleScreenFrame: screenFrame
        )
        let decision = WindowFollowPolicy.decide(
            isPanelVisible: targetPanel.isVisible,
            isDraggingAnchor: isDraggingAppIcon,
            isLeftMouseButtonPressed: Self.isLeftMouseButtonCurrentlyPressed,
            forceCommitDeferred: forceCommitDeferred
        )

        switch decision {
        case .snapImmediately:
            commitImmediateSnap(placement: placement, settingsFrame: settingsSnapshot?.frameCocoa)
        case .deferUntilMouseRelease:
            deferFollowUntilMouseRelease(targetOrigin: placement.origin)
        case .animateSpringImmediately:
            commitSpringAnimation(placement: placement, settingsFrame: settingsSnapshot?.frameCocoa)
        case .animateSpringDebounced:
            scheduleDebouncedSpringAnimation(placement: placement, settingsFrame: settingsSnapshot?.frameCocoa)
        }
    }

    func commitImmediateSnap(placement: GuideWindowDockPlacement, settingsFrame: CGRect?) {
        followDebounceTask?.cancel()
        followDebounceTask = nil
        hasDeferredSettingsFrame = false
        displayedSettingsFrame = settingsFrame
        if dockState.dockSide != placement.side {
            dockState.dockSide = placement.side
        }
        followAnimator?.snap(to: placement.origin)
        panel?.setFrameOrigin(placement.origin)
        lastTargetOrigin = placement.origin
    }

    func deferFollowUntilMouseRelease(targetOrigin: CGPoint) {
        followDebounceTask?.cancel()
        followDebounceTask = nil
        guard hasSignificantDisplacement(to: targetOrigin) else {
            return
        }
        hasDeferredSettingsFrame = true
    }

    func commitSpringAnimation(placement: GuideWindowDockPlacement, settingsFrame: CGRect?) {
        guard let targetPanel = panel else { return }
        followDebounceTask?.cancel()
        followDebounceTask = nil
        hasDeferredSettingsFrame = false
        displayedSettingsFrame = settingsFrame
        if dockState.dockSide != placement.side {
            dockState.dockSide = placement.side
        }
        lastTargetOrigin = placement.origin
        followAnimator?.animate(from: targetPanel.frame.origin, to: placement.origin)
    }

    func scheduleDebouncedSpringAnimation(placement: GuideWindowDockPlacement, settingsFrame: CGRect?) {
        guard hasSignificantDisplacement(to: placement.origin) else {
            displayedSettingsFrame = settingsFrame
            if dockState.dockSide != placement.side {
                dockState.dockSide = placement.side
            }
            return
        }

        followDebounceTask?.cancel()
        let debounceNs = UInt64(AgyMotion.windowFollowSettleDebounceMs) * 1_000_000
        followDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: debounceNs)
            guard !Task.isCancelled,
                  let self,
                  self.isSessionActive,
                  !self.isHiddenForSystemOverview,
                  let targetPanel = self.panel,
                  targetPanel.isVisible,
                  !Self.isLeftMouseButtonCurrentlyPressed,
                  !self.isDraggingAppIcon else {
                return
            }
            _ = self.refreshTracking(forceCommitDeferred: true)
        }
    }

    func hasSignificantDisplacement(to targetOrigin: CGPoint) -> Bool {
        let referenceOrigin: CGPoint
        if followAnimator?.isAnimating == true, let lastTargetOrigin {
            referenceOrigin = lastTargetOrigin
        } else {
            referenceOrigin = panel?.frame.origin ?? .zero
        }
        return hypot(targetOrigin.x - referenceOrigin.x, targetOrigin.y - referenceOrigin.y) > 0.5
    }

    func handleGlobalLeftMouseUp() {
        guard isSessionActive,
              !isHiddenForSystemOverview,
              let targetPanel = panel,
              targetPanel.isVisible,
              !isDraggingAppIcon else {
            return
        }
        mouseUpRecheckTask?.cancel()
        mouseUpRecheckTask = nil

        DispatchQueue.main.async { [weak self] in
            guard let self,
                  self.isSessionActive,
                  !self.isHiddenForSystemOverview,
                  let currentPanel = self.panel,
                  currentPanel.isVisible,
                  !self.isDraggingAppIcon else {
                return
            }
            if self.hasDeferredSettingsFrame || self.hasPendingSettingsFrameChange() {
                _ = self.refreshTracking(forceCommitDeferred: true)
            }
        }

        let recheckNs = UInt64(AgyMotion.windowFollowSettleDebounceMs) * 1_000_000
        mouseUpRecheckTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: recheckNs)
            guard !Task.isCancelled,
                  let self,
                  self.isSessionActive,
                  !self.isHiddenForSystemOverview,
                  let currentPanel = self.panel,
                  currentPanel.isVisible,
                  !Self.isLeftMouseButtonCurrentlyPressed,
                  !self.isDraggingAppIcon else {
                return
            }
            if self.hasDeferredSettingsFrame || self.hasPendingSettingsFrameChange() {
                _ = self.refreshTracking(forceCommitDeferred: true)
            }
        }
    }

    func hasPendingSettingsFrameChange() -> Bool {
        let windows = WindowGeometryProbe.readOnScreenWindowsFrontToBack()
        let currentFrame = resolveSystemSettingsWindowSnapshot(in: windows)?.frameCocoa
        return currentFrame != displayedSettingsFrame
    }

    func handleWorkspaceNotification(name: Notification.Name, activatedBundleId: String?) {
        guard isSessionActive, !isHiddenForSystemOverview, !isDraggingAppIcon else { return }
        if name == NSWorkspace.didActivateApplicationNotification {
            if activatedBundleId == Self.systemSettingsBundleId {
                _ = refreshTracking(forceCommitDeferred: false)
                syncCurrentSettingsZOrderIfNeeded()
            }
            return
        }
        _ = refreshTracking(forceCommitDeferred: true)
    }
}
