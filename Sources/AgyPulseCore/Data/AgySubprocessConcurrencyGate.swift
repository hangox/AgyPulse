import Foundation
import os

/// `agy` 子进程并发槽位获取策略
public enum AgySubprocessAcquirePolicy: Sendable {
    /// 槽位已满时排队等待前序任务结束（支持响应 Task 取消立即出队）
    case wait
    /// 槽位已满时立即放弃并返回 `.agyBusySkipped`（专供后台空闲预热使用）
    case dropIfBusy
}

/// 全局 `agy` CLI 子进程单槽并发闸门（限制同时最多 1 个子进程运行，防止并发冷启动造成 CPU 与内存尖峰）
public final class AgySubprocessConcurrencyGate: Sendable {
    public static let shared = AgySubprocessConcurrencyGate(maxConcurrent: 1)

    public let maxConcurrent: Int

    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, Error>
    }

    private struct GateState {
        var activeCount: Int = 0
        var waiters: [Waiter] = []
        var lastCompletedUptimeSec: TimeInterval?
    }

    private let lock = OSAllocatedUnfairLock<GateState>(initialState: GateState())

    public init(maxConcurrent: Int = 1) {
        self.maxConcurrent = max(1, maxConcurrent)
    }

    /// 当前正在执行中的 `agy` 子进程数量
    public var activeCount: Int {
        lock.withLock { $0.activeCount }
    }

    /// 最近一次 `agy` 子进程完成退出的系统运行时间戳（秒）
    public var lastCompletedUptimeSec: TimeInterval? {
        lock.withLock { $0.lastCompletedUptimeSec }
    }

    /// 在全局并发配额保护下执行异步任务，退出时自动释放配额并记录完成时间
    public func withPermit<T>(
        policy: AgySubprocessAcquirePolicy = .wait,
        operation: () async throws -> T
    ) async throws -> T {
        try await acquire(policy: policy)
        defer { release() }
        try Task.checkCancellation()
        return try await operation()
    }
}

private extension AgySubprocessConcurrencyGate {
    enum EnqueueOutcome {
        case grantedImmediately
        case cancelledBeforeEnqueue
        case queued
    }

    func acquire(policy: AgySubprocessAcquirePolicy) async throws {
        try Task.checkCancellation()

        let immediateOutcome: Bool? = lock.withLock { state in
            if state.activeCount < maxConcurrent {
                state.activeCount += 1
                return true
            }
            return policy == .dropIfBusy ? false : nil
        }

        if let granted = immediateOutcome {
            if !granted {
                throw SessionRecapError.agyBusySkipped
            }
            return
        }

        let waiterId = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let outcome = lock.withLock { state -> EnqueueOutcome in
                    if Task.isCancelled {
                        return .cancelledBeforeEnqueue
                    }
                    if state.activeCount < maxConcurrent {
                        state.activeCount += 1
                        return .grantedImmediately
                    }
                    state.waiters.append(Waiter(id: waiterId, continuation: continuation))
                    return .queued
                }
                switch outcome {
                case .grantedImmediately:
                    continuation.resume()
                case .cancelledBeforeEnqueue:
                    continuation.resume(throwing: CancellationError())
                case .queued:
                    break
                }
            }
        } onCancel: {
            cancelWaiter(id: waiterId)
        }
    }

    func cancelWaiter(id: UUID) {
        let removed = lock.withLock { state -> CheckedContinuation<Void, Error>? in
            guard let index = state.waiters.firstIndex(where: { $0.id == id }) else {
                return nil
            }
            return state.waiters.remove(at: index).continuation
        }
        removed?.resume(throwing: CancellationError())
    }

    func release() {
        let nextContinuation = lock.withLock { state -> CheckedContinuation<Void, Error>? in
            state.lastCompletedUptimeSec = ProcessInfo.processInfo.systemUptime
            if !state.waiters.isEmpty {
                // 保持 activeCount 占用，将槽位直接接力交给队首等待者
                return state.waiters.removeFirst().continuation
            }
            state.activeCount = max(0, state.activeCount - 1)
            return nil
        }
        nextContinuation?.resume()
    }
}
