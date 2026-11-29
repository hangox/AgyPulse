import Foundation
import SQLite3
import XCTest
@testable import AgyPulseCore

/// 时间轴用户输入解析、文本折叠、时间格式化与 SQLite 增量/分页边界切片单测
final class UserInputTimelineTests: XCTestCase {
    private var tempRootURL = URL(fileURLWithPath: "/tmp")

    override func setUpWithError() throws {
        try super.setUpWithError()
        let unique = "agypulse-user-input-tests-\(UUID().uuidString)"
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

    func testCollapseSingleLinePreservesUserSymbolsAndTruncatesCleanly() {
        let raw = "  #445 请检查 `foo_bar`\n\n和 **bold** > quote  "
        let collapsed = ToolActionFormatter.collapseSingleLine(raw, maxLen: 120)
        XCTAssertEqual(collapsed, "#445 请检查 `foo_bar` 和 **bold** > quote")

        let longText = String(repeating: "a", count: 130)
        let truncated = ToolActionFormatter.collapseSingleLine(longText, maxLen: 120)
        XCTAssertEqual(truncated.count, 121)
        XCTAssertTrue(truncated.hasSuffix("…"))
    }

    func testFormatStepClockTimeHandlesValidAndInvalidTimestamps() {
        XCTAssertNil(TelemetryCopyFormatter.formatStepClockTime(timestampSec: 0))
        XCTAssertNil(TelemetryCopyFormatter.formatStepClockTime(timestampSec: -10))
        XCTAssertNil(TelemetryCopyFormatter.formatStepClockTime(timestampSec: .nan))

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600) ?? .current
        let comps = DateComponents(year: 2026, month: 11, day: 29, hour: 9, minute: 5, second: 30)
        let date = calendar.date(from: comps) ?? Date()
        XCTAssertEqual(
            TelemetryCopyFormatter.formatStepClockTime(
                timestampSec: date.timeIntervalSince1970,
                calendar: calendar
            ),
            "09:05"
        )
    }

    func testParseUserInputRowExtractsTextAttachmentsTimestampAndFiltersEmpty() {
        // 1. 正常多行带符号文本 + 2 个附件 + 超过 2048 字符截断 + 时间戳
        let longBody = "#123 检查 `snake_case`\n" + String(repeating: "x", count: 2100)
        let payload = makeUserInputPayload(text: longBody, attachmentCount: 2)
        let meta = TestProtoEncoder.timestampField(1, seconds: 1_795_934_000)

        let entry = StepRowParser.parseUserInputRow(idx: 18, metadata: meta, payload: payload)
        XCTAssertEqual(entry?.idx, 18)
        XCTAssertEqual(entry?.timestampSec, 1_795_934_000)
        XCTAssertEqual(entry?.attachmentCount, 2)
        XCTAssertEqual(entry?.isManualCompact, false)
        XCTAssertTrue(entry?.previewText.hasPrefix("#123 检查 `snake_case` ") == true)
        XCTAssertEqual(entry?.fullText.count, ToolAction.maxCopyPayloadLength)

        // 2. 纯附件无文本
        let attachmentOnly = makeUserInputPayload(text: "   ", attachmentCount: 1)
        let attachEntry = StepRowParser.parseUserInputRow(idx: 19, metadata: nil, payload: attachmentOnly)
        XCTAssertEqual(attachEntry?.previewText, "")
        XCTAssertEqual(attachEntry?.fullText, "")
        XCTAssertEqual(attachEntry?.attachmentCount, 1)

        // 3. 空文本且无附件返回 nil
        let emptyPayload = makeUserInputPayload(text: "  \n ", attachmentCount: 0)
        XCTAssertNil(StepRowParser.parseUserInputRow(idx: 20, metadata: nil, payload: emptyPayload))
        XCTAssertNil(StepRowParser.parseUserInputRow(idx: 21, metadata: nil, payload: nil))
    }

    func testSQLiteReaderReadsSlicesResetsAndPreservesTransientUserInputs() throws {
        let convId = "conv-user-input-window"
        let dbURL = try createDB(id: convId)
        let catalog = ModelCatalog(initialLabels: [1535: "Gemini 2.5 Pro (High)"])
        let reader = ConversationSQLiteReader(antigravityDir: tempRootURL, modelCatalog: catalog)

        // 构造两页历史：#0(U) -> #1(M) -> #2(U) -> #3(M) -> #4(U) -> #5(M) -> #6(U, 瞬态尚未回复)
        try insertStepRow(
            dbURL: dbURL, idx: 0, stepType: 14, status: 3,
            blobs: (TestProtoEncoder.timestampField(1, seconds: 1000), makeUserInputPayload(text: "第0轮旧提问"))
        )
        try insertPlanner(dbURL: dbURL, idx: 1, modelId: 1535, sec: 1002)
        try insertStepRow(
            dbURL: dbURL, idx: 2, stepType: 14, status: 3,
            blobs: (TestProtoEncoder.timestampField(1, seconds: 1010), makeUserInputPayload(text: "第1轮提问"))
        )
        try insertPlanner(dbURL: dbURL, idx: 3, modelId: 1535, sec: 1012)
        try insertStepRow(
            dbURL: dbURL, idx: 4, stepType: 14, status: 3,
            blobs: (TestProtoEncoder.timestampField(1, seconds: 1020), makeUserInputPayload(text: "第2轮提问 #latest"))
        )
        try insertPlanner(dbURL: dbURL, idx: 5, modelId: 1535, sec: 1022)
        try insertStepRow(
            dbURL: dbURL, idx: 6, stepType: 14, status: 2,
            blobs: (TestProtoEncoder.timestampField(1, seconds: 1030), makeUserInputPayload(text: "刚发出的瞬态提问"))
        )

        // stepLimit = 2：窗口包含模型步 #3, #5（排除 #1），因此应保留 #2, #4, #6 并裁掉 #0
        let paged = reader.parseConversationStats(conversationId: convId, stepLimit: 2)
        XCTAssertEqual(paged.steps.map(\.idx), [3, 5])
        XCTAssertTrue(paged.hasMoreSteps)
        XCTAssertEqual(paged.userInputs.map(\.idx), [2, 4, 6])
        XCTAssertEqual(paged.userInputs.last?.previewText, "刚发出的瞬态提问")

        // 完整加载全部页：包含 #0
        let full = reader.parseConversationStats(conversationId: convId, stepLimit: 40)
        XCTAssertFalse(full.hasMoreSteps)
        XCTAssertEqual(full.userInputs.map(\.idx), [0, 2, 4, 6])

        // 模拟瞬态 #6 完成落盘，再追加 #7 模型步
        try executeSQL(dbURL: dbURL, sql: "UPDATE steps SET status = 3 WHERE idx = 6;")
        try insertPlanner(dbURL: dbURL, idx: 7, modelId: 1535, sec: 1035)
        let nextSnap = reader.parseConversationStats(conversationId: convId, stepLimit: 40)
        XCTAssertEqual(nextSnap.steps.map(\.idx), [1, 3, 5, 7])
        XCTAssertEqual(nextSnap.userInputs.map(\.idx), [0, 2, 4, 6])

        // 模拟步骤回滚删除 idx >= 4
        try executeSQL(dbURL: dbURL, sql: "DELETE FROM steps WHERE idx >= 4;")
        let rolledBack = reader.parseConversationStats(conversationId: convId, stepLimit: 40)
        XCTAssertEqual(rolledBack.steps.map(\.idx), [1, 3])
        XCTAssertEqual(rolledBack.userInputs.map(\.idx), [0, 2])
    }
}

private extension UserInputTimelineTests {
    func makeUserInputPayload(text: String, attachmentCount: Int = 0) -> Data {
        var inner = TestProtoEncoder.stringField(2, text)
        for idx in 0 ..< attachmentCount {
            inner += TestProtoEncoder.stringField(9, "attachment-\(idx)")
        }
        return TestProtoEncoder.dataField(19, inner)
    }

    func createDB(id: String) throws -> URL {
        let dbURL = tempRootURL
            .appendingPathComponent("conversations")
            .appendingPathComponent("\(id).db")
        let sql = """
        CREATE TABLE steps (
            idx INTEGER PRIMARY KEY,
            step_type INTEGER NOT NULL,
            status INTEGER NOT NULL DEFAULT 3,
            metadata BLOB,
            step_payload BLOB
        );
        """
        try executeSQL(dbURL: dbURL, sql: sql)
        return dbURL
    }

    func executeSQL(dbURL: URL, sql: String) throws {
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let validDb = db else {
            if let validDb = db { sqlite3_close(validDb) }
            throw NSError(domain: "UserInputTestSQLite", code: 1)
        }
        defer { sqlite3_close(validDb) }
        guard sqlite3_exec(validDb, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "UserInputTestSQLite", code: 2)
        }
    }

    func insertPlanner(dbURL: URL, idx: Int, modelId: Int, sec: Int64) throws {
        let usage = TestProtoEncoder.varintField(1, UInt64(modelId))
            + TestProtoEncoder.varintField(2, 1000)
            + TestProtoEncoder.varintField(3, 100)
            + TestProtoEncoder.varintField(5, 2000)
        let metadata = TestProtoEncoder.timestampField(1, seconds: sec)
            + TestProtoEncoder.timestampField(6, seconds: sec + 1)
            + TestProtoEncoder.timestampField(7, seconds: sec + 3)
            + TestProtoEncoder.dataField(9, usage)
        let payload = TestProtoEncoder.dataField(20, TestProtoEncoder.stringField(1, "步骤 #\(idx)"))
        try insertStepRow(dbURL: dbURL, idx: idx, stepType: 15, status: 3, blobs: (metadata, payload))
    }

    func insertStepRow(
        dbURL: URL,
        idx: Int,
        stepType: Int,
        status: Int,
        blobs: (metadata: Data?, payload: Data?)
    ) throws {
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let validDb = db else {
            if let validDb = db { sqlite3_close(validDb) }
            throw NSError(domain: "UserInputTestSQLite", code: 3)
        }
        defer { sqlite3_close(validDb) }
        let sql = "INSERT INTO steps (idx, step_type, status, metadata, step_payload) VALUES (?, \(stepType), \(status), ?, ?);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(validDb, sql, -1, &stmt, nil) == SQLITE_OK, let validStmt = stmt else {
            throw NSError(domain: "UserInputTestSQLite", code: 4)
        }
        defer { sqlite3_finalize(validStmt) }
        sqlite3_bind_int64(validStmt, 1, sqlite3_int64(idx))
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, data) in [blobs.metadata, blobs.payload].enumerated() {
            let col = Int32(offset + 2)
            if let data {
                _ = data.withUnsafeBytes { raw in
                    sqlite3_bind_blob(validStmt, col, raw.baseAddress, Int32(data.count), transient)
                }
            } else {
                sqlite3_bind_null(validStmt, col)
            }
        }
        guard sqlite3_step(validStmt) == SQLITE_DONE else {
            throw NSError(domain: "UserInputTestSQLite", code: 5)
        }
    }
}
