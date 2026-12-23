import AppKit

/// 多宿主共用输入时钟，不在每个窗口的每一帧查询事件源。仅静置停表期间需要唤醒检查。
@MainActor
enum OverlayRestPolicy {
    private static var nextCheck: TimeInterval = 0
    private static var quiet = false
    private static var wakeTask: Task<Void, Never>?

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
            let events: [CGEventType] = [.mouseMoved, .leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel, .leftMouseDragged]
            quiet = events.allSatisfy {
                CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) >= 8
            }
        }
        return quiet
    }

    static func watchForInput() {
        guard wakeTask == nil else { return }
        wakeTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                if !isQuiet { resume(); return }
                let registry = OverlayPerformance.shared
                if !registry.roofs.allObjects.contains(where: \.quietHold),
                   !registry.corners.allObjects.contains(where: { $0.quietSince != nil }) {
                    wakeTask = nil
                    return
                }
            }
        }
    }

    static func resume() {
        guard let task = wakeTask else { return }
        task.cancel()
        wakeTask = nil
        quiet = false
        nextCheck = 0
        for roof in OverlayPerformance.shared.roofs.allObjects where roof.quietHold {
            roof.updateTimerAndRenderIfNeeded()
        }
        for corner in OverlayPerformance.shared.corners.allObjects where corner.quietSince != nil {
            corner.wakeFromSleepHold()
        }
    }
}
