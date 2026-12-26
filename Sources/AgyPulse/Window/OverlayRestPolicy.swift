import AppKit

/// 多宿主共用输入时钟，不在每个窗口的每一帧查询事件源。仅静置停表期间需要唤醒检查。
@MainActor
enum OverlayRestPolicy {
    private static var nextCheck: TimeInterval = 0
    private static var quiet = false
    private static var waitingForInput = false
    private static var localMonitor: Any?
    private static var tokens: [UUID] = []

    static let ambientInterval = 0.125

    /// 低频伴随动画无需订阅每次垂直同步。窗口隐藏、静置或进入交互时由视图销毁。
    static func ambientTimer<View: NSView>(for view: View, _ tick: @escaping @MainActor @Sendable (View) -> Void) -> Timer {
        let timer = Timer(timeInterval: ambientInterval, repeats: true) { [weak view] timer in
            guard let view else { timer.invalidate(); return }
            MainActor.assumeIsolated { tick(view) }
        }
        timer.tolerance = 0.012
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    static var isQuiet: Bool {
        let now = ProcessInfo.processInfo.systemUptime
        if now >= nextCheck {
            nextCheck = now + 0.25
            quiet = secondsWithoutInput >= 8
        }
        return quiet
    }

    /// 低频兜底仍负责捕获漏报的文件变动；宿主切换和主动刷新不走该节流。
    static func telemetryInterval(working: Bool, foreground: Bool, active: UInt64, idle: UInt64) -> UInt64 {
        if working { return foreground ? active : idle }
        return foreground && !isQuiet ? idle : 8_000_000_000
    }

    static var secondsWithoutInput: TimeInterval {
        let events: [CGEventType] = [.mouseMoved, .leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel, .leftMouseDragged]
        return events.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0
    }

    /// 复用全局事件监听，静置期间不再每半秒轮询键鼠。
    static func watchForInput() {
        guard !waitingForInput, !OverlayMotion.shared.suspended else { return }
        waitingForInput = true
        let monitor = OverlayPointerMonitor.shared
        tokens = [
            monitor.observe(includingDrags: true) { _ in resume() },
            monitor.observeMouseDown { _ in resume() },
            monitor.observeKeyDown { _, _ in resume() },
            monitor.observeScrollWheel { resume() }
        ]
        localMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDragged, .leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]
        ) { event in
            MainActor.assumeIsolated { resume() }
            return event
        }
    }

    static func stopWatching() {
        waitingForInput = false
        for token in tokens { OverlayPointerMonitor.shared.remove(token) }
        tokens.removeAll()
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        localMonitor = nil
    }

    static func resume() {
        guard waitingForInput else { return }
        stopWatching()
        quiet = false
        nextCheck = ProcessInfo.processInfo.systemUptime + 0.25
        OverlayMotion.shared.refresh()
        for roof in OverlayPerformance.shared.roofs.allObjects where roof.quietHold {
            roof.updateTimerAndRenderIfNeeded()
        }
        for corner in OverlayPerformance.shared.corners.allObjects where corner.quietSince != nil {
            corner.wakeFromSleepHold()
        }
    }
}
