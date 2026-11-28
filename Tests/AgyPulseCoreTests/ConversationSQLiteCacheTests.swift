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
}
