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

    /// 以同一时间原点对齐不同窗口的常驻帧，8、12、16 Hz 每四分之一秒同拍。
    /// 首拍不立即重绘刚刚提交的画面。定时器仍按各自原间隔重复，拖拽与弹簧独立。
    static func nextFrameDate(interval: TimeInterval, now: Date = Date()) -> Date {
        let tick = floor(now.timeIntervalSinceReferenceDate / interval) + 1
        return Date(timeIntervalSinceReferenceDate: tick * interval)
    }

    static func frameTimer(interval: TimeInterval, tick: @escaping @Sendable (Timer) -> Void) -> Timer {
        Timer(fire: nextFrameDate(interval: interval), interval: interval, repeats: true, block: tick)
    }

    private static var ambientClock: Timer?
    private static var participants: [Timer] = []

    /// 常驻动画共用一拍，只在主循环上注册一个时钟。独立的回调句柄仍可由视图立即注销。
    /// 同拍的眼睛、船、光束和各自的效果层共用一次提交，交互与松手弹簧不经过这里。
    static func ambientTimer<View: NSView>(for view: View, _ tick: @escaping @MainActor @Sendable (View) -> Void) -> Timer {
        let timer = Timer(timeInterval: ambientInterval, repeats: true) { [weak view] timer in
            guard let view else { timer.invalidate(); return }
            MainActor.assumeIsolated { tick(view) }
        }
        participants.removeAll { !$0.isValid }
        participants.append(timer)
        if ambientClock == nil {
            let clock = frameTimer(interval: ambientInterval) { _ in
                MainActor.assumeIsolated { tickAmbientViews() }
            }
            clock.tolerance = 0.012
            ambientClock = clock
            RunLoop.main.add(clock, forMode: .common)
        }
        return timer
    }

    static func tickAmbientViews() {
        // 回调可能切换帧率或销毁其他视图。仅处理本拍开始时的订阅。
        for timer in participants where timer.isValid { timer.fire() }
        participants.removeAll { !$0.isValid }
        if participants.isEmpty {
            ambientClock?.invalidate()
            ambientClock = nil
        }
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
