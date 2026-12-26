import AgyPulseCore
import CoreGraphics
import Dispatch
import Foundation

/// 跨线程传递给后台窗口探测执行器的纯值请求快照
struct HostWindowAsyncProbeRequest: Sendable {
    let pid: pid_t
    let trusted: Bool
    let isFrontAntigravity: Bool
    let primaryScreenHeight: CGFloat
    let windowListMaxAgeNs: UInt64
    let supportsRouteSignal: Bool
    let shouldProbeRoute: Bool
    let knownHostWindowID: Int?
    let lastFocusedHostWindowID: Int?
}

/// 后台窗口探测执行器返回的不可变批次结果
struct HostWindowAsyncProbeResult: @unchecked Sendable {
    let onScreenWindows: [ScreenWindowEntry]
    let candidates: [HostWindowCandidateSnapshot]
    let cgMainHostWindowIDs: Set<Int>
    let selectedWindowID: Int?
    let nextLastFocusedHostWindowID: Int?
    let didProbeRoute: Bool
    let probedRouteSignal: HostRouteSignal?
    let probedAtNs: UInt64
}

/// 按宿主隔离的后台串行窗口与 AX 探测执行器，避免阻塞主线程等待 WindowServer / 宿主 IPC
actor HostWindowProbeWorker {
    private static let antigravityQueue = DispatchSerialQueue(
        label: "AgyPulse.WindowProbe.antigravity",
        qos: .userInitiated
    )
    private static let codexQueue = DispatchSerialQueue(
        label: "AgyPulse.WindowProbe.codex",
        qos: .userInitiated
    )

    private nonisolated let queue: DispatchSerialQueue
    private let hostProvider: any HostWindowProvider

    nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    init(hostProvider: any HostWindowProvider) {
        self.hostProvider = hostProvider
        self.queue = hostProvider.core.descriptor.id == .codex
            ? Self.codexQueue
            : Self.antigravityQueue
    }

    func probe(_ request: HostWindowAsyncProbeRequest) -> HostWindowAsyncProbeResult? {
        guard !Task.isCancelled, request.pid > 0 else { return nil }
        let onScreenWindows = WindowGeometryProbe.readOnScreenWindowsFrontToBack(
            maxAgeNs: request.windowListMaxAgeNs
        )
        guard !Task.isCancelled else { return nil }
        let candidates = enumerateCandidates(request: request, onScreenWindows: onScreenWindows)
        guard !Task.isCancelled else { return nil }
        let selection = HostWindowSelectionPolicy.selectTargetHostWindow(
            candidates: candidates.map {
                HostWindowSelectionCandidate(
                    windowID: $0.windowID, zOrderIndex: $0.zOrderIndex,
                    boundsQuartz: $0.frameQuartz, isFocused: $0.isFocused, isMain: $0.isMain
                )
            },
            isAntigravityActive: request.isFrontAntigravity,
            lastFocusedHostWindowID: request.lastFocusedHostWindowID
        )
        let routeOutcome = probeRouteIfNeeded(
            request: request, candidates: candidates, selectedWindowID: selection.selectedWindowID
        )
        guard !Task.isCancelled else { return nil }
        return HostWindowAsyncProbeResult(
            onScreenWindows: onScreenWindows,
            candidates: candidates,
            cgMainHostWindowIDs: collectCGMainHostWindowIDs(pid: request.pid, in: onScreenWindows),
            selectedWindowID: selection.selectedWindowID,
            nextLastFocusedHostWindowID: selection.nextLastFocusedHostWindowID,
            didProbeRoute: routeOutcome.didProbe,
            probedRouteSignal: routeOutcome.signal,
            probedAtNs: DispatchTime.now().uptimeNanoseconds
        )
    }

    private func enumerateCandidates(
        request: HostWindowAsyncProbeRequest,
        onScreenWindows: [ScreenWindowEntry]
    ) -> [HostWindowCandidateSnapshot] {
        if request.trusted {
            let axCandidates = WindowGeometryProbe.enumerateAccessibilityHostWindows(
                pid: request.pid,
                windows: onScreenWindows,
                primaryScreenHeight: request.primaryScreenHeight,
                hostProvider: hostProvider
            )
            if !axCandidates.isEmpty { return axCandidates }
        }
        return WindowGeometryProbe.enumerateCGWindowListHostWindows(
            pid: request.pid,
            windows: onScreenWindows,
            primaryScreenHeight: request.primaryScreenHeight
        )
    }

    private func collectCGMainHostWindowIDs(pid: pid_t, in windows: [ScreenWindowEntry]) -> Set<Int> {
        Set(windows.compactMap { entry -> Int? in
            guard entry.ownerPID == Int32(pid),
                  entry.layer == 0,
                  entry.alpha > WindowOcclusionEvaluator.minVisibleAlpha,
                  entry.boundsQuartz.width >= WindowGeometryProbe.minMainWindowWidth,
                  entry.boundsQuartz.height >= WindowGeometryProbe.minMainWindowHeight else {
                return nil
            }
            return entry.windowID
        })
    }

    private func probeRouteIfNeeded(
        request: HostWindowAsyncProbeRequest,
        candidates: [HostWindowCandidateSnapshot],
        selectedWindowID: Int?
    ) -> (didProbe: Bool, signal: HostRouteSignal?) {
        guard let selectedID = selectedWindowID,
              let primary = candidates.first(where: { $0.windowID == selectedID }),
              request.supportsRouteSignal, request.trusted,
              request.shouldProbeRoute || request.knownHostWindowID != selectedID else {
            return (false, nil)
        }
        guard let axElement = primary.axElement else { return (true, nil) }
        let signal = WindowGeometryProbe.readAXWebAreaRouteSignal(
            from: axElement, windowFrameQuartz: primary.frameQuartz, windowTitle: primary.title
        )
        return (true, signal)
    }
}
