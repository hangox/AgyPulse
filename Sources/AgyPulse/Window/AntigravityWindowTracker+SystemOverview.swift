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
        cancelAsyncWindowProbe()
        cancelHoverRecheck()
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

    /// 激活快路径优先基于可见窗口栈做零 AX 前置提层。同层纠偏统一在状态发布后执行。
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
        }
    }

    private func topWindowID(atCocoaPoint point: CGPoint, in windows: [ScreenWindowEntry]) -> Int {
        let pointQuartz = ScreenCoordinateConverter.cocoaToQuartz(
            point: point,
            primaryScreenHeight: WindowGeometryProbe.primaryScreenHeight()
        )
        return WindowOcclusionEvaluator.topWindowID(at: pointQuartz, in: windows)
    }

    /// 同步评估指针是否悬停于后台宿主裸露区以及水滴自身的遮挡状态
    func evaluatePointerHoverAndOcclusion(
        snapshot: WindowGeometrySnapshot?,
        isFrontAntigravity: Bool,
        hostPID: pid_t,
        windows: [ScreenWindowEntry]
    ) -> (isHoveringExposedHost: Bool, isOccluded: Bool) {
        guard let snapshot, let hostWindowID = snapshot.windowID else { return (false, false) }
        let hoveringHost: Bool
        if !isFrontAntigravity {
            let topWin = topWindowID(atCocoaPoint: NSEvent.mouseLocation, in: windows)
            let preserveClick = state.isPointerHoveringExposedHost && (NSEvent.pressedMouseButtons & 1) != 0
            hoveringHost = CompanionWindowElevationPolicy.evaluatePointerHoverElevation(
                topWindowIDAtPointer: topWin, hostWindowID: hostWindowID,
                companionWindowIDs: allCompanionWindowIDs(),
                pressedMouseButtons: NSEvent.pressedMouseButtons, isMouseDownEvent: preserveClick
            )
        } else {
            hoveringHost = false
        }
        let occluded = isDropletOccluded(
            hostWindowID: hostWindowID, hostFrameCocoa: snapshot.frameCocoa,
            hostPID: hostPID, windows: windows, strictEdgeGuard: !isFrontAntigravity && hoveringHost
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

        let cachedWindows: [ScreenWindowEntry]? = isMouseDownEvent
            ? nil
            : WindowGeometryProbe.readOnScreenWindowsFrontToBack(maxAgeNs: 250_000_000)
        let topWin = cachedWindows.map { topWindowID(atCocoaPoint: screenPointCocoa, in: $0) }
            ?? NSWindow.windowNumber(at: screenPointCocoa, belowWindowWithWindowNumber: 0)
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
            let windows = cachedWindows ?? WindowGeometryProbe.readOnScreenWindowsFrontToBack(maxAgeNs: 0)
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
            cancelHoverRecheck()
            if state.isPointerHoveringExposedHost {
                var cleared = state
                cleared.isPointerHoveringExposedHost = false
                publishIfChanged(cleared)
            }
            return true
        }

        let nowNs = DispatchTime.now().uptimeNanoseconds
        // 快速移动也必须合并。尾部重读实际位置以免漏掉最后一次进出，按下即时命中。
        let deadline = lastHoverPreElevationCheckUptimeNs + 40_000_000
        if !isMouseDownEvent, nowNs < deadline {
            if hoverRecheck == nil {
                hoverRecheck = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: deadline - nowNs)
                    guard !Task.isCancelled, let self else { return }
                    self.hoverRecheck = nil
                    self.updatePointerHoverPreElevation(
                        at: NSEvent.mouseLocation, pressedMouseButtons: NSEvent.pressedMouseButtons, isMouseDownEvent: false
                    )
                }
            }
            return true
        }
        cancelHoverRecheck()
        lastHoverPreElevationCheckUptimeNs = nowNs
        return false
    }

    func cancelHoverRecheck() {
        hoverRecheck?.cancel()
        hoverRecheck = nil
        lastHoverPreElevationCheckUptimeNs = 0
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
        let context = HostModalProbeContext(
            pid: hostPID, hostWindowID: hostWindowID, hostFrameQuartz: snapshot.frameQuartz, onScreenWindows: onScreenWindows
        )
        return internalModalProbe.detectInternalModal(context: context, isHostActive: isHostActive) { [weak self] detected in
            guard let self, self.isRunning, self.currentHostPID == hostPID, self.state.hostWindowID == hostWindowID,
                  self.state.hostFrameCocoa == snapshot.frameCocoa, self.state.isAccessibilityTrusted,
                  !self.state.isSpaceTransitionActive, !self.state.isSystemDesktopOverviewActive else { return }
            var next = self.state
            next.isHostInternalModalActive = detected
            self.publishIfChanged(next)
        }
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
        hostWindowID: Int?,
        hostPID: pid_t,
        windows: [ScreenWindowEntry]
    ) {
        guard companionWindowIDsForHostProvider == nil, companionWindowIDForHostProvider == nil,
              state.companionElevationMode == .attachedNormal,
              let hostID = hostWindowID else {
            return
        }
        let context = makeOcclusionContext(hostWindowID: hostID, hostPID: hostPID)
        guard let number = context.selfCompanionWindowID, windows.contains(where: { $0.windowID == number }) else { return }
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
