import XCTest
@testable import AgyPulseCore

/// Electron `AXManualAccessibility` 激活门控状态机单元测试
final class ManualAccessibilityActivationGateTests: XCTestCase {
    func testInvalidPIDsNeverAttemptActivation() {
        var gate = ManualAccessibilityActivationGate(retryCooldownNs: 1_000_000_000)

        XCTAssertFalse(gate.shouldAttemptActivation(for: 0, nowNs: 100))
        XCTAssertFalse(gate.shouldAttemptActivation(for: -42, nowNs: 100))

        gate.recordAttemptResult(pid: 0, succeeded: true, nowNs: 100)
        gate.recordAttemptResult(pid: -1, succeeded: false, nowNs: 100)

        XCTAssertFalse(gate.shouldAttemptActivation(for: 0, nowNs: 2_000_000_000))
        XCTAssertFalse(gate.shouldAttemptActivation(for: -1, nowNs: 2_000_000_000))
    }

    func testUnseenPIDAttemptsOnceAndLocksAfterSuccess() {
        var gate = ManualAccessibilityActivationGate(retryCooldownNs: 1_000_000_000)

        XCTAssertTrue(gate.shouldAttemptActivation(for: 1234, nowNs: 10_000))
        gate.recordAttemptResult(pid: 1234, succeeded: true, nowNs: 10_000)

        XCTAssertFalse(gate.shouldAttemptActivation(for: 1234, nowNs: 20_000))
        XCTAssertFalse(gate.shouldAttemptActivation(for: 1234, nowNs: 10_000_000_000))
    }

    func testFailedAttemptRetriesAfterCooldownAndLocksOnSubsequentSuccess() {
        let cooldown: UInt64 = 1_000_000_000
        var gate = ManualAccessibilityActivationGate(retryCooldownNs: cooldown)

        XCTAssertTrue(gate.shouldAttemptActivation(for: 2001, nowNs: 5_000_000_000))
        gate.recordAttemptResult(pid: 2001, succeeded: false, nowNs: 5_000_000_000)

        // 冷却期内禁止高频重复跨进程写入
        XCTAssertFalse(gate.shouldAttemptActivation(for: 2001, nowNs: 5_500_000_000))
        XCTAssertFalse(gate.shouldAttemptActivation(for: 2001, nowNs: 5_999_999_999))

        // 到达冷却期阈值后允许重试
        XCTAssertTrue(gate.shouldAttemptActivation(for: 2001, nowNs: 6_000_000_000))
        gate.recordAttemptResult(pid: 2001, succeeded: true, nowNs: 6_000_000_000)

        XCTAssertFalse(gate.shouldAttemptActivation(for: 2001, nowNs: 9_000_000_000))
    }

    func testDistinctPIDsAreTrackedIndependently() {
        var gate = ManualAccessibilityActivationGate()

        gate.recordAttemptResult(pid: 101, succeeded: true, nowNs: 1_000)
        XCTAssertFalse(gate.shouldAttemptActivation(for: 101, nowNs: 2_000))
        // 宿主重启产生新 PID 时仍应立即触发激活
        XCTAssertTrue(gate.shouldAttemptActivation(for: 102, nowNs: 2_000))
    }

    func testInvalidateAndResetAllowReattempting() {
        var gate = ManualAccessibilityActivationGate()
        gate.recordAttemptResult(pid: 301, succeeded: true, nowNs: 100)
        gate.recordAttemptResult(pid: 302, succeeded: true, nowNs: 100)

        gate.invalidate(pid: 301)
        XCTAssertTrue(gate.shouldAttemptActivation(for: 301, nowNs: 200))
        XCTAssertFalse(gate.shouldAttemptActivation(for: 302, nowNs: 200))

        gate.reset()
        XCTAssertTrue(gate.shouldAttemptActivation(for: 302, nowNs: 300))
    }

    func testBoundedCacheEvictsOldestPIDWhenExceedingMaxTrackedPIDs() {
        var gate = ManualAccessibilityActivationGate()
        let total = ManualAccessibilityActivationGate.maxTrackedPIDs + 2

        for idx in 1 ... total {
            gate.recordAttemptResult(pid: Int32(idx), succeeded: true, nowNs: UInt64(idx) * 100)
        }

        // 最旧的 1、2 号 PID 已被淘汰，可重新激活；较新的 PID 仍保持已激活锁定
        XCTAssertTrue(gate.shouldAttemptActivation(for: 1, nowNs: 99_999))
        XCTAssertTrue(gate.shouldAttemptActivation(for: 2, nowNs: 99_999))
        XCTAssertFalse(gate.shouldAttemptActivation(for: 3, nowNs: 99_999))
        XCTAssertFalse(gate.shouldAttemptActivation(for: Int32(total), nowNs: 99_999))
    }
}
