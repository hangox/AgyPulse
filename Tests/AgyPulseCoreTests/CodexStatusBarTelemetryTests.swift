@testable import AgyPulseCore
import Foundation
import SQLite3
import XCTest

final class CodexStatusBarTelemetryTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agypulse-codex-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    func testHostProfileAndLiveHintsParsing() {
        XCTAssertEqual(ComposerHostProfile.antigravity.bundleIdentifier, "com.google.antigravity")
        XCTAssertEqual(ComposerHostProfile.codex.bundleIdentifier, "com.openai.codex")
        XCTAssertTrue(HostWindowCandidateEvaluator.isPrimaryHostURL("app://-/index.html", hostProfile: .codex))
        XCTAssertFalse(HostWindowCandidateEvaluator.isPrimaryHostURL("https://example.com", hostProfile: .codex))
        XCTAssertFalse(HostWindowCandidateEvaluator.isPrimaryHostURL("file:///tmp/demo.html", hostProfile: .codex))

        let zhParsed = CodexComposerLiveHints.parseModelSelectorTitle("GPT-5\u{00A0} 中")
        XCTAssertEqual(zhParsed.model, "GPT-5")
        XCTAssertEqual(zhParsed.effort, "中")

        let enParsed = CodexComposerLiveHints.parseModelSelectorTitle("GPT-5.2 High")
        XCTAssertEqual(enParsed.model, "GPT-5.2")
        XCTAssertEqual(enParsed.effort, "High")

        XCTAssertEqual(CodexComposerLiveHints.parseContextUsagePercent(from: "上下文用量：28%"), 28)
        XCTAssertEqual(CodexComposerLiveHints.parseContextUsagePercent(from: "Context usage: 64%"), 64)
        XCTAssertNil(CodexComposerLiveHints.parseContextUsagePercent(from: "Add files"))

        XCTAssertTrue(CodexComposerLiveHints.isStopGeneratingButtonLabel("停止"))
        XCTAssertTrue(CodexComposerLiveHints.isStopGeneratingButtonLabel("Stop generating"))
        XCTAssertFalse(CodexComposerLiveHints.isStopGeneratingButtonLabel("开启语音聊天"))
    }

    func testModelsCatalogReaderDynamicParsingAndFallback() throws {
        let json = """
        {
          "models": [
            {
              "slug": "gpt-5-codex",
              "display_name": "GPT-5 Codex",
              "context_window": 400000,
              "effective_context_window_percent": 95
            }
          ]
        }
        """
        try Data(json.utf8).write(to: tempDir.appendingPathComponent("models_cache.json"))

        let reader = CodexModelsCatalogReader(codexDir: tempDir)
        XCTAssertEqual(reader.displayName(forSlug: "gpt-5-codex"), "GPT-5 Codex")
        XCTAssertEqual(reader.contextWindow(forSlug: "gpt-5-codex"), 400_000)
        XCTAssertEqual(reader.effectiveContextWindow(forSlugOrDisplayName: "gpt-5-codex"), 380_000)
        XCTAssertEqual(reader.effectiveContextWindow(forSlugOrDisplayName: "GPT-5 Codex"), 380_000)
        let stableId = reader.stableModelId(forSlug: "gpt-5-codex")
        XCTAssertGreaterThanOrEqual(stableId, 100_000)
        XCTAssertLessThan(stableId, 999_999)
        XCTAssertEqual(reader.displayName(forSlug: "gpt-4.1-mini"), "GPT-4.1 Mini")
    }

    func testRolloutParserIncrementalMetricsAndRateLimits() throws {
        let rolloutURL = tempDir.appendingPathComponent("rollout-test.jsonl")
        let initialLines = [
            makeTaskStartedLine(ts: "2026-12-16T10:00:00.000Z", window: 400_000),
            makeTurnContextLine(ts: "2026-12-16T10:00:00.100Z", model: "gpt-5-codex", effort: "medium"),
            #"{"timestamp":"2026-12-16T10:00:01.100Z","type":"response_item","payload":{"type":"reasoning"}}"#,
            makeTokenUsageLine(
                ts: "2026-12-16T10:00:03.100Z", model: "gpt-5-codex",
                input: 100_000, cached: 80_000, output: 300, reasoning: 100
            ),
            makeTokenCountLine(
                ts: "2026-12-16T10:00:03.150Z", window: 400_000,
                primaryUsed: 25.0, primaryMin: 300, secondaryUsed: 12.0, secondaryMin: 10_080
            ),
            #"{"timestamp":"2026-12-16T10:00:04.000Z","type":"response_item","payload":{"type":"custom_tool_call","name":"exec_command"}}"#,
        ].joined(separator: "\n") + "\n"
        try Data(initialLines.utf8).write(to: rolloutURL)

        let parser = CodexRolloutParser(modelCatalog: CodexModelsCatalogReader(codexDir: tempDir))
        let firstNow = TelemetryCopyFormatter.parseISO8601Date("2026-12-16T10:00:06.000Z")!.timeIntervalSince1970
        let first = try XCTUnwrap(
            parser.parseRollout(threadId: "thread-1", rolloutPath: rolloutURL.path, nowSec: firstNow)
        )
        assertInitialRolloutSnapshot(first)

        let appended = [
            #"{"timestamp":"2026-12-16T10:00:07.000Z","type":"response_item","payload":{"type":"custom_tool_call_output"}}"#,
            makeTokenUsageLine(
                ts: "2026-12-16T10:00:09.000Z", model: "gpt-5-codex",
                input: 120_000, cached: 114_000, output: 200, reasoning: 50
            ),
            #"{"timestamp":"2026-12-16T10:00:09.200Z","type":"compacted","payload":{}}"#,
            makeTaskCompleteLine(ts: "2026-12-16T10:00:10.000Z", durationMs: 10_000, ttftMs: 1_200),
        ].joined(separator: "\n") + "\n"
        let handle = try FileHandle(forWritingTo: rolloutURL)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(appended.utf8))
        try handle.close()

        let secondNow = TelemetryCopyFormatter.parseISO8601Date("2026-12-16T10:00:12.000Z")!.timeIntervalSince1970
        let second = try XCTUnwrap(
            parser.parseRollout(threadId: "thread-1", rolloutPath: rolloutURL.path, nowSec: secondNow)
        )
        assertAppendedRolloutSnapshot(second)
    }

    func testStateSQLiteReaderResolutionAndTelemetryServiceEndToEnd() async throws {
        let now = Date()
        let rolloutURL = try writeDemoSessionRollout(now: now)
        try createMockStateSQLite(
            at: tempDir.appendingPathComponent("state_5.sqlite"),
            fixture: MockThreadFixture(
                threadId: "thread-alpha", name: "交互页面分析", title: "请帮我分析一下交互页面",
                model: "gpt-5", updatedAt: Int64(now.timeIntervalSince1970), rolloutPath: rolloutURL.path
            )
        )
        try createMockGlobalStateSQLite(
            at: tempDir.appendingPathComponent(".codex-global-state.sqlite"),
            mode: "CODEX_APP_APPEARANCE_MODE_DARK"
        )

        let service = CodexTelemetryService(codexDir: tempDir)
        let theme = await service.readHostThemeSnapshot()
        XCTAssertEqual(theme.themeMode, .dark)

        let matched = await service.fetchSnapshot(
            windowTitle: "交互页面分析",
            liveHints: CodexComposerLiveHints(selectedModelLabel: "GPT-5", isGenerating: false, contextUsagePercent: 20),
            forceRefreshDailyUsage: true,
            now: now
        )
        XCTAssertEqual(matched.conversationId, "thread-alpha")
        XCTAssertTrue(matched.matchedByWindowTitle)
        XCTAssertEqual(matched.stats.summary.latestContextTokens, 50_000)
        XCTAssertEqual(matched.stats.contextWindowTokens, 250_000)
        XCTAssertEqual(matched.quotas.first?.remainingPct, 85.0)
        XCTAssertEqual(matched.dailyUsage.totalTokens, 50_150)
        XCTAssertEqual(matched.dailyUsage.conversationCount, 1)
        XCTAssertNotNil(matched.dailyUsage.quotaHistory(
            forGroupPrefix: "GPT",
            groupKeyResolver: CodexMetricsPolicy.shared.normalizedQuotaGroupKey(from:)
        ).first)

        let blank = await service.fetchSnapshot(
            windowTitle: "ChatGPT",
            liveHints: CodexComposerLiveHints(selectedModelLabel: "GPT-5", isGenerating: false, contextUsagePercent: nil),
            now: now
        )
        XCTAssertEqual(blank.conversationId, "")
        XCTAssertEqual(blank.preselectedModelLabel, "GPT-5")
        XCTAssertEqual(blank.quotas.first?.remainingPct, 85.0)
    }

    func testCodexFileWatcherClassificationAndPreferencesCompat() throws {
        let root = "/tmp/mock-codex"
        XCTAssertEqual(
            CodexStateFileWatcher.classifyChange(atPath: "\(root)/state_5.sqlite-wal", codexDirPath: root),
            .stateDB
        )
        XCTAssertEqual(
            CodexStateFileWatcher.classifyChange(
                atPath: "\(root)/sessions/2026/12/16/rollout-abc.jsonl", codexDirPath: root
            ),
            .rollout
        )
        XCTAssertEqual(
            CodexStateFileWatcher.classifyChange(atPath: "\(root)/models_cache.json", codexDirPath: root),
            .metadata
        )
        XCTAssertEqual(
            CodexStateFileWatcher.classifyChange(atPath: "\(root)/tmp/unrelated.txt", codexDirPath: root),
            []
        )

        let legacyJSON = Data(#"{"showComposerStatusBar":true}"#.utf8)
        let decoded = try JSONDecoder().decode(DropletDisplayPreferences.self, from: legacyJSON)
        XCTAssertTrue(decoded.enableCodexStatusBar)
    }

    func testItemCompletedTimingExcludesLongCommandAndCapturesPreciseTtft() throws {
        let rolloutURL = tempDir.appendingPathComponent("rollout-item-timing.jsonl")
        let cmdEndMs: Int64 = 1_797_439_065_000
        let streamStartMs: Int64 = 1_797_439_066_500
        let cmdEndDate = Date(timeIntervalSince1970: Double(cmdEndMs) / 1000.0)
        let usageDate = Date(timeIntervalSince1970: 1_797_439_070.5)
        let completeDate = Date(timeIntervalSince1970: 1_797_439_071.0)
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        iso.timeZone = TimeZone(secondsFromGMT: 0)

        let cmdLine = #"{"timestamp":"\#(iso.string(from: cmdEndDate))","type":"event_msg","#
            + #""payload":{"type":"item_completed","completed_at_ms":\#(cmdEndMs),"item":{"type":"CommandExecution"}}}"#
        let msgTs = iso.string(from: Date(timeIntervalSince1970: Double(streamStartMs) / 1000.0))
        let msgLine = #"{"timestamp":"\#(msgTs)","type":"event_msg","#
            + #""payload":{"type":"item_completed","started_at_ms":\#(streamStartMs),"item":{"type":"AgentMessage"}}}"#

        let lines = [
            makeTaskStartedLine(ts: iso.string(from: cmdEndDate.addingTimeInterval(-60)), window: 475_000),
            makeTurnContextLine(ts: iso.string(from: cmdEndDate.addingTimeInterval(-59)), model: "gpt-5", effort: "high"),
            cmdLine,
            msgLine,
            makeTokenUsageLine(
                ts: iso.string(from: usageDate), model: "gpt-5",
                input: 100_000, cached: 90_000, output: 400, reasoning: 0
            ),
            makeTaskCompleteLine(ts: iso.string(from: completeDate), durationMs: 65_000, ttftMs: 9_000),
        ].joined(separator: "\n") + "\n"
        try Data(lines.utf8).write(to: rolloutURL)

        let parser = CodexRolloutParser(modelCatalog: CodexModelsCatalogReader(codexDir: tempDir))
        let snapshot = try XCTUnwrap(parser.parseRollout(threadId: "thread-timing", rolloutPath: rolloutURL.path))
        let step = try XCTUnwrap(snapshot.stats.steps.first)
        XCTAssertEqual(step.ttftSec, 1.5, accuracy: 0.05)
        XCTAssertEqual(step.streamSec, 4.0, accuracy: 0.05)
        XCTAssertEqual(snapshot.stats.summary.totalDurationSec, 5.5, accuracy: 0.2)
    }
}

private struct MockThreadFixture {
    let threadId: String
    let name: String
    let title: String
    let model: String
    let updatedAt: Int64
    let rolloutPath: String
}

private extension CodexStatusBarTelemetryTests {
    func assertInitialRolloutSnapshot(_ snapshot: CodexRolloutSnapshot) {
        XCTAssertEqual(snapshot.stats.totalSteps, 1)
        XCTAssertEqual(snapshot.stats.summary.sumInput, 20_000)
        XCTAssertEqual(snapshot.stats.summary.sumCached, 80_000)
        XCTAssertEqual(snapshot.stats.summary.latestContextTokens, 100_000)
        XCTAssertEqual(snapshot.stats.summary.cacheHitRate, 80.0, accuracy: 0.1)
        XCTAssertEqual(snapshot.stats.summary.sumOutput, 300)
        XCTAssertEqual(snapshot.stats.summary.sumThink, 100)
        XCTAssertEqual(snapshot.stats.summary.sumCandidate, 200)
        XCTAssertEqual(snapshot.stats.contextWindowTokens, 400_000)
        XCTAssertEqual(snapshot.stats.liveActivity.state, .tool)
        XCTAssertEqual(snapshot.quotas.count, 2)
        XCTAssertEqual(snapshot.quotas.first(where: { $0.window == "5h" })?.remainingPct, 75.0)
        XCTAssertEqual(snapshot.quotas.first(where: { $0.window == "weekly" })?.remainingPct, 88.0)
    }

    func assertAppendedRolloutSnapshot(_ snapshot: CodexRolloutSnapshot) {
        XCTAssertEqual(snapshot.stats.totalSteps, 2)
        XCTAssertEqual(snapshot.stats.summary.sumInput, 26_000)
        XCTAssertEqual(snapshot.stats.summary.sumCached, 194_000)
        XCTAssertEqual(snapshot.stats.summary.sumOutput, 500)
        XCTAssertEqual(snapshot.stats.summary.latestContextTokens, 120_000)
        XCTAssertEqual(snapshot.stats.summary.compactCount, 1)
        XCTAssertEqual(snapshot.stats.summary.latestTtftSec, 1.2, accuracy: 0.01)
        XCTAssertEqual(snapshot.stats.liveActivity.state, .idle)

        let display = MiniDotRingEvaluator.evaluate(
            stats: snapshot.stats,
            preferences: .defaultPreferences,
            metricsPolicy: CodexMetricsPolicy.shared
        )
        XCTAssertEqual(display.contextCapTokens, 400_000)
        XCTAssertEqual(display.contextRatio, 0.30, accuracy: 0.001)
    }

    func writeDemoSessionRollout(now: Date) throws -> URL {
        let sessionsDir = tempDir.appendingPathComponent("sessions/2026/12/16", isDirectory: true)
        try FileManager.default.createDirectory(at: sessionsDir, withIntermediateDirectories: true)
        let rolloutURL = sessionsDir.appendingPathComponent("rollout-demo.jsonl")
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        iso.timeZone = TimeZone(secondsFromGMT: 0)
        let t1 = iso.string(from: now.addingTimeInterval(-6))
        let t2 = iso.string(from: now.addingTimeInterval(-3))
        let lines = [
            makeTurnContextLine(ts: t1, model: "gpt-5", effort: "high"),
            makeTokenUsageLine(ts: t2, model: "gpt-5", input: 50_000, cached: 45_000, output: 150, reasoning: 30),
            makeTokenCountLine(
                ts: t2, window: 250_000, primaryUsed: 15.0, primaryMin: 10_080,
                secondaryUsed: nil, secondaryMin: nil, resetsAt: Int(now.timeIntervalSince1970 + 86_400)
            ),
        ].joined(separator: "\n") + "\n"
        try Data(lines.utf8).write(to: rolloutURL)
        return rolloutURL
    }

    func makeTaskStartedLine(ts: String, window: Int) -> String {
        #"{"timestamp":"\#(ts)","type":"event_msg","payload":{"type":"task_started","model_context_window":\#(window)}}"#
    }

    func makeTurnContextLine(ts: String, model: String, effort: String) -> String {
        #"{"timestamp":"\#(ts)","type":"turn_context","payload":{"model":"\#(model)","effort":"\#(effort)"}}"#
    }

    func makeTaskCompleteLine(ts: String, durationMs: Int, ttftMs: Int) -> String {
        #"{"timestamp":"\#(ts)","type":"event_msg","payload":{"type":"task_complete","#
            + #""duration_ms":\#(durationMs),"time_to_first_token_ms":\#(ttftMs)}}"#
    }

    // swiftlint:disable:next function_parameter_count
    func makeTokenUsageLine(
        ts: String,
        model: String,
        input: Int,
        cached: Int,
        output: Int,
        reasoning: Int
    ) -> String {
        let total = input + output
        return #"{"timestamp":"\#(ts)","type":"token_usage_record","payload":{"model":"\#(model)","usage":"#
            + #"{"input_tokens":\#(input),"cached_input_tokens":\#(cached),"output_tokens":\#(output),"#
            + #""reasoning_output_tokens":\#(reasoning),"total_tokens":\#(total)}}}"#
    }

    // swiftlint:disable:next function_parameter_count
    func makeTokenCountLine(
        ts: String,
        window: Int,
        primaryUsed: Double,
        primaryMin: Int,
        secondaryUsed: Double?,
        secondaryMin: Int?,
        resetsAt: Int = 1_797_893_892
    ) -> String {
        let secPart: String
        if let secondaryUsed, let secondaryMin {
            secPart = #"{"used_percent":\#(secondaryUsed),"window_minutes":\#(secondaryMin),"resets_at":\#(resetsAt)}"#
        } else {
            secPart = "null"
        }
        return #"{"timestamp":"\#(ts)","type":"event_msg","payload":{"type":"token_count","#
            + #""info":{"model_context_window":\#(window)},"rate_limits":{"#
            + #""primary":{"used_percent":\#(primaryUsed),"window_minutes":\#(primaryMin),"resets_at":\#(resetsAt)},"#
            + #""secondary":\#(secPart)}}}"#
    }

    func createMockStateSQLite(at url: URL, fixture: MockThreadFixture) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { if let db { sqlite3_close(db) } }
        let createSQL = """
            CREATE TABLE threads (
                id TEXT PRIMARY KEY, rollout_path TEXT NOT NULL, created_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL, updated_at_ms INTEGER,
                source TEXT NOT NULL DEFAULT 'vscode', model_provider TEXT NOT NULL DEFAULT 'openai',
                cwd TEXT NOT NULL DEFAULT '/tmp', title TEXT NOT NULL, name TEXT,
                model TEXT, reasoning_effort TEXT, tokens_used INTEGER NOT NULL DEFAULT 0,
                archived INTEGER NOT NULL DEFAULT 0
            );
            """
        XCTAssertEqual(sqlite3_exec(db, createSQL, nil, nil, nil), SQLITE_OK)
        let insertSQL = """
            INSERT INTO threads (id, rollout_path, created_at, updated_at, updated_at_ms,
                title, name, model, reasoning_effort, tokens_used, archived)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'medium', 50150, 0);
            """
        var stmt: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, insertSQL, -1, &stmt, nil), SQLITE_OK)
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, fixture.threadId, -1, transient)
        sqlite3_bind_text(stmt, 2, fixture.rolloutPath, -1, transient)
        sqlite3_bind_int64(stmt, 3, fixture.updatedAt)
        sqlite3_bind_int64(stmt, 4, fixture.updatedAt)
        sqlite3_bind_int64(stmt, 5, fixture.updatedAt * 1000)
        sqlite3_bind_text(stmt, 6, fixture.title, -1, transient)
        sqlite3_bind_text(stmt, 7, fixture.name, -1, transient)
        sqlite3_bind_text(stmt, 8, fixture.model, -1, transient)
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
    }

    func createMockGlobalStateSQLite(at url: URL, mode: String) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { if let db { sqlite3_close(db) } }
        XCTAssertEqual(
            sqlite3_exec(db, "CREATE TABLE settings (scope TEXT, key TEXT, value TEXT);", nil, nil, nil),
            SQLITE_OK
        )
        let val = #"[{"fingerprint":"{\"configuredMode\":\"\#(mode)\"}"}]"#
        let sql = "INSERT INTO settings (scope, key, value) VALUES ('atom', 'appearance-analytics-snapshots-v1', ?);"
        var stmt: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, sql, -1, &stmt, nil), SQLITE_OK)
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, val, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
    }
}
