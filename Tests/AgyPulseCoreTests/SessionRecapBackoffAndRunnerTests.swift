import Darwin
import Foundation
import os
import XCTest
@testable import AgyPulseCore

/// Recap 超时短路熔断、指数退避与独立进程组孙进程清扫单元测试
final class SessionRecapBackoffAndRunnerTests: XCTestCase {
    private let sampleModels = [
        RecapModelOption(id: "gpt-oss-120b-medium", displayName: "GPT-OSS 120B (Medium)"),
        RecapModelOption(id: "gemini-2.5-lite-low", displayName: "Gemini 2.5 Lite (Low)"),
    ]

    func testTimeoutFailsFastWithoutFallbackAndBlocksRetryDuringBackoff() async throws {
        let cooldown = SessionRecapModelCooldownStore()
        let callCountBox = OSAllocatedUnfairLock(initialState: 0)

        do {
            _ = try await SessionRecapModelOrchestrator.executeAgyWithFallback(
                preferredModelId: "gpt-oss-120b-medium",
                availableModels: sampleModels,
                quotas: [],
                autoFallbackEnabled: true,
                cooldownStore: cooldown
            ) { _ in
                callCountBox.withLock { $0 += 1 }
                throw SessionRecapError.agyTimedOut
            }
            XCTFail("超时应立即短路失败")
        } catch let error as SessionRecapError {
            XCTAssertEqual(error, .agyTimedOut)
        }
        XCTAssertEqual(callCountBox.withLock { $0 }, 1)

        let firstBackoff = try XCTUnwrap(cooldown.activeGlobalAgyBackoffRemainingSec())
        XCTAssertGreaterThan(firstBackoff, 170)
        XCTAssertLessThanOrEqual(firstBackoff, 180)

        do {
            _ = try await SessionRecapModelOrchestrator.executeAgyWithFallback(
                preferredModelId: "gpt-oss-120b-medium",
                availableModels: sampleModels,
                quotas: [],
                autoFallbackEnabled: true,
                cooldownStore: cooldown,
                respectGlobalBackoff: true
            ) { _ in
                callCountBox.withLock { $0 += 1 }
                return "不应到达"
            }
            XCTFail("熔断期内应跳过调用")
        } catch let error as SessionRecapError {
            XCTAssertEqual(error, .agyTimedOut)
        }
        XCTAssertEqual(callCountBox.withLock { $0 }, 1)
    }

    func testGlobalBackoffEscalatesAndClearsWhenExplicitProbeSucceeds() async throws {
        let cooldown = SessionRecapModelCooldownStore()
        let t0 = Date(timeIntervalSince1970: 10_000)

        XCTAssertEqual(cooldown.recordGlobalAgyTimeout(now: t0), 180, accuracy: 0.001)
        XCTAssertEqual(cooldown.recordGlobalAgyTimeout(now: t0), 600, accuracy: 0.001)
        XCTAssertEqual(cooldown.recordGlobalAgyTimeout(now: t0), 1200, accuracy: 0.001)
        XCTAssertEqual(cooldown.recordGlobalAgyTimeout(now: t0), 1200, accuracy: 0.001)

        let okResult = try await SessionRecapModelOrchestrator.executeAgyWithFallback(
            preferredModelId: "gpt-oss-120b-medium",
            availableModels: sampleModels,
            quotas: [],
            autoFallbackEnabled: true,
            cooldownStore: cooldown,
            respectGlobalBackoff: false
        ) { _ in
            "恢复正常。"
        }
        XCTAssertEqual(okResult.summary, "恢复正常。")
        XCTAssertNil(cooldown.activeGlobalAgyBackoffRemainingSec(now: t0))
    }

    func testSubprocessRunnerCleansUpGrandchildProcessGroupOnExitAndTimeout() async throws {
        // 场景 A：父壳退出后自动清扫后台孙进程，杜绝 PPID=1 孤儿驻留
        let exitRunner = AgyProcessRunnerBox(
            executablePath: "/bin/sh",
            arguments: ["-c", "sleep 30 & echo $!; exit 0"],
            hardTimeoutSec: 5.0
        )
        let out = try await withCheckedThrowingContinuation { cont in
            exitRunner.start(continuation: cont)
        }
        let spawnedPid = try XCTUnwrap(
            Int32(out.trimmingCharacters(in: .whitespacesAndNewlines))
        )
        XCTAssertNotEqual(kill(spawnedPid, 0), 0)

        // 场景 B：硬看门狗超时强杀整个进程组并抛出 .agyTimedOut
        let timeoutRunner = AgyProcessRunnerBox(
            executablePath: "/bin/sh",
            arguments: ["-c", "sleep 30"],
            hardTimeoutSec: 0.35
        )
        do {
            _ = try await withCheckedThrowingContinuation { cont in
                timeoutRunner.start(continuation: cont)
            }
            XCTFail("超时运行器应抛出 agyTimedOut")
        } catch let error as SessionRecapError {
            XCTAssertEqual(error, .agyTimedOut)
        }
    }

    @MainActor
    func testCancelDoesNotWaitForUnresponsiveChildAndStillReapsIt() async throws {
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.trashItem(at: marker, resultingItemURL: nil) }
        let runner = AgyProcessRunnerBox(
            executablePath: "/bin/sh",
            arguments: ["-c", "trap '' TERM; echo $$ > \"$1\"; exec /bin/sleep 10", "test", marker.path],
            hardTimeoutSec: 4
        )
        let job = Task {
            try await withCheckedThrowingContinuation { runner.start(continuation: $0) }
        }
        defer { runner.cancel() }
        var pid: Int32?
        for _ in 0..<100 {
            if let raw = try? String(contentsOf: marker, encoding: .utf8) {
                pid = Int32(raw.trimmingCharacters(in: .whitespacesAndNewlines))
                if pid != nil { break }
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        let child = try XCTUnwrap(pid)
        let start = ContinuousClock.now
        runner.cancel()
        runner.cancel()
        XCTAssertLessThan(start.duration(to: .now), .milliseconds(100))
        do {
            _ = try await job.value
            XCTFail("取消后不应成功返回")
        } catch is CancellationError {}
        for _ in 0..<100 where kill(child, 0) == 0 {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNotEqual(kill(child, 0), 0)
    }

    func testConcurrencyGateEnforcesSingleSlotAndDropsBusyBackgroundTask() async throws {
        XCTAssertEqual(
            SessionRecapModelOrchestrator.classifyAgyFailure(SessionRecapError.agyBusySkipped),
            .fatalEnvironment
        )
        let gate = AgySubprocessConcurrencyGate(maxConcurrent: 1)
        let concurrencyBox = OSAllocatedUnfairLock(initialState: (active: 0, peak: 0))

        let firstTask = Task {
            try await gate.withPermit(policy: .wait) {
                concurrencyBox.withLock { $0.active += 1; $0.peak = max($0.peak, $0.active) }
                try await Task.sleep(nanoseconds: 180_000_000)
                concurrencyBox.withLock { $0.active -= 1 }
                return "first"
            }
        }
        try await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(gate.activeCount, 1)

        do {
            _ = try await gate.withPermit(policy: .dropIfBusy) { "dropped" }
            XCTFail("槽位忙时 .dropIfBusy 应立即跳过")
        } catch let error as SessionRecapError {
            XCTAssertEqual(error, .agyBusySkipped)
        }

        let secondResult = try await gate.withPermit(policy: .wait) {
            concurrencyBox.withLock { $0.active += 1; $0.peak = max($0.peak, $0.active) }
            defer { concurrencyBox.withLock { $0.active -= 1 } }
            return "second"
        }
        let firstResult = try await firstTask.value
        XCTAssertEqual(firstResult, "first")
        XCTAssertEqual(secondResult, "second")
        XCTAssertEqual(concurrencyBox.withLock { $0.peak }, 1)
        XCTAssertEqual(gate.activeCount, 0)
        XCTAssertNotNil(gate.lastCompletedUptimeSec)
    }

    func testConcurrencyGateCancelsQueuedWaiterWithoutLeakingSlot() async throws {
        let gate = AgySubprocessConcurrencyGate(maxConcurrent: 1)
        let holderTask = Task {
            try await gate.withPermit(policy: .wait) {
                try await Task.sleep(nanoseconds: 150_000_000)
                return "held"
            }
        }
        try await Task.sleep(nanoseconds: 25_000_000)

        let cancelledWaiter = Task {
            try await gate.withPermit(policy: .wait) { "never" }
        }
        try await Task.sleep(nanoseconds: 25_000_000)
        cancelledWaiter.cancel()
        do {
            _ = try await cancelledWaiter.value
            XCTFail("排队中被取消应立即抛出 CancellationError")
        } catch is CancellationError {
            // 预期命中
        }

        let holderResult = try await holderTask.value
        XCTAssertEqual(holderResult, "held")
        XCTAssertEqual(gate.activeCount, 0)
        let afterResult = try await gate.withPermit(policy: .wait) { "after" }
        XCTAssertEqual(afterResult, "after")
        XCTAssertEqual(gate.activeCount, 0)
    }

    func testSanitizedChildEnvironmentStripsDeadSandboxProxyAndPreservesNormalProxy() {
        let pollutedEnv: [String: String] = [
            "HOME": "/Users/test",
            "ANTIGRAVITY_AGENT": "1",
            "ANTIGRAVITY_CONVERSATION_ID": "test",
            "JETSKI_APP_DATA_DIR": "antigravity",
            "AGY_REQUIRE_AUTHENTICATED_UI_BOOTSTRAP": "1",
            "HTTPS_PROXY": "http://127.0.0.1:55833",
            "https_proxy": "http://127.0.0.1:55833",
            "SSL_CERT_FILE": "/tmp/proxy_cert_123.pem",
            "PATH": "/usr/bin:/var/folders/x/T/agy-plugin-cli-123:/opt/homebrew/bin",
        ]
        let cleaned = AgyProcessRunnerBox.sanitizedChildEnvironment(
            from: pollutedEnv,
            fileExists: { _ in false }
        )
        XCTAssertEqual(cleaned["HOME"], "/Users/test")
        XCTAssertEqual(cleaned["AGYPULSE_RECAP_CHILD"], "1")
        XCTAssertNil(cleaned["ANTIGRAVITY_AGENT"])
        XCTAssertNil(cleaned["ANTIGRAVITY_CONVERSATION_ID"])
        XCTAssertNil(cleaned["JETSKI_APP_DATA_DIR"])
        XCTAssertNil(cleaned["AGY_REQUIRE_AUTHENTICATED_UI_BOOTSTRAP"])
        XCTAssertNil(cleaned["HTTPS_PROXY"])
        XCTAssertNil(cleaned["https_proxy"])
        XCTAssertNil(cleaned["SSL_CERT_FILE"])
        XCTAssertEqual(cleaned["PATH"], "/usr/bin:/opt/homebrew/bin")

        let normalEnv: [String: String] = [
            "HOME": "/Users/test",
            "HTTPS_PROXY": "http://127.0.0.1:7890",
            "SSL_CERT_FILE": "/etc/ssl/cert.pem",
        ]
        let preserved = AgyProcessRunnerBox.sanitizedChildEnvironment(
            from: normalEnv,
            fileExists: { _ in true }
        )
        XCTAssertEqual(preserved["HOME"], "/Users/test")
        XCTAssertEqual(preserved["HTTPS_PROXY"], "http://127.0.0.1:7890")
        XCTAssertEqual(preserved["SSL_CERT_FILE"], "/etc/ssl/cert.pem")
        XCTAssertEqual(preserved["AGYPULSE_RECAP_CHILD"], "1")
    }
}
