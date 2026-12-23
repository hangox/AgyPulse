import AgyPulseCore
import AppKit
import Foundation

/// 单次多窗口探测与主目标选中结果批次
struct HostWindowProbeBatch {
    let primarySnapshot: WindowGeometrySnapshot?
    let candidates: [HostWindowCandidateSnapshot]
    let selectedWindowID: Int?
}

/// AntigravityWindowTracker 的多窗口枚举、焦点锁定、轻量稳态复用与 Z-Order 纠偏扩展
extension AntigravityWindowTracker {
    /// 探测多窗口宿主候选，按焦点记忆与防抢窗策略选出主目标并读取路由信号
    func probeHostBatch(
        pid: pid_t,
        onScreenWindows: [ScreenWindowEntry],
        trusted: Bool,
        isFrontAntigravity: Bool
    ) -> HostWindowProbeBatch {
        let candidates = enumerateHostCandidates(
            pid: pid,
            onScreenWindows: onScreenWindows,
            trusted: trusted
        )
        lastFullProbeCGWindowIDs = Set(filterLiveCGMainHostEntries(pid: pid, in: onScreenWindows).map(\.entry.windowID))
        let selectionCandidates = candidates.map { item in
            HostWindowSelectionCandidate(
                windowID: item.windowID,
                zOrderIndex: item.zOrderIndex,
                boundsQuartz: item.frameQuartz,
                isFocused: item.isFocused,
                isMain: item.isMain
            )
        }
        let selection = HostWindowSelectionPolicy.selectTargetHostWindow(
            candidates: selectionCandidates,
            isAntigravityActive: isFrontAntigravity,
            lastFocusedHostWindowID: lastFocusedHostWindowID
        )
        lastFocusedHostWindowID = selection.nextLastFocusedHostWindowID

        guard let selectedID = selection.selectedWindowID,
              let primary = candidates.first(where: { $0.windowID == selectedID }) else {
            if trusted { resetRouteStabilizerAndRecheck() }
            return HostWindowProbeBatch(primarySnapshot: nil, candidates: [], selectedWindowID: nil)
        }

        if state.hostWindowID != selectedID {
            routeStabilizer.reset()
            cancelTransientNilRouteRecheck()
            forceNextRouteProbe = true
            internalModalProbe.markNeedsImmediateProbe()
        }

        let primarySnapshot = WindowGeometrySnapshot(
            windowID: primary.windowID,
            frameCocoa: primary.frameCocoa,
            frameQuartz: primary.frameQuartz,
            title: primary.title,
            routeSignal: resolveRouteSignal(for: primary, trusted: trusted)
        )
        return HostWindowProbeBatch(
            primarySnapshot: primarySnapshot,
            candidates: candidates,
            selectedWindowID: selectedID
        )
    }

    /// 500ms 轻量遮挡轮询时验证所有可见宿主窗口是否保持位置稳定（无增删且位移 <= 1pt）
    func resolveCachedHostBatchIfSteady(
        pid: pid_t,
        onScreenWindows: [ScreenWindowEntry],
        isFrontAntigravity: Bool
    ) -> HostWindowProbeBatch? {
        guard canEvaluateSteadyHostBatch else { return nil }
        let liveHostEntries = filterLiveCGMainHostEntries(pid: pid, in: onScreenWindows)
        let liveIDs = Set(liveHostEntries.map(\.entry.windowID))
        let matchesCount = liveHostEntries.count == state.visibleHostWindows.count
        let matchesFullSnapshot = !lastFullProbeCGWindowIDs.isEmpty && liveIDs == lastFullProbeCGWindowIDs
        guard matchesCount || matchesFullSnapshot else { return nil }

        let knownIDs = Set(state.visibleHostWindows.map(\.windowID))
        let matchedEntries = matchesCount ? liveHostEntries : liveHostEntries.filter { knownIDs.contains($0.entry.windowID) }
        guard matchedEntries.count == state.visibleHostWindows.count,
              let candidates = buildSteadyHostCandidates(
                  liveEntries: matchedEntries,
                  isFrontAntigravity: isFrontAntigravity,
                  knownHostID: state.hostWindowID
              ),
              let knownHostID = state.hostWindowID,
              let primary = candidates.first(where: { $0.windowID == knownHostID }) else {
            return nil
        }
        let primarySnapshot = WindowGeometrySnapshot(
            windowID: primary.windowID,
            frameCocoa: primary.frameCocoa,
            frameQuartz: primary.frameQuartz,
            title: state.windowTitle,
            routeSignal: state.hostRouteSignal
        )
        return HostWindowProbeBatch(
            primarySnapshot: primarySnapshot,
            candidates: candidates,
            selectedWindowID: knownHostID
        )
    }

    /// 为多窗面板池中处于同层附着模式的伴随组件（水滴 / 状态条 / 萌宠）各自纠偏 Z-Order
    func reorderMultiWindowCompanionsIfNeeded(
        visibleHostWindows: [TrackedHostWindow],
        isAntigravityActive: Bool,
        primaryHostWindowID: Int?,
        hostPID: pid_t,
        windows: [ScreenWindowEntry]
    ) {
        guard companionWindowIDsForHostProvider != nil || companionWindowIDForHostProvider != nil else {
            return
        }
        let allCompanions = allCompanionWindowIDs()
        for host in visibleHostWindows {
            let isPrimaryHoverElevated = (host.windowID == primaryHostWindowID)
                && state.isPointerHoveringExposedHost
                && !host.isOccludedByFrontWindow
            let isFocusedActive = isAntigravityActive && host.isFocused && !host.isOccludedByFrontWindow
            guard !isFocusedActive, !isPrimaryHoverElevated else { continue }

            var hostCompanionIDs = companionWindowIDsForHostProvider?(host.windowID) ?? []
            if let petID = companionWindowIDForHostProvider?(host.windowID),
               petID > 0, !hostCompanionIDs.contains(petID) {
                hostCompanionIDs.append(petID)
            }
            let needsReorder = hostCompanionIDs.contains { companionID in
                // 只纠偏在屏实例。隐藏的接收窗、关闭的水滴由各自的显隐控制器负责恢复。
                guard companionID > 0, windows.contains(where: { $0.windowID == companionID }) else { return false }
                let context = WindowOcclusionContext(
                    hostWindowID: host.windowID,
                    hostPID: Int32(hostPID),
                    selfPID: ProcessInfo.processInfo.processIdentifier,
                    selfCompanionWindowID: companionID,
                    additionalCompanionWindowIDs: allCompanions.subtracting([companionID])
                )
                return WindowOcclusionEvaluator.shouldReorderCompanionAboveHost(
                    context: context,
                    windowsFrontToBack: windows
                )
            }
            if needsReorder {
                onHostZOrderNeedsReorder?(host.windowID)
            }
        }
    }
}

extension AntigravityWindowTracker {
    private var routeProbeIntervalNs: UInt64 {
        OverlayRestPolicy.isQuiet ? 12_000_000_000 : Self.routeProbeThrottleNs
    }

    private var canEvaluateSteadyHostBatch: Bool {
        guard permissionManager.isTrusted(),
              state.hostWindowID != nil,
              !state.visibleHostWindows.isEmpty else {
            return false
        }
        guard hostProvider.core.descriptor.supportsWindowURLRouteSignal else {
            return true
        }
        guard !forceNextRouteProbe else { return false }
        let nowNs = DispatchTime.now().uptimeNanoseconds
        return lastRouteProbeUptimeNs > 0
            && nowNs >= lastRouteProbeUptimeNs
            && (nowNs - lastRouteProbeUptimeNs) < routeProbeIntervalNs
    }

    private func enumerateHostCandidates(
        pid: pid_t,
        onScreenWindows: [ScreenWindowEntry],
        trusted: Bool
    ) -> [HostWindowCandidateSnapshot] {
        if trusted {
            ensureAXObserverAttached(for: pid)
            stopFallbackPollingTimer()
            syncOcclusionTimerState(shouldWatch: isRunning)
            let axCandidates = WindowGeometryProbe.enumerateAccessibilityHostWindows(
                pid: pid,
                windows: onScreenWindows,
                hostProvider: hostProvider
            )
            return axCandidates.isEmpty
                ? WindowGeometryProbe.enumerateCGWindowListHostWindows(pid: pid, windows: onScreenWindows)
                : axCandidates
        }
        resetRouteStabilizerAndRecheck()
        lastRouteProbeUptimeNs = 0
        detachAXObserver()
        stopOcclusionPollingTimer()
        ensureFallbackPollingTimerRunning()
        return WindowGeometryProbe.enumerateCGWindowListHostWindows(pid: pid, windows: onScreenWindows)
    }

    func resolveRouteSignal(for primary: HostWindowCandidateSnapshot, trusted: Bool) -> HostRouteSignal? {
        guard hostProvider.core.descriptor.supportsWindowURLRouteSignal else {
            forceNextRouteProbe = false
            return nil
        }
        guard trusted else { return nil }
        let nowNs = DispatchTime.now().uptimeNanoseconds
        guard let axElement = primary.axElement else {
            return applyStabilizedRouteSignal(probed: nil, nowNs: nowNs)
        }
        let shouldProbeRoute = forceNextRouteProbe
            || lastRouteProbeUptimeNs == 0
            || nowNs < lastRouteProbeUptimeNs
            || (nowNs - lastRouteProbeUptimeNs) >= routeProbeIntervalNs
        forceNextRouteProbe = false
        guard shouldProbeRoute else { return routeStabilizer.lastValidSignal }
        lastRouteProbeUptimeNs = nowNs
        let probed = WindowGeometryProbe.readAXWebAreaRouteSignal(
            from: axElement,
            windowFrameQuartz: primary.frameQuartz,
            windowTitle: primary.title
        )
        return applyStabilizedRouteSignal(probed: probed, nowNs: nowNs)
    }

    private func filterLiveCGMainHostEntries(
        pid: pid_t,
        in onScreenWindows: [ScreenWindowEntry]
    ) -> [(zIdx: Int, entry: ScreenWindowEntry)] {
        onScreenWindows.enumerated().compactMap { zIdx, entry in
            guard entry.ownerPID == Int32(pid),
                  entry.layer == 0,
                  entry.alpha > WindowOcclusionEvaluator.minVisibleAlpha,
                  entry.boundsQuartz.width >= WindowGeometryProbe.minMainWindowWidth,
                  entry.boundsQuartz.height >= WindowGeometryProbe.minMainWindowHeight else {
                return nil
            }
            return (zIdx, entry)
        }
    }

    private func buildSteadyHostCandidates(
        liveEntries: [(zIdx: Int, entry: ScreenWindowEntry)],
        isFrontAntigravity: Bool,
        knownHostID: Int?
    ) -> [HostWindowCandidateSnapshot]? {
        let screenHeight = WindowGeometryProbe.primaryScreenHeight()
        let previousByID = Dictionary(uniqueKeysWithValues: state.visibleHostWindows.map { ($0.windowID, $0) })
        var candidates: [HostWindowCandidateSnapshot] = []
        candidates.reserveCapacity(liveEntries.count)
        for item in liveEntries {
            guard let prev = previousByID[item.entry.windowID] else { return nil }
            let liveCocoa = ScreenCoordinateConverter.quartzToCocoa(
                rect: item.entry.boundsQuartz,
                primaryScreenHeight: screenHeight
            )
            guard abs(liveCocoa.minX - prev.frameCocoa.minX) <= 1.0,
                  abs(liveCocoa.minY - prev.frameCocoa.minY) <= 1.0,
                  abs(liveCocoa.width - prev.frameCocoa.width) <= 1.0,
                  abs(liveCocoa.height - prev.frameCocoa.height) <= 1.0 else {
                return nil
            }
            candidates.append(
                HostWindowCandidateSnapshot(
                    windowID: item.entry.windowID,
                    zOrderIndex: item.zIdx,
                    frameCocoa: liveCocoa,
                    frameQuartz: item.entry.boundsQuartz,
                    title: prev.title,
                    isFocused: isFrontAntigravity && (item.entry.windowID == knownHostID),
                    isMain: item.entry.windowID == knownHostID,
                    axElement: nil
                )
            )
        }
        return candidates
    }
}
