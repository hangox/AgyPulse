import Foundation

/// 首键立即校验几何，连续输入只保留一个计时任务，停手后再核实弹窗与尾次布局。
@MainActor
final class ComposerTypingProbe {
    enum Phase { case first, followUp }

    private var task: Task<Void, Never>?
    private var lastInput: TimeInterval = 0
    private var lastCheck: TimeInterval = 0
    private static let trailingDelay: TimeInterval = 0.18

    static func deadline(lastInput: TimeInterval, lastCheck: TimeInterval) -> TimeInterval {
        min(lastInput + trailingDelay, lastCheck + 0.40)
    }

    private var nextDeadline: TimeInterval {
        Self.deadline(lastInput: lastInput, lastCheck: lastCheck)
    }

    func submit(check: @escaping @MainActor (Phase) -> Void) {
        lastInput = ProcessInfo.processInfo.systemUptime
        guard task == nil else { return }
        lastCheck = lastInput
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled, let deadline = self?.nextDeadline {
                let delay = deadline - ProcessInfo.processInfo.systemUptime
                if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
                guard !Task.isCancelled, let self else { return }
                let now = ProcessInfo.processInfo.systemUptime
                guard now >= self.nextDeadline else { continue }
                let finished = now >= self.lastInput + Self.trailingDelay
                self.lastCheck = now
                if finished { self.task = nil }
                check(.followUp)
                if finished { return }
            }
        }
        check(.first)
    }

    func cancel() {
        task?.cancel()
        task = nil
    }
}
