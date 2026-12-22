import Foundation
import SQLite3
import XCTest
@testable import AgyPulseCore

/// 上下文压缩步骤（step_type = 23）解码、SQLite 增量/联动补全与时间轴渲染归并单测
final class CompactStepTimelineTests: XCTestCase {
    private var tempRootURL = URL(fileURLWithPath: "/tmp")

    override func setUpWithError() throws {
        try super.setUpWithError()
        let unique = "agypulse-compact-step-tests-\(UUID().uuidString)"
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

    func testParseCompactStepRowExtractsMetadataSummaryAndRetentionCounts() {
        let catalog = ModelCatalog(initialLabels: [1532: "Gemini 2.5 Pro (High)"])
        let usage = CompactUsageFixture(input: 530_381, cached: 0, output: 7_119, thinking: 1_157, candidate: 5_962)
        let metadata = makeCompactMetadata(
            modelId: 1532, startSec: 1_795_935_000, endSec: 1_795_935_065,
            endNanos: 200_000_000, usage: usage
        )
        let longBody = String(repeating: "要点内容", count: 220)
        let rawSummary = "<summary>\n## 1. Task Overview\n\n\n\(longBody)\n</summary>"
        let payload = makeCompactPayload(CompactPayloadFixture(
            rawSeq: 2, prevCompactIdx: 542, summary: rawSummary,
            artifactCount: 3, subagentCount: 2, userMessageCount: 5
        ))

        let entry = StepRowParser.parseCompactStepRow(
            idx: 1228,
            metadata: metadata,
            payload: payload,
            modelCatalog: catalog
        )
        XCTAssertEqual(entry.idx, 1228)
        XCTAssertEqual(entry.modelId, 1532)
        XCTAssertEqual(entry.modelLabel, "Gemini 2.5 Pro (High)")
        XCTAssertEqual(entry.durationSec, 65.2)
        XCTAssertEqual(entry.inputTokens, 530_381)
        XCTAssertEqual(entry.cachedTokens, 0)
        XCTAssertEqual(entry.contextTokens, 530_381)
        XCTAssertEqual(entry.outputTokens, 7_119)
        XCTAssertEqual(entry.thinkingTokens, 1_157)
        XCTAssertEqual(entry.candidateTokens, 5_962)
        XCTAssertEqual(entry.compactSequence, 3)
        XCTAssertEqual(entry.previousCompactIdx, 542)
        XCTAssertEqual(entry.retainedArtifactCount, 3)
        XCTAssertEqual(entry.retainedSubagentCount, 2)
        XCTAssertEqual(entry.retainedUserMessageCount, 5)
        XCTAssertFalse(entry.summaryCopyText.contains("<summary>"))
        XCTAssertFalse(entry.summaryCopyText.contains("</summary>"))
        XCTAssertFalse(entry.summaryPreview.contains("\n\n\n"))
        XCTAssertTrue(entry.summaryPreview.hasSuffix("…"))
        XCTAssertLessThanOrEqual(entry.summaryPreview.count, CompactStepEntry.maxSummaryPreviewLength + 1)

        // 空数据容错
        let fallback = StepRowParser.parseCompactStepRow(idx: 10, metadata: nil, payload: nil, modelCatalog: catalog)
        XCTAssertEqual(fallback.idx, 10)
        XCTAssertEqual(fallback.modelId, 0)
        XCTAssertNil(fallback.durationSec)
        XCTAssertEqual(fallback.summaryCopyText, "")
    }

    func testSQLiteReaderTracksManualAutoCompactsPaginationRollbackAndModelFallback() throws {
        let convId = "conv-compact-timeline"
        let dbURL = try seedCompactTimelineDatabase(id: convId)
        let catalog = ModelCatalog(initialLabels: [1532: "Gemini 2.5 Pro (High)"])
        let reader = ConversationSQLiteReader(antigravityDir: tempRootURL, modelCatalog: catalog)

        let initial = reader.parseConversationStats(conversationId: convId, stepLimit: 40)
        XCTAssertEqual(initial.compactSteps.map(\.idx), [3])
        let firstCompact = try XCTUnwrap(initial.compactSteps.first)
        XCTAssertTrue(firstCompact.isManual)
        XCTAssertEqual(firstCompact.compactSequence, 1)
        XCTAssertEqual(firstCompact.beforeContextTokens, 500_000)
        XCTAssertEqual(firstCompact.afterContextTokens, 45_000)
        XCTAssertEqual(firstCompact.durationSec, 30.0)
        XCTAssertEqual(initial.summary.compactCount, 1)
        XCTAssertEqual(initial.summary.lastCompactDurationSec, 30.0)

        // #6 完成落盘为 status=3 并紧跟 #7(M:52k) -> 回填未知模型名并识别为自动压缩
        try executeSQL(dbURL: dbURL, sql: "UPDATE steps SET status = 3 WHERE idx = 6;")
        try insertPlanner(dbURL: dbURL, idx: 7, modelId: 1556, sec: 1105, tokens: (52_000, 0))
        let afterDone = reader.parseConversationStats(conversationId: convId, stepLimit: 40)
        XCTAssertEqual(afterDone.compactSteps.map(\.idx), [3, 6])
        let secondCompact = afterDone.compactSteps[1]
        XCTAssertFalse(secondCompact.isManual)
        XCTAssertEqual(secondCompact.modelLabel, "Gemini 2.5 Flash (Med)")
        XCTAssertEqual(secondCompact.compactSequence, 2)
        XCTAssertEqual(secondCompact.beforeContextTokens, 45_000)
        XCTAssertEqual(secondCompact.afterContextTokens, 52_000)
        XCTAssertEqual(secondCompact.cachedTokens, 480_000)
        XCTAssertEqual(afterDone.summary.compactCount, 2)
        XCTAssertEqual(afterDone.summary.lastCompactDurationSec, 39.0)

        let paged = reader.parseConversationStats(conversationId: convId, stepLimit: 1)
        XCTAssertEqual(paged.steps.map(\.idx), [7])
        XCTAssertEqual(paged.compactSteps.map(\.idx), [6])

        try executeSQL(dbURL: dbURL, sql: "DELETE FROM steps WHERE idx >= 5;")
        let rolledBack = reader.parseConversationStats(conversationId: convId, stepLimit: 40)
        XCTAssertEqual(rolledBack.compactSteps.map(\.idx), [3])
        XCTAssertEqual(rolledBack.summary.compactCount, 1)
    }

    private func seedCompactTimelineDatabase(id convId: String) throws -> URL {
        let dbURL = try createDB(id: convId)
        try insertPlanner(dbURL: dbURL, idx: 1, modelId: 1532, sec: 1000, tokens: (4_000, 496_000))
        try insertUserInput(dbURL: dbURL, idx: 2, sec: 1010, text: "/compact 保留关键约束")
        try insertCompact(dbURL: dbURL, spec: CompactRowFixture(
            idx: 3, status: 3, modelId: 1532, startSec: 1011, endSec: 1041,
            input: 500_000, cached: 0, rawSeq: 0, summary: "<summary>第一次摘要</summary>"
        ))
        try insertPlanner(dbURL: dbURL, idx: 4, modelId: 1532, sec: 1045, tokens: (45_000, 0))
        try insertUserInput(dbURL: dbURL, idx: 5, sec: 1060, text: "继续帮我优化时间轴")
        try insertCompact(dbURL: dbURL, spec: CompactRowFixture(
            idx: 6, status: 2, modelId: 1556, startSec: 1061, endSec: 1100,
            input: 20_000, cached: 480_000, rawSeq: 1, summary: "<summary>未落盘摘要</summary>"
        ))
        try insertGenMetadataLabel(dbURL: dbURL, idx: 1, modelId: 1556, label: "Gemini 2.5 Flash (Med)")
        return dbURL
    }

    func testTimelineRenderStateMergesCompactStepsAndSnapshotJSONStaysBackwardCompatible() throws {
        var stats = makeRenderFixtureStats()
        let rendered = TimelineRenderState.build(from: stats)
        XCTAssertEqual(rendered.items.map(\.stepIdx), [13, 12, 11, 10])
        XCTAssertEqual(rendered.items.map(\.kind), [.modelStep, .compactStep, .userInput, .modelStep])

        let compactItem = rendered.items[1]
        let display = try XCTUnwrap(compactItem.compactDisplay)
        XCTAssertEqual(display.badgeText, L10n.tr("自动压缩", en: "Auto Compact"))
        XCTAssertEqual(display.headlineText, "528.3k → 49.6k (-91%)")
        XCTAssertEqual(display.durationText, "65.2s")
        XCTAssertEqual(display.cacheDisplay?.tone, .critical)
        XCTAssertEqual(display.cacheDisplay?.label, L10n.tr("缓 0%", en: "C 0%"))
        XCTAssertEqual(compactItem.copyPayload, "完整压缩摘要")
        XCTAssertEqual(compactItem.copyButtonLabel, L10n.tr("复制摘要", en: "Copy Summary"))
        XCTAssertTrue(display.hasExpandableDetail)
        XCTAssertNotNil(display.modelTag)

        stats.exists = true
        let encoded = try JSONEncoder().encode(stats)
        var jsonObject = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        jsonObject.removeValue(forKey: "compactSteps")
        let legacyData = try JSONSerialization.data(withJSONObject: jsonObject)
        let decoded = try JSONDecoder().decode(ConversationStatsSnapshot.self, from: legacyData)
        XCTAssertEqual(decoded.compactSteps, [])
    }
}

private extension CompactStepTimelineTests {
    struct CompactUsageFixture {
        let input: Int
        let cached: Int
        let output: Int
        let thinking: Int
        let candidate: Int
    }

    struct CompactPayloadFixture {
        let rawSeq: Int
        let prevCompactIdx: Int?
        let summary: String
        let artifactCount: Int
        let subagentCount: Int
        let userMessageCount: Int
    }

    struct StepRowFixture {
        let idx: Int
        let stepType: Int
        let status: Int
        let metadata: Data?
        let payload: Data?
    }

    struct CompactRowFixture {
        let idx: Int
        let status: Int
        let modelId: Int
        let startSec: Int64
        let endSec: Int64
        let input: Int
        let cached: Int
        let rawSeq: Int
        let summary: String
    }

    func makeRenderFixtureStats() -> ConversationStatsSnapshot {
        var stats = ConversationStatsSnapshot.empty(conversationId: "conv-render")
        stats.exists = true
        stats.modelsUsed = ["Gemini 2.5 Pro (High)", "Gemini 2.5 Flash (Med)"]
        stats.steps = [
            makeStep(idx: 10, modelLabel: "Gemini 2.5 Pro (High)", context: 528_263),
            makeStep(idx: 13, modelLabel: "Gemini 2.5 Pro (High)", context: 49_608),
        ]
        stats.userInputs = [
            UserInputEntry(idx: 11, timestampSec: 1_795_935_000, previewText: "继续", fullText: "继续"),
        ]
        stats.compactSteps = [
            CompactStepEntry(
                idx: 12, modelId: 1532, modelLabel: "Gemini 2.5 Pro (High)", isManual: false,
                durationSec: 65.2, inputTokens: 530_381, cachedTokens: 0,
                outputTokens: 7_119, thinkingTokens: 1_157, candidateTokens: 5_962,
                compactSequence: 3, summaryCharCount: 10_908, summaryPreview: "压缩摘要预览",
                summaryCopyText: "完整压缩摘要", retainedUserMessageCount: 22,
                retainedArtifactCount: 33, retainedSubagentCount: 20,
                beforeContextTokens: 528_263, afterContextTokens: 49_608
            ),
        ]
        return stats
    }

    func makeStep(idx: Int, modelLabel: String, context: Int) -> StepMetrics {
        StepMetrics(
            idx: idx, modelId: 1532, modelLabel: modelLabel,
            ttftSec: 1.0, streamSec: 2.0, totalSec: 3.0,
            inputTokens: context, cachedTokens: 0, contextTokens: context,
            thinkingTokens: 50, candidateTokens: 150, outputTokens: 200,
            streamTps: 100.0, e2eTps: 66.7, displayTps: 100.0,
            isOneShot: false, actions: [], thinkingPreview: ""
        )
    }

    func makeCompactMetadata(
        modelId: Int,
        startSec: Int64,
        endSec: Int64,
        endNanos: Int64 = 0,
        usage: CompactUsageFixture
    ) -> Data {
        let usageMsg = TestProtoEncoder.varintField(1, UInt64(modelId))
            + TestProtoEncoder.varintField(2, UInt64(usage.input))
            + TestProtoEncoder.varintField(3, UInt64(usage.output))
            + TestProtoEncoder.varintField(5, UInt64(usage.cached))
            + TestProtoEncoder.varintField(9, UInt64(usage.thinking))
            + TestProtoEncoder.varintField(10, UInt64(usage.candidate))
        return TestProtoEncoder.timestampField(1, seconds: startSec)
            + TestProtoEncoder.timestampField(8, seconds: endSec, nanos: endNanos)
            + TestProtoEncoder.dataField(9, usageMsg)
    }

    func makeCompactPayload(_ spec: CompactPayloadFixture) -> Data {
        var inner = Data()
        if spec.rawSeq > 0 {
            inner += TestProtoEncoder.varintField(1, UInt64(spec.rawSeq))
        }
        inner += TestProtoEncoder.stringField(5, spec.summary)
        if let prevCompactIdx = spec.prevCompactIdx {
            inner += TestProtoEncoder.varintField(11, UInt64(prevCompactIdx))
        }
        for idx in 0 ..< spec.artifactCount {
            inner += TestProtoEncoder.stringField(14, "artifact-\(idx)")
        }
        for idx in 0 ..< spec.subagentCount {
            inner += TestProtoEncoder.stringField(20, "subagent-\(idx)")
        }
        for idx in 0 ..< spec.userMessageCount {
            inner += TestProtoEncoder.stringField(30, "msg-\(idx)")
        }
        return TestProtoEncoder.dataField(30, inner)
    }

    func createDB(id: String) throws -> URL {
        let dbURL = tempRootURL.appendingPathComponent("conversations").appendingPathComponent("\(id).db")
        let sql = """
        CREATE TABLE steps (
            idx INTEGER PRIMARY KEY,
            step_type INTEGER NOT NULL,
            status INTEGER NOT NULL DEFAULT 3,
            metadata BLOB,
            step_payload BLOB
        );
        CREATE TABLE gen_metadata (
            idx INTEGER PRIMARY KEY,
            data BLOB
        );
        """
        try executeSQL(dbURL: dbURL, sql: sql)
        return dbURL
    }

    func executeSQL(dbURL: URL, sql: String) throws {
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let validDb = db else {
            if let validDb = db { sqlite3_close(validDb) }
            throw NSError(domain: "CompactStepTestSQLite", code: 1)
        }
        defer { sqlite3_close(validDb) }
        guard sqlite3_exec(validDb, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "CompactStepTestSQLite", code: 2)
        }
    }

    func insertStepRow(dbURL: URL, row: StepRowFixture) throws {
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let validDb = db else {
            if let validDb = db { sqlite3_close(validDb) }
            throw NSError(domain: "CompactStepTestSQLite", code: 3)
        }
        defer { sqlite3_close(validDb) }
        let sql = "INSERT INTO steps (idx, step_type, status, metadata, step_payload) VALUES (?, ?, ?, ?, ?)"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(validDb, sql, -1, &stmt, nil) == SQLITE_OK, let validStmt = stmt else {
            throw NSError(domain: "CompactStepTestSQLite", code: 4)
        }
        defer { sqlite3_finalize(validStmt) }
        sqlite3_bind_int64(validStmt, 1, Int64(row.idx))
        sqlite3_bind_int64(validStmt, 2, Int64(row.stepType))
        sqlite3_bind_int64(validStmt, 3, Int64(row.status))
        bindBlob(stmt: validStmt, index: 4, data: row.metadata)
        bindBlob(stmt: validStmt, index: 5, data: row.payload)
        guard sqlite3_step(validStmt) == SQLITE_DONE else {
            throw NSError(domain: "CompactStepTestSQLite", code: 5)
        }
    }

    func insertGenMetadataLabel(dbURL: URL, idx: Int, modelId: Int, label: String) throws {
        let info = TestProtoEncoder.varintField(3, UInt64(modelId)) + TestProtoEncoder.stringField(21, label)
        let blob = TestProtoEncoder.dataField(1, info)
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let validDb = db else {
            if let validDb = db { sqlite3_close(validDb) }
            throw NSError(domain: "CompactStepTestSQLite", code: 6)
        }
        defer { sqlite3_close(validDb) }
        let sql = "INSERT INTO gen_metadata (idx, data) VALUES (?, ?)"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(validDb, sql, -1, &stmt, nil) == SQLITE_OK, let validStmt = stmt else {
            throw NSError(domain: "CompactStepTestSQLite", code: 7)
        }
        defer { sqlite3_finalize(validStmt) }
        sqlite3_bind_int64(validStmt, 1, Int64(idx))
        bindBlob(stmt: validStmt, index: 2, data: blob)
        guard sqlite3_step(validStmt) == SQLITE_DONE else {
            throw NSError(domain: "CompactStepTestSQLite", code: 8)
        }
    }

    func bindBlob(stmt: OpaquePointer, index: Int32, data: Data?) {
        guard let data else {
            sqlite3_bind_null(stmt, index)
            return
        }
        data.withUnsafeBytes { raw in
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            sqlite3_bind_blob(stmt, index, raw.baseAddress, Int32(raw.count), transient)
        }
    }

    func insertPlanner(dbURL: URL, idx: Int, modelId: Int, sec: Int64, tokens: (input: Int, cached: Int)) throws {
        let usage = TestProtoEncoder.varintField(1, UInt64(modelId))
            + TestProtoEncoder.varintField(2, UInt64(tokens.input))
            + TestProtoEncoder.varintField(3, 120)
            + TestProtoEncoder.varintField(5, UInt64(tokens.cached))
        let metadata = TestProtoEncoder.timestampField(1, seconds: sec)
            + TestProtoEncoder.timestampField(6, seconds: sec + 1)
            + TestProtoEncoder.timestampField(7, seconds: sec + 3)
            + TestProtoEncoder.dataField(9, usage)
        let row = StepRowFixture(idx: idx, stepType: 15, status: 3, metadata: metadata, payload: nil)
        try insertStepRow(dbURL: dbURL, row: row)
    }

    func insertUserInput(dbURL: URL, idx: Int, sec: Int64, text: String) throws {
        let payload = TestProtoEncoder.dataField(19, TestProtoEncoder.stringField(2, text))
        let metadata = TestProtoEncoder.timestampField(1, seconds: sec)
        let row = StepRowFixture(idx: idx, stepType: 14, status: 3, metadata: metadata, payload: payload)
        try insertStepRow(dbURL: dbURL, row: row)
    }

    func insertCompact(dbURL: URL, spec: CompactRowFixture) throws {
        let usage = CompactUsageFixture(
            input: spec.input, cached: spec.cached, output: 500, thinking: 100, candidate: 400
        )
        let metadata = makeCompactMetadata(
            modelId: spec.modelId, startSec: spec.startSec, endSec: spec.endSec, usage: usage
        )
        let payload = makeCompactPayload(CompactPayloadFixture(
            rawSeq: spec.rawSeq, prevCompactIdx: nil, summary: spec.summary,
            artifactCount: 1, subagentCount: 0, userMessageCount: 2
        ))
        let row = StepRowFixture(idx: spec.idx, stepType: 23, status: spec.status, metadata: metadata, payload: payload)
        try insertStepRow(dbURL: dbURL, row: row)
    }
}
