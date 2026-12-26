import Foundation
import SQLite3
import XCTest
@testable import AgyPulseCore

/// ConversationSQLiteReader 增量缓存、5 会话 LRU 淘汰、截断回退与异常兜底单测
final class ConversationSQLiteReaderTests: XCTestCase {
    private var tempRootURL: URL = URL(fileURLWithPath: "/tmp")

    override func setUpWithError() throws {
        try super.setUpWithError()
        let unique = "agypulse-sqlite-tests-\(UUID().uuidString)"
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

    func testStreamingAndOneShotRateFormulas() throws {
        let convId = "conv-alpha-001"
        let dbURL = try createEmptyConversationDB(id: convId)

        try insertPlannerStep(
            dbURL: dbURL,
            idx: 1,
            spec: PlannerStepSpec(
                modelId: 1437,
                startSec: 1000,
                firstOutSec: 1002,
                endSec: 1006,
                inputTokens: 2000,
                cachedTokens: 8000,
                outputTokens: 400
            )
        )
        try insertPlannerStep(
            dbURL: dbURL,
            idx: 2,
            spec: PlannerStepSpec(
                modelId: 1437,
                startSec: 1010,
                firstOutSec: 1011,
                endSec: 1011,
                endNanos: 200_000_000,
                inputTokens: 1000,
                cachedTokens: 9000,
                outputTokens: 60
            )
        )

        let reader = ConversationSQLiteReader(antigravityDir: tempRootURL)
        let snap = reader.parseConversationStats(conversationId: convId, stepLimit: 40)
        XCTAssertTrue(snap.exists)
        XCTAssertEqual(snap.totalSteps, 2)
        XCTAssertEqual(snap.steps[0].streamTps, 100.0)
        XCTAssertFalse(snap.steps[0].isOneShot)
        XCTAssertNil(snap.steps[1].streamTps)
        XCTAssertTrue(snap.steps[1].isOneShot)
        XCTAssertEqual(snap.summary.sumOutput, 460)
        XCTAssertEqual(snap.summary.cacheHitRate, 85.0)
    }

    func testIncrementalCacheSkipsAlreadyParsedPayloads() throws {
        let convId = "conv-inc-cache"
        let dbURL = try createEmptyConversationDB(id: convId)
        try insertPlannerStep(
            dbURL: dbURL,
            idx: 1,
            spec: PlannerStepSpec(
                modelId: 1437, startSec: 1000, firstOutSec: 1001, endSec: 1003,
                inputTokens: 1000, cachedTokens: 4000, outputTokens: 200
            )
        )

        let testCatalog = ModelCatalog(initialLabels: [
            1437: "Gemini 2.5 Pro (Med)",
            1405: "Claude Sonnet 4 (High)",
        ])
        let reader = ConversationSQLiteReader(antigravityDir: tempRootURL, modelCatalog: testCatalog)
        _ = reader.parseConversationStats(conversationId: convId, stepLimit: 40)
        XCTAssertEqual(reader.parsedPayloadCount(for: convId), 1)

        // 重复轮询已完成步骤，不重复解包 step_payload
        _ = reader.parseConversationStats(conversationId: convId, stepLimit: 40)
        XCTAssertEqual(reader.parsedPayloadCount(for: convId), 1)

        // 新增一步后仅增量解包新增的 1 步
        try insertPlannerStep(
            dbURL: dbURL,
            idx: 5,
            spec: PlannerStepSpec(
                modelId: 1405, startSec: 1020, firstOutSec: 1021, endSec: 1023,
                inputTokens: 500, cachedTokens: 4500, outputTokens: 300
            )
        )
        let snap2 = reader.parseConversationStats(conversationId: convId, stepLimit: 1)
        XCTAssertEqual(reader.parsedPayloadCount(for: convId), 2)
        XCTAssertEqual(snap2.totalSteps, 2)
        XCTAssertEqual(snap2.steps.count, 1)
        XCTAssertTrue(snap2.hasMoreSteps)
        XCTAssertEqual(snap2.modelsUsed, ["Gemini 2.5 Pro (Med)", "Claude Sonnet 4 (High)"])
    }

    func testTransientGapDoesNotDecodeCompletedTailAgain() throws {
        let id = "conv-gap"
        let db = try createEmptyConversationDB(id: id)
        let spec = PlannerStepSpec(
            modelId: 1, startSec: 100, firstOutSec: 101, endSec: 102, inputTokens: 10, cachedTokens: 5, outputTokens: 20
        )
        try insertPlannerStep(dbURL: db, idx: 1, spec: spec)
        try insertPlannerStep(dbURL: db, idx: 2, spec: spec)
        try executeSQL(dbURL: db, sql: "UPDATE steps SET status = 2 WHERE idx = 1")
        let reader = ConversationSQLiteReader(antigravityDir: tempRootURL)
        XCTAssertEqual(reader.parseConversationStats(conversationId: id, stepLimit: 40).totalSteps, 2)
        try insertPlannerStep(dbURL: db, idx: 3, spec: spec)
        XCTAssertEqual(reader.parseConversationStats(conversationId: id, stepLimit: 40).totalSteps, 3)
        XCTAssertEqual(reader.parsedPayloadCount(for: id), 4)
        try executeSQL(dbURL: db, sql: "UPDATE steps SET status = 3 WHERE idx = 1")
        XCTAssertEqual(reader.parseConversationStats(conversationId: id, stepLimit: 40).totalSteps, 3)
        XCTAssertEqual(reader.parsedPayloadCount(for: id), 5)
    }

    func testBoundedLRUEvictsOldestBeyondFiveConversations() throws {
        for index in 1 ... 6 {
            let convId = "conv-lru-\(index)"
            let dbURL = try createEmptyConversationDB(id: convId)
            try insertPlannerStep(
                dbURL: dbURL,
                idx: 1,
                spec: PlannerStepSpec(
                    modelId: 1437,
                    startSec: 100,
                    firstOutSec: 101,
                    endSec: 103,
                    inputTokens: 100,
                    cachedTokens: 0,
                    outputTokens: 50
                )
            )
        }

        let reader = ConversationSQLiteReader(antigravityDir: tempRootURL)
        for index in 1 ... 5 {
            _ = reader.parseConversationStats(conversationId: "conv-lru-\(index)")
        }
        _ = reader.parseConversationStats(conversationId: "conv-lru-1")
        _ = reader.parseConversationStats(conversationId: "conv-lru-6")

        XCTAssertEqual(
            reader.cachedConversationIds(),
            ["conv-lru-3", "conv-lru-4", "conv-lru-5", "conv-lru-1", "conv-lru-6"]
        )
        XCTAssertEqual(reader.parsedPayloadCount(for: "conv-lru-2"), 0)
    }

    func testRollbackResetInvalidIdsAndSnapshotFallback() throws {
        let reader = ConversationSQLiteReader(antigravityDir: tempRootURL)
        XCTAssertFalse(ConversationSQLiteReader.isValidConversationId("../etc/passwd"))
        XCTAssertFalse(ConversationSQLiteReader.isValidConversationId(""))
        XCTAssertFalse(reader.parseConversationStats(conversationId: "../../secret").exists)

        let convId = "conv-rollback"
        let dbURL = try createEmptyConversationDB(id: convId)
        for stepIdx in [1, 2] {
            try insertPlannerStep(
                dbURL: dbURL,
                idx: stepIdx,
                spec: PlannerStepSpec(
                    modelId: 1437,
                    startSec: 200,
                    firstOutSec: 201,
                    endSec: 203,
                    inputTokens: 100,
                    cachedTokens: 100,
                    outputTokens: 80
                )
            )
        }
        XCTAssertEqual(reader.parseConversationStats(conversationId: convId).totalSteps, 2)

        try executeSQL(dbURL: dbURL, sql: "DELETE FROM steps WHERE idx = 2;")
        XCTAssertEqual(reader.parseConversationStats(conversationId: convId).totalSteps, 1)

        try executeSQL(dbURL: dbURL, sql: "DROP TABLE steps;")
        let fallbackSnap = reader.parseConversationStats(conversationId: convId)
        XCTAssertTrue(fallbackSnap.exists)
        XCTAssertEqual(fallbackSnap.totalSteps, 1)
    }

    func testLiveActivityDetectionForRunningTool() throws {
        let convId = "conv-live-tool"
        let dbURL = try createEmptyConversationDB(id: convId)
        let fixedNow = Date(timeIntervalSince1970: 2005.4)

        let toolArgs = #"{"toolSummary":"运行单元测试","CommandLine":"swift test"}"#
        let toolCall = TestProtoEncoder.stringField(2, "run_command")
            + TestProtoEncoder.stringField(3, toolArgs)
        let meta = TestProtoEncoder.timestampField(1, seconds: 2002)
            + TestProtoEncoder.dataField(4, toolCall)
        try insertRawRow(
            dbURL: dbURL,
            row: RawStepInsertRow(idx: 9, stepType: 132, status: 2, metadata: meta, payload: nil)
        )

        let reader = ConversationSQLiteReader(
            antigravityDir: tempRootURL,
            nowProvider: { fixedNow }
        )
        let snap = reader.parseConversationStats(conversationId: convId)
        XCTAssertEqual(snap.liveActivity.state, .tool)
        XCTAssertEqual(snap.liveActivity.stepIdx, 9)
        XCTAssertEqual(snap.liveActivity.title, "正在执行 [终端]: 运行单元测试")
        XCTAssertEqual(snap.liveActivity.elapsedSec, 3.4, accuracy: 0.01)
    }

    func testSQLiteEndToEndManualCompactAndHighContextAutoCompact() throws {
        let manualConvId = "conv-manual-compact-e2e"
        let manualDbURL = try createEmptyConversationDB(id: manualConvId)
        let compactPayload = TestProtoEncoder.dataField(19, TestProtoEncoder.stringField(2, "/compact"))
        try insertRawRow(
            dbURL: manualDbURL,
            row: RawStepInsertRow(
                idx: 1,
                stepType: 14,
                status: 3,
                metadata: TestProtoEncoder.timestampField(1, seconds: 2000),
                payload: compactPayload
            )
        )
        let reader = ConversationSQLiteReader(
            antigravityDir: tempRootURL,
            nowProvider: { Date(timeIntervalSince1970: 2001.2) }
        )
        let manualSnap = reader.parseConversationStats(conversationId: manualConvId)
        XCTAssertEqual(manualSnap.liveActivity.state, .compacting)
        XCTAssertEqual(manualSnap.liveActivity.title, "正在压缩上下文摘要 (/compact)")

        let autoConvId = "conv-auto-compact-e2e"
        let autoDbURL = try createEmptyConversationDB(id: autoConvId)
        try insertPlannerStep(
            dbURL: autoDbURL,
            idx: 1,
            spec: PlannerStepSpec(
                modelId: 1437,
                startSec: 1990,
                firstOutSec: 1991,
                endSec: 1993,
                inputTokens: 10_000,
                cachedTokens: 500_000,
                outputTokens: 120
            )
        )
        try insertRawRow(
            dbURL: autoDbURL,
            row: RawStepInsertRow(
                idx: 2,
                stepType: 132,
                status: 3,
                metadata: TestProtoEncoder.timestampField(8, seconds: 1995),
                payload: nil
            )
        )
        let autoSnap = reader.parseConversationStats(conversationId: autoConvId)
        XCTAssertEqual(autoSnap.liveActivity.state, .compacting)
        XCTAssertEqual(autoSnap.liveActivity.title, "上下文已达上限，正在自动压缩摘要...")
    }
}

// MARK: - 测试用临时 SQLite 构造工具

private struct PlannerStepSpec {
    var modelId: Int
    var startSec: Int64
    var firstOutSec: Int64
    var endSec: Int64
    var endNanos: Int64 = 0
    var inputTokens: Int
    var cachedTokens: Int
    var outputTokens: Int
}

private struct RawStepInsertRow {
    var idx: Int
    var stepType: Int
    var status: Int
    var metadata: Data?
    var payload: Data?
}

private extension ConversationSQLiteReaderTests {
    func createEmptyConversationDB(id: String) throws -> URL {
        let dbURL = tempRootURL
            .appendingPathComponent("conversations")
            .appendingPathComponent("\(id).db")
        let createSQL = """
            CREATE TABLE steps (
                idx INTEGER PRIMARY KEY,
                step_type INTEGER NOT NULL,
                status INTEGER NOT NULL,
                metadata BLOB,
                step_payload BLOB
            );
            """
        try executeSQL(dbURL: dbURL, sql: createSQL)
        return dbURL
    }

    func executeSQL(dbURL: URL, sql: String) throws {
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let validDb = db else {
            if let validDb = db { sqlite3_close(validDb) }
            throw NSError(domain: "TestSQLite", code: 1)
        }
        defer { sqlite3_close(validDb) }
        guard sqlite3_exec(validDb, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "TestSQLite", code: 2)
        }
    }

    func insertPlannerStep(dbURL: URL, idx: Int, spec: PlannerStepSpec) throws {
        let usage = TestProtoEncoder.varintField(1, UInt64(spec.modelId))
            + TestProtoEncoder.varintField(2, UInt64(spec.inputTokens))
            + TestProtoEncoder.varintField(3, UInt64(spec.outputTokens))
            + TestProtoEncoder.varintField(5, UInt64(spec.cachedTokens))
            + TestProtoEncoder.varintField(9, UInt64(spec.outputTokens / 2))
            + TestProtoEncoder.varintField(10, UInt64(spec.outputTokens - spec.outputTokens / 2))

        let metadata = TestProtoEncoder.timestampField(1, seconds: spec.startSec)
            + TestProtoEncoder.timestampField(6, seconds: spec.firstOutSec)
            + TestProtoEncoder.timestampField(7, seconds: spec.endSec, nanos: spec.endNanos)
            + TestProtoEncoder.dataField(9, usage)

        let planner = TestProtoEncoder.stringField(1, "测试响应 #\(idx)")
        let payload = TestProtoEncoder.dataField(20, planner)
        try insertRawRow(
            dbURL: dbURL,
            row: RawStepInsertRow(
                idx: idx,
                stepType: 15,
                status: 3,
                metadata: metadata,
                payload: payload
            )
        )
    }

    func insertRawRow(dbURL: URL, row: RawStepInsertRow) throws {
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let validDb = db else {
            if let validDb = db { sqlite3_close(validDb) }
            throw NSError(domain: "TestSQLite", code: 3)
        }
        defer { sqlite3_close(validDb) }

        let sql = "INSERT INTO steps (idx, step_type, status, metadata, step_payload) VALUES (?, ?, ?, ?, ?);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(validDb, sql, -1, &stmt, nil) == SQLITE_OK,
              let validStmt = stmt else {
            throw NSError(domain: "TestSQLite", code: 4)
        }
        defer { sqlite3_finalize(validStmt) }

        sqlite3_bind_int64(validStmt, 1, sqlite3_int64(row.idx))
        sqlite3_bind_int64(validStmt, 2, sqlite3_int64(row.stepType))
        sqlite3_bind_int64(validStmt, 3, sqlite3_int64(row.status))
        bindData(row.metadata, to: validStmt, index: 4)
        bindData(row.payload, to: validStmt, index: 5)

        guard sqlite3_step(validStmt) == SQLITE_DONE else {
            throw NSError(domain: "TestSQLite", code: 5)
        }
    }

    func bindData(_ data: Data?, to stmt: OpaquePointer, index: Int32) {
        guard let data else {
            sqlite3_bind_null(stmt, index)
            return
        }
        let transientDestructor = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        _ = data.withUnsafeBytes { rawBuf in
            sqlite3_bind_blob(
                stmt,
                index,
                rawBuf.baseAddress,
                Int32(data.count),
                transientDestructor
            )
        }
    }
}
