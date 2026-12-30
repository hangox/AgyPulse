import AgyPulseCore
import ApplicationServices
import CoreGraphics
import Foundation

/// Antigravity 宿主内部应用级模态弹窗（原生 Sheet、WebView 图片灯箱蒙层、居中 Dialog）四通道低开销探针
@MainActor
final class HostInternalModalProbe {
    private static let steadyProbeIntervalNs: UInt64 = 10_000_000_000
    private static let activeModalRecoveryIntervalNs: UInt64 = 800_000_000
    private static let forcedProbeMinIntervalNs: UInt64 = 600_000_000

    private let hostProvider: any HostWindowProvider
    private var cachedPID: pid_t = 0
    private var cachedHostWindowID: Int = 0
    private var worker: ModalWorker?
    private var pending: Task<Void, Never>?
    private var lastProbeUptimeNs: UInt64 = 0
    private var lastResult = false
    private var forceNextProbe = false
    private var currentFrame: CGRect = .zero
    private var wasActive = false

    init(hostProvider: any HostWindowProvider = AntigravityWindowProvider.shared) {
        self.hostProvider = hostProvider
    }

    func reset() {
        pending?.cancel()
        pending = nil
        worker = nil
        cachedPID = 0
        cachedHostWindowID = 0
        lastProbeUptimeNs = 0
        lastResult = false
        forceNextProbe = false
    }

    func markNeedsImmediateProbe() {
        forceNextProbe = true
    }

    func detectInternalModal(
        context: HostModalProbeContext, isHostActive: Bool,
        onChange: @escaping @MainActor (Bool) -> Void
    ) -> Bool {
        let pid = context.pid
        let hostWindowID = context.hostWindowID
        let hostFrameQuartz = context.hostFrameQuartz
        guard pid > 0, hostWindowID > 0 else {
            reset()
            return false
        }
        if cachedPID != pid || cachedHostWindowID != hostWindowID {
            reset()
            cachedPID = pid
            cachedHostWindowID = hostWindowID
            forceNextProbe = true
        }
        if currentFrame != hostFrameQuartz || wasActive != isHostActive {
            pending?.cancel()
            pending = nil
            currentFrame = hostFrameQuartz
            if isHostActive && !wasActive { lastProbeUptimeNs = 0 }
            wasActive = isHostActive
            if isHostActive { forceNextProbe = true }
        }
        // 系统文件面板可直接由当前窗口栈判定，不能等待异步 AX 回包。
        if HostWindowCandidateEvaluator.hasFrontSystemFilePanel(
            hostWindowID: hostWindowID, hostFrameQuartz: hostFrameQuartz, windowsFrontToBack: context.onScreenWindows
        ) {
            pending?.cancel()
            pending = nil
            lastResult = true
            forceNextProbe = true
            return true
        }
        guard pending == nil, isHostActive || lastResult else { return lastResult }
        let now = DispatchTime.now().uptimeNanoseconds
        let interval = forceNextProbe ? Self.forcedProbeMinIntervalNs
            : (lastResult ? Self.activeModalRecoveryIntervalNs : Self.steadyProbeIntervalNs)
        guard lastProbeUptimeNs == 0 || now &- lastProbeUptimeNs >= interval else { return lastResult }
        lastProbeUptimeNs = now
        forceNextProbe = false
        let reader = worker ?? ModalWorker(provider: hostProvider)
        worker = reader
        pending = Task { [weak self] in
            let result = await reader.detect(context)
            guard !Task.isCancelled, let self else { return }
            self.pending = nil
            guard !self.forceNextProbe, self.lastResult != result else { return }
            self.lastResult = result
            onChange(result)
        }
        return lastResult
    }
}
