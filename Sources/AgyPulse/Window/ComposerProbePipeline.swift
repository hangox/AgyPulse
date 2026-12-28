import AgyPulseCore
import AppKit
import Dispatch

/// 跨线程只传几何值和标志。主线程读取屏幕高度，窗口栈在后台按需查询。
struct ComposerProbeRequest: Sendable {
    let pid: pid_t
    let windowID: Int
    let frame: CGRect
    let active: Bool
    var rebind = false
    var popup = false
    var floating = false
    var reveal = false
    var barHeight = ComposerStatusBarLayoutCalculator.barHeight
    var pointer: CGPoint?
    var onBar = false
    var needsWindowList = false
    var popupIntent = ComposerPopupIntent.routine

    func merging(_ old: Self?) -> Self {
        guard let old, pid == old.pid, windowID == old.windowID else { return self }
        var next = self
        next.rebind = rebind || old.rebind
        next.popupIntent = popupIntent.merging(old.popupIntent)
        next.popup = popup || old.popup
        next.floating = floating || old.floating
        next.reveal = reveal || old.reveal
        return next
    }
}

/// 同一宿主的多窗探针共享串行执行器，每个窗口的 AX 句柄只在自己的 actor 内使用。
actor ComposerProbeWorker {
    private static let antigravity = DispatchSerialQueue(label: "AgyPulse.AX.antigravity", qos: .userInitiated)
    private static let codex = DispatchSerialQueue(label: "AgyPulse.AX.codex", qos: .userInitiated)
    private nonisolated let queue: DispatchSerialQueue
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }
    private let probe: ComposerGeometryProbe

    init(provider: any HostWindowProvider) {
        queue = provider.core.descriptor.id == .codex ? Self.codex : Self.antigravity
        probe = ComposerGeometryProbe(hostProvider: provider)
    }

    func resolve(_ request: ComposerProbeRequest, height: CGFloat) -> ComposerAnchorSnapshot? {
        guard !Task.isCancelled, request.pid > 0, request.pid != ProcessInfo.processInfo.processIdentifier else { return nil }
        probe.screenHeight = height
        let frame = ScreenCoordinateConverter.cocoaToQuartz(rect: request.frame, primaryScreenHeight: height)
        let snapshot = probe.probe(
            pid: request.pid, hostWindowID: request.windowID, hostFrameQuartz: frame,
            forceRebind: request.rebind, forcePopupCheck: request.popup, forceFloatingControlCheck: request.floating,
            isHostActive: request.active, expectedBarHeight: request.barHeight, pointerQuartz: request.pointer,
            isPointerOnStatusBar: request.onBar, popupIntent: request.popupIntent
        )
        // 遮挡判断仍以回到主线程时的最新窗口栈为准。只为需要遮挡判断的可见候选预读共享快照。
        if request.needsWindowList, snapshot?.isObscuredByPopup == false, !Task.isCancelled {
            _ = WindowGeometryProbe.readOnScreenWindowsFrontToBack()
        }
        return snapshot
    }
}

/// 每个窗口同时最多一次查询和一个可合并的待办。慢宿主延后重试，不在主线程同步等待。
@MainActor
final class ComposerProbePipeline {
    typealias Completion = @MainActor (ComposerProbeRequest, ComposerAnchorSnapshot?) -> Void
    private let provider: any HostWindowProvider
    private var worker: ComposerProbeWorker?
    private var queued: ComposerProbeRequest?
    private var handler: Completion?
    private var job: Task<Void, Never>?
    private var nextAllowed = 0.0
    private var generation = 0

    init(_ provider: any HostWindowProvider) { self.provider = provider }

    func invalidate() {
        generation &+= 1
        job?.cancel()
        job = nil
        queued = nil
        handler = nil
        worker = nil
        nextAllowed = 0
    }

    func enqueue(_ request: ComposerProbeRequest, completion: @escaping Completion) {
        queued = request.merging(queued)
        handler = completion
        schedule()
    }

    private func schedule() {
        guard queued != nil, job == nil else { return }
        let delay = max(0, nextAllowed - ProcessInfo.processInfo.systemUptime)
        job = Task { [weak self, generation] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard let self, !Task.isCancelled, generation == self.generation,
                  let input = self.queued, let completion = self.handler else { return }
            self.queued = nil
            self.handler = nil
            let worker = self.worker ?? ComposerProbeWorker(provider: self.provider)
            self.worker = worker
            let height = WindowGeometryProbe.primaryScreenHeight()
            let start = ProcessInfo.processInfo.systemUptime
            let result = await worker.resolve(input, height: height)
            guard generation == self.generation, !Task.isCancelled else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let elapsed = now - start
            // 无新几何变化时合并连续的布局、滚动、弹窗和点击尾次复测。
            let urgent = input.rebind || input.reveal || input.popup || input.floating
            let floor = result == nil || !input.active ? 0.4 : (urgent ? 0.2 : 0.32)
            self.nextAllowed = max(start + floor, now + (elapsed > 0.12 ? min(0.6, elapsed) : 0))
            self.job = nil
            if let newer = self.queued, newer.windowID != input.windowID || newer.pid != input.pid
                || newer.frame != input.frame || newer.active != input.active || newer.rebind {
                self.queued = newer.merging(input)
            } else if height == WindowGeometryProbe.primaryScreenHeight() {
                completion(input, result)
            } else {
                self.queued = (self.queued ?? input).merging(input)
            }
            self.schedule()
        }
    }
}
