import AgyPulseCore
import AppKit
import Foundation

/// AntigravityWindowTracker 的 AXWebArea.AXURL 路由信号节流采样、450ms 空窗稳态保护与点击交互 90ms 秒切扩展
extension AntigravityWindowTracker {
    /// 保底重扫 AXWebArea.AXURL 的最短周期（2.0s，防止后台轮询高频遍历 AX 树；点击/切窗仍保留 90ms 秒切）
    static let routeProbeThrottleNs: UInt64 = 2_000_000_000
    /// 宿主窗口左键交互后的路由重检防抖延迟（90ms，覆盖 Electron SPA 切路由瞬间）
    static let postInteractionRouteDelayNs: UInt64 = 90_000_000
    /// 遇瞬态空窗时调度重探 AXWebArea.AXURL 的延迟（140ms）
    static let transientNilRouteRecheckDelayNs: UInt64 = 140_000_000
    /// AXObserver 事件合并窗口（32ms，消除焦点/布局连发风暴造成的主线程同步重扫）
    static let axCoalesceDelayNs: UInt64 = 32_000_000
    /// AXTitleChanged 标题连发合并窗口（120ms，吸收流式输出时的标题高频抖动）
    static let axTitleCoalesceDelayNs: UInt64 = 120_000_000

    /// AXObserver 通知回调触发：焦点/主窗/窗口生命周期事件 32ms 合并并重探模态；标题事件 120ms 合并且不打穿模态节流
    func handleAXObserverNotification(name notifName: String) {
        if notifName == (kAXMovedNotification as String)
            || notifName == (kAXResizedNotification as String),
           let hostID = state.hostWindowID {
            onHostGeometryChangeDetected?(hostID)
        }
        let isTitleChanged = notifName == (kAXTitleChangedNotification as String)
        let isFocusOrWindowChanged = notifName == (kAXFocusedWindowChangedNotification as String)
            || notifName == (kAXMainWindowChangedNotification as String)
            || notifName == (kAXWindowCreatedNotification as String)
            || notifName == (kAXWindowMiniaturizedNotification as String)
            || notifName == (kAXWindowDeminiaturizedNotification as String)
        if isFocusOrWindowChanged {
            pendingAXForceRouteProbe = true
            internalModalProbe.markNeedsImmediateProbe()
        } else if isTitleChanged {
            pendingAXForceRouteProbe = true
        }
        guard axCoalesceTask == nil else { return }
        let coalesceDelayNs = isTitleChanged && !isFocusOrWindowChanged
            ? Self.axTitleCoalesceDelayNs
            : Self.axCoalesceDelayNs
        axCoalesceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: coalesceDelayNs)
            guard !Task.isCancelled, let self, self.isRunning else { return }
            self.axCoalesceTask = nil
            if self.pendingAXForceRouteProbe {
                self.pendingAXForceRouteProbe = false
                self.forceNextRouteProbe = true
            }
            self.refreshWindowStateFromActiveChannel(bypassWindowListCache: true)
        }
    }

    /// 500ms 轻量遮挡轮询入口：所有可见宿主窗口位置尺寸稳态期间跳过跨进程 AX 枚举，仅在集合变化或失配时回退全量刷新
    func refreshLightweightOcclusionTick() {
        let trusted = permissionManager.isTrusted()
        let frontApp = NSWorkspace.shared.frontmostApplication
        let isFrontAntigravity = frontApp?.bundleIdentifier == Self.targetBundleIdentifier
        let isFrontSelf = frontApp?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        let isSettingsPreviewActive = isSettingsWindowOpen && isFrontSelf

        guard let app = findRunningAntigravityApplication(preferredFrontApp: frontApp) else {
            resetTrackingToNoHost(trusted: trusted)
            return
        }

        let pid = app.processIdentifier
        trackedHostPID = pid
        let onScreenWindows = WindowGeometryProbe.readOnScreenWindowsFrontToBack()
        if handleSystemOverviewGuardIfNeeded(
            onScreenWindows: onScreenWindows,
            isAntigravityActive: isFrontAntigravity,
            trusted: trusted,
            isSettingsPreviewActive: isSettingsPreviewActive
        ) {
            return
        }

        guard !spaceTransitionGuard.isSuppressing, !state.isSpaceTransitionActive else {
            refreshWindowStateFromActiveChannel(bypassWindowListCache: true)
            return
        }
        guard let steadyBatch = resolveCachedHostBatchIfSteady(
            pid: pid,
            onScreenWindows: onScreenWindows,
            isFrontAntigravity: isFrontAntigravity
        ) else {
            refreshWindowStateFromActiveChannel(bypassWindowListCache: false)
            return
        }

        performPreemptiveZOrderOrElevationIfNeeded(
            isFrontAntigravity: isFrontAntigravity,
            hostPID: pid,
            windows: onScreenWindows
        )
        publishSnapshotAndSyncZOrder(
            batch: steadyBatch,
            pid: pid,
            onScreenWindows: onScreenWindows,
            isFrontAntigravity: isFrontAntigravity,
            isSettingsPreviewActive: isSettingsPreviewActive
        )
    }

    /// 统一计算悬停预抬升、多窗独立遮挡与模态并发布 TrackedWindowState 及全池 Z-Order 纠偏
    func publishSnapshotAndSyncZOrder(
        batch: HostWindowProbeBatch,
        pid: pid_t,
        onScreenWindows: [ScreenWindowEntry],
        isFrontAntigravity: Bool,
        isSettingsPreviewActive: Bool
    ) {
        let trusted = permissionManager.isTrusted()
        let (hoveringExposedHost, occluded) = evaluatePointerHoverAndOcclusion(
            snapshot: batch.primarySnapshot,
            isFrontAntigravity: isFrontAntigravity,
            hostPID: pid,
            windows: onScreenWindows
        )
        let internalModalActive = evaluateHostInternalModal(
            snapshot: batch.primarySnapshot,
            hostPID: pid,
            trusted: trusted,
            onScreenWindows: onScreenWindows,
            isHostActive: isFrontAntigravity
        )
        let visibleHostWindows = buildVisibleHostWindows(
            from: batch,
            primaryOccluded: occluded,
            hostPID: pid,
            onScreenWindows: onScreenWindows,
            isFrontAntigravity: isFrontAntigravity
        )

        publishIfChanged(
            TrackedWindowState(
                isAntigravityActive: isFrontAntigravity,
                hostWindowID: batch.primarySnapshot?.windowID,
                hostFrameCocoa: batch.primarySnapshot?.frameCocoa,
                windowTitle: batch.primarySnapshot?.title,
                hostRouteSignal: batch.primarySnapshot?.routeSignal,
                isAccessibilityTrusted: trusted,
                isOccludedByFrontWindow: occluded,
                isPointerHoveringExposedHost: hoveringExposedHost,
                isSettingsPreviewActive: isSettingsPreviewActive,
                isSystemDesktopOverviewActive: false,
                isSpaceTransitionActive: false,
                isHostInternalModalActive: internalModalActive,
                visibleHostWindows: visibleHostWindows
            )
        )
        reorderCompanionIfNeeded(snapshot: batch.primarySnapshot, hostPID: pid, windows: onScreenWindows)
        reorderMultiWindowCompanionsIfNeeded(
            visibleHostWindows: visibleHostWindows,
            isAntigravityActive: isFrontAntigravity,
            primaryHostWindowID: batch.selectedWindowID,
            hostPID: pid,
            windows: onScreenWindows
        )
    }

    /// 检测到用户点击或激活宿主后，防抖 90ms 强制重读 AXWebArea.AXURL 实现 0.1s 级会话秒切
    public func scheduleRouteRefreshAfterInteraction() {
        guard permissionManager.isTrusted(), state.isHostWindowOnScreen else {
            return
        }
        routeRecheckTask?.cancel()
        routeRecheckTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.postInteractionRouteDelayNs)
            guard !Task.isCancelled, let self, self.isRunning else {
                return
            }
            self.forceNextRouteProbe = true
            self.internalModalProbe.markNeedsImmediateProbe()
            self.refreshWindowStateFromActiveChannel()
        }
    }

    func applyStabilizedRouteSignal(probed: HostRouteSignal?, nowNs: UInt64) -> HostRouteSignal? {
        let stabilized = routeStabilizer.stabilize(probed: probed, nowNs: nowNs)
        if stabilized.shouldScheduleRecheck {
            scheduleTransientNilRouteRecheckIfNeeded()
        } else {
            cancelTransientNilRouteRecheck()
        }
        return stabilized.effectiveSignal
    }

    func resetRouteStabilizerAndRecheck() {
        routeStabilizer.reset()
        cancelTransientNilRouteRecheck()
    }

    func cancelTransientNilRouteRecheck() {
        transientNilRecheckTask?.cancel()
        transientNilRecheckTask = nil
    }
}

private extension AntigravityWindowTracker {
    func buildVisibleHostWindows(
        from batch: HostWindowProbeBatch,
        primaryOccluded: Bool,
        hostPID: pid_t,
        onScreenWindows: [ScreenWindowEntry],
        isFrontAntigravity: Bool
    ) -> [TrackedHostWindow] {
        batch.candidates.map { candidate in
            let isSelected = candidate.windowID == batch.selectedWindowID
            let isCandidateOccluded: Bool = if isSelected {
                primaryOccluded
            } else {
                isDropletOccluded(
                    hostWindowID: candidate.windowID,
                    hostFrameCocoa: candidate.frameCocoa,
                    hostPID: hostPID,
                    windows: onScreenWindows,
                    strictEdgeGuard: false
                )
            }
            return TrackedHostWindow(
                windowID: candidate.windowID,
                frameCocoa: candidate.frameCocoa,
                frameQuartz: candidate.frameQuartz,
                title: candidate.title,
                isFocused: isFrontAntigravity && isSelected,
                isOccludedByFrontWindow: isCandidateOccluded
            )
        }
    }

    func scheduleTransientNilRouteRecheckIfNeeded() {
        guard isRunning,
              permissionManager.isTrusted(),
              transientNilRecheckTask == nil else {
            return
        }
        transientNilRecheckTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.transientNilRouteRecheckDelayNs)
            guard !Task.isCancelled,
                  let self,
                  self.isRunning,
                  self.permissionManager.isTrusted() else {
                return
            }
            self.transientNilRecheckTask = nil
            self.forceNextRouteProbe = true
            self.internalModalProbe.markNeedsImmediateProbe()
            self.refreshWindowStateFromActiveChannel()
        }
    }
}
