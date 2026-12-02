import Foundation

/// Electron / Chromium 宿主 `AXManualAccessibility` 激活状态门控（纯状态机、无 AppKit 副作用）
///
/// 用于防止在遍历到非空 `AXWebArea` 前陷入「树未展开导致无法触发手动无障碍开关」的死锁，
/// 同时对已成功激活的 PID 去重，并在宿主尚未就绪返回错误时按冷却时间允许重试。
public struct ManualAccessibilityActivationGate: Sendable, Equatable {
    /// 单次激活失败后的默认重试冷却时间（1.0s）
    public static let defaultRetryCooldownNs: UInt64 = 1_000_000_000
    /// 最多缓存的宿主进程数量（按插入顺序淘汰最旧 PID，防止长期运行无界增长）
    public static let maxTrackedPIDs = 16

    private enum ActivationState: Equatable, Sendable {
        case activated
        case failedAt(UInt64)
    }

    public let retryCooldownNs: UInt64
    private var statesByPID: [Int32: ActivationState] = [:]
    private var pidOrder: [Int32] = []

    public init(retryCooldownNs: UInt64 = defaultRetryCooldownNs) {
        self.retryCooldownNs = retryCooldownNs
    }

    /// 判断当前时刻是否应对指定宿主 PID 发起 `AXManualAccessibility = true` 写入尝试
    public func shouldAttemptActivation(for pid: Int32, nowNs: UInt64) -> Bool {
        guard pid > 0 else { return false }
        guard let state = statesByPID[pid] else { return true }
        switch state {
        case .activated:
            return false
        case .failedAt(let lastFailNs):
            return nowNs < lastFailNs || (nowNs - lastFailNs) >= retryCooldownNs
        }
    }

    /// 记录一次 `AXManualAccessibility` 写入结果；仅成功时锁定该 PID，失败则保留冷却后重试资格
    public mutating func recordAttemptResult(pid: Int32, succeeded: Bool, nowNs: UInt64) {
        guard pid > 0 else { return }
        if statesByPID[pid] == nil {
            pidOrder.append(pid)
            if pidOrder.count > Self.maxTrackedPIDs {
                let evicted = pidOrder.removeFirst()
                statesByPID.removeValue(forKey: evicted)
            }
        }
        statesByPID[pid] = succeeded ? .activated : .failedAt(nowNs)
    }

    /// 显式失效指定 PID 的缓存状态（如宿主进程重建后）
    public mutating func invalidate(pid: Int32) {
        guard statesByPID.removeValue(forKey: pid) != nil else { return }
        pidOrder.removeAll { $0 == pid }
    }

    /// 清空所有已记录 PID 状态
    public mutating func reset() {
        statesByPID.removeAll()
        pidOrder.removeAll()
    }
}
