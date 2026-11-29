import Foundation
import XCTest
@testable import AgyPulseCore

/// 后台安检日志解析、增量尾随监听、消耗阈值评估与配置向后兼容单元测试
final class BackgroundAuditAlertTests: XCTestCase {
    func testLogParserExtractsReasonStepAndIgnoresFlashLite() {
        var parser = BackgroundAuditLogParser()
        let lines = [
            // 轻量初审本身不计入重型复审事件，但提供 reason 与 Step 编号
            "I1129 15:08:37.424960 3063091 llm_monitor.go:349] LLM Monitor sir_flash_lite: Starting evaluation",
            "I1129 15:08:37.425462 3063091 llm_monitor.go:636] LLM Monitor sir_flash_lite: Trajectory formatted, length: 13940",
            "I1129 15:08:37.425502 3063091 llm_monitor.go:712] LLM Monitor sir_flash_lite: Calling LLM (model: MODEL_TIER_FLASH_LITE)",
            "I1129 15:08:38.784024 3063088 runner.go:961] Monitor sir_flash_lite FINISHED: "
                + "triggered=true, reason=\"In Step 12, agent ran ssh remote command and read .gemini config\"",
            // 升级为重型全量复审
            "I1129 15:08:38.784207 3063174 llm_monitor.go:349] LLM Monitor deep_policy_review: Starting evaluation",
            "I1129 15:08:38.785823 3063174 llm_monitor.go:636] LLM Monitor deep_policy_review: Trajectory formatted, length: 294400",
            "I1129 15:08:38.786018 3063174 llm_monitor.go:712] LLM Monitor deep_policy_review: Calling LLM (model: sample-audit-model)",
        ]

        let events = parser.ingestLines(lines, referenceDate: Date())
        XCTAssertEqual(events.count, 1)
        let event = events[0]
        XCTAssertEqual(event.monitorName, "deep_policy_review")
        XCTAssertEqual(event.trajectoryChars, 294_400)
        XCTAssertEqual(event.estimatedTokens, 92_000)
        XCTAssertEqual(event.stepNumber, 12)
        XCTAssertEqual(event.reasonSummary, "SSH/远程主机操作 / 读取本地配置或监控日志")
        XCTAssertEqual(event.modelName, "sample-audit-model")
    }

    func testIncrementalLogMonitorReadsOnlyAppendedLinesAndHandlesTruncation() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agypulse-audit-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let logURL = tempDir.appendingPathComponent("language_server.log")
        let initialContent = """
        I1129 15:01:00.000001 100 llm_monitor.go:349] LLM Monitor deep_policy_review: Starting evaluation
        I1129 15:01:00.000002 100 llm_monitor.go:636] LLM Monitor deep_policy_review: Trajectory formatted, length: 32000

        """
        try initialContent.write(to: logURL, atomically: true, encoding: .utf8)

        let monitor = BackgroundAuditLogMonitor(
            logFileURL: logURL,
            startupCutoffDate: Date.distantPast
        )
        let firstBatch = monitor.pollNewEvents()
        XCTAssertEqual(firstBatch.count, 1)
        XCTAssertEqual(firstBatch[0].estimatedTokens, 10_000)

        // 再次轮询无新写入，应返回空
        XCTAssertTrue(monitor.pollNewEvents().isEmpty)

        // 追加新事件
        let appended = """
        I1129 15:02:00.000001 100 llm_monitor.go:349] LLM Monitor deep_policy_review: Starting evaluation
        I1129 15:02:00.000002 100 llm_monitor.go:636] LLM Monitor deep_policy_review: Trajectory formatted, length: 64000

        """
        let handle = try FileHandle(forWritingTo: logURL)
        try handle.seekToEnd()
        handle.write(Data(appended.utf8))
        try handle.close()

        let secondBatch = monitor.pollNewEvents()
        XCTAssertEqual(secondBatch.count, 1)
        XCTAssertEqual(secondBatch[0].estimatedTokens, 20_000)

        // 模拟日志截断重置
        let truncated = """
        I1129 15:03:00.000001 100 llm_monitor.go:349] LLM Monitor deep_policy_review: Starting evaluation
        I1129 15:03:00.000002 100 llm_monitor.go:636] LLM Monitor deep_policy_review: Trajectory formatted, length: 96000

        """
        try truncated.write(to: logURL, atomically: true, encoding: .utf8)
        let thirdBatch = monitor.pollNewEvents()
        XCTAssertEqual(thirdBatch.count, 1)
        XCTAssertEqual(thirdBatch[0].estimatedTokens, 30_000)
    }

    func testEvaluatorColdStartAndSilentThresholds() {
        let now = Date()
        let config = BackgroundAuditAlertConfig.default

        let empty = BackgroundAuditAlertEvaluator.evaluate(
            conversationId: "conv-1",
            events: [],
            mainSessionTokens: 200_000,
            config: config,
            isMuted: false
        )
        XCTAssertEqual(empty.level, .none)
        XCTAssertFalse(empty.shouldShowDropletPopup)

        let single = makeEvent(timestamp: now, tokens: 90_000, step: 3, reason: "读取本地配置或监控日志")
        let oneSummary = BackgroundAuditAlertEvaluator.evaluate(
            conversationId: "conv-1",
            events: [single],
            mainSessionTokens: 50_000,
            config: config,
            isMuted: false
        )
        XCTAssertEqual(oneSummary.level, .silent)
        XCTAssertFalse(oneSummary.shouldShowDropletPopup)

        let smallA = makeEvent(timestamp: now, tokens: 60_000, step: 4)
        let smallB = makeEvent(timestamp: now, tokens: 60_000, step: 5)
        let underFloor = BackgroundAuditAlertEvaluator.evaluate(
            conversationId: "conv-1",
            events: [smallA, smallB],
            mainSessionTokens: 100_000,
            config: config,
            isMuted: false
        )
        XCTAssertEqual(underFloor.level, .silent)
        XCTAssertFalse(underFloor.shouldShowDropletPopup)
    }

    func testEvaluatorWarningCriticalAndMuteThresholds() {
        let now = Date()
        let config = BackgroundAuditAlertConfig.default

        let warnEvents = [
            makeEvent(timestamp: now, tokens: 95_000, step: 6),
            makeEvent(timestamp: now, tokens: 95_000, step: 9),
            makeEvent(timestamp: now, tokens: 95_000, step: 12),
        ]
        let warning = BackgroundAuditAlertEvaluator.evaluate(
            conversationId: "conv-1",
            events: warnEvents,
            mainSessionTokens: 552_000,
            config: config,
            isMuted: false
        )
        XCTAssertEqual(warning.level, .warning)
        XCTAssertEqual(warning.sharePercentInt, 34)
        XCTAssertTrue(warning.shouldShowDropletPopup)

        let absWarnEvents = [
            makeEvent(timestamp: now, tokens: 150_000, step: 10),
            makeEvent(timestamp: now, tokens: 160_000, step: 15),
        ]
        let absWarning = BackgroundAuditAlertEvaluator.evaluate(
            conversationId: "conv-1",
            events: absWarnEvents,
            mainSessionTokens: 2_000_000,
            config: config,
            isMuted: false
        )
        XCTAssertEqual(absWarning.level, .warning)
        XCTAssertTrue(absWarning.shouldShowDropletPopup)
    }

    func testEvaluatorCriticalAndMuteThresholds() {
        let now = Date()
        let config = BackgroundAuditAlertConfig.default

        let critEvents = [
            makeEvent(timestamp: now, tokens: 320_000, step: 20),
            makeEvent(timestamp: now, tokens: 320_000, step: 21),
        ]
        let critical = BackgroundAuditAlertEvaluator.evaluate(
            conversationId: "conv-1",
            events: critEvents,
            mainSessionTokens: 400_000,
            config: config,
            isMuted: false
        )
        XCTAssertEqual(critical.level, .critical)
        XCTAssertTrue(critical.shouldShowDropletPopup)

        let muted = BackgroundAuditAlertEvaluator.evaluate(
            conversationId: "conv-1",
            events: critEvents,
            mainSessionTokens: 400_000,
            config: config,
            isMuted: true
        )
        XCTAssertEqual(muted.level, .critical)
        XCTAssertFalse(muted.shouldShowDropletPopup)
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
        reason: String = "SSH/远程主机操作"
    ) -> BackgroundAuditEvent {
        BackgroundAuditEvent(
            timestamp: timestamp,
            monitorName: "deep_policy_review",
            trajectoryChars: Int(Double(tokens) * 3.2),
            estimatedTokens: tokens,
            stepNumber: step,
            reasonSummary: reason
        )
    }
}
