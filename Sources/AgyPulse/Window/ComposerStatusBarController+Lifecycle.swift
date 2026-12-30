import AgyPulseCore
import AppKit
import Foundation

/// ComposerStatusBarController 生命周期清理、状态同步、AX 位移直检与快捷键过滤扩展（控制单文件行数在 400 行内）
extension ComposerStatusBarController {
    /// 空配置且没有小宠时，主窗和路径接收窗一起退场。恢复内容后重绑最近的宿主。
    func updateContentVisibility(rows: [ComposerStatusBarRow], hasPet: Bool) {
        let visible = hasPet || rows.contains { !$0.leading.isEmpty || !$0.trailing.isEmpty }
        guard hasDisplayContent != visible else { return }
        hasDisplayContent = visible
        applyTrackedWindowState(lastTrackedState, hostPID: requestedHostPID, isEnabled: isEnabled, isManuallyHidden: isManuallyHidden)
    }

    /// 接收窗口追踪器状态并协调状态条显隐、层级、AXObserver、事件监听与运动策略
    public func applyTrackedWindowState(
        _ tracked: TrackedWindowState,
        hostPID: pid_t,
        isEnabled: Bool,
        isManuallyHidden: Bool
    ) {
        let previous = lastTrackedState
        lastTrackedState = tracked
        panel.isPassiveComposer = !tracked.isAntigravityActive
        requestedHostPID = hostPID
        self.isEnabled = isEnabled
        self.isManuallyHidden = isManuallyHidden

        if handleUntrustedHost() { return }
        guard hasDisplayContent || surface.enabled, isEnabled, !isManuallyHidden, tracked.shouldShowOverlay, tracked.isAccessibilityTrusted,
              hostPID > 0, let hostFrameCocoa = tracked.hostFrameCocoa,
              let hostWindowID = tracked.hostWindowID else {
            tearDownActiveTrackingAndHide()
            return
        }

        let hostChanged = trackedHostPID != hostPID || previous.hostWindowID != hostWindowID
        let focusChanged = previous.isAntigravityActive != tracked.isAntigravityActive
        let occludedChanged = previous.isOccludedByFrontWindow != tracked.isOccludedByFrontWindow
        if hostChanged || focusChanged { typingProbe.cancel() }
        if drawerState.isExpanded && (hostChanged || !tracked.isAntigravityActive) {
            dismissDrawerIfExpanded(reason: .hostDeactivated)
        }
        trackedHostPID = hostPID
        if hostChanged {
            clearPreviousHost()
            trackedHostWindowID = hostWindowID
            elevationMode = resolveTargetElevationMode(for: tracked, ignoreCachedLayout: true)
            syncAXObserverForFocusState(isFocused: tracked.isAntigravityActive, hostPID: hostPID)
            installMonitorsIfNeeded()
            resetTransitionForNewHost(hostFrameCocoa: hostFrameCocoa)
            refreshComposerPlacement(forceRebind: true, hostFrameOverride: hostFrameCocoa)
            if panel.isVisible && !isHostWindowTransitioning && !isHiddenByPopup { orderPanelForCurrentMode() }
            ensurePollTimerRunning()
            return
        }

        let targetMode = resolveTargetElevationMode(for: tracked, ignoreCachedLayout: false)
        syncPanelPresentationMode(hostWindowID: hostWindowID, elevationMode: targetMode)
        syncAXObserverForFocusState(isFocused: tracked.isAntigravityActive, hostPID: hostPID)
        installMonitorsIfNeeded()

        let hostFrameChanged = stableHostFrameCocoa.map { hasSignificantChange($0, hostFrameCocoa) } ?? false
        let shouldSkipSteady = !tracked.isAntigravityActive
            && !focusChanged && !occludedChanged && !hostFrameChanged
            && !isHostWindowTransitioning && currentLayout != nil
        // 统计快照发布时同一宿主可能被重复投递。稳定布局已有独立轮询和 AX 事件兜底。
        let alreadyRequested = previous == tracked && !hostFrameChanged && !isHostWindowTransitioning && currentLayout != nil
            && panel.isVisible && !pendingForceRebind && !pendingForcePopupCheck && !pendingForceFloatingControlCheck
            && !isHiddenByPopup && ProcessInfo.processInfo.systemUptime - lastLayoutRequestUptime < stableLayoutPollInterval
        if !shouldSkipSteady && !alreadyRequested {
            applyHostMotionDecision(hostFrameCocoa: hostFrameCocoa, hostFrameChanged: hostFrameChanged)
        }
        ensurePollTimerRunning()
    }

    private func clearPreviousHost() {
        pipeline.invalidate()
        surface.cancelFallback()
        surface.needsPermission = false
        hostPressStarted = false
        resetPathDropState()
        currentLayout = nil
    }

    /// 过滤带 Control/Command/Option 修饰符的系统快捷键事件，仅判定修饰位绝不读取键码或字符
    nonisolated static func shouldIgnoreKeyModifiersForComposerHotTracking(_ modifierFlags: NSEvent.ModifierFlags) -> Bool {
        let modifiers = modifierFlags.intersection(.deviceIndependentFlagsMask)
        return !modifiers.isDisjoint(with: [.control, .command, .option])
    }

    nonisolated static func shouldIgnoreKeyEventForComposerHotTracking(_ event: NSEvent) -> Bool {
        shouldIgnoreKeyModifiersForComposerHotTracking(event.modifierFlags)
    }

    /// 响应宿主窗口滚轮事件，使消息区向上滚动露出 ↓ 回底球时状态条能即时动态裂开
    func handleGlobalScrollWheel() {
        guard isEnabled, !isManuallyHidden, lastTrackedState.shouldShowOverlay, !isHostWindowTransitioning else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard (now - lastScrollBoostUptime) >= 0.32 else { return }
        lastScrollBoostUptime = now
        guard acceptsHostPointer(at: NSEvent.mouseLocation) else { return }
        pendingForceFloatingControlCheck = true
        // 滚轮只影响回底按钮，无需为每个滚动事件重新开启对话框快速轮询。
        scheduleCoalescedReprobe(forceRebind: false)
    }

    /// 收到宿主 AX 位移或缩放通知时绕过 180ms 缓存直检几何变化，变化则立即触发沉降过渡防闪烁
    func handleHostMoveOrResizeAXNotification() {
        guard let hostWindowID = lastTrackedState.hostWindowID,
              let liveHostFrame = WindowGeometryProbe.liveFrame(windowID: hostWindowID, coalescing: true) else {
            return
        }
        if let stable = stableHostFrameCocoa, hasSignificantChange(stable, liveHostFrame) {
            stableHostFrameCocoa = liveHostFrame
            beginHostWindowTransition(isMousePressed: Self.isLeftMouseButtonCurrentlyPressed)
            requestHostTrackerSyncAsync()
            return
        }
        // 应用级通知也包括子元素变化，外框未动时按布局事件合并，避免持续重臂快速轮询。
        if handleLayoutChangedAXNotification() { scheduleCoalescedReprobe(forceRebind: false) }
    }

    func applyHostMotionDecision(hostFrameCocoa: CGRect, hostFrameChanged: Bool) {
        let action = ComposerStatusBarMotionPolicy.decide(
            isHostFrameChanged: hostFrameChanged,
            isInHostTransition: isHostWindowTransitioning,
            isHostSettledReveal: false
        )
        switch action {
        case .hideDuringHostTransition:
            if hostFrameChanged {
                stableHostFrameCocoa = hostFrameCocoa
                beginHostWindowTransition(isMousePressed: Self.isLeftMouseButtonCurrentlyPressed)
            } else if isHostWindowTransitioning,
                      hostSettleTask == nil,
                      !Self.isLeftMouseButtonCurrentlyPressed {
                scheduleHostSettleReveal(delayNs: Self.hostSettleDelayNonMouseNs)
            }
        case .revealAfterHostSettled, .trackRealtimeImmediately:
            stableHostFrameCocoa = hostFrameCocoa
            refreshComposerPlacement(forceRebind: false, hostFrameOverride: hostFrameCocoa)
        }
    }

    /// 非聚焦宿主窗口在几何位置或尺寸变更时触发短时快速跟随与重排复检，消除 5s 静置延迟
    public func notifyUnfocusedHostGeometryChanged() {
        guard isEnabled, !isManuallyHidden, lastTrackedState.shouldShowOverlay else { return }
        pendingForcePopupCheck = true
        pendingForceFloatingControlCheck = true
        boostHotTracking(duration: 1.5)
        if !isHostWindowTransitioning {
            scheduleCoalescedReprobe(forceRebind: false)
        }
        scheduleUnfocusedPostResizeRecheck()
    }

    func scheduleUnfocusedPostResizeRecheck(delayNs: UInt64 = 260_000_000) {
        unfocusedPostResizeRecheckTask?.cancel()
        unfocusedPostResizeRecheckTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled, let self,
                  self.isEnabled, !self.isManuallyHidden,
                  self.lastTrackedState.shouldShowOverlay,
                  !self.isHostWindowTransitioning else {
                return
            }
            self.unfocusedPostResizeRecheckTask = nil
            self.pendingForcePopupCheck = true
            self.pendingForceFloatingControlCheck = true
            self.refreshComposerPlacement(forceRebind: false)
        }
    }

    /// 仅当前聚焦宿主挂载 AXObserver，非聚焦可见窗主动解绑以消除多窗并发 AX 风暴
    func syncAXObserverForFocusState(isFocused: Bool, hostPID: pid_t) {
        if isFocused {
            ensureAXObserverAttached(for: hostPID)
        } else {
            detachAXObserver()
        }
    }

    /// 销毁实例时解除外部回调闭包，避免多窗池销毁后残留强引用环
    func clearExternalCallbacksOnTearDown() {
        panel.onBeforeExternalGeometryCorrection = nil
        containerView.onContextMenuRequested = nil
        containerView.onContextMenuAtPointRequested = nil
        petInteractionBridge.onPetHitSurfaceChanged = nil
        petInteractionBridge.onInteractionEvent = nil
        onToggleDrawer = nil
        onDrawerDismissRequested = nil
        onDrawerMetricsChanged = nil
        onToggleDetailsPanel = nil
        onHideStatusBar = nil
        currentShowDropletProvider = nil
        onToggleDroplet = nil
        onOpenSettings = nil
        hasHostCustomOverrideProvider = nil
        onToggleHostCustomOverride = nil
        onRefreshTelemetry = nil
        onOpenCustomConfig = nil
        onCopyAIPrompt = nil
        currentStatusBarScaleProvider = nil
        onSelectStatusBarScale = nil
        currentGlassIntensityProvider = nil
        currentPetCompanionProvider = nil
        currentPetDailyStatsProvider = nil
        onTogglePetEnabled = nil
        currentPetSwarmEnabledProvider = nil
        onTogglePetSwarmEnabled = nil
        onSelectPetCompanion = nil
        customPetsProvider = nil
        currentCustomPetIdProvider = nil
        onSelectCustomPet = nil
        currentPetScaleProvider = nil
        onSelectPetScale = nil
        currentAobaiPullModeProvider = nil
        onSelectAobaiPullMode = nil
        onAvailableWidthChanged = nil
        onComposerFrameChanged = nil
        onSplitGapChanged = nil
        splitWingWidthsProvider = nil
        onHostWindowRefreshRequested = nil
        onHostInteractionDetected = nil
        isPointOccludedProvider = nil
        isRectOccludedBeforeHostProvider = nil
        onCodexLiveHintsChanged = nil
        onDropHoverStateChanged = nil
    }

    func tearDownActiveTrackingAndHide() {
        surface.cancelFallback()
        surface.base = nil
        surface.needsPermission = false
        surface.compact = false
        surface.resetFusedPopupState()
        surface.measuredPopupHeight = nil
        dismissDrawerIfExpanded(reason: .featureDisabled)
        drawerCollapse.cancel()
        scalePreviewController.dismiss()
        cancelAllTrackingTasksAndTimers()
        resetTrackingStateOnTearDown()
        resetPresentationToAttachedNormal()
        detachAXObserver()
        removeMonitors()
        pipeline.invalidate()
        hostPressStarted = false
        stopRevealAnimator()
        hidePanelKeepingState()
    }

    func cancelAllTrackingTasksAndTimers() {
        typingProbe.cancel()
        hostSettleTask?.cancel()
        hostSettleTask = nil
        unfocusedPostResizeRecheckTask?.cancel()
        unfocusedPostResizeRecheckTask = nil
        popupRecheckTask?.cancel()
        popupRecheckTask = nil
        floatingControlClearDebounceTask?.cancel()
        floatingControlClearDebounceTask = nil
        cancelHoverAvoidanceRecheck()
        pollTimer?.invalidate()
        pollTimer = nil
    }

    func resetTrackingStateOnTearDown() {
        occludedLayout = nil
        lastLayoutRequestUptime = 0
        ownsLeftPress = false
        resetHoverAvoidanceState()
        currentPollCadence = nil
        hotTrackingUntilUptime = 0
        unavailableRecoveryUntilUptime = 0
        lastLayoutRecoveryArmUptime = 0
        reprobeQueued = false
        pendingForceRebind = false
        pendingForcePopupCheck = false
        pendingPopupIntent = .routine
        pendingForceFloatingControlCheck = false
        lastLayoutEventReprobeUptime = 0
        lastScrollBoostUptime = 0
        isHostWindowTransitioning = false
        isHiddenByPopup = false
        pendingRevealWithFade = false
        isFadingOutForTransition = false
        cancelRelocationTransition()
        stableHostFrameCocoa = nil
        lastComposerFrameCocoa = nil
        reportComposerFrameIfChanged(nil)
        activeFloatingControlFrameCocoa = nil
        lastReportedCodexLiveHints = nil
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

    /// 退出最大化辅助面板或折叠胶囊时启动短窗高响应恢复轮询（不延续到稳态高功耗）
    func boostUnavailableRecovery(
        duration: TimeInterval = ComposerStatusBarRecoveryPolicy.unavailableRecoveryWindowSec
    ) {
        guard currentLayout == nil else { return }
        let target = ProcessInfo.processInfo.systemUptime + duration
        if target > unavailableRecoveryUntilUptime {
            unavailableRecoveryUntilUptime = target
        }
        ensurePollTimerRunning()
    }

    /// 响应全局键盘快捷键（不读任何键码）并在无布局等待恢复期拉起恢复轮询与延时复检
    func handleGlobalKeyShortcutRecoveryIfNeeded() {
        let isFrontmostHost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == targetBundleIdentifier
        guard ComposerStatusBarRecoveryPolicy.shouldArmUnavailableRecoveryFromKeyShortcut(
            hasResolvedLayout: currentLayout != nil,
            isFrontmostHostApp: isFrontmostHost
        ),
              isEnabled, !isManuallyHidden, lastTrackedState.shouldShowOverlay,
              !isHostWindowTransitioning else {
            return
        }
        boostUnavailableRecovery()
        scheduleCoalescedReprobe(forceRebind: false)
        schedulePopupRecheck(delayNs: 160_000_000)
    }

    /// 响应 AXLayoutChanged 节流重探，并在无可用布局等待恢复期按冷却窗重臂短窗恢复轮询
    func handleLayoutChangedAXNotification() -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        let interval = currentLayout == nil || isHiddenByPopup
            ? 0.18 : (OverlayRestPolicy.isQuiet ? 4.0 : 1.5)
        guard (now - lastLayoutEventReprobeUptime) >= interval else { return false }
        lastLayoutEventReprobeUptime = now
        if isHiddenByPopup || currentLayout == nil {
            pendingForcePopupCheck = true
        }
        if ComposerStatusBarRecoveryPolicy.shouldArmUnavailableRecoveryFromLayoutEvent(
            hasResolvedLayout: currentLayout != nil,
            nowUptime: now,
            lastLayoutArmUptime: lastLayoutRecoveryArmUptime
        ) {
            lastLayoutRecoveryArmUptime = now
            boostUnavailableRecovery()
        }
        return true
    }
}
