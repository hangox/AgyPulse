import Foundation
import SQLite3
import XCTest
@testable import AgyPulseCore

/// WAL 模式数据库在 `-wal`/`-shm` 被清理后的只读安全降级与守卫单元测试
final class SQLiteWalImmutableFallbackTests: XCTestCase {
    private var tempRootURL: URL = URL(fileURLWithPath: "/tmp")

    override func setUpWithError() throws {
        try super.setUpWithError()
        let unique = "agypulse-wal-fallback-\(UUID().uuidString)"
        tempRootURL = FileManager.default.temporaryDirectory.appendingPathComponent(unique)
        try FileManager.default.createDirectory(
            at: tempRootURL.appendingPathComponent("conversations"),
            withIntermediateDirectories: true
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRootURL)
        try super.tearDownWithError()
    }

    func testWalConversationWithoutShmReadsStepsInsteadOfWaitingForData() throws {
        let convId = "conv-wal-cold"
        let dbURL = tempRootURL
            .appendingPathComponent("conversations")
            .appendingPathComponent("\(convId).db")
        let setupSQL = """
            PRAGMA journal_mode=WAL;
            CREATE TABLE steps (
                idx INTEGER PRIMARY KEY,
                step_type INTEGER NOT NULL,
                status INTEGER NOT NULL,
                metadata BLOB,
                step_payload BLOB
            );
            """
        try executeSQL(dbURL: dbURL, sql: setupSQL)
        try insertPlannerStep(dbURL: dbURL, idx: 1)
        try checkpointAndRemoveWalSidecars(dbURL: dbURL)

        let header = try Data(contentsOf: dbURL).prefix(24)
        XCTAssertEqual(header[18], 2)
        XCTAssertEqual(header[19], 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: "\(dbURL.path)-wal"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: "\(dbURL.path)-shm"))

        // 确认裸 SQLITE_OPEN_READONLY 在 prepare 阶段确实会触发 SQLITE_CANTOPEN (14)
        XCTAssertEqual(probeRawReadOnlyPrepareCode(dbURL: dbURL, sql: "SELECT COUNT(*) FROM steps"), SQLITE_CANTOPEN)

        let catalog = ModelCatalog(initialLabels: [1437: "Gemini 2.5 Pro"])
        let reader = ConversationSQLiteReader(antigravityDir: tempRootURL, modelCatalog: catalog)
        let snapshot = reader.parseConversationStats(conversationId: convId, stepLimit: 40)

        XCTAssertTrue(snapshot.exists)
        XCTAssertEqual(snapshot.totalSteps, 1)
        XCTAssertEqual(snapshot.steps.count, 1)
        XCTAssertEqual(snapshot.activeModel, "Gemini 2.5 Pro")
        XCTAssertEqual(snapshot.summary.sumOutput, 300)
        XCTAssertEqual(snapshot.summary.cacheHitRate, 90.0)
        XCTAssertNotEqual(snapshot.liveActivity.title, LiveActivity.waitingForData.title)
    }

    func testWalSummaryDatabaseWithoutShmReadsTitlesAndRunStatuses() throws {
        let summaryURL = tempRootURL.appendingPathComponent("conversation_summaries.db")
        let setupSQL = """
            PRAGMA journal_mode=WAL;
            CREATE TABLE conversation_summaries (
                conversation_id TEXT PRIMARY KEY,
                title TEXT,
                status TEXT,
                not_fully_idle INTEGER,
                killed INTEGER,
                step_count INTEGER,
                last_modified_time TEXT
            );
            INSERT INTO conversation_summaries VALUES (
                'conv-wal-sum-1',
                '冷库标题恢复测试',
                'CASCADE_RUN_STATUS_IDLE',
                0,
                0,
                12,
                '2026-12-02T06:00:00Z'
            );
            """
        try executeSQL(dbURL: summaryURL, sql: setupSQL)
        try checkpointAndRemoveWalSidecars(dbURL: summaryURL)

        let titles = SQLiteDatabaseHelper.readSummaryTitles(in: tempRootURL)
        XCTAssertEqual(titles["conv-wal-sum-1"], "冷库标题恢复测试")

        let statuses = SQLiteDatabaseHelper.readSummaryRunStatuses(in: tempRootURL)
        XCTAssertEqual(statuses["conv-wal-sum-1"]?.status, "CASCADE_RUN_STATUS_IDLE")
        XCTAssertEqual(statuses["conv-wal-sum-1"]?.stepCount, 12)
    }

    func testImmutableFallbackGuardRejectsNonEmptyWalOrExistingShm() throws {
        let convId = "conv-wal-guard"
        let dbURL = tempRootURL
            .appendingPathComponent("conversations")
            .appendingPathComponent("\(convId).db")
        try executeSQL(
            dbURL: dbURL,
            sql: """
                PRAGMA journal_mode=WAL;
                CREATE TABLE steps (
                    idx INTEGER PRIMARY KEY,
                    step_type INTEGER,
                    status INTEGER,
                    metadata BLOB,
                    step_payload BLOB
                );
                """
        )
        try checkpointAndRemoveWalSidecars(dbURL: dbURL)

        // 1. 无 -wal 无 -shm：允许安全降级
        XCTAssertTrue(SQLiteDatabaseHelper.canSafelyUseImmutableFallback(dbPath: dbURL.path))

        // 2. 0 字节 -wal 且无 -shm：允许安全降级
        let walURL = URL(fileURLWithPath: "\(dbURL.path)-wal")
        try Data().write(to: walURL)
        XCTAssertTrue(SQLiteDatabaseHelper.canSafelyUseImmutableFallback(dbPath: dbURL.path))

        // 3. 存在 -shm：绝不允许走 immutable=1
        try? FileManager.default.removeItem(at: walURL)
        let shmURL = URL(fileURLWithPath: "\(dbURL.path)-shm")
        try Data("shm".utf8).write(to: shmURL)
        XCTAssertFalse(SQLiteDatabaseHelper.canSafelyUseImmutableFallback(dbPath: dbURL.path))
    }

    func testImmutableFallbackGuardRejectsNonEmptyWalWithUncheckpointedFrame() throws {
        let copyDir = tempRootURL.appendingPathComponent("wal-copy")
        try FileManager.default.createDirectory(at: copyDir, withIntermediateDirectories: true)
        let srcURL = copyDir.appendingPathComponent("src.db")
        let dstURL = copyDir.appendingPathComponent("dst.db")
        var rwDb: OpaquePointer?
        XCTAssertEqual(sqlite3_open(srcURL.path, &rwDb), SQLITE_OK)
        let initSQL = """
            PRAGMA journal_mode=WAL;
            CREATE TABLE steps (idx INTEGER PRIMARY KEY);
            INSERT INTO steps VALUES (1);
            PRAGMA wal_checkpoint(TRUNCATE);
            INSERT INTO steps VALUES (2);
            """
        XCTAssertEqual(sqlite3_exec(rwDb, initSQL, nil, nil, nil), SQLITE_OK)
        try FileManager.default.copyItem(at: srcURL, to: dstURL)
        try FileManager.default.copyItem(atPath: "\(srcURL.path)-wal", toPath: "\(dstURL.path)-wal")
        sqlite3_close(rwDb)

        // 存在真实非空 -wal 且无 -shm：绝不走 immutable=1，能完整读到 2 条而非漏读为 1 条
        XCTAssertFalse(FileManager.default.fileExists(atPath: "\(dstURL.path)-shm"))
        XCTAssertFalse(SQLiteDatabaseHelper.canSafelyUseImmutableFallback(dbPath: dstURL.path))
        let guardedDb = try SQLiteDatabaseHelper.openReadOnly(at: dstURL.path)
        var stmt: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(guardedDb, "SELECT COUNT(*) FROM steps", -1, &stmt, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_ROW)
        XCTAssertEqual(sqlite3_column_int(stmt, 0), 2)
        if let validStmt = stmt { sqlite3_finalize(validStmt) }
        sqlite3_close(guardedDb)
    }

    func testWindowTitleMatchPrefersDatabaseCandidateOverAnnotationOnly() throws {
        let annDir = tempRootURL.appendingPathComponent("annotations")
        try FileManager.default.createDirectory(at: annDir, withIntermediateDirectories: true)
        let dbURL = tempRootURL
            .appendingPathComponent("conversations")
            .appendingPathComponent("conv-with-db.db")
        try Data().write(to: dbURL)

        // 同标题候选：无 .db 的记录查看时间更晚，但命中标题时应优先选中真实有 .db 的会话
        try #"title:"重复标题会话" last_user_view_time:{seconds:1795001000 nanos:0}"#.write(
            to: annDir.appendingPathComponent("conv-with-db.pbtxt"),
            atomically: true,
            encoding: .utf8
        )
        try #"title:"重复标题会话" last_user_view_time:{seconds:1795099999 nanos:0}"#.write(
            to: annDir.appendingPathComponent("conv-ann-only.pbtxt"),
            atomically: true,
            encoding: .utf8
        )

        let resolver = ActiveSessionResolver(antigravityDir: tempRootURL)
        let resolved = try XCTUnwrap(
            resolver.resolveActiveConversation(windowTitle: "重复标题会话 — Antigravity")
        )
        XCTAssertEqual(resolved.conversationId, "conv-with-db")
        XCTAssertTrue(resolved.matchedByWindowTitle)
    }
}

private extension SQLiteWalImmutableFallbackTests {
    func executeSQL(dbURL: URL, sql: String) throws {
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let validDb = db else {
            if let validDb = db { sqlite3_close(validDb) }
            throw NSError(domain: "WalTest", code: 1)
        }
        defer { sqlite3_close(validDb) }
        guard sqlite3_exec(validDb, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "WalTest", code: 2)
        }
    }

    func checkpointAndRemoveWalSidecars(dbURL: URL) throws {
        try executeSQL(dbURL: dbURL, sql: "PRAGMA wal_checkpoint(TRUNCATE);")
        try? FileManager.default.removeItem(atPath: "\(dbURL.path)-wal")
        try? FileManager.default.removeItem(atPath: "\(dbURL.path)-shm")
    }

    func probeRawReadOnlyPrepareCode(dbURL: URL, sql: String) -> Int32 {
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let validDb = db else {
            if let validDb = db { sqlite3_close(validDb) }
            return -1
        }
        defer { sqlite3_close(validDb) }
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(validDb, sql, -1, &stmt, nil)
        if let validStmt = stmt { sqlite3_finalize(validStmt) }
        return rc
    }

    func insertPlannerStep(dbURL: URL, idx: Int) throws {
        let usage = TestProtoEncoder.varintField(1, 1437)
            + TestProtoEncoder.varintField(2, 1_000)
            + TestProtoEncoder.varintField(3, 300)
            + TestProtoEncoder.varintField(5, 9_000)
            + TestProtoEncoder.varintField(9, 100)
            + TestProtoEncoder.varintField(10, 200)
        let metadata = TestProtoEncoder.timestampField(1, seconds: 1_796_000_000)
            + TestProtoEncoder.timestampField(6, seconds: 1_796_000_002)
            + TestProtoEncoder.timestampField(7, seconds: 1_796_000_005)
            + TestProtoEncoder.dataField(9, usage)
        let payload = TestProtoEncoder.dataField(20, TestProtoEncoder.stringField(1, "WAL 冷库恢复"))

        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let validDb = db else {
            if let validDb = db { sqlite3_close(validDb) }
            throw NSError(domain: "WalTest", code: 3)
        }
        defer { sqlite3_close(validDb) }
        let sql = "INSERT INTO steps (idx, step_type, status, metadata, step_payload) VALUES (?, 15, 3, ?, ?);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(validDb, sql, -1, &stmt, nil) == SQLITE_OK, let validStmt = stmt else {
            throw NSError(domain: "WalTest", code: 4)
        }
        defer { sqlite3_finalize(validStmt) }
        sqlite3_bind_int64(validStmt, 1, sqlite3_int64(idx))
        bindBlob(metadata, to: validStmt, index: 2)
        bindBlob(payload, to: validStmt, index: 3)
        guard sqlite3_step(validStmt) == SQLITE_DONE else {
            throw NSError(domain: "WalTest", code: 5)
        }
    }

    func bindBlob(_ data: Data, to stmt: OpaquePointer, index: Int32) {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        _ = data.withUnsafeBytes { buf in
            sqlite3_bind_blob(stmt, index, buf.baseAddress, Int32(data.count), transient)
        }
    }
}
