import AgyPulseCore
import AppKit
import ApplicationServices
import Foundation

/// C 函数指针回调：接收状态条专属 AXObserver 事件并转发回 @MainActor 状态条控制器
func composerStatusBarAXCallback(
    _: AXObserver,
    _: AXUIElement,
    notification: CFString,
    refcon: UnsafeMutableRawPointer?
) {
    guard let rawPtr = refcon else { return }
    let address = Int(bitPattern: rawPtr)
    let notifName = notification as String
    MainActor.assumeIsolated {
        guard let restored = UnsafeMutableRawPointer(bitPattern: address) else { return }
        let controller = Unmanaged<ComposerStatusBarController>.fromOpaque(restored).takeUnretainedValue()
        controller.handleAXObserverNotification(name: notifName)
    }
}

/// ComposerStatusBarController 键鼠监听器、Z-Order 与 60fps 定时器调度扩展
extension ComposerStatusBarController {
    func handleAXObserverNotification(name notifName: String) {
        let isHostMoveOrResize = notifName == (kAXMovedNotification as String)
            || notifName == (kAXResizedNotification as String)
        if isHostMoveOrResize && !isHostWindowTransitioning {
            guard let hostID = lastTrackedState.hostWindowID else { return }
            geometryBurst.submit(windowID: hostID, dragging: Self.isLeftMouseButtonCurrentlyPressed) { [weak self] in
                guard let self, !self.isHostWindowTransitioning, self.lastTrackedState.hostWindowID == hostID else { return }
                self.handleHostMoveOrResizeAXNotification()
            }
            return
        }
        let focusChanged = notifName == (kAXFocusedUIElementChangedNotification as String)
        if isHostWindowTransitioning {
            if focusChanged {
                pendingForceRebind = true
                pendingForcePopupCheck = true
            }
            if !Self.isLeftMouseButtonCurrentlyPressed {
                checkLiveHostFrameDuringTransition()
            }
            return
        }
        if focusChanged {
            surface.dismissRecapOnInput()
            typingProbe.cancel()
            // 焦点在输入框子节点之间切换时优先校验现有节点，失效再扫描整棵树。
            requestPopupCheck(.focus)
            pendingForceFloatingControlCheck = true
            if currentLayout == nil { boostUnavailableRecovery() }
        } else if notifName == "AXLayoutChanged" || notifName == (kAXUIElementDestroyedNotification as String) {
            // 流式输出伴随布局变化和子节点销毁，合并轻量重探。
            guard handleLayoutChangedAXNotification() else { return }
        } else {
            boostHotTracking(duration: Self.hotWindowDurationSec)
            boostUnavailableRecovery()
        }
        scheduleCoalescedReprobe(forceRebind: false)
    }

    /// 只对宿主裸露区域启动高频定位，退出热区与拖拽收尾不依赖此判断。
    func acceptsHostPointer(at point: CGPoint) -> Bool {
        guard lastTrackedState.hostFrameCocoa?.contains(point) == true else { return false }
        return isPointOccludedProvider?(point) != true
    }

    func handleGlobalLeftMouseDown() {
        if surface.popup == .recap, lastComposerFrameCocoa?.contains(NSEvent.mouseLocation) == true {
            surface.model?.dismissUnifiedRecap()
        }
        hostPressStarted = isEnabled && !isManuallyHidden && lastTrackedState.shouldShowOverlay
            && acceptsHostPointer(at: NSEvent.mouseLocation)
        guard hostPressStarted else { return }
        guard isEnabled, !isManuallyHidden, lastTrackedState.shouldShowOverlay,
              lastTrackedState.isAntigravityActive, !isHostWindowTransitioning else {
            return
        }
        typingProbe.cancel()
        onHostInteractionDetected?()
        // 消息区的普通点击只在松手时复测一次，输入框热区与已遮挡的弹窗仍在按下时立即探测。
        guard isHiddenByPopup || currentLayout == nil || hoverAvoidanceState.isPointerInHotZone else { return }
        requestPopupCheck(.focus)
        pendingForceFloatingControlCheck = true
        boostHotTracking(duration: Self.composerChangeBoostSec)
        scheduleCoalescedReprobe(forceRebind: false)
    }

    func handleGlobalLeftMouseUp() {
        let ordinaryClick = hostPressStarted && !ownsLeftPress && !isHostWindowTransitioning
            && lastTrackedState.isAntigravityActive && currentLayout != nil && !isHiddenByPopup
            && !hoverAvoidanceState.isPointerInHotZone && !pendingForceRebind
        let mustFinish = ownsLeftPress || hostPressStarted || isHostWindowTransitioning
        hostPressStarted = false
        ownsLeftPress = false
        let point = NSEvent.mouseLocation
        syncMousePassthrough(at: point)
        guard mustFinish || acceptsHostPointer(at: point) else {
            if isHiddenByPopup { schedulePopupRecheck() }
            return
        }
        guard isEnabled, !isManuallyHidden, lastTrackedState.shouldShowOverlay else { return }
        // 普通消息区松手保留 60ms 弹窗与浮控复测。焦点和布局变化由 AX 独立触发，避免再启动一轮快轮询。
        if ordinaryClick {
            schedulePopupRecheck()
            return
        }
        pendingForcePopupCheck = true
        pendingForceFloatingControlCheck = true
        boostHotTracking(duration: Self.composerChangeBoostSec)
        if lastTrackedState.isAntigravityActive {
            boostUnavailableRecovery()
        }
        // 常规点击只复测输入框。几何变化由运动门禁请求宿主刷新，避免与水滴、路由探测重复。
        if isHostWindowTransitioning {
            requestHostTrackerSyncAsync()
            scheduleHostSettleReveal(delayNs: Self.hostSettleDelayAfterMouseUpNs)
            return
        }

        schedulePopupRecheck(intent: hoverAvoidanceState.isPointerInHotZone ? .menu : .focus)
    }

    func schedulePopupRecheck(delayNs: UInt64 = 60_000_000, intent: ComposerPopupIntent = .focus) {
        popupRecheckTask?.cancel()
        popupRecheckTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled, let self, !self.isHostWindowTransitioning else { return }
            self.requestPopupCheck(intent)
            if intent != .menu { self.pendingForceFloatingControlCheck = true }
            self.refreshComposerPlacement(forceRebind: false)
        }
    }

    func requestHostTrackerSyncAsync() {
        DispatchQueue.main.async { [weak self] in
            self?.onHostWindowRefreshRequested?()
        }
    }

    func readLiveHostFrameCocoa(windowID: Int, bypassCache: Bool = false) -> CGRect? {
        guard windowID > 0 else { return nil }
        if !bypassCache && !isHostWindowTransitioning,
           let cached = WindowGeometryProbe.cachedOnScreenWindow(windowID: windowID) {
            return ScreenCoordinateConverter.quartzToCocoa(
                rect: cached.boundsQuartz,
                primaryScreenHeight: WindowGeometryProbe.primaryScreenHeight()
            )
        }
        return WindowGeometryProbe.liveFrame(windowID: windowID, coalescing: !bypassCache && !isHostWindowTransitioning)
    }

    func syncLayoutHitSurface(_ layout: ComposerStatusBarLayout) {
        currentLayout = layout
        containerView.anchorHitRect = layout.barRectInPanel
        recomputeDrawerHeightAndSyncSurface(for: layout)
        if abs(layout.availableWidth - lastReportedAvailableWidth) > 1.0 {
            lastReportedAvailableWidth = layout.availableWidth
            onAvailableWidthChanged?(layout.availableWidth)
        }
        updateReportedSplitGap(layout.splitGap)
    }

    func updateReportedSplitGap(_ gap: ComposerStatusBarSplitGap?) {
        guard lastReportedSplitGap != gap else { return }
        lastReportedSplitGap = gap
        onSplitGapChanged?(gap)
    }

    func syncPanelPresentationMode(
        hostWindowID: Int?,
        elevationMode nextMode: CompanionWindowElevationMode
    ) {
        let targetLevel = FloatingCompanionPanel.windowLevel(for: nextMode)
        let modeChanged = panel.level != targetLevel || elevationMode != nextMode
        let hostChanged = trackedHostWindowID != hostWindowID

        elevationMode = nextMode
        trackedHostWindowID = hostWindowID
        if panel.level != targetLevel {
            panel.level = targetLevel
        }
        if panel.isVisible && !isHostWindowTransitioning && !isHiddenByPopup && !isRelocatingForComposerJump
            && (modeChanged || (nextMode == .attachedNormal && hostChanged)) {
            orderPanelForCurrentMode()
        }
    }

    func orderPanelForCurrentMode() {
        panel.orderForCompanionMode(elevationMode, hostWindowID: trackedHostWindowID)
        syncDropReceiver(reorder: true)
    }

    func syncMousePassthrough(at screenPoint: CGPoint) {
        guard panel.isVisible,
              !isHostWindowTransitioning,
              !isHiddenByPopup,
              !isRelocatingForComposerJump,
              !revealAnimator.isAnimating,
              let layout = currentLayout else {
            if !panel.ignoresMouseEvents {
                panel.ignoresMouseEvents = true
            }
            return
        }
        if petInteractionBridge.isDraggingPet {
            if panel.ignoresMouseEvents {
                panel.ignoresMouseEvents = false
            }
            return
        }
        if panel.ignoresMouseEvents && !panel.frame.contains(screenPoint) { return }
        if supportsComposerPathDrop && !ownsLeftPress && Self.isLeftMouseButtonCurrentlyPressed {
            if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if !panel.ignoresMouseEvents,
           let lastPt = lastMousePassthroughPoint,
           abs(screenPoint.x - lastPt.x) < 4.0,
           abs(screenPoint.y - lastPt.y) < 4.0,
           (now - lastMousePassthroughUptime) < 0.04 {
            return
        }
        lastMousePassthroughPoint = screenPoint
        lastMousePassthroughUptime = now
        let pointInPanel = CGPoint(
            x: screenPoint.x - panel.frame.minX,
            y: screenPoint.y - panel.frame.minY
        )
        let hitsSurface = combinedInteractiveRects(for: layout).contains { $0.contains(pointInPanel) }
        let occluded = hitsSurface && (isPointOccludedProvider?(screenPoint) ?? false)
        let shouldCapture = hitsSurface && !occluded
        if panel.ignoresMouseEvents != !shouldCapture {
            panel.ignoresMouseEvents = !shouldCapture
        }
    }

    func ensureAXObserverAttached(for pid: pid_t) {
        if axObserver != nil && observedPID == pid {
            return
        }
        detachAXObserver()

        var created: AXObserver?
        let err = AXObserverCreate(pid, composerStatusBarAXCallback, &created)
        guard err == .success, let observer = created else {
            return
        }
        let appElement = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let notifications: [CFString] = [
            "AXLayoutChanged" as CFString,
            kAXUIElementDestroyedNotification as CFString,
            kAXFocusedUIElementChangedNotification as CFString,
            kAXMovedNotification as CFString,
            kAXResizedNotification as CFString,
        ]
        for notif in notifications {
            AXObserverAddNotification(observer, appElement, notif, refcon)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        axObserver = observer
        observedPID = pid
    }

    func detachAXObserver() {
        geometryBurst.cancel()
        if let observer = axObserver {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        axObserver = nil
        observedPID = 0
    }

    func installMonitorsIfNeeded() {
        guard globalMouseMoveMonitor == nil else { return }

        globalMouseMoveMonitor = OverlayPointerMonitor.shared.observe(includingDrags: false) { [weak self] point in
            self?.handleMouseMoved(at: point)
        }
        localMouseMoveMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
            MainActor.assumeIsolated { self?.handleMouseMoved(at: NSEvent.mouseLocation) }
            return event
        }
        installMouseButtonAndKeyMonitors()
        installDrawerMonitors()
    }

    private func installMouseButtonAndKeyMonitors() {
        globalMouseDownMonitor = OverlayPointerMonitor.shared.observeMouseDown { [weak self] eventType in
            self?.handleGlobalMouseDownForDrawer()
            if eventType == .leftMouseDown {
                self?.recordLeftPress(inside: false)
                self?.handleGlobalLeftMouseDown()
            } else if eventType == .rightMouseDown {
                self?.handleContextMenuPress()
            }
        }
        globalMouseDraggedMonitor = OverlayPointerMonitor.shared.observeLeftMouseDragged { [weak self] in
            guard let self, self.hostPressStarted, self.lastTrackedState.isAntigravityActive else { return }
            self.boostHotTracking(duration: Self.composerChangeBoostSec)
            if !self.isHostWindowTransitioning { self.scheduleCoalescedReprobe(forceRebind: false) }
        }
        globalMouseUpMonitor = OverlayPointerMonitor.shared.observeLeftMouseUp { [weak self] in
            self?.handleGlobalLeftMouseUp()
        }
        localMouseUpMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated { self?.handleGlobalLeftMouseUp() }
            return event
        }
        globalKeyMonitor = OverlayPointerMonitor.shared.observeKeyDown { [weak self] keyCode, modifierFlags in
            self?.handleGlobalKeyInput(keyCode: keyCode, modifierFlags: modifierFlags)
        }
        globalScrollWheelMonitor = OverlayPointerMonitor.shared.observeScrollWheel { [weak self] in
            self?.handleGlobalScrollWheel()
        }
    }

    func removeMonitors() {
        let localMonitors: [Any?] = [localMouseMoveMonitor, localMouseUpMonitor]
        localMonitors.compactMap { $0 }.forEach { NSEvent.removeMonitor($0) }
        let sharedTokens: [Any?] = [
            globalMouseMoveMonitor, globalMouseDownMonitor,
            globalMouseDraggedMonitor, globalMouseUpMonitor,
            globalKeyMonitor, globalScrollWheelMonitor,
        ]
        sharedTokens.forEach { OverlayPointerMonitor.shared.remove($0) }
        globalMouseMoveMonitor = nil; localMouseMoveMonitor = nil
        globalMouseDownMonitor = nil; globalMouseDraggedMonitor = nil
        globalMouseUpMonitor = nil; localMouseUpMonitor = nil
        globalKeyMonitor = nil; globalScrollWheelMonitor = nil
        removeDrawerMonitors()
    }

    func ensurePollTimerRunning() {
        guard isEnabled, !isManuallyHidden, lastTrackedState.shouldShowOverlay,
              lastTrackedState.isAccessibilityTrusted, trackedHostPID > 0 else {
            pollTimer?.invalidate()
            pollTimer = nil
            currentPollCadence = nil
            return
        }
        let targetCadence = ComposerStatusBarRecoveryPolicy.resolvePollCadence(
            context: ComposerStatusBarPollContext(
                nowUptime: ProcessInfo.processInfo.systemUptime,
                hotTrackingUntilUptime: hotTrackingUntilUptime,
                unavailableRecoveryUntilUptime: unavailableRecoveryUntilUptime,
                isHostActive: lastTrackedState.isAntigravityActive,
                isHostWindowTransitioning: isHostWindowTransitioning,
                hasResolvedLayout: currentLayout != nil
            )
        )
        if pollTimer != nil && currentPollCadence == targetCadence { return }
        pollTimer?.invalidate()
        currentPollCadence = targetCadence
        let interval = targetCadence == .fast && !isHostWindowTransitioning
            ? 0.12 : ComposerStatusBarRecoveryPolicy.interval(for: targetCadence)
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.handlePollTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    /// AX 和用户事件已经触发探测时，轮询只补漏。真实拖动仍走独立的跟随路径。
    var stableLayoutPollInterval: TimeInterval {
        if currentPollCadence == .fast { return 0.24 }
        if hostProvider.core.descriptor.id == .codex && !lastTrackedState.isAntigravityActive { return 10 }
        return OverlayRestPolicy.isQuiet ? 8 : 2
    }

    func handlePollTick() {
        if isHostWindowTransitioning {
            if !Self.isLeftMouseButtonCurrentlyPressed { checkLiveHostFrameDuringTransition() }
            ensurePollTimerRunning()
            return
        }
        if currentPollCadence != .unavailableRecovery,
           currentLayout != nil, !isHiddenByPopup, !pendingForceRebind,
           !pendingForcePopupCheck, !pendingForceFloatingControlCheck,
           ProcessInfo.processInfo.systemUptime - lastLayoutRequestUptime < stableLayoutPollInterval {
            ensurePollTimerRunning()
            return
        }
        if currentPollCadence == .unavailableRecovery || currentLayout == nil {
            pendingForcePopupCheck = true
        }
        refreshComposerPlacement(forceRebind: false)
        ensurePollTimerRunning()
    }
}
