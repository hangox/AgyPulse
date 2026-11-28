import Foundation
import SQLite3
import XCTest
@testable import AgyPulseCore

/// Plan-Execute 双相编排模型状态推导、annotation 兜底、gen_metadata 未知模型学习与回滚单测
final class OrchestratorSQLiteTests: XCTestCase {
    private var tempRootURL = URL(fileURLWithPath: "/tmp")

    override func setUpWithError() throws {
        try super.setUpWithError()
        let unique = "agypulse-orch-tests-\(UUID().uuidString)"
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

    private func makeTestModelCatalog() -> ModelCatalog {
        ModelCatalog(initialLabels: [
            1535: "Gemini 2.5 Pro (XHigh)",
            1532: "Gemini 2.5 Pro (High)",
            1528: "Gemini 2.5 Flash (XHigh)",
        ])
    }

    func testOrchestratorPlanExecuteIncrementalTransitionsAndToggleOff() throws {
        let convId = "conv-orchestrator-lifecycle"
        let dbURL = try createDB(id: convId)
        let reader = ConversationSQLiteReader(antigravityDir: tempRootURL, modelCatalog: makeTestModelCatalog())

        // 1. 规划阶段：USER_INPUT 开启 plan_execute + 1535 (Pro XHigh)
        try insertUserInput(dbURL: dbURL, idx: 0, text: "规划一下方案", planExecute: true)
        try insertPlanner(dbURL: dbURL, idx: 1, modelId: 1535, sec: 1000)
        let planSnap = reader.parseConversationStats(conversationId: convId)
        XCTAssertEqual(planSnap.orchestrator?.phase, .planning)
        XCTAssertEqual(planSnap.orchestrator?.primaryModelLabel, "Gemini 2.5 Pro (XHigh)")
        XCTAssertEqual(planSnap.orchestrator?.currentStepModelLabel, "Gemini 2.5 Pro (XHigh)")
        XCTAssertEqual(planSnap.steps.map(\.orchestratorPhase), [.planning])

        // 2. 增量追加 plan_mode_handoff + 1528 -> 执行阶段仍锁定 Pro 主规划模型，每步精确标注各自阶段
        try insertCheckpoint(dbURL: dbURL, idx: 2, tag: "plan_mode_handoff")
        try insertPlanner(dbURL: dbURL, idx: 3, modelId: 1528, sec: 1010)
        let execSnap = reader.parseConversationStats(conversationId: convId)
        XCTAssertEqual(execSnap.orchestrator?.phase, .executing)
        XCTAssertEqual(execSnap.orchestrator?.primaryModelLabel, "Gemini 2.5 Pro (XHigh)")
        XCTAssertEqual(execSnap.orchestrator?.currentStepModelLabel, "Gemini 2.5 Flash (XHigh)")
        XCTAssertEqual(execSnap.steps.map(\.orchestratorPhase), [.planning, .executing])

        // 3. 末尾追加手动 /compact：必须保持 .executing
        try insertUserInput(dbURL: dbURL, idx: 4, text: "/compact", planExecute: true)
        let afterCompact = reader.parseConversationStats(conversationId: convId)
        XCTAssertEqual(afterCompact.orchestrator?.phase, .executing)
        XCTAssertEqual(afterCompact.orchestrator?.primaryModelLabel, "Gemini 2.5 Pro (XHigh)")

        // 4. 追加 plan_mode_review + 1535 -> 切回规划阶段，全链路三步阶段序列清晰可辨
        try insertCheckpoint(dbURL: dbURL, idx: 5, tag: "plan_mode_review")
        try insertPlanner(dbURL: dbURL, idx: 6, modelId: 1535, sec: 1020)
        let reviewSnap = reader.parseConversationStats(conversationId: convId)
        XCTAssertEqual(reviewSnap.orchestrator?.phase, .planning)
        XCTAssertEqual(reviewSnap.steps.map(\.orchestratorPhase), [.planning, .executing, .planning])

        // 5. 中途关闭 Orchestrator -> orchestrator 为 nil，单步编排阶段同步清空
        try insertUserInput(dbURL: dbURL, idx: 7, text: "切回普通模式", planExecute: false)
        try insertPlanner(dbURL: dbURL, idx: 8, modelId: 1528, sec: 1030)
        let plainSnap = reader.parseConversationStats(conversationId: convId)
        XCTAssertNil(plainSnap.orchestrator)
        XCTAssertEqual(plainSnap.activeModel, "Gemini 2.5 Flash (XHigh)")
        XCTAssertEqual(plainSnap.steps.map(\.orchestratorPhase), [nil, nil, nil, nil])
    }

    func testOrchestratorAnnotationFallbackGenMetadataAndRollback() throws {
        // 1. 无配置块的旧库依赖 annotationPlanExecute: true 兜底
        let legacyConvId = "conv-orchestrator-legacy"
        let legacyDbURL = try createDB(id: legacyConvId)
        try insertUserInput(dbURL: legacyDbURL, idx: 0, text: "旧版提问", planExecute: nil)
        try insertPlanner(dbURL: legacyDbURL, idx: 1, modelId: 1532, sec: 2000)
        let reader = ConversationSQLiteReader(antigravityDir: tempRootURL, modelCatalog: makeTestModelCatalog())
        XCTAssertNil(reader.parseConversationStats(conversationId: legacyConvId, annotationPlanExecute: false).orchestrator)
        let fallbackSnap = reader.parseConversationStats(conversationId: legacyConvId, annotationPlanExecute: true)
        XCTAssertEqual(fallbackSnap.orchestrator?.phase, .planning)
        XCTAssertEqual(fallbackSnap.orchestrator?.primaryModelLabel, "Gemini 2.5 Pro (High)")

        // 2. gen_metadata 兜底学习未知模型 + 步骤回滚重置
        let learnConvId = "conv-orchestrator-genmeta"
        let learnDbURL = try createDB(id: learnConvId)
        try executeSQL(
            dbURL: learnDbURL,
            sql: "CREATE TABLE gen_metadata (idx INTEGER PRIMARY KEY, data BLOB, size INTEGER NOT NULL DEFAULT 0);"
        )
        try insertGenMetadataLabel(dbURL: learnDbURL, idx: 0, modelId: 1999, label: "Gemini Next Preview (Medium)")
        try insertUserInput(dbURL: learnDbURL, idx: 0, text: "启用未来模型", planExecute: true)
        try insertPlanner(dbURL: learnDbURL, idx: 1, modelId: 1999, sec: 3000)
        try insertCheckpoint(dbURL: learnDbURL, idx: 2, tag: "plan_mode_handoff")
        try insertPlanner(dbURL: learnDbURL, idx: 3, modelId: 1528, sec: 3010)

        let learnedSnap = reader.parseConversationStats(conversationId: learnConvId)
        XCTAssertEqual(learnedSnap.orchestrator?.phase, .executing)
        XCTAssertEqual(learnedSnap.orchestrator?.primaryModelLabel, "Gemini Next Preview (Med)")
        XCTAssertEqual(learnedSnap.orchestrator?.currentStepModelLabel, "Gemini 2.5 Flash (XHigh)")

        try executeSQL(dbURL: learnDbURL, sql: "DELETE FROM steps WHERE idx >= 2;")
        let rolledBack = reader.parseConversationStats(conversationId: learnConvId)
        XCTAssertEqual(rolledBack.orchestrator?.phase, .planning)
        XCTAssertEqual(rolledBack.orchestrator?.primaryModelLabel, "Gemini Next Preview (Med)")
    }

    func testNonTerminalEventBlockingPreventsDuplicateOrOutOfOrderEvents() throws {
        let convId = "conv-non-terminal-blocking"
        let dbURL = try createDB(id: convId)
        let reader = ConversationSQLiteReader(antigravityDir: tempRootURL, modelCatalog: makeTestModelCatalog())

        // idx=0 为非终态(status=2)，idx=2 为终态(status=3) handoff，idx=4 为非终态新一轮提问
        try insertUserInput(dbURL: dbURL, idx: 0, text: "首轮", planExecute: true, status: 2)
        try insertPlanner(dbURL: dbURL, idx: 1, modelId: 1535, sec: 1000)
        try insertCheckpoint(dbURL: dbURL, idx: 2, tag: "plan_mode_handoff")
        try insertPlanner(dbURL: dbURL, idx: 3, modelId: 1528, sec: 1010)
        XCTAssertEqual(reader.parseConversationStats(conversationId: convId).orchestrator?.phase, .executing)
        XCTAssertEqual(reader.parseConversationStats(conversationId: convId).orchestrator?.phase, .executing)

        try insertUserInput(dbURL: dbURL, idx: 4, text: "二轮新规划", planExecute: true, status: 2)
        XCTAssertEqual(reader.parseConversationStats(conversationId: convId).orchestrator?.phase, .planning)

        // idx=0 转为终态时重扫不得将 idx=2 handoff 错误乱序覆盖到 idx=4 之后
        try executeSQL(dbURL: dbURL, sql: "UPDATE steps SET status = 3 WHERE idx = 0;")
        let afterZeroSettled = reader.parseConversationStats(conversationId: convId)
        XCTAssertEqual(afterZeroSettled.orchestrator?.phase, .planning)
        XCTAssertEqual(afterZeroSettled.orchestrator?.primaryModelLabel, "Gemini 2.5 Pro (XHigh)")

        try executeSQL(dbURL: dbURL, sql: "UPDATE steps SET status = 3 WHERE idx = 4;")
        try insertPlanner(dbURL: dbURL, idx: 5, modelId: 1532, sec: 1020)
        let afterFourSettled = reader.parseConversationStats(conversationId: convId)
        XCTAssertEqual(afterFourSettled.orchestrator?.phase, .planning)
        XCTAssertEqual(afterFourSettled.orchestrator?.primaryModelLabel, "Gemini 2.5 Pro (High)")
    }

    func testPlainTurnFollowedByOrchestratorTurnAnnotatesOnlyOrchestratorSteps() throws {
        let convId = "conv-plain-then-orch"
        let dbURL = try createDB(id: convId)
        let reader = ConversationSQLiteReader(antigravityDir: tempRootURL, modelCatalog: makeTestModelCatalog())

        try insertUserInput(dbURL: dbURL, idx: 0, text: "普通问答", planExecute: false)
        try insertPlanner(dbURL: dbURL, idx: 1, modelId: 1532, sec: 1000)
        try insertUserInput(dbURL: dbURL, idx: 2, text: "开启综合编排", planExecute: true)
        try insertPlanner(dbURL: dbURL, idx: 3, modelId: 1535, sec: 1010)
        try insertCheckpoint(dbURL: dbURL, idx: 4, tag: "plan_mode_handoff")
        try insertPlanner(dbURL: dbURL, idx: 5, modelId: 1528, sec: 1020)

        let snap = reader.parseConversationStats(conversationId: convId)
        XCTAssertEqual(snap.orchestrator?.phase, .executing)
        XCTAssertEqual(snap.steps.map(\.idx), [1, 3, 5])
        XCTAssertEqual(snap.steps.map(\.orchestratorPhase), [nil, .planning, .executing])
    }
}

private extension OrchestratorSQLiteTests {
    func createDB(id: String) throws -> URL {
        let dbURL = tempRootURL.appendingPathComponent("conversations/\(id).db")
        let sql = "CREATE TABLE steps (idx INTEGER PRIMARY KEY, step_type INTEGER NOT NULL, "
            + "status INTEGER NOT NULL, metadata BLOB, step_payload BLOB);"
        try executeSQL(dbURL: dbURL, sql: sql)
        return dbURL
    }

    func executeSQL(dbURL: URL, sql: String) throws {
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let validDb = db else {
            if let validDb = db { sqlite3_close(validDb) }
            throw NSError(domain: "OrchTestSQLite", code: 1)
        }
        defer { sqlite3_close(validDb) }
        guard sqlite3_exec(validDb, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "OrchTestSQLite", code: 2)
        }
    }

    func insertUserInput(
        dbURL: URL,
        idx: Int,
        text: String,
        planExecute: Bool?,
        status: Int = 3
    ) throws {
        var userInput = TestProtoEncoder.stringField(2, text)
        if let planExecute {
            let f1 = planExecute ? TestProtoEncoder.varintField(6, 1) : TestProtoEncoder.varintField(5, 3)
            let f3 = TestProtoEncoder.dataField(1, f1)
            userInput += TestProtoEncoder.dataField(18, TestProtoEncoder.dataField(3, f3))
        }
        try insertStepRow(
            dbURL: dbURL,
            idx: idx,
            stepType: 14,
            status: status,
            metadata: nil,
            payload: TestProtoEncoder.dataField(19, userInput)
        )
    }

    func insertCheckpoint(dbURL: URL, idx: Int, tag: String) throws {
        let payload = TestProtoEncoder.dataField(114, TestProtoEncoder.stringField(3, tag))
        try insertStepRow(dbURL: dbURL, idx: idx, stepType: 101, metadata: nil, payload: payload)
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
        try insertStepRow(dbURL: dbURL, idx: idx, stepType: 15, metadata: metadata, payload: payload)
    }

    func insertStepRow(
        dbURL: URL,
        idx: Int,
        stepType: Int,
        status: Int = 3,
        metadata: Data?,
        payload: Data?
    ) throws {
        try insertBlobRow(
            dbURL: dbURL,
            sql: "INSERT INTO steps (idx, step_type, status, metadata, step_payload) VALUES (?, \(stepType), \(status), ?, ?);",
            idx: idx,
            blobs: [metadata, payload]
        )
    }

    func insertGenMetadataLabel(dbURL: URL, idx: Int, modelId: Int, label: String) throws {
        let inner = TestProtoEncoder.varintField(3, UInt64(modelId)) + TestProtoEncoder.stringField(21, label)
        let blob = TestProtoEncoder.dataField(1, inner)
        try insertBlobRow(
            dbURL: dbURL,
            sql: "INSERT INTO gen_metadata (idx, data, size) VALUES (?, ?, 0);",
            idx: idx,
            blobs: [blob]
        )
    }

    func insertBlobRow(dbURL: URL, sql: String, idx: Int, blobs: [Data?]) throws {
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let validDb = db else {
            if let validDb = db { sqlite3_close(validDb) }
            throw NSError(domain: "OrchTestSQLite", code: 3)
        }
        defer { sqlite3_close(validDb) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(validDb, sql, -1, &stmt, nil) == SQLITE_OK, let validStmt = stmt else {
            throw NSError(domain: "OrchTestSQLite", code: 4)
        }
        defer { sqlite3_finalize(validStmt) }
        sqlite3_bind_int64(validStmt, 1, sqlite3_int64(idx))
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, data) in blobs.enumerated() {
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
            throw NSError(domain: "OrchTestSQLite", code: 5)
        }
    }
}
