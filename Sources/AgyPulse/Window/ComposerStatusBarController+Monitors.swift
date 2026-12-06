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
            handleHostMoveOrResizeAXNotification()
            return
        }
        let needRebind = notifName == (kAXFocusedUIElementChangedNotification as String)
        if isHostWindowTransitioning {
            if needRebind {
                pendingForceRebind = true
                pendingForcePopupCheck = true
            }
            if !Self.isLeftMouseButtonCurrentlyPressed {
                checkLiveHostFrameDuringTransition()
            }
            return
        }
        if needRebind {
            pendingForceRebind = true
            pendingForcePopupCheck = true
            boostHotTracking(duration: Self.hotWindowDurationSec)
        } else if notifName == "AXLayoutChanged" {
            // 流式输出高频触发 AXLayoutChanged 时仅按 120ms 节流轻量重探，绝不盲目开启高频热轮询
            let now = ProcessInfo.processInfo.systemUptime
            guard (now - lastLayoutEventReprobeUptime) >= 0.12 else { return }
            lastLayoutEventReprobeUptime = now
            // 键鼠热窗口内或指针处于悬停避让热区/避让期收到布局变更（如 React 异步挂载/卸载菜单或 Tooltip），立即放行一次弹窗重检
            if now < hotTrackingUntilUptime || hoverAvoidanceState.isPointerInHotZone || isHiddenByPopup {
                pendingForcePopupCheck = true
            }
        } else {
            boostHotTracking(duration: Self.hotWindowDurationSec)
        }
        scheduleCoalescedReprobe(forceRebind: needRebind)
    }

    func handleGlobalLeftMouseDown() {
        guard isEnabled, !isManuallyHidden, lastTrackedState.shouldShowOverlay,
              lastTrackedState.isAntigravityActive, !isHostWindowTransitioning else {
            return
        }
        pendingForcePopupCheck = true
        pendingForceFloatingControlCheck = true
        boostHotTracking(duration: Self.composerChangeBoostSec)
        scheduleCoalescedReprobe(forceRebind: false)
        schedulePopupRecheck()
    }

    func handleGlobalLeftMouseUp() {
        guard isEnabled, !isManuallyHidden, lastTrackedState.shouldShowOverlay else { return }
        pendingForcePopupCheck = true
        pendingForceFloatingControlCheck = true
        boostHotTracking(duration: Self.composerChangeBoostSec)
        requestHostTrackerSyncAsync()

        if isHostWindowTransitioning {
            scheduleHostSettleReveal(delayNs: Self.hostSettleDelayAfterMouseUpNs)
            return
        }

        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isHostWindowTransitioning else { return }
            self.pendingForcePopupCheck = true
            self.pendingForceFloatingControlCheck = true
            self.refreshComposerPlacement(forceRebind: false)
        }
        if lastTrackedState.isAntigravityActive {
            schedulePopupRecheck()
        }
    }

    func schedulePopupRecheck(delayNs: UInt64 = 60_000_000) {
        popupRecheckTask?.cancel()
        popupRecheckTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled, let self, !self.isHostWindowTransitioning else { return }
            self.pendingForcePopupCheck = true
            self.pendingForceFloatingControlCheck = true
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
        guard let list = CGWindowListCopyWindowInfo(
                  [.optionIncludingWindow],
                  CGWindowID(windowID)
              ) as? [[String: Any]],
              let boundsDict = list.first?[kCGWindowBounds as String] as? NSDictionary,
              let quartzRect = CGRect(dictionaryRepresentation: boundsDict) else {
            return nil
        }
        return ScreenCoordinateConverter.quartzToCocoa(
            rect: quartzRect,
            primaryScreenHeight: WindowGeometryProbe.primaryScreenHeight()
        )
    }

    func syncLayoutHitSurface(_ layout: ComposerStatusBarLayout) {
        currentLayout = layout
        containerView.anchorHitRect = layout.barRectInPanel
        containerView.interactiveRects = combinedInteractiveRects(for: layout)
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

    func reconcileFloatingControlFrame(_ detected: CGRect?) -> CGRect? {
        if let detected {
            floatingControlClearDebounceTask?.cancel()
            floatingControlClearDebounceTask = nil
            activeFloatingControlFrameCocoa = detected
            return detected
        }
        guard let existing = activeFloatingControlFrameCocoa else {
            return nil
        }
        if floatingControlClearDebounceTask == nil {
            let delayNs = Self.floatingControlClearDebounceNs
            floatingControlClearDebounceTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: delayNs)
                guard !Task.isCancelled, let self else { return }
                self.floatingControlClearDebounceTask = nil
                self.activeFloatingControlFrameCocoa = nil
                self.pendingForceFloatingControlCheck = true
                if !self.isHostWindowTransitioning {
                    self.refreshComposerPlacement(forceRebind: false)
                }
            }
        }
        return existing
    }

    func hasSignificantLayoutChange(for layout: ComposerStatusBarLayout) -> Bool {
        let referenceFrame = (revealAnimator.isAnimating ? revealTargetFrame : nil) ?? panel.frame
        return hasSignificantChange(referenceFrame, layout.panelEnvelopeFrame)
    }

    func hasSignificantChange(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        hypot(lhs.minX - rhs.minX, lhs.minY - rhs.minY) > 0.5
            || abs(lhs.width - rhs.width) > 0.5
            || abs(lhs.height - rhs.height) > 0.5
    }

    func screenContaining(hostFrame: CGRect) -> NSScreen? {
        let center = CGPoint(x: hostFrame.midX, y: hostFrame.midY)
        return NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main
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
        if panel.isVisible && !isHostWindowTransitioning && !isHiddenByPopup
            && (modeChanged || (nextMode == .attachedNormal && hostChanged)) {
            orderPanelForCurrentMode()
        }
    }

    func orderPanelForCurrentMode() {
        panel.orderForCompanionMode(elevationMode, hostWindowID: trackedHostWindowID)
    }

    func syncMousePassthrough(at screenPoint: CGPoint) {
        guard panel.isVisible,
              !isHostWindowTransitioning,
              !isHiddenByPopup,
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
        if let observer = axObserver {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        axObserver = nil
        observedPID = 0
    }

    func installMonitorsIfNeeded() {
        guard globalMouseMoveMonitor == nil else { return }

        globalMouseMoveMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleMouseMoved(at: NSEvent.mouseLocation) }
        }
        localMouseMoveMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
            MainActor.assumeIsolated { self?.handleMouseMoved(at: NSEvent.mouseLocation) }
            return event
        }
        globalMouseDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleGlobalLeftMouseDown() }
        }
        globalMouseDraggedMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.lastTrackedState.isAntigravityActive else { return }
                self.boostHotTracking(duration: Self.composerChangeBoostSec)
                if !self.isHostWindowTransitioning {
                    self.scheduleCoalescedReprobe(forceRebind: false)
                }
            }
        }
        globalMouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleGlobalLeftMouseUp() }
        }
        localMouseUpMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated { self?.handleGlobalLeftMouseUp() }
            return event
        }
        // 仅在当前窗口处于聚焦前台打字时提速重采样，过滤系统修饰快捷键且不读取任何按键内容或键码
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard !Self.shouldIgnoreKeyEventForComposerHotTracking(event) else { return }
            MainActor.assumeIsolated {
                guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier
                    == AntigravityWindowTracker.targetBundleIdentifier else {
                    return
                }
                guard let self, self.lastTrackedState.isAntigravityActive else { return }
                self.pendingForcePopupCheck = true
                self.pendingForceFloatingControlCheck = true
                self.boostHotTracking(duration: Self.hotWindowDurationSec)
                if !self.isHostWindowTransitioning {
                    self.scheduleCoalescedReprobe(forceRebind: false)
                    self.schedulePopupRecheck(delayNs: 60_000_000)
                }
            }
        }
        // 监听宿主窗口滚轮事件，使消息区向上滚动露出 ↓ 回底球时状态条能即时动态裂开
        globalScrollWheelMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.scrollWheel]) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleGlobalScrollWheel() }
        }
    }

    func removeMonitors() {
        let activeMonitors: [Any?] = [
            globalMouseMoveMonitor, localMouseMoveMonitor, globalMouseDownMonitor,
            globalMouseDraggedMonitor, globalMouseUpMonitor, localMouseUpMonitor,
            globalKeyMonitor, globalScrollWheelMonitor,
        ]
        activeMonitors.compactMap { $0 }.forEach { NSEvent.removeMonitor($0) }
        globalMouseMoveMonitor = nil; localMouseMoveMonitor = nil
        globalMouseDownMonitor = nil; globalMouseDraggedMonitor = nil
        globalMouseUpMonitor = nil; localMouseUpMonitor = nil
        globalKeyMonitor = nil; globalScrollWheelMonitor = nil
    }

    func ensurePollTimerRunning() {
        guard isEnabled, !isManuallyHidden, lastTrackedState.shouldShowOverlay,
              lastTrackedState.isAccessibilityTrusted, trackedHostPID > 0 else {
            pollTimer?.invalidate()
            pollTimer = nil
            currentPollCadence = nil
            return
        }
        let targetCadence: PollCadence
        if ProcessInfo.processInfo.systemUptime < hotTrackingUntilUptime {
            targetCadence = .fast
        } else if !lastTrackedState.isAntigravityActive {
            targetCadence = isHostWindowTransitioning ? .fast : .unfocusedIdle
        } else {
            targetCadence = .foregroundIdle
        }
        if pollTimer != nil && currentPollCadence == targetCadence { return }
        pollTimer?.invalidate()
        currentPollCadence = targetCadence
        let interval: TimeInterval
        switch targetCadence {
        case .fast:
            interval = Self.fastPollInterval
        case .foregroundIdle:
            interval = Self.idlePollInterval
        case .backgroundIdle:
            interval = Self.backgroundIdlePollInterval
        case .unfocusedIdle:
            interval = Self.unfocusedIdlePollInterval
        }
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.handlePollTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    func handlePollTick() {
        if isHostWindowTransitioning {
            if !Self.isLeftMouseButtonCurrentlyPressed { checkLiveHostFrameDuringTransition() }
            ensurePollTimerRunning()
            return
        }
        refreshComposerPlacement(forceRebind: false)
        ensurePollTimerRunning()
    }
}
