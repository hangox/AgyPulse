import AgyPulseCore
import AppKit
import Foundation

/// 双宿主串行读取窗口栈，复用同一份短期缓存。跨队列只传递不可变窗口条目。
private actor WindowStackReader {
    static let shared = WindowStackReader()

    func read(fresh: Bool) -> [ScreenWindowEntry] {
        let maxAge: UInt64 = fresh ? 8_000_000 : WindowGeometryProbe.defaultWindowListCacheTtlNs
        return Task.isCancelled ? [] : WindowGeometryProbe.readOnScreenWindowsFrontToBack(maxAgeNs: maxAge)
    }
}

/// AntigravityWindowTracker 的 AXWebArea.AXURL 路由信号节流采样、450ms 空窗稳态保护与点击交互 90ms 秒切扩展
extension AntigravityWindowTracker {
    /// 保底重扫 AXWebArea.AXURL 的最短周期（4.0s，防止后台轮询高频遍历 AX 树；点击/切窗仍保留 90ms 秒切）
    static let routeProbeThrottleNs: UInt64 = 4_000_000_000
    /// 外部事件（FSEvents / 刷新 / 抽屉展开）主动强制重探路由的冷却窗口（250ms）
    public static let forcedRouteRefreshCooldownNs: UInt64 = 250_000_000
    /// 空白新会话页被动收到后台 DB/WAL 写入时的路由重探冷却窗口（1.5s，防止后台流式输出诱发 4Hz AX 扫描风暴）
    public static let backgroundDBRouteRefreshCooldownNs: UInt64 = 1_500_000_000
    /// 最近发生宿主点击/提交交互后的快速路由纠偏时间窗（2.0s）
    public static let recentInteractionFastRouteWindowNs: UInt64 = 2_000_000_000
    /// 宿主窗口左键交互后的路由重检防抖延迟（90ms，覆盖 Electron SPA 切路由瞬间）
    public static let postInteractionRouteDelayNs: UInt64 = 90_000_000
    /// 遇瞬态空窗时调度重探 AXWebArea.AXURL 的延迟（140ms）
    static let transientNilRouteRecheckDelayNs: UInt64 = 140_000_000
    /// AXObserver 事件合并窗口（32ms，消除焦点/布局连发风暴造成的主线程同步重扫）
    static let axCoalesceDelayNs: UInt64 = 32_000_000
    /// AXTitleChanged 标题连发合并窗口（120ms，吸收流式输出时的标题高频抖动）
    static let axTitleCoalesceDelayNs: UInt64 = 120_000_000

    static func axRefreshDelay(titleOnly: Bool, now: UInt64, lastProbe: UInt64) -> UInt64 {
        guard titleOnly else { return axCoalesceDelayNs }
        guard lastProbe > 0, now >= lastProbe else { return axTitleCoalesceDelayNs }
        let elapsed = now - lastProbe
        let interval: UInt64 = 600_000_000
        return max(axTitleCoalesceDelayNs, interval - min(interval, elapsed))
    }

    /// AXObserver 通知回调触发：焦点/主窗/窗口生命周期事件 32ms 合并并重探模态；标题事件 120ms 合并且不打穿模态节流
    func handleAXObserverNotification(name notifName: String) {
        if notifName == (kAXMovedNotification as String)
            || notifName == (kAXResizedNotification as String),
           let hostID = state.hostWindowID {
            geometryBurst.submit(windowID: hostID, dragging: OverlayPointerMonitor.isLeftPressed()) { [weak self] in
                guard let self, self.isRunning, self.state.hostWindowID == hostID else { return }
                if self.state.visibleHostWindows.count == 1, !self.state.isSpaceTransitionActive,
                   let frame = WindowGeometryProbe.liveFrame(windowID: hostID, coalescing: true),
                   frame == self.state.hostFrameCocoa { return }
                self.onHostGeometryChangeDetected?(hostID)
                self.refreshGeometryFromWindowStack()
            }
            return
        }
        let isTitleChanged = notifName == (kAXTitleChangedNotification as String)
        let isFocusOrWindowChanged = notifName == (kAXFocusedWindowChangedNotification as String)
            || notifName == (kAXMainWindowChangedNotification as String)
            || notifName == (kAXWindowCreatedNotification as String)
            || notifName == (kAXWindowMiniaturizedNotification as String)
            || notifName == (kAXWindowDeminiaturizedNotification as String)
        // 仅抢占已经排队的标题事件，连续的焦点事件共用第一个 32ms 截止时间。
        if isFocusOrWindowChanged, !pendingAXBypassWindowCache {
            axCoalesceTask?.cancel()
            axCoalesceTask = nil
        }
        if isFocusOrWindowChanged {
            pendingAXForceRouteProbe = true
            pendingAXBypassWindowCache = true
            internalModalProbe.markNeedsImmediateProbe()
        } else if isTitleChanged {
            pendingAXForceRouteProbe = true
        } else {
            pendingAXBypassWindowCache = true
        }
        guard axCoalesceTask == nil else { return }
        let coalesceDelayNs = Self.axRefreshDelay(
            titleOnly: isTitleChanged, now: DispatchTime.now().uptimeNanoseconds, lastProbe: lastRouteProbeUptimeNs
        )
        axCoalesceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: coalesceDelayNs)
            guard !Task.isCancelled, let self, self.isRunning else { return }
            self.axCoalesceTask = nil
            let bypassCache = self.pendingAXBypassWindowCache
            self.pendingAXBypassWindowCache = false
            if self.pendingAXForceRouteProbe {
                self.pendingAXForceRouteProbe = false
                self.forceNextRouteProbe = true
            }
            self.scheduleAsyncWindowStateRefresh(bypassWindowListCache: bypassCache)
        }
    }

    /// 500ms 轻量遮挡轮询入口：所有可见宿主窗口位置尺寸稳态期间跳过跨进程 AX 枚举，仅在集合变化或失配时回退全量刷新
    func refreshLightweightOcclusionTick() {
        scheduleWindowStackRead(fresh: false)
    }

    /// 位移和层级事件只刷新窗口栈，宿主集合、焦点或路由失效时才补做 AX 枚举。
    func refreshGeometryFromWindowStack() {
        scheduleWindowStackRead(fresh: true)
    }

    private func scheduleWindowStackRead(fresh: Bool) {
        guard isRunning, !OverlayMotion.shared.suspended else { return }
        if occlusionRead != nil {
            if fresh { needsFreshStack = true }
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if !fresh, OverlayRestPolicy.isQuiet, !state.isSpaceTransitionActive, now - lastOcclusionUptime < 1.4 { return }
        lastOcclusionUptime = now
        occlusionRead = Task { [weak self, trackedHostPID] in
            let windows = await WindowStackReader.shared.read(fresh: fresh)
            guard !Task.isCancelled, let self else { return }
            self.occlusionRead = nil
            if self.needsFreshStack {
                self.needsFreshStack = false
                self.refreshGeometryFromWindowStack()
            }
            guard self.isRunning, self.trackedHostPID == trackedHostPID, !windows.isEmpty else { return }
            self.applyOcclusionTick(windows)
        }
    }

    func cancelOcclusionRead() {
        needsFreshStack = false
        occlusionRead?.cancel()
        occlusionRead = nil
    }

    private func detachParkedWindows(in stack: HostWindowStack) {
        guard !stack.thumbnailIDs.isEmpty,
              state.visibleHostWindows.contains(where: { stack.thumbnailIDs.contains($0.windowID) }) else { return }
        activeAsyncProbeTask?.cancel()
        if let id = state.hostWindowID, stack.thumbnailIDs.contains(id) {
            resetRouteStabilizerAndRecheck()
            internalModalProbe.reset()
            forceNextRouteProbe = true
        }
        publishIfChanged(state.removingThumbnails(stack.thumbnailIDs))
    }

    private func applyOcclusionTick(_ onScreenWindows: [ScreenWindowEntry]) {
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
        if handleSystemOverviewGuardIfNeeded(
            onScreenWindows: onScreenWindows,
            isAntigravityActive: isFrontAntigravity,
            trusted: trusted,
            isSettingsPreviewActive: isSettingsPreviewActive
        ) {
            return
        }

        let stack = WindowGeometryProbe.hostStack(pid: pid, windows: onScreenWindows)
        if stack.onlyThumbnails {
            hideStageManagerHosts(trusted: trusted, active: isFrontAntigravity, preview: isSettingsPreviewActive)
            return
        }
        detachParkedWindows(in: stack)
        guard !spaceTransitionGuard.isSuppressing, !state.isSpaceTransitionActive else {
            scheduleAsyncWindowStateRefresh(bypassWindowListCache: true)
            return
        }
        guard let steadyBatch = resolveCachedHostBatchIfSteady(
            stack: stack,
            isFrontAntigravity: isFrontAntigravity
        ) else {
            scheduleAsyncWindowStateRefresh(bypassWindowListCache: false)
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
        reorderCompanionIfNeeded(hostWindowID: batch.primarySnapshot?.windowID, hostPID: pid, windows: onScreenWindows)
        reorderMultiWindowCompanionsIfNeeded(
            visibleHostWindows: visibleHostWindows,
            isAntigravityActive: isFrontAntigravity,
            primaryHostWindowID: batch.selectedWindowID,
            hostPID: pid,
            windows: onScreenWindows
        )
    }

    /// 判断最近 `withinNs` 内是否发生过宿主点击或提交交互
    public func hasRecentHostInteraction(withinNs: UInt64 = recentInteractionFastRouteWindowNs) -> Bool {
        guard lastHostInteractionUptimeNs > 0 else { return false }
        let nowNs = DispatchTime.now().uptimeNanoseconds
        guard nowNs >= lastHostInteractionUptimeNs else { return false }
        return (nowNs - lastHostInteractionUptimeNs) <= withinNs
    }

    /// 外部信号（FSEvents 落盘、手动刷新或抽屉展开）触发路由立即纠偏（支持按信号类型传入冷却窗口）
    public func requestImmediateRouteRefreshIfNeeded(
        cooldownNs: UInt64 = forcedRouteRefreshCooldownNs,
        bypassCooldown: Bool = false
    ) {
        guard isRunning,
              permissionManager.isTrusted(),
              state.isHostWindowOnScreen,
              hostProvider.core.descriptor.supportsWindowURLRouteSignal else {
            return
        }
        let nowNs = DispatchTime.now().uptimeNanoseconds
        if !bypassCooldown,
           lastForcedRouteRefreshUptimeNs > 0,
           nowNs >= lastForcedRouteRefreshUptimeNs,
           (nowNs - lastForcedRouteRefreshUptimeNs) < cooldownNs {
            return
        }
        lastForcedRouteRefreshUptimeNs = nowNs
        forceNextRouteProbe = true
        scheduleAsyncWindowStateRefresh(bypassWindowListCache: false)
    }

    /// 检测到用户点击或激活宿主后，防抖 90ms 强制重读 AXWebArea.AXURL 实现 0.1s 级会话秒切
    public func scheduleRouteRefreshAfterInteraction(delayNs: UInt64 = postInteractionRouteDelayNs) {
        guard permissionManager.isTrusted(), state.isHostWindowOnScreen else {
            return
        }
        lastHostInteractionUptimeNs = DispatchTime.now().uptimeNanoseconds
        routeRecheckTask?.cancel()
        routeRecheckTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled, let self, self.isRunning else {
                return
            }
            self.forceNextRouteProbe = true
            self.internalModalProbe.markNeedsImmediateProbe()
            self.scheduleAsyncWindowStateRefresh(bypassWindowListCache: true)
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
            self.scheduleAsyncWindowStateRefresh(bypassWindowListCache: false)
        }
    }
}
