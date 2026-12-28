import Foundation

/// 应用级位移通知也会由滚动、光标与提示框触发。首个通知立即处理，合并同一窗口的连续复查。
@MainActor
final class AXGeometryBurst {
    private static let interval = 0.08
    private var windowID: Int?
    private var deadline: TimeInterval = 0
    private var pending: Task<Void, Never>?

    func submit(windowID: Int, dragging: Bool, action: @escaping @MainActor () -> Void) {
        let now = ProcessInfo.processInfo.systemUptime
        if dragging || self.windowID != windowID || now >= deadline {
            cancel()
            self.windowID = windowID
            deadline = now + Self.interval
            action()
            return
        }
        guard pending == nil else { return }
        let delay = deadline - now
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.pending = nil
            self.deadline = ProcessInfo.processInfo.systemUptime + Self.interval
            action()
        }
    }

    func cancel() {
        pending?.cancel()
        pending = nil
        windowID = nil
        deadline = 0
    }
}
