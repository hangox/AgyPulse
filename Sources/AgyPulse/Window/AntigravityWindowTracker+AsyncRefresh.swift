import AgyPulseCore
import AppKit
import Foundation

/// AntigravityWindowTracker 后台异步窗口与 AX 探测调度扩展（避免主线程同步阻塞等待 IPC）
extension AntigravityWindowTracker {
    func syncTrackingChannelAndRefresh() {
        cancelAsyncWindowProbe()
        cancelOcclusionRead()
        guard !OverlayMotion.shared.suspended else {
            stopFallbackPollingTimer()
            resetTrackingToNoHost(trusted: state.isAccessibilityTrusted)
            return
        }
        if permissionManager.isTrusted() { stopFallbackPollingTimer() } else {
            stopOcclusionPollingTimer(); ensureFallbackPollingTimerRunning()
        }
        scheduleAsyncWindowStateRefresh(bypassWindowListCache: true)
    }

    /// 异步调度一次宿主窗口探测；在途期间自动合并待办并保证最后一次变更不丢失
    func scheduleAsyncWindowStateRefresh(bypassWindowListCache: Bool) {
        guard isRunning, !OverlayMotion.shared.suspended else { return }
        if activeAsyncProbeTask != nil {
            hasPendingAsyncRefresh = true
            pendingAsyncBypassCache = pendingAsyncBypassCache || bypassWindowListCache
            return
        }
        let trusted = permissionManager.isTrusted()
        let frontApp = NSWorkspace.shared.frontmostApplication
        guard let app = findRunningAntigravityApplication(preferredFrontApp: frontApp) else {
            resetTrackingToNoHost(trusted: trusted)
            return
        }
        let isFrontAntigravity = frontApp?.bundleIdentifier == targetBundleIdentifier
        let isSettingsPreviewActive = isSettingsWindowOpen
            && frontApp?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        let pid = app.processIdentifier
        trackedHostPID = pid
        syncAsyncChannelObservers(for: pid, trusted: trusted)
        let request = makeAsyncProbeRequest(
            pid: pid, trusted: trusted, isFrontAntigravity: isFrontAntigravity,
            bypassWindowListCache: bypassWindowListCache
        )
        launchAsyncProbeTask(
            request: request, pid: pid, trusted: trusted,
            isFrontAntigravity: isFrontAntigravity, isSettingsPreviewActive: isSettingsPreviewActive
        )
    }

    private func syncAsyncChannelObservers(for pid: pid_t, trusted: Bool) {
        if trusted {
            ensureAXObserverAttached(for: pid)
            stopFallbackPollingTimer()
            syncOcclusionTimerState(shouldWatch: isRunning)
        } else {
            resetRouteStabilizerAndRecheck()
            lastRouteProbeUptimeNs = 0
            detachAXObserver()
            stopOcclusionPollingTimer()
            ensureFallbackPollingTimerRunning()
        }
    }

    private func makeAsyncProbeRequest(
        pid: pid_t, trusted: Bool, isFrontAntigravity: Bool, bypassWindowListCache: Bool
    ) -> HostWindowAsyncProbeRequest {
        let supportsRoute = hostProvider.core.descriptor.supportsWindowURLRouteSignal
        let shouldProbeRoute = computeShouldProbeRouteForAsync(trusted: trusted, supportsRoute: supportsRoute)
        forceNextRouteProbe = false
        return HostWindowAsyncProbeRequest(
            pid: pid, trusted: trusted, isFrontAntigravity: isFrontAntigravity,
            primaryScreenHeight: WindowGeometryProbe.primaryScreenHeight(),
            windowListMaxAgeNs: bypassWindowListCache ? 0 : WindowGeometryProbe.defaultWindowListCacheTtlNs,
            supportsRouteSignal: supportsRoute, shouldProbeRoute: shouldProbeRoute,
            knownHostWindowID: state.hostWindowID, lastFocusedHostWindowID: lastFocusedHostWindowID
        )
    }

    private func launchAsyncProbeTask(
        request: HostWindowAsyncProbeRequest,
        pid: pid_t,
        trusted: Bool,
        isFrontAntigravity: Bool,
        isSettingsPreviewActive: Bool
    ) {
        let generation = asyncProbeGeneration
        let worker = hostProbeWorker
        activeAsyncProbeTask = Task { @MainActor [weak self] in
            let result = await worker.probe(request)
            guard let self else { return }
            let shouldFinish = self.asyncProbeGeneration == generation
            if shouldFinish { self.activeAsyncProbeTask = nil }
            if !Task.isCancelled, shouldFinish, self.isRunning, !OverlayMotion.shared.suspended,
               self.trackedHostPID == pid, let result {
                self.applyAsyncProbeResult(
                    result, pid: pid, trusted: trusted,
                    isFrontAntigravity: isFrontAntigravity, isSettingsPreviewActive: isSettingsPreviewActive
                )
            }
            self.drainPendingAsyncRefreshIfNeeded()
        }
    }

    func cancelAsyncWindowProbe() {
        asyncProbeGeneration &+= 1
        activeAsyncProbeTask?.cancel()
        activeAsyncProbeTask = nil
        hasPendingAsyncRefresh = false
        pendingAsyncBypassCache = false
        pendingAXBypassWindowCache = false
    }

    private func computeShouldProbeRouteForAsync(trusted: Bool, supportsRoute: Bool) -> Bool {
        guard trusted, supportsRoute else { return false }
        let nowNs = DispatchTime.now().uptimeNanoseconds
        let intervalNs = OverlayRestPolicy.isQuiet ? 12_000_000_000 : Self.routeProbeThrottleNs
        return forceNextRouteProbe
            || lastRouteProbeUptimeNs == 0
            || nowNs < lastRouteProbeUptimeNs
            || (nowNs - lastRouteProbeUptimeNs) >= intervalNs
    }

    private func drainPendingAsyncRefreshIfNeeded() {
        guard isRunning, hasPendingAsyncRefresh else { return }
        let bypass = pendingAsyncBypassCache
        hasPendingAsyncRefresh = false
        pendingAsyncBypassCache = false
        scheduleAsyncWindowStateRefresh(bypassWindowListCache: bypass)
    }

    private func applyAsyncProbeResult(
        _ result: HostWindowAsyncProbeResult,
        pid: pid_t,
        trusted: Bool,
        isFrontAntigravity: Bool,
        isSettingsPreviewActive: Bool
    ) {
        if handleSystemOverviewGuardIfNeeded(
            onScreenWindows: result.onScreenWindows,
            isAntigravityActive: isFrontAntigravity,
            trusted: trusted,
            isSettingsPreviewActive: isSettingsPreviewActive
        ) {
            return
        }

        if result.onlyThumbnails {
            hideStageManagerHosts(trusted: trusted, active: isFrontAntigravity, preview: isSettingsPreviewActive)
            return
        }
        lastFullProbeCGWindowIDs = result.cgMainHostWindowIDs
        lastFocusedHostWindowID = result.nextLastFocusedHostWindowID

        let batch = resolveAsyncBatch(result, trusted: trusted)
        if applySpaceTransitionGuardIfNeeded(
            snapshot: batch.primarySnapshot,
            isAntigravityActive: isFrontAntigravity,
            trusted: trusted,
            isSettingsPreviewActive: isSettingsPreviewActive
        ) {
            return
        }
        performPreemptiveZOrderOrElevationIfNeeded(
            isFrontAntigravity: isFrontAntigravity,
            hostPID: pid,
            windows: result.onScreenWindows
        )
        publishSnapshotAndSyncZOrder(
            batch: batch,
            pid: pid,
            onScreenWindows: result.onScreenWindows,
            isFrontAntigravity: isFrontAntigravity,
            isSettingsPreviewActive: isSettingsPreviewActive
        )
    }

    private func resolveAsyncBatch(_ result: HostWindowAsyncProbeResult, trusted: Bool) -> HostWindowProbeBatch {
        if let selectedID = result.selectedWindowID,
           let primary = result.candidates.first(where: { $0.windowID == selectedID }) {
            let routeSignal = resolveAsyncRouteSignal(result, selectedID: selectedID, trusted: trusted)
            let snapshot = WindowGeometrySnapshot(
                windowID: primary.windowID,
                frameCocoa: primary.frameCocoa,
                frameQuartz: primary.frameQuartz,
                title: primary.title,
                routeSignal: routeSignal
            )
            return HostWindowProbeBatch(
                primarySnapshot: snapshot,
                candidates: result.candidates,
                selectedWindowID: selectedID
            )
        } else {
            if trusted { resetRouteStabilizerAndRecheck() }
            return HostWindowProbeBatch(primarySnapshot: nil, candidates: [], selectedWindowID: nil)
        }
    }

    /// 卡片仍在当前桌面，保留宿主观察器，避免把缩略图误当成跨空间切换反复重试。
    func hideStageManagerHosts(trusted: Bool, active: Bool, preview: Bool) {
        if state.isHostWindowOnScreen || !state.visibleHostWindows.isEmpty {
            activeAsyncProbeTask?.cancel()
            resetRouteStabilizerAndRecheck()
            internalModalProbe.reset()
            lastFullProbeCGWindowIDs = []
        }
        resetSpaceTransitionGuard()
        publishIfChanged(TrackedWindowState(
            isAntigravityActive: active, hostFrameCocoa: nil, windowTitle: nil,
            isAccessibilityTrusted: trusted, isSettingsPreviewActive: preview
        ))
    }

    private func resolveAsyncRouteSignal(
        _ result: HostWindowAsyncProbeResult,
        selectedID: Int,
        trusted: Bool
    ) -> HostRouteSignal? {
        if state.hostWindowID != selectedID {
            routeStabilizer.reset()
            cancelTransientNilRouteRecheck()
            internalModalProbe.markNeedsImmediateProbe()
        }
        guard hostProvider.core.descriptor.supportsWindowURLRouteSignal, trusted else {
            return nil
        }
        if result.didProbeRoute {
            lastRouteProbeUptimeNs = result.probedAtNs
            return applyStabilizedRouteSignal(probed: result.probedRouteSignal, nowNs: result.probedAtNs)
        }
        return routeStabilizer.lastValidSignal
    }
}
