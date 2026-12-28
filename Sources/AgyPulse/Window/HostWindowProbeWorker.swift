import AgyPulseCore
import ApplicationServices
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
    let onlyThumbnails: Bool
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
    private struct RecentArea {
        let window: AXUIElement
        let area: AXUIElement
        let id: Int
        let pid: pid_t
        let expires: TimeInterval
        let identity: AreaIdentity
    }
    private var recentArea: RecentArea?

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
        let stack = WindowGeometryProbe.hostStack(pid: request.pid, windows: onScreenWindows)
        let candidates = stack.onlyThumbnails ? [] : enumerateCandidates(request: request, onScreenWindows: onScreenWindows)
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
            cgMainHostWindowIDs: Set(stack.candidates.map(\.entry.windowID)),
            onlyThumbnails: stack.onlyThumbnails,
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
        guard let axElement = primary.axElement else { recentArea = nil; return (true, nil) }
        // 连续点击复用短期主页面句柄，绝不缓存会话结果。标题、网址、可见范围和子节点每次都重读。
        let now = ProcessInfo.processInfo.systemUptime
        if let recentArea, recentArea.pid == request.pid, recentArea.id == selectedID,
           now < recentArea.expires, CFEqual(recentArea.window, axElement) {
            let candidate = WindowGeometryProbe.makeRouteCandidate(from: recentArea.area)
            if recentArea.identity.matches(candidate, window: primary.frameQuartz, title: primary.title),
               hostProvider.core.descriptor.isPrimaryHostWebAreaURL(candidate.url),
               let signal = HostWebAreaRouteSelector.selectBestRouteSignal(
                   from: [candidate], windowFrameQuartz: primary.frameQuartz, windowTitle: primary.title
               ) { return (true, signal) }
        }
        recentArea = nil
        let signal = WindowGeometryProbe.readAXWebAreaRouteSignal(
            from: axElement, windowFrameQuartz: primary.frameQuartz, windowTitle: primary.title
        ) { area, candidate in
            let identity = AreaIdentity(window: primary.frameQuartz, title: primary.title, pageTitle: candidate.title)
            self.recentArea = RecentArea(
                window: axElement, area: area, id: selectedID, pid: request.pid, expires: now + 2, identity: identity
            )
        }
        return (true, signal)
    }

    /// 单一主页面的原生窗口标题与网页标题可能不同。仅在两端标题和窗口几何均未改变时复用已验证的页面。
    struct AreaIdentity {
        let window: CGRect
        let title: String?
        let pageTitle: String?

        func matches(_ candidate: HostWebAreaRouteCandidate, window frame: CGRect, title current: String?) -> Bool {
            guard frame == window, let title, !title.isEmpty, title == current, pageTitle == candidate.title else { return false }
            return HostWindowProbeWorker.matchesMainArea(candidate, window: frame, title: pageTitle)
        }
    }

    static func matchesMainArea(_ candidate: HostWebAreaRouteCandidate, window: CGRect, title: String?) -> Bool {
        guard let title, !title.isEmpty, candidate.title == title, candidate.hasChildren,
              let frame = candidate.frameQuartz, !window.isEmpty else { return false }
        let visible = window.intersection(frame)
        return visible.width >= 0.88 * window.width && visible.height >= 0.88 * window.height
    }
}
