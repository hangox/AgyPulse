import AgyPulseCore
import AppKit
import Foundation

/// AntigravityWindowTracker 系统接管态（Ctrl+↑ / Ctrl+↓ / 显示桌面）退避与前层遮挡判定扩展
extension AntigravityWindowTracker {
    func resetTrackingToNoHost(trusted: Bool) {
        trackedHostPID = 0
        lastFocusedHostWindowID = nil
        cachedHostApp = nil
        axCoalesceTask?.cancel()
        axCoalesceTask = nil
        pendingAXForceRouteProbe = false
        lastHoverPreElevationCheckPoint = nil
        lastHoverPreElevationCheckUptimeNs = 0
        routeRecheckTask?.cancel()
        routeRecheckTask = nil
        resetRouteStabilizerAndRecheck()
        lastRouteProbeUptimeNs = 0
        wasSystemDesktopOverviewActive = false
        overviewExitCooldownUntilNs = 0
        overviewRecheckTask?.cancel()
        overviewRecheckTask = nil
        resetSpaceTransitionGuard()
        detachAXObserver()
        stopOcclusionPollingTimer()
        internalModalProbe.reset()
        publishIfChanged(
            TrackedWindowState(
                isAntigravityActive: false, hostWindowID: nil, hostFrameCocoa: nil, windowTitle: nil,
                hostRouteSignal: nil, isAccessibilityTrusted: trusted,
                isOccludedByFrontWindow: false, isPointerHoveringExposedHost: false,
                isSettingsPreviewActive: false, isSystemDesktopOverviewActive: false,
                isSpaceTransitionActive: false, isHostInternalModalActive: false,
                visibleHostWindows: []
            )
        )
    }

    /// 激活快路径优先基于可见窗口栈做零 AX 前置提层；同层态依据 Z-Order 纠偏贴顶
    func performPreemptiveZOrderOrElevationIfNeeded(
        isFrontAntigravity: Bool,
        hostPID: pid_t,
        windows: [ScreenWindowEntry]
    ) {
        guard let knownHostID = state.hostWindowID else {
            return
        }
        if isFrontAntigravity && !state.isAntigravityActive,
           let knownHostFrame = state.hostFrameCocoa {
            let occluded = isDropletOccluded(
                hostWindowID: knownHostID,
                hostFrameCocoa: knownHostFrame,
                hostPID: hostPID,
                windows: windows,
                strictEdgeGuard: false
            )
            if !occluded {
                onPreemptiveElevationRequested?(knownHostID, .elevatedAboveActiveHost)
            }
            return
        }
        if state.companionElevationMode == .attachedNormal {
            reorderCompanionIfNeeded(hostWindowID: knownHostID, hostPID: hostPID, windows: windows)
        }
    }

    /// 同步评估指针是否悬停于后台宿主裸露区以及水滴自身的遮挡状态
    func evaluatePointerHoverAndOcclusion(
        snapshot: WindowGeometrySnapshot?,
        isFrontAntigravity: Bool,
        hostPID: pid_t,
        windows: [ScreenWindowEntry]
    ) -> (isHoveringExposedHost: Bool, isOccluded: Bool) {
        guard let snapshot, let hostWindowID = snapshot.windowID else {
            return (false, false)
        }
        let hoveringHost: Bool
        if !isFrontAntigravity {
            let topWin = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
            let preserveDuringHostClick = state.isPointerHoveringExposedHost && (NSEvent.pressedMouseButtons & 1) != 0
            hoveringHost = CompanionWindowElevationPolicy.evaluatePointerHoverElevation(
                topWindowIDAtPointer: topWin,
                hostWindowID: hostWindowID,
                companionWindowIDs: allCompanionWindowIDs(),
                pressedMouseButtons: NSEvent.pressedMouseButtons,
                isMouseDownEvent: preserveDuringHostClick
            )
        } else {
            hoveringHost = false
        }
        let strictGuard = !isFrontAntigravity && hoveringHost
        let occluded = isDropletOccluded(
            hostWindowID: hostWindowID,
            hostFrameCocoa: snapshot.frameCocoa,
            hostPID: hostPID,
            windows: windows,
            strictEdgeGuard: strictGuard
        )
        return (hoveringHost, occluded)
    }

    /// 全局鼠标移动/左键按下热路径：仅在跨越宿主裸露区边界时读取一次窗口栈，平时零 CGWindowList 开销
    public func updatePointerHoverPreElevation(
        at screenPointCocoa: CGPoint,
        pressedMouseButtons: Int,
        isMouseDownEvent: Bool
    ) {
        guard isRunning, state.shouldShowOverlay else {
            if state.isPointerHoveringExposedHost {
                var cleared = state
                cleared.isPointerHoveringExposedHost = false
                publishIfChanged(cleared)
            }
            return
        }
        guard !state.isAntigravityActive else { return }

        if shouldSkipHoverPreElevationCheck(at: screenPointCocoa, isMouseDownEvent: isMouseDownEvent) {
            return
        }

        let topWin = NSWindow.windowNumber(at: screenPointCocoa, belowWindowWithWindowNumber: 0)
        let nextHover = CompanionWindowElevationPolicy.evaluatePointerHoverElevation(
            topWindowIDAtPointer: topWin,
            hostWindowID: state.hostWindowID,
            companionWindowIDs: allCompanionWindowIDs(),
            pressedMouseButtons: pressedMouseButtons,
            isMouseDownEvent: isMouseDownEvent
        )
        guard nextHover != state.isPointerHoveringExposedHost else { return }

        var updated = state
        updated.isPointerHoveringExposedHost = nextHover
        if nextHover, let hostWindowID = state.hostWindowID, let hostFrameCocoa = state.hostFrameCocoa {
            let windows = WindowGeometryProbe.readOnScreenWindowsFrontToBack(maxAgeNs: 0)
            updated.isOccludedByFrontWindow = isDropletOccluded(
                hostWindowID: hostWindowID,
                hostFrameCocoa: hostFrameCocoa,
                hostPID: trackedHostPID,
                windows: windows,
                strictEdgeGuard: true
            )
        }
        publishIfChanged(updated)
    }

    private func shouldSkipHoverPreElevationCheck(
        at screenPointCocoa: CGPoint,
        isMouseDownEvent: Bool
    ) -> Bool {
        if !isMouseDownEvent,
           let hostFrame = state.hostFrameCocoa,
           !hostFrame.insetBy(dx: -8, dy: -8).contains(screenPointCocoa) {
            lastHoverPreElevationCheckPoint = nil
            if state.isPointerHoveringExposedHost {
                var cleared = state
                cleared.isPointerHoveringExposedHost = false
                publishIfChanged(cleared)
            }
            return true
        }

        let nowNs = DispatchTime.now().uptimeNanoseconds
        if !isMouseDownEvent,
           let lastPoint = lastHoverPreElevationCheckPoint,
           nowNs >= lastHoverPreElevationCheckUptimeNs,
           (nowNs - lastHoverPreElevationCheckUptimeNs) < 40_000_000,
           abs(lastPoint.x - screenPointCocoa.x) + abs(lastPoint.y - screenPointCocoa.y) < 4.0 {
            return true
        }
        lastHoverPreElevationCheckPoint = screenPointCocoa
        lastHoverPreElevationCheckUptimeNs = nowNs
        return false
    }

    func evaluateHostInternalModal(
        snapshot: WindowGeometrySnapshot?,
        hostPID: pid_t,
        trusted: Bool,
        onScreenWindows: [ScreenWindowEntry],
        isHostActive: Bool = true
    ) -> Bool {
        guard trusted, let snapshot, let hostWindowID = snapshot.windowID else {
            internalModalProbe.reset()
            return false
        }
        return internalModalProbe.detectInternalModal(
            pid: hostPID,
            hostWindowID: hostWindowID,
            hostFrameQuartz: snapshot.frameQuartz,
            onScreenWindows: onScreenWindows,
            force: false,
            isHostActive: isHostActive
        )
    }

    func handleSystemOverviewGuardIfNeeded(
        onScreenWindows: [ScreenWindowEntry],
        isAntigravityActive: Bool,
        trusted: Bool,
        isSettingsPreviewActive: Bool
    ) -> Bool {
        let nowNs = DispatchTime.now().uptimeNanoseconds
        if WindowGeometryProbe.isSystemDesktopOverviewActive(in: onScreenWindows) {
            wasSystemDesktopOverviewActive = true
            overviewExitCooldownUntilNs = 0
            overviewRecheckTask?.cancel()
            overviewRecheckTask = nil
            publishSystemOverviewSuppressedState(
                isAntigravityActive: isAntigravityActive,
                trusted: trusted,
                isSettingsPreviewActive: isSettingsPreviewActive
            )
            return true
        }
        if wasSystemDesktopOverviewActive {
            wasSystemDesktopOverviewActive = false
            overviewExitCooldownUntilNs = nowNs + Self.overviewExitCooldownNs
            scheduleOverviewExitRecheck()
        }
        if nowNs < overviewExitCooldownUntilNs {
            publishSystemOverviewSuppressedState(
                isAntigravityActive: isAntigravityActive,
                trusted: trusted,
                isSettingsPreviewActive: isSettingsPreviewActive
            )
            return true
        }
        return false
    }

    func publishSystemOverviewSuppressedState(
        isAntigravityActive: Bool,
        trusted: Bool,
        isSettingsPreviewActive: Bool
    ) {
        var suppressed = state
        suppressed.isAntigravityActive = isAntigravityActive
        suppressed.isAccessibilityTrusted = trusted
        suppressed.isSettingsPreviewActive = isSettingsPreviewActive
        suppressed.isSystemDesktopOverviewActive = true
        publishIfChanged(suppressed)
    }

    func scheduleOverviewExitRecheck() {
        overviewRecheckTask?.cancel()
        let delayNs = Self.overviewExitCooldownNs + 15_000_000
        overviewRecheckTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled, let self, self.isRunning else { return }
            self.refreshWindowStateFromActiveChannel()
        }
    }

    func makeOcclusionContext(hostWindowID: Int?, hostPID: pid_t) -> WindowOcclusionContext {
        let companionID = selfCompanionWindowIDProvider?().flatMap { $0 > 0 ? $0 : nil }
        let extraCompanionIDs = (additionalCompanionWindowIDsProvider?() ?? []).filter { $0 > 0 }
        return WindowOcclusionContext(
            hostWindowID: hostWindowID,
            hostPID: Int32(hostPID),
            selfPID: ProcessInfo.processInfo.processIdentifier,
            selfCompanionWindowID: companionID,
            additionalCompanionWindowIDs: extraCompanionIDs
        )
    }

    func allCompanionWindowIDs() -> Set<Int> {
        var ids = Set((additionalCompanionWindowIDsProvider?() ?? []).filter { $0 > 0 })
        if let mainID = selfCompanionWindowIDProvider?(), mainID > 0 {
            ids.insert(mainID)
        }
        return ids
    }

    func isDropletOccluded(
        hostWindowID: Int,
        hostFrameCocoa: CGRect,
        hostPID: pid_t,
        windows: [ScreenWindowEntry],
        strictEdgeGuard: Bool
    ) -> Bool {
        if isDraggingAnchorProvider?() == true {
            return false
        }
        guard let anchorCocoa = anchorRectCocoaProvider?(hostFrameCocoa) else {
            return false
        }
        let targetCocoa = strictEdgeGuard ? anchorCocoa.insetBy(dx: -4, dy: -4) : anchorCocoa
        let targetQuartz = ScreenCoordinateConverter.cocoaToQuartz(
            rect: targetCocoa,
            primaryScreenHeight: WindowGeometryProbe.primaryScreenHeight()
        )
        let context = makeOcclusionContext(hostWindowID: hostWindowID, hostPID: hostPID)
        let ratio = strictEdgeGuard ? 0.01 : WindowOcclusionEvaluator.minOverlapRatio
        return WindowOcclusionEvaluator.isTargetOccluded(
            anchorRectQuartz: targetQuartz,
            context: context,
            windowsFrontToBack: windows,
            minOverlapRatio: ratio
        )
    }

    func reorderCompanionIfNeeded(
        snapshot: WindowGeometrySnapshot?,
        hostPID: pid_t,
        windows: [ScreenWindowEntry]
    ) {
        reorderCompanionIfNeeded(hostWindowID: snapshot?.windowID, hostPID: hostPID, windows: windows)
    }

    func reorderCompanionIfNeeded(
        hostWindowID: Int?,
        hostPID: pid_t,
        windows: [ScreenWindowEntry]
    ) {
        guard state.companionElevationMode == .attachedNormal,
              let hostID = hostWindowID else {
            return
        }
        let context = makeOcclusionContext(hostWindowID: hostID, hostPID: hostPID)
        if WindowOcclusionEvaluator.shouldReorderCompanionAboveHost(
            context: context,
            windowsFrontToBack: windows
        ) {
            onHostZOrderNeedsReorder?(hostID)
        }
    }

    /// 检测给定 Cocoa 屏幕点在当前 Z-Order 中是否已被宿主/伴随窗之前的前层窗口遮挡（防遮挡态误触悬停）
    public func isScreenPointOccludedBeforeHost(
        _ screenPointCocoa: CGPoint,
        hostWindowID overrideHostWindowID: Int? = nil
    ) -> Bool {
        guard let hostWindowID = overrideHostWindowID ?? state.hostWindowID else {
            return true
        }
        let topWin = NSWindow.windowNumber(at: screenPointCocoa, belowWindowWithWindowNumber: 0)
        if topWin > 0 && (topWin == hostWindowID || allCompanionWindowIDs().contains(topWin)) {
            return false
        }
        let pointQuartz = ScreenCoordinateConverter.cocoaToQuartz(
            point: screenPointCocoa,
            primaryScreenHeight: WindowGeometryProbe.primaryScreenHeight()
        )
        let context = makeOcclusionContext(hostWindowID: hostWindowID, hostPID: trackedHostPID)
        let windows = WindowGeometryProbe.readOnScreenWindowsFrontToBack()
        return WindowOcclusionEvaluator.isPointOccludedBeforeHost(
            pointQuartz: pointQuartz,
            context: context,
            windowsFrontToBack: windows
        )
    }

    /// 检测给定 Cocoa 屏幕矩形（如输入框顶部状态条或单个宿主萌宠）在当前 Z-Order 中是否已被宿主前方的外部窗口遮挡
    public func isScreenRectOccludedBeforeHost(
        _ screenRectCocoa: CGRect,
        hostWindowID overrideHostWindowID: Int? = nil,
        minOverlapRatio: Double = 0.15,
        safetyPaddingPt: CGFloat = 0,
        requireCenterHitShortcut: Bool = true
    ) -> Bool {
        guard let hostWindowID = overrideHostWindowID ?? state.hostWindowID else {
            return true
        }
        let targetCocoa = safetyPaddingPt > 0
            ? screenRectCocoa.insetBy(dx: -safetyPaddingPt, dy: -safetyPaddingPt)
            : screenRectCocoa
        let rectQuartz = ScreenCoordinateConverter.cocoaToQuartz(
            rect: targetCocoa,
            primaryScreenHeight: WindowGeometryProbe.primaryScreenHeight()
        )
        let context = makeOcclusionContext(hostWindowID: hostWindowID, hostPID: trackedHostPID)
        let windows = WindowGeometryProbe.readOnScreenWindowsFrontToBack()
        return WindowOcclusionEvaluator.isTargetOccluded(
            anchorRectQuartz: rectQuartz,
            context: context,
            windowsFrontToBack: windows,
            minOverlapRatio: minOverlapRatio,
            requireCenterHitShortcut: requireCenterHitShortcut
        )
    }
}
