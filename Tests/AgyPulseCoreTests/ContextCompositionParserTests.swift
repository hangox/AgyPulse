import Foundation
import SQLite3
import XCTest
@testable import AgyPulseCore

/// `gen_metadata` 上下文组成解析、多模态防失真、等比归一化与缺表优雅回退单测
final class ContextCompositionParserTests: XCTestCase {
    private var tempRootURL: URL = URL(fileURLWithPath: "/tmp")

    override func setUpWithError() throws {
        try super.setUpWithError()
        let unique = "agypulse-ctx-comp-tests-\(UUID().uuidString)"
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

    func testParseGenMetadataBucketsToolsAndIgnoresRawImageBytes() throws {
        let bigPngBytes = Data(repeating: 0x89, count: 500_000)
        let payload = buildSampleGenMetadataPayload(
            includeImages: true,
            rawImageBlob: bigPngBytes
        )

        let snapshot = try XCTUnwrap(ContextCompositionParser.parseGenMetadata(idx: 42, data: payload))
        XCTAssertEqual(snapshot.genMetadataIdx, 42)
        XCTAssertGreaterThan(snapshot.systemPromptEstTokens, 0)
        XCTAssertEqual(snapshot.toolDefinitionCount, 2)
        XCTAssertGreaterThan(snapshot.toolDefinitionsEstTokens, 0)
        XCTAssertGreaterThan(snapshot.toolOutputTerminalEstTokens, 0)
        XCTAssertGreaterThan(snapshot.toolOutputFileReadEstTokens, 0)
        XCTAssertGreaterThan(snapshot.toolOutputSearchMcpEstTokens, 0)
        XCTAssertGreaterThan(snapshot.toolOutputOtherEstTokens, 0)
        XCTAssertGreaterThan(snapshot.userAndSystemMsgEstTokens, 0)
        XCTAssertGreaterThan(snapshot.modelAndThinkingEstTokens, 0)
        // 验证 500KB 图片原始字节不会被当成文本算进 token，只按张数定额估算
        XCTAssertEqual(snapshot.imageCount, 2)
        XCTAssertEqual(snapshot.imageEstTokens, 2 * ContextCompositionParser.estimatedTokensPerImage)
        XCTAssertLessThan(snapshot.totalEstTokens, 20_000)
    }

    func testBuildNormalizedSegmentsMatchesUsedTokensAndHidesZeroImages() throws {
        let withoutImgData = buildSampleGenMetadataPayload(includeImages: false, rawImageBlob: Data())
        let snapshotNoImg = try XCTUnwrap(ContextCompositionParser.parseGenMetadata(idx: 1, data: withoutImgData))
        let segmentsNoImg = ContextCompositionParser.buildNormalizedSegments(
            from: snapshotNoImg,
            usedTokens: 437_600,
            capTokens: 500_000
        )

        XCTAssertEqual(segmentsNoImg.map(\.category), [.systemAndTools, .toolOutput, .conversation])
        XCTAssertFalse(segmentsNoImg.contains(where: { $0.category == .images }))
        XCTAssertEqual(segmentsNoImg.reduce(0) { $0 + $1.tokens }, 437_600)
        XCTAssertEqual(segmentsNoImg.reduce(0.0) { $0 + $1.shareOfUsedPct }, 100.0, accuracy: 0.05)

        let withImgData = buildSampleGenMetadataPayload(includeImages: true, rawImageBlob: Data(repeating: 1, count: 1024))
        let snapshotWithImg = try XCTUnwrap(ContextCompositionParser.parseGenMetadata(idx: 2, data: withImgData))
        let segmentsWithImg = ContextCompositionParser.buildNormalizedSegments(
            from: snapshotWithImg,
            usedTokens: 400_000,
            capTokens: 500_000
        )
        XCTAssertEqual(segmentsWithImg.map(\.category), [.systemAndTools, .toolOutput, .conversation, .images])
        XCTAssertEqual(segmentsWithImg.reduce(0) { $0 + $1.tokens }, 400_000)
        XCTAssertTrue(ContextCompositionParser.buildNormalizedSegments(from: snapshotWithImg, usedTokens: 0, capTokens: 500_000).isEmpty)
    }

    func testSQLiteReaderReadsAndCachesGenMetadataAndFallsBackWhenMissing() throws {
        let legacyId = "conv-legacy-no-gen"
        let legacyDB = try createConversationDB(id: legacyId, withGenMetadataTable: false)
        try insertPlannerStep(dbURL: legacyDB, idx: 1, input: 10_000, cached: 90_000)

        let reader = ConversationSQLiteReader(antigravityDir: tempRootURL)
        let legacySnap = reader.parseConversationStats(conversationId: legacyId)
        XCTAssertTrue(legacySnap.exists)
        XCTAssertNil(legacySnap.contextComposition)

        let modernId = "conv-modern-gen"
        let modernDB = try createConversationDB(id: modernId, withGenMetadataTable: true)
        try insertPlannerStep(dbURL: modernDB, idx: 1, input: 20_000, cached: 180_000)
        try insertGenMetadata(
            dbURL: modernDB,
            idx: 7,
            data: buildSampleGenMetadataPayload(includeImages: true, rawImageBlob: Data(repeating: 0xAA, count: 128))
        )

        let firstSnap = reader.parseConversationStats(conversationId: modernId)
        XCTAssertEqual(firstSnap.contextComposition?.genMetadataIdx, 7)
        XCTAssertEqual(firstSnap.contextComposition?.imageCount, 2)

        // 插入最新序号 9 后重新解析应切换到最新一行（如压缩后仅保留少量消息）
        try insertPlannerStep(dbURL: modernDB, idx: 2, input: 8_000, cached: 72_000)
        try insertGenMetadata(
            dbURL: modernDB,
            idx: 9,
            data: buildSampleGenMetadataPayload(includeImages: false, rawImageBlob: Data())
        )
        let secondSnap = reader.parseConversationStats(conversationId: modernId)
        XCTAssertEqual(secondSnap.contextComposition?.genMetadataIdx, 9)
        XCTAssertEqual(secondSnap.contextComposition?.imageCount, 0)
    }

    func testDrawerEvaluatorProducesSegmentsOrFallbackCleanly() throws {
        let now = Date(timeIntervalSince1970: 1_795_400_000)
        let payload = buildSampleGenMetadataPayload(includeImages: true, rawImageBlob: Data(repeating: 2, count: 64))
        let composition = try XCTUnwrap(ContextCompositionParser.parseGenMetadata(idx: 3, data: payload))
        let statsWithComp = makeEvaluatorSampleStats(composition: composition)
        let snapWithComp = TelemetrySnapshot(
            conversationId: "drawer-comp",
            conversationTitle: "测试上下文组成",
            recentConversations: [],
            stats: statsWithComp,
            quotas: [],
            timestampMs: 0
        )
        var prefs = DropletDisplayPreferences.defaultPreferences
        prefs.contextCapMode = .practical500k

        let model = ComposerStatusBarDrawerEvaluator.evaluate(snapshot: snapWithComp, preferences: prefs, now: now)
        XCTAssertTrue(model.context.hasComposition)
        XCTAssertEqual(model.context.compositionSegments.count, 4)
        XCTAssertEqual(model.context.compositionSegments.reduce(0) { $0 + $1.tokens }, 400_000)

        let snapFallback = TelemetrySnapshot(
            conversationId: "drawer-comp",
            conversationTitle: "回退测试",
            recentConversations: [],
            stats: makeEvaluatorSampleStats(composition: nil),
            quotas: [],
            timestampMs: 0
        )
        let fallbackModel = ComposerStatusBarDrawerEvaluator.evaluate(snapshot: snapFallback, preferences: prefs, now: now)
        XCTAssertFalse(fallbackModel.context.hasComposition)
        XCTAssertTrue(fallbackModel.context.compositionSegments.isEmpty)
    }

    private func makeEvaluatorSampleStats(composition: ContextCompositionSnapshot?) -> ConversationStatsSnapshot {
        let step = StepMetrics(
            idx: 1, modelId: 1437, modelLabel: "Gemini 2.5 Pro",
            ttftSec: 0.8, streamSec: 1.5, totalSec: 2.3,
            inputTokens: 12_000, cachedTokens: 388_000, contextTokens: 400_000,
            thinkingTokens: 50, candidateTokens: 150, outputTokens: 200,
            streamTps: 133.3, e2eTps: 87.0, displayTps: 133.3,
            isOneShot: false, actions: [], thinkingPreview: ""
        )
        return ConversationStatsSnapshot(
            conversationId: "drawer-comp",
            exists: true,
            activeModel: "Gemini 2.5 Pro",
            modelsUsed: ["Gemini 2.5 Pro"],
            liveActivity: .idleWaiting,
            steps: [step],
            trendSteps: [step],
            totalSteps: 1,
            hasMoreSteps: false,
            cappedByMaxLimit: false,
            appliedLimit: 40,
            maxStepLimit: 2000,
            stepsFingerprint: "fp",
            summary: .empty,
            contextComposition: composition
        )
    }
}

private extension ContextCompositionParserTests {
    func buildSampleGenMetadataPayload(includeImages: Bool, rawImageBlob: Data) -> Data {
        let sysPrompt = TestProtoEncoder.stringField(1, "You are Antigravity coding assistant. 请遵守安全与代码规范。")
        let toolDef1 = TestProtoEncoder.stringField(1, "{\"name\":\"run_command\",\"desc\":\"execute terminal command\"}")
        let toolDef2 = TestProtoEncoder.stringField(1, "{\"name\":\"read_file\",\"desc\":\"read file contents\"}")

        let userText = includeImages
            ? TestProtoEncoder.varintField(2, 1)
                + TestProtoEncoder.stringField(3, "请排查为什么状态条抽屉显示异常，结合截图看看")
                + TestProtoEncoder.dataField(19, rawImageBlob)
            : TestProtoEncoder.varintField(2, 1)
                + TestProtoEncoder.stringField(3, "请排查为什么状态条抽屉显示异常")

        let tcCmd = TestProtoEncoder.stringField(1, "call_cmd_1")
            + TestProtoEncoder.stringField(2, "run_command")
        let tcRead = TestProtoEncoder.stringField(1, "call_read_2")
            + TestProtoEncoder.stringField(2, "read_file")
        let tcMcp = TestProtoEncoder.stringField(1, "call_mcp_3")
            + TestProtoEncoder.stringField(2, "search_web")
        let tcOther = TestProtoEncoder.stringField(1, "call_other_4")
            + TestProtoEncoder.stringField(2, "custom_lint")

        var modelMsg = TestProtoEncoder.varintField(2, 2)
            + TestProtoEncoder.stringField(11, "Analyzing layout geometry and mouse monitor thresholds in detail")
            + TestProtoEncoder.stringField(3, "已完成检查并整理出修复计划。")
            + TestProtoEncoder.dataField(6, tcCmd)
            + TestProtoEncoder.dataField(6, tcRead)
            + TestProtoEncoder.dataField(6, tcMcp)
            + TestProtoEncoder.dataField(6, tcOther)
        if includeImages {
            modelMsg += TestProtoEncoder.dataField(19, rawImageBlob)
        }

        let respCmd = TestProtoEncoder.varintField(2, 4)
            + TestProtoEncoder.stringField(7, "call_cmd_1")
            + TestProtoEncoder.stringField(3, String(repeating: "swift test output line\n", count: 24))
        let respRead = TestProtoEncoder.varintField(2, 4)
            + TestProtoEncoder.stringField(7, "call_read_2")
            + TestProtoEncoder.stringField(3, String(repeating: "let drawerWidth: CGFloat = 520\n", count: 16))
        let respMcp = TestProtoEncoder.varintField(2, 4)
            + TestProtoEncoder.stringField(7, "call_mcp_3")
            + TestProtoEncoder.stringField(3, "Documentation result snippet from search_web")
        let respOther = TestProtoEncoder.varintField(2, 4)
            + TestProtoEncoder.stringField(7, "call_other_4")
            + TestProtoEncoder.stringField(3, "Custom lint result OK")

        let request = sysPrompt
            + TestProtoEncoder.dataField(2, userText)
            + TestProtoEncoder.dataField(2, modelMsg)
            + TestProtoEncoder.dataField(2, respCmd)
            + TestProtoEncoder.dataField(2, respRead)
            + TestProtoEncoder.dataField(2, respMcp)
            + TestProtoEncoder.dataField(2, respOther)
            + TestProtoEncoder.dataField(8, toolDef1)
            + TestProtoEncoder.dataField(8, toolDef2)

        return TestProtoEncoder.dataField(1, request)
    }

    func createConversationDB(id: String, withGenMetadataTable: Bool) throws -> URL {
        let dbURL = tempRootURL
            .appendingPathComponent("conversations")
            .appendingPathComponent("\(id).db")
        var sql = """
            CREATE TABLE steps (
                idx INTEGER PRIMARY KEY,
                step_type INTEGER NOT NULL,
                status INTEGER NOT NULL,
                metadata BLOB,
                step_payload BLOB
            );
            """
        if withGenMetadataTable {
            sql += """
                CREATE TABLE gen_metadata (
                    idx INTEGER PRIMARY KEY,
                    data BLOB,
                    size INTEGER NOT NULL DEFAULT 0
                );
                """
        }
        try executeSQL(dbURL: dbURL, sql: sql)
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

    func insertPlannerStep(dbURL: URL, idx: Int, input: Int, cached: Int) throws {
        let usage = TestProtoEncoder.varintField(1, 1437)
            + TestProtoEncoder.varintField(2, UInt64(input))
            + TestProtoEncoder.varintField(3, 120)
            + TestProtoEncoder.varintField(5, UInt64(cached))
        let metadata = TestProtoEncoder.timestampField(1, seconds: 1000 + Int64(idx * 10))
            + TestProtoEncoder.timestampField(6, seconds: 1001 + Int64(idx * 10))
            + TestProtoEncoder.timestampField(7, seconds: 1002 + Int64(idx * 10))
            + TestProtoEncoder.dataField(9, usage)
        let payload = TestProtoEncoder.dataField(20, TestProtoEncoder.stringField(1, "step \(idx)"))

        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let validDb = db else {
            if let validDb = db { sqlite3_close(validDb) }
            throw NSError(domain: "TestSQLite", code: 3)
        }
        defer { sqlite3_close(validDb) }

        let sql = "INSERT INTO steps (idx, step_type, status, metadata, step_payload) VALUES (?, 15, 3, ?, ?);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(validDb, sql, -1, &stmt, nil) == SQLITE_OK, let validStmt = stmt else {
            throw NSError(domain: "TestSQLite", code: 4)
        }
        defer { sqlite3_finalize(validStmt) }
        sqlite3_bind_int64(validStmt, 1, Int64(idx))
        bindData(metadata, to: validStmt, index: 2)
        bindData(payload, to: validStmt, index: 3)
        guard sqlite3_step(validStmt) == SQLITE_DONE else {
            throw NSError(domain: "TestSQLite", code: 5)
        }
    }

    func insertGenMetadata(dbURL: URL, idx: Int, data: Data) throws {
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let validDb = db else {
            if let validDb = db { sqlite3_close(validDb) }
            throw NSError(domain: "TestSQLite", code: 6)
        }
        defer { sqlite3_close(validDb) }

        let sql = "INSERT INTO gen_metadata (idx, data, size) VALUES (?, ?, 0);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(validDb, sql, -1, &stmt, nil) == SQLITE_OK, let validStmt = stmt else {
            throw NSError(domain: "TestSQLite", code: 7)
        }
        defer { sqlite3_finalize(validStmt) }
        sqlite3_bind_int64(validStmt, 1, Int64(idx))
        bindData(data, to: validStmt, index: 2)
        guard sqlite3_step(validStmt) == SQLITE_DONE else {
            throw NSError(domain: "TestSQLite", code: 8)
        }
    }

    func bindData(_ data: Data, to stmt: OpaquePointer, index: Int32) {
        let transientDestructor = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        _ = data.withUnsafeBytes { rawBuf in
            sqlite3_bind_blob(stmt, index, rawBuf.baseAddress, Int32(data.count), transientDestructor)
        }
    }
}
