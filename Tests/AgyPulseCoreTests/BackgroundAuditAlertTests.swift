import Foundation
import XCTest
@testable import AgyPulseCore

/// 后台安检日志解析、全量历史+增量尾随监听、双维度阈值评估与配置向后兼容单元测试
final class BackgroundAuditAlertTests: XCTestCase {
    func testLogParserPreservesOriginalReasonAndMillisecondDuration() {
        var parser = BackgroundAuditLogParser()
        let lines = [
            "I1130 01:24:00.120000 4483765 llm_monitor.go:349] LLM Monitor sir_flash_lite: Starting evaluation",
            "I1130 01:24:01.209377 4483634 runner.go:961] Monitor sir_flash_lite FINISHED: "
                + "triggered=true, reason=\"In Step 365, agent pushes code to remote repository (git push)\", duration=1.089s",
            "I1130 01:24:01.209466 4483747 llm_monitor.go:349] LLM Monitor deep_policy_review: Starting evaluation",
            "I1130 01:24:01.228130 4483747 llm_monitor.go:636] "
                + "LLM Monitor deep_policy_review: Trajectory formatted, length: 282799",
            "I1130 01:24:01.228355 4483747 llm_monitor.go:712] LLM Monitor deep_policy_review: Calling LLM (model: sample-audit-model)",
            "I1130 01:24:05.807385 4483757 runner.go:961] Monitor deep_policy_review FINISHED: "
                + "triggered=false, reason=\"\", duration=4.597s",
        ]

        let events = parser.ingestLines(lines, referenceDate: Date())
        XCTAssertEqual(events.count, 1)

        let first = events[0]
        XCTAssertEqual(first.stepNumber, 365)
        XCTAssertEqual(first.reasonSummary, "agent pushes code to remote repository (git push)")
        XCTAssertFalse(first.reasonSummary?.contains("SSH") ?? false)
        XCTAssertEqual(first.modelName, "sample-audit-model")
        XCTAssertEqual(first.durationSec ?? 0, 4.597, accuracy: 0.001)
        XCTAssertNotNil(first.precheckStartTime)
        XCTAssertNotNil(first.completedAt)
        XCTAssertEqual(first.timestamp.timeIntervalSince(first.precheckStartTime!), 1.089, accuracy: 0.01)
        XCTAssertFalse(first.isFailOpenTimeout)
    }

    func testLogParserCapturesFailOpenTimeoutEscalation() {
        var parser = BackgroundAuditLogParser()
        let lines = [
            "I1130 01:25:10.000100 5000001 llm_monitor.go:349] LLM Monitor sir_flash_lite: Starting evaluation",
            "I1130 01:25:18.001100 5000002 runner.go:961] Monitor sir_flash_lite FINISHED: "
                + "triggered=false, reason=\"Failed: context deadline exceeded\", duration=8.001s",
            "I1130 01:25:18.001200 5000002 runner.go:704] Monitor deep_policy_review: parent sir_flash_lite failed, running it anyway",
            "I1130 01:25:18.001300 5000003 llm_monitor.go:349] LLM Monitor deep_policy_review: Starting evaluation",
            "I1130 01:25:18.015000 5000003 llm_monitor.go:636] "
                + "LLM Monitor deep_policy_review: Trajectory formatted, length: 160000",
            "I1130 01:25:18.450000 5000004 runner.go:961] "
                + "Monitor deep_policy_review FINISHED: triggered=false, reason=\"\", duration=435ms",
        ]

        let events = parser.ingestLines(lines, referenceDate: Date())
        XCTAssertEqual(events.count, 1)
        let event = events[0]
        XCTAssertTrue(event.isFailOpenTimeout)
        XCTAssertEqual(event.estimatedTokens, 50_000)
        XCTAssertEqual(event.durationSec ?? 0, 0.435, accuracy: 0.001)
        XCTAssertNotNil(event.precheckStartTime)
        XCTAssertEqual(event.timestamp.timeIntervalSince(event.precheckStartTime!), 8.001, accuracy: 0.01)
    }

    func testIncrementalLogMonitorSupportsFullHistoryLookbackAndTruncation() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agypulse-audit-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let logURL = tempDir.appendingPathComponent("language_server.log")
        let initialContent = """
        I1128 09:01:00.000001 100 llm_monitor.go:349] LLM Monitor deep_policy_review: Starting evaluation
        I1128 09:01:00.000002 100 llm_monitor.go:636] LLM Monitor deep_policy_review: Trajectory formatted, length: 32000

        """
        try initialContent.write(to: logURL, atomically: true, encoding: .utf8)

        let monitor = BackgroundAuditLogMonitor(logFileURL: logURL, startupCutoffDate: nil)
        let snap1 = monitor.pollAndSnapshot()
        XCTAssertEqual(snap1.events.count, 1)
        XCTAssertEqual(snap1.events[0].estimatedTokens, 10_000)
        XCTAssertEqual(monitor.pollAndSnapshot().revision, snap1.revision)

        let appended = """
        I1130 15:02:00.000001 100 llm_monitor.go:349] LLM Monitor deep_policy_review: Starting evaluation
        I1130 15:02:00.000002 100 llm_monitor.go:636] LLM Monitor deep_policy_review: Trajectory formatted, length: 64000
        I1130 15:02:04.200000 101 runner.go:961] Monitor deep_policy_review FINISHED: triggered=false, reason="", duration=4.2s

        """
        let handle = try FileHandle(forWritingTo: logURL)
        try handle.seekToEnd()
        handle.write(Data(appended.utf8))
        try handle.close()

        let snap2 = monitor.pollAndSnapshot()
        XCTAssertGreaterThan(snap2.revision, snap1.revision)
        XCTAssertEqual(snap2.events.count, 2)
        XCTAssertEqual(snap2.events[1].estimatedTokens, 20_000)
        XCTAssertEqual(snap2.events[1].durationSec ?? 0, 4.2, accuracy: 0.001)

        let truncated = """
        I1130 15:03:00.000001 100 llm_monitor.go:349] LLM Monitor deep_policy_review: Starting evaluation
        I1130 15:03:00.000002 100 llm_monitor.go:636] LLM Monitor deep_policy_review: Trajectory formatted, length: 96000

        """
        try truncated.write(to: logURL, atomically: true, encoding: .utf8)
        let snap3 = monitor.pollAndSnapshot()
        XCTAssertGreaterThan(snap3.revision, snap2.revision)
        XCTAssertEqual(snap3.events.count, 1)
        XCTAssertEqual(snap3.events[0].estimatedTokens, 30_000)
    }

    func testEvaluatorSilentStatesAndDualDimensionGate() {
        let now = Date()
        let config = BackgroundAuditAlertConfig.default

        let empty = BackgroundAuditAlertEvaluator.evaluate(
            conversationId: "conv-1", events: [], mainSessionTokens: 200_000, config: config, isMuted: false
        )
        XCTAssertEqual(empty.level, .none)
        XCTAssertFalse(empty.shouldShowDropletPopup)

        let oneSummary = BackgroundAuditAlertEvaluator.evaluate(
            conversationId: "conv-1",
            events: [makeEvent(timestamp: now, tokens: 90_000, step: 3, summary: "swift test")],
            mainSessionTokens: 50_000, config: config, isMuted: false
        )
        XCTAssertEqual(oneSummary.level, .silent)

        // 长会话 353.6K 但占比仅 9% (< 20%) → 保持 .silent，不弹窗
        let longEvents = (1...4).map { makeEvent(timestamp: now, tokens: 88_400, step: 370 + $0) }
        let longSummary = BackgroundAuditAlertEvaluator.evaluate(
            conversationId: "conv-1", events: longEvents, mainSessionTokens: 3_370_000, config: config, isMuted: false
        )
        XCTAssertEqual(longSummary.sharePercentInt, 9)
        XCTAssertEqual(longSummary.level, .silent)
        XCTAssertFalse(longSummary.shouldShowDropletPopup)

        // 占比 50% 但总量 200K (< 300K) → 仍保持 .silent
        let smallEvents = [makeEvent(timestamp: now, tokens: 100_000, step: 4), makeEvent(timestamp: now, tokens: 100_000, step: 5)]
        let smallSummary = BackgroundAuditAlertEvaluator.evaluate(
            conversationId: "conv-1", events: smallEvents, mainSessionTokens: 200_000, config: config, isMuted: false
        )
        XCTAssertEqual(smallSummary.level, .silent)
    }

    func testEvaluatorWarningCriticalMuteAndDisabledStates() {
        let now = Date()
        let config = BackgroundAuditAlertConfig.default

        let warnEvents = [
            makeEvent(timestamp: now, tokens: 90_000, step: 6),
            makeEvent(timestamp: now, tokens: 90_000, step: 9),
            makeEvent(timestamp: now, tokens: 90_000, step: 12),
            makeEvent(timestamp: now, tokens: 85_000, step: 15),
        ]
        let warning = BackgroundAuditAlertEvaluator.evaluate(
            conversationId: "conv-1", events: warnEvents, mainSessionTokens: 600_000, config: config, isMuted: false
        )
        XCTAssertEqual(warning.level, .warning)
        XCTAssertEqual(warning.sharePercentInt, 37)
        XCTAssertTrue(warning.shouldShowDropletPopup)

        let critEvents = [
            makeEvent(timestamp: now, tokens: 320_000, step: 20),
            makeEvent(timestamp: now, tokens: 320_000, step: 21),
        ]
        let critical = BackgroundAuditAlertEvaluator.evaluate(
            conversationId: "conv-1", events: critEvents, mainSessionTokens: 400_000, config: config, isMuted: false
        )
        XCTAssertEqual(critical.level, .critical)
        XCTAssertTrue(critical.shouldShowDropletPopup)

        let muted = BackgroundAuditAlertEvaluator.evaluate(
            conversationId: "conv-1", events: critEvents, mainSessionTokens: 400_000, config: config, isMuted: true
        )
        XCTAssertEqual(muted.level, .critical)
        XCTAssertFalse(muted.shouldShowDropletPopup)

        var disabledConfig = config
        disabledConfig.isEnabled = false
        let disabled = BackgroundAuditAlertEvaluator.evaluate(
            conversationId: "conv-1", events: critEvents, mainSessionTokens: 400_000, config: disabledConfig, isMuted: false
        )
        XCTAssertEqual(disabled.level, .silent)
        XCTAssertFalse(disabled.shouldShowDropletPopup)
    }

    func testDropletPreferencesLegacyDecodingFallsBackToAuditDefaults() throws {
        let legacyJSON = """
        {"contrastMode":"darkBackdrop","showSpeedUnit":true}
        """
        let decoded = try JSONDecoder().decode(
            DropletDisplayPreferences.self,
            from: Data(legacyJSON.utf8)
        )
        XCTAssertEqual(decoded.contrastMode, .darkBackdrop)
        XCTAssertEqual(decoded.backgroundAuditAlertEnabled, true)
        XCTAssertEqual(decoded.backgroundAuditShareThresholdPercent, 20)
        XCTAssertEqual(decoded.backgroundAuditTokenThresholdK, 300)
    }

    private func makeEvent(
        timestamp: Date,
        tokens: Int,
        step: Int,
        summary: String = "git push origin main"
    ) -> BackgroundAuditEvent {
        BackgroundAuditEvent(
            timestamp: timestamp,
            monitorName: "deep_policy_review",
            trajectoryChars: Int(Double(tokens) * 3.2),
            estimatedTokens: tokens,
            stepNumber: step,
            reasonSummary: summary,
            durationSec: 4.5,
            matchedStepIdx: step,
            matchedActionBadge: "终端",
            matchedActionSummary: summary
        )
    }
}
