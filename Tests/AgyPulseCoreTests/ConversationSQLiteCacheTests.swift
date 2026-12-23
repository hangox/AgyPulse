import Foundation
import SQLite3
import XCTest
@testable import AgyPulseCore

/// ConversationSQLiteReader 文件指纹零重查缓存与按需单文件标注标题单测
final class ConversationSQLiteCacheTests: XCTestCase {
    private var tempRootURL: URL = URL(fileURLWithPath: "/tmp")

    override func setUpWithError() throws {
        try super.setUpWithError()
        let unique = "agypulse-sqlite-cache-tests-\(UUID().uuidString)"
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

    func testFileStampFastPathAndOnDemandAnnotationTitle() throws {
        let convId = "conv-stamp-01"
        let dbURL = try createConversationDB(id: convId)
        try insertStep(dbURL: dbURL, idx: 1, outputTokens: 50)

        let annDir = tempRootURL.appendingPathComponent("annotations")
        try FileManager.default.createDirectory(at: annDir, withIntermediateDirectories: true)
        try "title: \"按需标题测试\"\n".write(
            to: annDir.appendingPathComponent("\(convId).pbtxt"),
            atomically: true,
            encoding: .utf8
        )

        let reader = ConversationSQLiteReader(antigravityDir: tempRootURL)
        let recent = reader.getRecentConversations(limit: 10, forceRefresh: true)
        XCTAssertEqual(recent.first?.id, convId)
        XCTAssertEqual(recent.first?.title, "按需标题测试")

        let snap1 = reader.parseConversationStats(conversationId: convId, stepLimit: 40)
        let snap2 = reader.parseConversationStats(conversationId: convId, stepLimit: 40)
        XCTAssertEqual(snap1.totalSteps, 1)
        XCTAssertEqual(snap2.totalSteps, 1)
        XCTAssertEqual(reader.parsedPayloadCount(for: convId), 1)

        try insertStep(dbURL: dbURL, idx: 2, outputTokens: 100)
        let snap3 = reader.parseConversationStats(conversationId: convId, stepLimit: 40)
        XCTAssertEqual(snap3.totalSteps, 2)
        XCTAssertEqual(reader.parsedPayloadCount(for: convId), 2)
    }

    func testSummaryRunStatusStopsAnimationWithoutConversationDBChange() throws {
        let convId = "conv-summary-abort-01"
        let fixedNow = Date(timeIntervalSince1970: 1_795_944_600)
        let dbURL = try createConversationDB(id: convId)
        try insertUserInputStep(dbURL: dbURL, idx: 0, timestampSec: Int64(fixedNow.timeIntervalSince1970 - 2))

        let summaryURL = tempRootURL.appendingPathComponent("conversation_summaries.db")
        try createSummariesTable(at: summaryURL)
        try upsertSummaryRow(
            at: summaryURL,
            spec: SummaryRowSpec(
                convId: convId,
                status: "CASCADE_RUN_STATUS_RUNNING",
                notFullyIdle: 1,
                killed: 0,
                stepCount: 1,
                lastModified: "2026-11-29T09:29:58Z"
            )
        )

        let reader = ConversationSQLiteReader(antigravityDir: tempRootURL, nowProvider: { fixedNow })
        let runningSnap = reader.parseConversationStats(conversationId: convId, stepLimit: 40)
        XCTAssertEqual(runningSnap.liveActivity.state, .thinking)

        // 不改动单会话 DB，仅更新 conversation_summaries.db 为强行终止后的 IDLE
        try upsertSummaryRow(
            at: summaryURL,
            spec: SummaryRowSpec(
                convId: convId,
                status: "CASCADE_RUN_STATUS_IDLE",
                notFullyIdle: 0,
                killed: 0,
                stepCount: 1,
                lastModified: "2026-11-29T09:30:01.123456Z"
            )
        )

        let stoppedSnap = reader.parseConversationStats(conversationId: convId, stepLimit: 40)
        XCTAssertEqual(stoppedSnap.liveActivity.state, .idle)
        XCTAssertEqual(stoppedSnap.liveActivity.stepIdx, 0)
    }
}

private extension ConversationSQLiteCacheTests {
    func createConversationDB(id: String) throws -> URL {
        let dbURL = tempRootURL.appendingPathComponent("conversations").appendingPathComponent("\(id).db")
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let validDb = db else {
            if let validDb = db { sqlite3_close(validDb) }
            throw NSError(domain: "TestSQLite", code: 1)
        }
        defer { sqlite3_close(validDb) }
        let sql = """
            CREATE TABLE steps (
                idx INTEGER PRIMARY KEY,
                step_type INTEGER NOT NULL,
                status INTEGER NOT NULL,
                metadata BLOB,
                step_payload BLOB
            );
            """
        guard sqlite3_exec(validDb, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "TestSQLite", code: 2)
        }
        return dbURL
    }

    func insertStep(dbURL: URL, idx: Int, outputTokens: Int) throws {
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let validDb = db else {
            if let validDb = db { sqlite3_close(validDb) }
            throw NSError(domain: "TestSQLite", code: 3)
        }
        defer { sqlite3_close(validDb) }

        let usage = TestProtoEncoder.varintField(1, 1437)
            + TestProtoEncoder.varintField(2, 100)
            + TestProtoEncoder.varintField(3, UInt64(outputTokens))
            + TestProtoEncoder.varintField(5, 900)
        let metadata = TestProtoEncoder.timestampField(1, seconds: 1000)
            + TestProtoEncoder.timestampField(6, seconds: 1001)
            + TestProtoEncoder.timestampField(7, seconds: 1003)
            + TestProtoEncoder.dataField(9, usage)
        let payload = TestProtoEncoder.dataField(20, TestProtoEncoder.stringField(1, "步骤 #\(idx)"))

        let sql = "INSERT INTO steps (idx, step_type, status, metadata, step_payload) VALUES (?, 15, 3, ?, ?);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(validDb, sql, -1, &stmt, nil) == SQLITE_OK, let validStmt = stmt else {
            throw NSError(domain: "TestSQLite", code: 4)
        }
        defer { sqlite3_finalize(validStmt) }
        sqlite3_bind_int64(validStmt, 1, sqlite3_int64(idx))
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        _ = metadata.withUnsafeBytes { sqlite3_bind_blob(validStmt, 2, $0.baseAddress, Int32(metadata.count), transient) }
        _ = payload.withUnsafeBytes { sqlite3_bind_blob(validStmt, 3, $0.baseAddress, Int32(payload.count), transient) }
        guard sqlite3_step(validStmt) == SQLITE_DONE else {
            throw NSError(domain: "TestSQLite", code: 5)
        }
    }

    func insertUserInputStep(dbURL: URL, idx: Int, timestampSec: Int64) throws {
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let validDb = db else {
            if let validDb = db { sqlite3_close(validDb) }
            throw NSError(domain: "TestSQLite", code: 6)
        }
        defer { sqlite3_close(validDb) }

        let metadata = TestProtoEncoder.timestampField(1, seconds: timestampSec)
        let payload = TestProtoEncoder.dataField(19, TestProtoEncoder.stringField(2, "中断测试消息"))
        let sql = "INSERT INTO steps (idx, step_type, status, metadata, step_payload) VALUES (?, 14, 3, ?, ?);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(validDb, sql, -1, &stmt, nil) == SQLITE_OK, let validStmt = stmt else {
            throw NSError(domain: "TestSQLite", code: 7)
        }
        defer { sqlite3_finalize(validStmt) }
        sqlite3_bind_int64(validStmt, 1, sqlite3_int64(idx))
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        _ = metadata.withUnsafeBytes { sqlite3_bind_blob(validStmt, 2, $0.baseAddress, Int32(metadata.count), transient) }
        _ = payload.withUnsafeBytes { sqlite3_bind_blob(validStmt, 3, $0.baseAddress, Int32(payload.count), transient) }
        guard sqlite3_step(validStmt) == SQLITE_DONE else {
            throw NSError(domain: "TestSQLite", code: 8)
        }
    }

    func createSummariesTable(at summaryURL: URL) throws {
        var db: OpaquePointer?
        guard sqlite3_open(summaryURL.path, &db) == SQLITE_OK, let validDb = db else {
            if let validDb = db { sqlite3_close(validDb) }
            throw NSError(domain: "TestSQLite", code: 9)
        }
        defer { sqlite3_close(validDb) }
        let sql = """
            CREATE TABLE conversation_summaries (
                conversation_id text PRIMARY KEY,
                title text NOT NULL DEFAULT "",
                status text NOT NULL DEFAULT "",
                not_fully_idle integer NOT NULL DEFAULT 0,
                killed integer NOT NULL DEFAULT 0,
                step_count integer NOT NULL DEFAULT 0,
                last_modified_time text NOT NULL DEFAULT ""
            );
            """
        guard sqlite3_exec(validDb, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "TestSQLite", code: 10)
        }
    }

    struct SummaryRowSpec {
        let convId: String
        let status: String
        let notFullyIdle: Int
        let killed: Int
        let stepCount: Int
        let lastModified: String
    }

    func upsertSummaryRow(at summaryURL: URL, spec: SummaryRowSpec) throws {
        var db: OpaquePointer?
        guard sqlite3_open(summaryURL.path, &db) == SQLITE_OK, let validDb = db else {
            if let validDb = db { sqlite3_close(validDb) }
            throw NSError(domain: "TestSQLite", code: 11)
        }
        defer { sqlite3_close(validDb) }
        let sql = """
            INSERT OR REPLACE INTO conversation_summaries
                (conversation_id, title, status, not_fully_idle, killed, step_count, last_modified_time)
            VALUES (?, '测试会话', ?, ?, ?, ?, ?);
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(validDb, sql, -1, &stmt, nil) == SQLITE_OK, let validStmt = stmt else {
            throw NSError(domain: "TestSQLite", code: 12)
        }
        defer { sqlite3_finalize(validStmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(validStmt, 1, spec.convId, -1, transient)
        sqlite3_bind_text(validStmt, 2, spec.status, -1, transient)
        sqlite3_bind_int64(validStmt, 3, sqlite3_int64(spec.notFullyIdle))
        sqlite3_bind_int64(validStmt, 4, sqlite3_int64(spec.killed))
        sqlite3_bind_int64(validStmt, 5, sqlite3_int64(spec.stepCount))
        sqlite3_bind_text(validStmt, 6, spec.lastModified, -1, transient)
        guard sqlite3_step(validStmt) == SQLITE_DONE else {
            throw NSError(domain: "TestSQLite", code: 13)
        }
    }
}

extension ConversationSQLiteCacheTests {
    func testRecentListResolvesOnlyTopTitlesAndIncludesWALActivity() throws {
        let directory = tempRootURL.appendingPathComponent("conversations")
        let annotations = tempRootURL.appendingPathComponent("annotations")
        try FileManager.default.createDirectory(at: annotations, withIntermediateDirectories: true)
        for index in 0..<40 {
            let file = directory.appendingPathComponent("session-\(index).db")
            try Data().write(to: file)
            let timestamp = Date(timeIntervalSince1970: Double(1000 + index))
            try FileManager.default.setAttributes([.modificationDate: timestamp], ofItemAtPath: file.path)
            let title = annotations.appendingPathComponent("session-\(index).pbtxt")
            try Data("title: \"会话 \(index)\"".utf8).write(to: title)
        }
        try Data([1]).write(to: directory.appendingPathComponent("session-0.db-wal"))
        let reader = ConversationSQLiteReader(antigravityDir: tempRootURL)
        let recent = reader.getRecentConversations(limit: 25)
        XCTAssertEqual(recent.count, 25)
        XCTAssertEqual(recent.first?.title, "会话 0")
        XCTAssertEqual(recent.last?.id, "session-16")
        XCTAssertEqual(reader.cacheLock.withLock { Set($0.cachedAnnotationTitles.keys) }, Set(recent.map(\.id)))
    }
}

extension ConversationSQLiteCacheTests {
    func testTimingAnchorsCloseGapWithoutDuplicationOrStaleTail() throws {
        let url = try createConversationDB(id: "gap")
        for idx in 1...4 { try insertStep(dbURL: url, idx: idx, outputTokens: 100) }
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &handle), SQLITE_OK)
        let db = try XCTUnwrap(handle)
        defer { sqlite3_close(db) }
        let reader = ConversationSQLiteReader(antigravityDir: tempRootURL)
        var entry = CachedConversationEntry()
        XCTAssertEqual(sqlite3_exec(db, "UPDATE steps SET status=1 WHERE idx=2", nil, nil, nil), SQLITE_OK)
        try reader.queryAndMergeTimingAnchors(db: db, working: &entry, shouldReset: false, latestAnyIdx: 4)
        XCTAssertEqual(entry.maxTimingAnchorIdx, 1)
        XCTAssertEqual(entry.completedAfterGap.keys.sorted(), [3, 4])
        XCTAssertEqual(sqlite3_exec(db, "DELETE FROM steps WHERE idx=4", nil, nil, nil), SQLITE_OK)
        try reader.queryAndMergeTimingAnchors(db: db, working: &entry, shouldReset: false, latestAnyIdx: 3)
        XCTAssertEqual(entry.sortedTimingAnchors.map(\.idx), [1, 2, 3])
        XCTAssertEqual(entry.completedAfterGap.keys.sorted(), [3])
        XCTAssertEqual(sqlite3_exec(db, "UPDATE steps SET status=3 WHERE idx=2", nil, nil, nil), SQLITE_OK)
        try reader.queryAndMergeTimingAnchors(db: db, working: &entry, shouldReset: false, latestAnyIdx: 3)
        XCTAssertEqual(entry.maxTimingAnchorIdx, 3)
        XCTAssertTrue(entry.completedAfterGap.isEmpty)
        XCTAssertEqual(entry.sortedTimingAnchors.map(\.idx), [1, 2, 3])
        XCTAssertEqual(sqlite3_exec(db, "DELETE FROM steps WHERE idx>1", nil, nil, nil), SQLITE_OK)
        try reader.queryAndMergeTimingAnchors(db: db, working: &entry, shouldReset: false, latestAnyIdx: 1)
        XCTAssertEqual(entry.sortedTimingAnchors.map(\.idx), [1])
    }
}
