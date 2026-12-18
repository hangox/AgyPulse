@testable import AgyPulseCore
import Foundation
import SQLite3
import XCTest

final class CodexRolloutStreamingPerfTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agypulse-codex-stream-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    func testGiantLinesStreamingParseAndHalfLineResume() throws {
        let rolloutURL = tempDir.appendingPathComponent("rollout-giant.jsonl")
        let hugePayload = String(repeating: "x", count: 2_200_000)
        let giantToolOutput = #"{"timestamp":"2026-12-16T10:00:01.000Z","type":"response_item","#
            + #""payload":{"type":"custom_tool_call_output","output":"\#(hugePayload)"}}"#
        let giantCompacted = #"{"timestamp":"2026-12-16T10:00:02.000Z","type":"compacted","payload":{"summary":"\#(hugePayload)"}}"#
        let usageLine1 = makeTokenUsageLine(
            ts: "2026-12-16T10:00:03.000Z", model: "gpt-5-codex",
            input: 80_000, cached: 60_000, output: 250, reasoning: 50
        )
        let rateLine = makeTokenCountLine(
            ts: "2026-12-16T10:00:03.500Z", window: 400_000,
            primaryUsed: 18.0, primaryMin: 300, secondaryUsed: 9.0, secondaryMin: 10_080
        )
        let trailingHalfLine = makeTokenUsageLine(
            ts: "2026-12-16T10:00:05.000Z", model: "gpt-5-codex",
            input: 90_000, cached: 70_000, output: 120, reasoning: 20
        )

        let initialContent = [
            makeTaskStartedLine(ts: "2026-12-16T10:00:00.000Z", window: 400_000),
            makeTurnContextLine(ts: "2026-12-16T10:00:00.100Z", model: "gpt-5-codex", effort: "high"),
            giantToolOutput,
            giantCompacted,
            usageLine1,
            rateLine,
        ].joined(separator: "\n") + "\n" + trailingHalfLine
        try Data(initialContent.utf8).write(to: rolloutURL)

        let parser = CodexRolloutParser(modelCatalog: CodexModelsCatalogReader(codexDir: tempDir))
        let snap1 = try XCTUnwrap(parser.parseRollout(threadId: "t-giant", rolloutPath: rolloutURL.path))
        XCTAssertEqual(snap1.stats.totalSteps, 1)
        XCTAssertEqual(snap1.stats.summary.compactCount, 1)
        XCTAssertEqual(snap1.stats.summary.latestContextTokens, 80_000)
        XCTAssertEqual(snap1.quotas.first(where: { $0.window == "5h" })?.remainingPct, 82.0)

        let tailRates = CodexRolloutParser.readLatestRateLimitsFromTail(rolloutPath: rolloutURL.path)
        XCTAssertEqual(tailRates?.quotas.first(where: { $0.window == "weekly" })?.remainingPct, 91.0)

        // 补全末尾换行，验证半行不被截断丢弃
        let handle = try FileHandle(forWritingTo: rolloutURL)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("\n".utf8))
        try handle.close()

        let snap2 = try XCTUnwrap(parser.parseRollout(threadId: "t-giant", rolloutPath: rolloutURL.path))
        XCTAssertEqual(snap2.stats.totalSteps, 2)
        XCTAssertEqual(snap2.stats.summary.latestContextTokens, 90_000)
        XCTAssertEqual(snap2.stats.summary.sumOutput, 370)
    }

    func testDailyUsageDiskPersistenceAndMidnightZeroRescan() throws {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date()).addingTimeInterval(10 * 3_600)
        let tomorrow = today.addingTimeInterval(24 * 3_600)
        let iso = makeISOFormatter()

        let rolloutURL = tempDir.appendingPathComponent("rollout-midnight.jsonl")
        let hugeNoise = String(repeating: "z", count: 300_000)
        let line1 = makeTokenUsageLine(
            ts: iso.string(from: today), model: "gpt-5",
            input: 40_000, cached: 30_000, output: 100, reasoning: 20
        )
        let noiseLine = #"{"timestamp":"\#(iso.string(from: today))","type":"response_item","#
            + #""payload":{"type":"custom_tool_call_output","output":"\#(hugeNoise)"}}"#
        let initialData = Data(([line1, noiseLine].joined(separator: "\n") + "\n").utf8)
        try initialData.write(to: rolloutURL)

        let dbURL = tempDir.appendingPathComponent("state_5.sqlite")
        let seed = ThreadSeed(
            id: "t-mid", name: "跨日验证", title: "跨日验证",
            updatedAt: Int64(today.timeIntervalSince1970), path: rolloutURL.path, archived: 0
        )
        try insertMockThreads(at: dbURL, rows: [seed])

        let cacheURL = tempDir.appendingPathComponent("codex-daily-cache.json")
        let reader1 = CodexStateSQLiteReader(codexDir: tempDir)
        let tracker1 = CodexDailyUsageTracker(
            stateReader: reader1,
            modelCatalog: CodexModelsCatalogReader(codexDir: tempDir),
            cacheFileURL: cacheURL
        )
        let snapToday = tracker1.refreshIfNeeded(force: true, now: today)
        XCTAssertEqual(snapToday.totalTokens, 40_100)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cacheURL.path))

        // 重建实例应直接从磁盘命中昨日快照缓存
        let tracker2 = CodexDailyUsageTracker(
            stateReader: CodexStateSQLiteReader(codexDir: tempDir),
            modelCatalog: CodexModelsCatalogReader(codexDir: tempDir),
            cacheFileURL: cacheURL
        )
        XCTAssertEqual(tracker2.currentSnapshot(now: today).totalTokens, 40_100)

        // 用无害空格覆写文件头部旧字节以实证跨午夜绝不从 offset 0 重扫，并追加明日新一步
        let writeHandle = try FileHandle(forWritingTo: rolloutURL)
        try writeHandle.seek(toOffset: 0)
        try writeHandle.write(contentsOf: Data(repeating: 0x20, count: 120))
        try writeHandle.seekToEnd()
        let lineTomorrow = makeTokenUsageLine(
            ts: iso.string(from: tomorrow), model: "gpt-5",
            input: 12_000, cached: 10_000, output: 50, reasoning: 10
        )
        try writeHandle.write(contentsOf: Data((lineTomorrow + "\n").utf8))
        try writeHandle.close()

        let snapTomorrow = tracker2.refreshIfNeeded(force: false, now: tomorrow)
        XCTAssertEqual(snapTomorrow.totalTokens, 12_050)
        XCTAssertEqual(snapTomorrow.yesterdayBrief?.totalTokens, 40_100)
    }

    func testNonBlockingBackgroundDailyUsageRefresh() async throws {
        let now = Date()
        let iso = makeISOFormatter()
        let rolloutURL = tempDir.appendingPathComponent("rollout-async.jsonl")
        let lines = [
            makeTurnContextLine(ts: iso.string(from: now.addingTimeInterval(-5)), model: "gpt-5", effort: "medium"),
            makeTokenUsageLine(
                ts: iso.string(from: now.addingTimeInterval(-2)), model: "gpt-5",
                input: 30_000, cached: 25_000, output: 200, reasoning: 40
            ),
            makeTokenCountLine(
                ts: iso.string(from: now.addingTimeInterval(-1)), window: 250_000,
                primaryUsed: 10.0, primaryMin: 300, secondaryUsed: nil, secondaryMin: nil
            ),
        ].joined(separator: "\n") + "\n"
        try Data(lines.utf8).write(to: rolloutURL)

        let seed = ThreadSeed(
            id: "t-async", name: "异步刷新", title: "异步刷新",
            updatedAt: Int64(now.timeIntervalSince1970), path: rolloutURL.path, archived: 0
        )
        try insertMockThreads(at: tempDir.appendingPathComponent("state_5.sqlite"), rows: [seed])

        let service = CodexTelemetryService(codexDir: tempDir)
        let exp = expectation(description: "Background daily usage callback fires")
        let box = LockedDailyBox()
        service.setBackgroundDailyUsageRefreshedHandler { daily, _ in
            box.set(daily)
            exp.fulfill()
        }

        let immediate = await service.fetchSnapshot(
            windowTitle: "异步刷新",
            forceRefreshDailyUsage: true,
            waitForDailyUsage: false,
            now: now
        )
        XCTAssertEqual(immediate.conversationId, "t-async")
        XCTAssertEqual(immediate.stats.summary.latestContextTokens, 30_000)
        XCTAssertEqual(immediate.quotas.first?.remainingPct, 90.0)
        XCTAssertEqual(immediate.dailyUsage.totalTokens, 0)

        await fulfillment(of: [exp], timeout: 3.0)
        XCTAssertEqual(box.get()?.totalTokens, 30_200)
    }

    func testHistoryAndArchivedThreadTitleFallbackBeyondRecent80() async throws {
        let now = Date()
        let oldRolloutURL = tempDir.appendingPathComponent("rollout-old-90.jsonl")
        let archivedRolloutURL = tempDir.appendingPathComponent("rollout-archived.jsonl")
        try writeSimpleRollout(to: oldRolloutURL, now: now)
        try writeSimpleRollout(to: archivedRolloutURL, now: now)

        let seeds = makeHistoryFallbackSeeds(
            now: now,
            oldPath: oldRolloutURL.path,
            archivedPath: archivedRolloutURL.path
        )
        try insertMockThreads(at: tempDir.appendingPathComponent("state_5.sqlite"), rows: seeds)

        let service = CodexTelemetryService(codexDir: tempDir)
        let oldMatch = await service.fetchSnapshot(windowTitle: "第90条历史会话", waitForDailyUsage: true, now: now)
        XCTAssertEqual(oldMatch.conversationId, "t-old-90")
        XCTAssertTrue(oldMatch.matchedByWindowTitle)
        XCTAssertEqual(oldMatch.stats.summary.latestContextTokens, 77_000)

        let archivedMatch = await service.fetchSnapshot(windowTitle: "已归档历史会话", waitForDailyUsage: true, now: now)
        XCTAssertEqual(archivedMatch.conversationId, "t-archived")
        XCTAssertTrue(archivedMatch.matchedByWindowTitle)
        XCTAssertEqual(archivedMatch.stats.summary.latestContextTokens, 77_000)
    }

    func testCodexDotDotMessagingExclusionSignals() {
        XCTAssertTrue(ComposerSemanticSignals.isCodexNonSessionMessagingAncestorClassList(["messaging-root", "messaging-embedded"]))
        XCTAssertTrue(ComposerSemanticSignals.isCodexNonSessionMessagingAncestorClassList(["reply-chain-host"]))
        XCTAssertTrue(ComposerSemanticSignals.isCodexNonSessionMessagingAncestorClassList([
            "conversation-footer", "translate-x-[calc(var(--orbit-messages-content-x,0)*1px)]",
        ]))
        XCTAssertTrue(ComposerSemanticSignals.isCodexNonSessionMessagingAncestorClassList([
            "[--messaging-header-inset:calc(var(--spacing)*28)]",
        ]))
        XCTAssertFalse(ComposerSemanticSignals.isCodexNonSessionMessagingAncestorClassList(["ComposerLayoutBody-uBBf1A"]))
        XCTAssertFalse(ComposerSemanticSignals.isCodexNonSessionMessagingAncestorClassList(["flex-col", "relative"]))

        let emptySignals = ComposerSemanticSignals()
        XCTAssertTrue(ComposerSemanticSignals.isCodexPureMessagingComposer(
            signals: emptySignals, textFieldDescription: "消息", textFieldPlaceholder: "发送消息"
        ))
        XCTAssertTrue(ComposerSemanticSignals.isCodexPureMessagingComposer(
            signals: emptySignals, textFieldDescription: "Message", textFieldPlaceholder: "Send a message"
        ))
        XCTAssertFalse(ComposerSemanticSignals.isCodexPureMessagingComposer(
            signals: ComposerSemanticSignals(hasModelSelector: true),
            textFieldDescription: "消息", textFieldPlaceholder: "发送消息"
        ))
        XCTAssertFalse(ComposerSemanticSignals.isCodexPureMessagingComposer(
            signals: ComposerSemanticSignals(hasPermissionSelector: true),
            textFieldDescription: "Message", textFieldPlaceholder: "Send a message"
        ))
        XCTAssertFalse(ComposerSemanticSignals.isCodexPureMessagingComposer(
            signals: ComposerSemanticSignals(hasMainPlaceholder: true),
            textFieldDescription: "Message", textFieldPlaceholder: "Send a message"
        ))

        XCTAssertFalse(ComposerSemanticSignals.isCodexMainComposerPlaceholder("Message"))
        XCTAssertFalse(ComposerSemanticSignals.isCodexMainComposerPlaceholder("Send a message"))
        XCTAssertTrue(ComposerSemanticSignals.isCodexMainComposerPlaceholder("和 Codex 一起工作"))
        XCTAssertTrue(ComposerSemanticSignals.isCodexMainComposerPlaceholder("Message ChatGPT"))
    }
}

private final class LockedDailyBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: DailyUsageSnapshot?

    func set(_ next: DailyUsageSnapshot) {
        lock.lock()
        value = next
        lock.unlock()
    }

    func get() -> DailyUsageSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

private struct ThreadSeed {
    let id: String
    let name: String
    let title: String
    let updatedAt: Int64
    let path: String
    let archived: Int64
}

private extension CodexRolloutStreamingPerfTests {
    func makeISOFormatter() -> ISO8601DateFormatter {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        iso.timeZone = TimeZone(secondsFromGMT: 0)
        return iso
    }

    func makeTaskStartedLine(ts: String, window: Int) -> String {
        #"{"timestamp":"\#(ts)","type":"event_msg","payload":{"type":"task_started","model_context_window":\#(window)}}"#
    }

    func makeTurnContextLine(ts: String, model: String, effort: String) -> String {
        #"{"timestamp":"\#(ts)","type":"turn_context","payload":{"model":"\#(model)","effort":"\#(effort)"}}"#
    }

    // swiftlint:disable:next function_parameter_count
    func makeTokenUsageLine(ts: String, model: String, input: Int, cached: Int, output: Int, reasoning: Int) -> String {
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

    func writeSimpleRollout(to url: URL, now: Date) throws {
        let iso = makeISOFormatter()
        let lines = [
            makeTurnContextLine(ts: iso.string(from: now.addingTimeInterval(-200)), model: "gpt-5", effort: "high"),
            makeTokenUsageLine(
                ts: iso.string(from: now.addingTimeInterval(-190)), model: "gpt-5",
                input: 77_000, cached: 50_000, output: 180, reasoning: 30
            ),
        ].joined(separator: "\n") + "\n"
        try Data(lines.utf8).write(to: url)
    }

    func makeHistoryFallbackSeeds(now: Date, oldPath: String, archivedPath: String) -> [ThreadSeed] {
        let baseTs = Int64(now.timeIntervalSince1970)
        var seeds = (0 ..< 89).map { idx in
            ThreadSeed(
                id: "t-recent-\(idx)", name: "最近会话-\(idx)", title: "最近会话-\(idx)",
                updatedAt: baseTs - Int64(idx), path: "", archived: 0
            )
        }
        seeds.append(ThreadSeed(
            id: "t-old-90", name: "第90条历史会话", title: "第90条历史会话",
            updatedAt: baseTs - 10_000, path: oldPath, archived: 0
        ))
        seeds.append(ThreadSeed(
            id: "t-archived", name: "已归档历史会话", title: "已归档历史会话",
            updatedAt: baseTs - 20_000, path: archivedPath, archived: 1
        ))
        return seeds
    }

    func insertMockThreads(at url: URL, rows: [ThreadSeed]) throws {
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
            VALUES (?, ?, ?, ?, ?, ?, ?, 'gpt-5', 'medium', 1000, ?);
            """
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for row in rows {
            var stmt: OpaquePointer?
            XCTAssertEqual(sqlite3_prepare_v2(db, insertSQL, -1, &stmt, nil), SQLITE_OK)
            sqlite3_bind_text(stmt, 1, row.id, -1, transient)
            sqlite3_bind_text(stmt, 2, row.path, -1, transient)
            sqlite3_bind_int64(stmt, 3, row.updatedAt)
            sqlite3_bind_int64(stmt, 4, row.updatedAt)
            sqlite3_bind_int64(stmt, 5, row.updatedAt * 1000)
            sqlite3_bind_text(stmt, 6, row.title, -1, transient)
            sqlite3_bind_text(stmt, 7, row.name, -1, transient)
            sqlite3_bind_int64(stmt, 8, row.archived)
            XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
            sqlite3_finalize(stmt)
        }
    }
}
