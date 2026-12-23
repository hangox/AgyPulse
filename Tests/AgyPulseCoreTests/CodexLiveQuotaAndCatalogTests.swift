import Foundation
import SQLite3
import XCTest

@testable import AgyPulseCore

/// 验证 camelCase/snake_case 配额解析、尾扫扩窗与 `.zst` 跳过、多线程选最新及 `codex.db` 非本地会话识别
final class CodexLiveQuotaAndCatalogTests: XCTestCase {
    func testParseRateLimitBucketsSupportsCamelCaseAndSnakeCase() {
        let camel: [String: Any] = [
            "limitName": "pro-extra",
            "primary": [
                "usedPercent": 60.0,
                "windowDurationMins": 10080,
                "resetsAt": 1_798_321_753
            ],
            "secondary": [
                "usedPercent": 15.5,
                "windowDurationMins": 300,
                "resetsAt": 1_798_010_000
            ]
        ]
        let camelBuckets = CodexRolloutParser.parseRateLimitBuckets(from: camel)
        XCTAssertEqual(camelBuckets.count, 2)
        XCTAssertEqual(camelBuckets.first?.group, "ChatGPT (pro-extra)")
        XCTAssertEqual(camelBuckets.first?.window, "weekly")
        XCTAssertEqual(camelBuckets.first?.remainingPct, 40.0)
        XCTAssertNotNil(camelBuckets.first?.resetTime)
        XCTAssertEqual(camelBuckets.last?.window, "5h")
        XCTAssertEqual(camelBuckets.last?.remainingPct, 84.5)

        let snake: [String: Any] = [
            "limit_name": "team",
            "primary": [
                "used_percent": 47.0,
                "window_minutes": 10080,
                "resets_at": 1_798_321_753
            ]
        ]
        let snakeBuckets = CodexRolloutParser.parseRateLimitBuckets(from: snake)
        XCTAssertEqual(snakeBuckets.count, 1)
        XCTAssertEqual(snakeBuckets.first?.group, "ChatGPT (team)")
        XCTAssertEqual(snakeBuckets.first?.remainingPct, 53.0)
    }

    func testReadLatestRateLimitsFromTailExpandsWindowAndSkipsZst() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let zstURL = tempDir.appendingPathComponent("rollout-archived.jsonl.zst")
        try Data([0x28, 0xB5, 0x2F, 0xFD, 0x00]).write(to: zstURL)
        XCTAssertNil(CodexRolloutParser.readLatestRateLimitsFromTail(rolloutPath: zstURL.path))

        // 构造一个尾部填充约 700KB 普通事件、rate_limits 位于倒数 ~700KB 处的大 rollout 文件
        let rolloutURL = tempDir.appendingPathComponent("rollout-large-tail.jsonl")
        let rateLine = makeTokenCountLine(
            ts: "2026-12-23T05:00:00Z",
            usedPercent: 60.0,
            windowMinutes: 10080,
            resetsAt: 1_798_321_753
        )
        let fillerLine = "{\"timestamp\":\"2026-12-23T05:01:00Z\",\"type\":\"response_item\",\"payload\":{\"type\":\"message\",\"text\":\""
            + String(repeating: "x", count: 700_000)
            + "\"}}\n"
        try (rateLine + "\n" + fillerLine).write(to: rolloutURL, atomically: true, encoding: .utf8)

        let result = CodexRolloutParser.readLatestRateLimitsFromTail(rolloutPath: rolloutURL.path, maxTailBytes: 524_288)
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.quotas.first?.remainingPct, 40.0)
    }

    func testTailSkipsBrokenNewestLineAndHandlesMissingFinalNewline() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let file = tempDir.appendingPathComponent("tail.jsonl")
        let valid = makeTokenCountLine(
            ts: "2026-12-23T05:00:00Z", usedPercent: 60, windowMinutes: 10080, resetsAt: 1_798_321_753
        )
        for suffix in ["", "\n{\"rate_limits\":null}\n{\"rate_limits\":"] {
            try (valid + suffix).write(to: file, atomically: true, encoding: .utf8)
            let hit = CodexRolloutParser.readLatestRateLimitsFromTail(rolloutPath: file.path)
            XCTAssertEqual(hit?.quotas.first?.remainingPct, 40)
        }
    }

    func testResolveLatestGlobalQuotasPicksNewestTimestampAcrossTopThreads() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let oldRollout = tempDir.appendingPathComponent("rollout-old.jsonl")
        let newRollout = tempDir.appendingPathComponent("rollout-new.jsonl")
        try (makeTokenCountLine(
            ts: "2026-12-22T12:00:00Z",
            usedPercent: 47.0,
            windowMinutes: 10080,
            resetsAt: 1_798_321_753
        ) + "\n").write(to: oldRollout, atomically: true, encoding: .utf8)
        try (makeTokenCountLine(
            ts: "2026-12-23T05:30:00Z",
            usedPercent: 60.0,
            windowMinutes: 10080,
            resetsAt: 1_798_321_753
        ) + "\n").write(to: newRollout, atomically: true, encoding: .utf8)

        // 首条 thread 的 updated_at 更大但内部 rate_limits 时间戳较旧，第二条 rate_limits 时间戳更新
        try createStateDB(at: tempDir.appendingPathComponent("state_5.sqlite"), rows: [
            StateRow(id: "t-old", name: "旧配额会话", model: "gpt-5", updatedAt: 1_798_004_000, rolloutPath: oldRollout.path),
            StateRow(id: "t-new", name: "新配额会话", model: "gpt-5", updatedAt: 1_798_003_900, rolloutPath: newRollout.path)
        ])

        let service = CodexTelemetryService(codexDir: tempDir)
        let snapshot = await service.fetchSnapshot(
            windowTitle: "新对话",
            liveHints: nil,
            forceRefreshDailyUsage: false,
            waitForDailyUsage: false,
            now: Date(timeIntervalSince1970: 1_798_004_010)
        )
        XCTAssertEqual(snapshot.quotas.first?.window, "weekly")
        XCTAssertEqual(snapshot.quotas.first?.remainingPct, 40.0)
    }

    func testCatalogDetectsCloudChatGPTAndRemoteHostInsteadOfNewChat() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try createStateDB(at: tempDir.appendingPathComponent("state_5.sqlite"), rows: [])
        try createCatalogDB(
            at: tempDir.appendingPathComponent("sqlite/codex.db"),
            rows: [
                CatalogRow(
                    hostId: "chatgpt:acc:user",
                    title: "云端课程学习",
                    sourceKind: "chatgpt",
                    origin: "tpp",
                    updatedAt: 1_798_004_000
                ),
                CatalogRow(
                    hostId: "remote-ssh:mini",
                    title: "远端构建任务",
                    sourceKind: "vscode",
                    origin: "",
                    updatedAt: 1_798_003_900
                )
            ]
        )

        let service = CodexTelemetryService(codexDir: tempDir)
        let cloudSnap = await service.fetchSnapshot(
            windowTitle: "云端课程学习",
            liveHints: nil,
            waitForDailyUsage: false,
            now: Date(timeIntervalSince1970: 1_798_004_010)
        )
        XCTAssertEqual(cloudSnap.conversationTitle, "云端课程学习")
        XCTAssertTrue(cloudSnap.stats.liveActivity.title.contains("云端会话"))

        let remoteSnap = await service.fetchSnapshot(
            windowTitle: "远端构建任务…",
            liveHints: nil,
            waitForDailyUsage: false,
            now: Date(timeIntervalSince1970: 1_798_004_010)
        )
        XCTAssertEqual(remoteSnap.conversationTitle, "远端构建任务…")
        XCTAssertTrue(remoteSnap.stats.liveActivity.title.contains("远程会话"))
    }

    func testLiveQuotaOverridesStaleRolloutAndDoesNotRegress() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let staleRollout = tempDir.appendingPathComponent("rollout-yesterday.jsonl")
        try (makeTokenCountLine(
            ts: "2026-12-22T12:00:00Z",
            usedPercent: 47.0,
            windowMinutes: 10080,
            resetsAt: 1_798_321_753
        ) + "\n").write(to: staleRollout, atomically: true, encoding: .utf8)
        try createStateDB(at: tempDir.appendingPathComponent("state_5.sqlite"), rows: [
            StateRow(id: "t-stale", name: "昨日会话", model: "gpt-5", updatedAt: 1_797_940_800, rolloutPath: staleRollout.path)
        ])

        let liveBucket = QuotaBucket(
            id: "codex-primary-weekly",
            group: "ChatGPT",
            window: "weekly",
            remainingPct: 40.0,
            exactRemainingPct: 40.0,
            resetTime: "2026-12-26T21:49:13Z"
        )
        let liveFetchedAt: Double = 1_798_004_050
        let mockClient = MockLiveQuotaClient(
            result: CodexLiveRateLimitsResult(quotas: [liveBucket], fetchedAtSec: liveFetchedAt, accountId: "acc-1")
        )
        let service = CodexTelemetryService(codexDir: tempDir, liveQuotaClient: mockClient)

        let exp = expectation(description: "后台实时配额刷新回调")
        service.setBackgroundQuotaRefreshedHandler { quotas in
            if quotas.first?.remainingPct == 40.0 {
                exp.fulfill()
            }
        }

        // 首次快照立即返回本地旧值（不阻塞主流程），同时触发后台实时配额拉取
        let initial = await service.fetchSnapshot(
            windowTitle: "云端新页面",
            waitForDailyUsage: false,
            now: Date(timeIntervalSince1970: liveFetchedAt)
        )
        XCTAssertEqual(initial.quotas.first?.remainingPct, 53.0)
        await fulfillment(of: [exp], timeout: 3.0)

        // 随后再次拉取时，旧 rollout（时间戳早于 liveFetchedAt）不得覆盖实时 40.0%
        let refreshed = await service.fetchSnapshot(
            windowTitle: "云端新页面",
            waitForDailyUsage: false,
            now: Date(timeIntervalSince1970: liveFetchedAt + 10)
        )
        XCTAssertEqual(refreshed.quotas.first?.remainingPct, 40.0)
    }
}

private struct MockLiveQuotaClient: CodexLiveQuotaFetching {
    let result: CodexLiveRateLimitsResult?

    func fetchRateLimits(timeoutSec: TimeInterval) async -> CodexLiveRateLimitsResult? {
        _ = timeoutSec
        return result
    }
}

private extension CodexLiveQuotaAndCatalogTests {
    func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("agypulse-live-quota-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func makeTokenCountLine(ts: String, usedPercent: Double, windowMinutes: Int, resetsAt: Int) -> String {
        "{\"timestamp\":\"\(ts)\",\"type\":\"event_msg\",\"payload\":{\"type\":\"token_count\","
            + "\"rate_limits\":{\"limit_id\":\"codex\",\"primary\":{\"used_percent\":\(usedPercent),"
            + "\"window_minutes\":\(windowMinutes),\"resets_at\":\(resetsAt)}}}}"
    }

    struct StateRow {
        let id: String
        let name: String
        let model: String
        let updatedAt: Int64
        let rolloutPath: String
    }

    struct CatalogRow {
        let hostId: String
        let title: String
        let sourceKind: String
        let origin: String
        let updatedAt: Double
    }

    func createStateDB(at url: URL, rows: [StateRow]) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let createSQL = """
            CREATE TABLE threads (
                id TEXT PRIMARY KEY,
                name TEXT,
                title TEXT,
                cwd TEXT,
                model TEXT,
                reasoning_effort TEXT,
                tokens_used INTEGER,
                updated_at INTEGER,
                updated_at_ms INTEGER,
                archived INTEGER,
                rollout_path TEXT
            );
            """
        XCTAssertEqual(sqlite3_exec(db, createSQL, nil, nil, nil), SQLITE_OK)
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for row in rows {
            var stmt: OpaquePointer?
            let sql = "INSERT INTO threads VALUES (?, ?, ?, '/tmp', ?, 'medium', 100, ?, ?, 0, ?);"
            XCTAssertEqual(sqlite3_prepare_v2(db, sql, -1, &stmt, nil), SQLITE_OK)
            sqlite3_bind_text(stmt, 1, row.id, -1, transient)
            sqlite3_bind_text(stmt, 2, row.name, -1, transient)
            sqlite3_bind_text(stmt, 3, row.name, -1, transient)
            sqlite3_bind_text(stmt, 4, row.model, -1, transient)
            sqlite3_bind_int64(stmt, 5, row.updatedAt)
            sqlite3_bind_int64(stmt, 6, row.updatedAt * 1_000)
            sqlite3_bind_text(stmt, 7, row.rolloutPath, -1, transient)
            XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
            sqlite3_finalize(stmt)
        }
    }

    func createCatalogDB(at url: URL, rows: [CatalogRow]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let createSQL = """
            CREATE TABLE local_thread_catalog (
                host_id TEXT NOT NULL,
                display_title TEXT NOT NULL,
                source_kind TEXT NOT NULL,
                conversation_origin TEXT,
                source_updated_at REAL NOT NULL
            );
            """
        XCTAssertEqual(sqlite3_exec(db, createSQL, nil, nil, nil), SQLITE_OK)
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for row in rows {
            var stmt: OpaquePointer?
            let sql = "INSERT INTO local_thread_catalog VALUES (?, ?, ?, ?, ?);"
            XCTAssertEqual(sqlite3_prepare_v2(db, sql, -1, &stmt, nil), SQLITE_OK)
            sqlite3_bind_text(stmt, 1, row.hostId, -1, transient)
            sqlite3_bind_text(stmt, 2, row.title, -1, transient)
            sqlite3_bind_text(stmt, 3, row.sourceKind, -1, transient)
            sqlite3_bind_text(stmt, 4, row.origin, -1, transient)
            sqlite3_bind_double(stmt, 5, row.updatedAt)
            XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
            sqlite3_finalize(stmt)
        }
    }
}
