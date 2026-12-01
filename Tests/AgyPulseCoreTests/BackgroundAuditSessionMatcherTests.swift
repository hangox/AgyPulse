import Foundation
import SQLite3
import XCTest
@testable import AgyPulseCore

/// 后台安检日志与会话 SQLite 步骤毫秒级对齐及时间锚点读取单元测试
final class BackgroundAuditSessionMatcherTests: XCTestCase {
    func testSessionMatcherAlignsRuleARuleBAndFiltersForeignAndCollisionEvents() {
        let baseSec = 1_795_973_000.0
        let anchors = [
            SessionStepTimingAnchor(
                idx: 386, stepType: 132,
                createdAtSec: baseSec + 10.0, execStartSec: baseSec + 10.180, completedAtSec: baseSec + 25.0,
                actionBadge: "终端", actionSummary: "bun ops/release.ts --deploy-mini"
            ),
            SessionStepTimingAnchor(
                idx: 367, stepType: 132,
                createdAtSec: baseSec + 5.200, execStartSec: 0, completedAtSec: baseSec + 5.4,
                actionBadge: "规划", actionSummary: "exit_plan_mode"
            ),
        ]

        let ruleAEvent = makeAuditEvent(
            precheckAt: baseSec + 10.200, completedAt: baseSec + 15.8,
            step: 385, reason: "Running release script", dur: 4.4
        )
        let ruleBEvent = makeAuditEvent(
            precheckAt: baseSec + 0.2, completedAt: baseSec + 5.05,
            step: nil, reason: "exit_plan_mode", dur: 4.05
        )
        let foreignEvent = makeAuditEvent(
            precheckAt: baseSec - 301.0, completedAt: baseSec - 297.0,
            step: 10, reason: "Browser session cookie check", dur: 3.0
        )
        let collisionEvent = makeAuditEvent(
            precheckAt: baseSec + 10.205, completedAt: baseSec + 15.0,
            step: 12, reason: "Foreign step collision", dur: 3.6
        )

        let matched = BackgroundAuditSessionMatcher.match(
            events: [foreignEvent, ruleBEvent, ruleAEvent, collisionEvent],
            anchors: anchors
        )
        XCTAssertEqual(matched.count, 2)
        XCTAssertEqual(matched[0].matchedStepIdx, 367)
        XCTAssertEqual(matched[0].matchedActionBadge, "规划")
        XCTAssertEqual(matched[1].matchedStepIdx, 386)
        XCTAssertEqual(matched[1].matchedActionBadge, "终端")
        XCTAssertEqual(matched[1].matchedActionSummary, "bun ops/release.ts --deploy-mini")
    }

    func testSessionMatcherPrefersClosestMillisecondStepOverOffByOneStepHint() {
        let baseSec = 1_796_030_400.0
        let anchors = [
            SessionStepTimingAnchor(
                idx: 112, stepType: 15,
                createdAtSec: baseSec, execStartSec: baseSec + 0.044, completedAtSec: baseSec + 6.0
            ),
            SessionStepTimingAnchor(
                idx: 113, stepType: 132,
                createdAtSec: baseSec, execStartSec: baseSec + 0.057, completedAtSec: baseSec + 0.09,
                actionBadge: "清单", actionSummary: "拆分提交"
            ),
            SessionStepTimingAnchor(
                idx: 114, stepType: 132,
                createdAtSec: baseSec, execStartSec: baseSec + 0.1285, completedAtSec: baseSec + 0.14,
                actionBadge: "状态", actionSummary: "Checking out main"
            ),
            SessionStepTimingAnchor(
                idx: 115, stepType: 132,
                createdAtSec: baseSec, execStartSec: baseSec + 0.1879, completedAtSec: baseSec + 8.0,
                actionBadge: "终端", actionSummary: "git checkout main && git merge"
            ),
        ]

        // 模拟 sir_flash_lite 在 precheckAt = baseSec + 0.200 触发且日志误报 In Step 114：
        // #114 Δ=71.5ms，#115 Δ=12.1ms，必须优先命中 Δ 最小且真实阻塞的 #115
        let event = makeAuditEvent(
            precheckAt: baseSec + 0.200,
            completedAt: baseSec + 6.8,
            step: 114,
            reason: "attempts to directly merge a feature branch into main",
            dur: 5.5
        )

        let matched = BackgroundAuditSessionMatcher.match(events: [event], anchors: anchors)
        XCTAssertEqual(matched.count, 1)
        XCTAssertEqual(matched[0].matchedStepIdx, 115)
        XCTAssertEqual(matched[0].matchedActionBadge, "终端")
        XCTAssertEqual(matched[0].matchedActionSummary, "git checkout main && git merge")
    }

    func testSQLiteReaderExtractsStepTimingAnchorsAndToolAction() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("agypulse-timing-db-\(UUID().uuidString)", isDirectory: true)
        let convDir = tempRoot.appendingPathComponent("conversations", isDirectory: true)
        try FileManager.default.createDirectory(at: convDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let convId = "session-timing-test"
        let dbURL = convDir.appendingPathComponent("\(convId).db")
        try createTimingTestDB(at: dbURL)

        let reader = ConversationSQLiteReader(antigravityDir: tempRoot)
        let snapshot = reader.parseConversationStats(conversationId: convId, stepLimit: 40)
        XCTAssertTrue(snapshot.exists)

        let anchors = reader.stepTimingAnchors(for: convId)
        XCTAssertEqual(anchors.count, 2)
        XCTAssertEqual(anchors[0].idx, 10)
        XCTAssertEqual(anchors[0].stepType, 132)
        XCTAssertEqual(anchors[0].execStartSec, 1_795_973_100.25, accuracy: 0.001)
        XCTAssertEqual(anchors[0].completedAtSec, 1_795_973_108.50, accuracy: 0.001)
        XCTAssertEqual(anchors[0].actionBadge, "终端")
        XCTAssertEqual(anchors[0].actionSummary, "swift test")

        XCTAssertEqual(anchors[1].idx, 11)
        XCTAssertEqual(anchors[1].stepType, 15)
        XCTAssertEqual(anchors[1].createdAtSec, 1_795_973_109.0, accuracy: 0.001)
    }

    private func makeAuditEvent(
        precheckAt: Double,
        completedAt: Double,
        step: Int?,
        reason: String,
        dur: Double
    ) -> BackgroundAuditEvent {
        BackgroundAuditEvent(
            timestamp: Date(timeIntervalSince1970: precheckAt + 1.0),
            monitorName: "deep_policy_review",
            trajectoryChars: 280_000,
            estimatedTokens: 87_500,
            stepNumber: step,
            reasonSummary: reason,
            precheckStartTime: Date(timeIntervalSince1970: precheckAt),
            completedAt: Date(timeIntervalSince1970: completedAt),
            durationSec: dur
        )
    }

    private func createTimingTestDB(at url: URL) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }

        let createSQL = """
        CREATE TABLE steps (
            idx INTEGER PRIMARY KEY,
            step_type INTEGER NOT NULL,
            status INTEGER NOT NULL,
            metadata BLOB,
            step_payload BLOB
        );
        """
        XCTAssertEqual(sqlite3_exec(db, createSQL, nil, nil, nil), SQLITE_OK)

        let toolMeta = encodeToolStepMetadata(
            createdAt: 1_795_973_099.0,
            execStart: 1_795_973_100.25,
            completedAt: 1_795_973_108.50,
            toolName: "run_command",
            rawArgs: #"{"CommandLine":"swift test"}"#
        )
        insertStep(db: db, idx: 10, stepType: 132, status: 3, metadata: toolMeta)

        let plannerMeta = encodePlannerMetadata(
            modelId: 1,
            start: 1_795_973_109.0,
            firstOut: 1_795_973_110.0,
            end: 1_795_973_111.0
        )
        insertStep(db: db, idx: 11, stepType: 15, status: 3, metadata: plannerMeta)
    }

    private func insertStep(
        db: OpaquePointer?,
        idx: Int,
        stepType: Int,
        status: Int,
        metadata: Data
    ) {
        let sql = "INSERT INTO steps (idx, step_type, status, metadata, step_payload) VALUES (?, ?, ?, ?, NULL);"
        var stmt: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, sql, -1, &stmt, nil), SQLITE_OK)
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, sqlite3_int64(idx))
        sqlite3_bind_int64(stmt, 2, sqlite3_int64(stepType))
        sqlite3_bind_int64(stmt, 3, sqlite3_int64(status))
        _ = metadata.withUnsafeBytes { ptr in
            sqlite3_bind_blob(stmt, 4, ptr.baseAddress, Int32(metadata.count), nil)
        }
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
    }

    private func encodeToolStepMetadata(
        createdAt: Double,
        execStart: Double,
        completedAt: Double,
        toolName: String,
        rawArgs: String
    ) -> Data {
        var toolMsg = Data()
        toolMsg.append(encodeLengthDelimited(field: 2, data: Data(toolName.utf8)))
        toolMsg.append(encodeLengthDelimited(field: 3, data: Data(rawArgs.utf8)))

        var out = Data()
        out.append(encodeLengthDelimited(field: 1, data: encodeTimestamp(createdAt)))
        out.append(encodeLengthDelimited(field: 4, data: toolMsg))
        out.append(encodeLengthDelimited(field: 8, data: encodeTimestamp(completedAt)))
        out.append(encodeLengthDelimited(field: 32, data: encodeTimestamp(execStart)))
        return out
    }

    private func encodePlannerMetadata(
        modelId: Int,
        start: Double,
        firstOut: Double,
        end: Double
    ) -> Data {
        var usage = Data()
        usage.append(encodeVarintField(field: 1, value: UInt64(modelId)))
        usage.append(encodeVarintField(field: 2, value: 1000))
        usage.append(encodeVarintField(field: 3, value: 200))

        var out = Data()
        out.append(encodeLengthDelimited(field: 1, data: encodeTimestamp(start)))
        out.append(encodeLengthDelimited(field: 6, data: encodeTimestamp(firstOut)))
        out.append(encodeLengthDelimited(field: 7, data: encodeTimestamp(end)))
        out.append(encodeLengthDelimited(field: 9, data: usage))
        return out
    }

    private func encodeTimestamp(_ epochSec: Double) -> Data {
        let secs = UInt64(floor(epochSec))
        let nanos = UInt64(((epochSec - Double(secs)) * 1_000_000_000.0).rounded())
        var out = encodeVarintField(field: 1, value: secs)
        if nanos > 0 {
            out.append(encodeVarintField(field: 2, value: nanos))
        }
        return out
    }

    private func encodeVarintField(field: Int, value: UInt64) -> Data {
        var out = encodeVarint(UInt64((field << 3) | 0))
        out.append(encodeVarint(value))
        return out
    }

    private func encodeLengthDelimited(field: Int, data: Data) -> Data {
        var out = encodeVarint(UInt64((field << 3) | 2))
        out.append(encodeVarint(UInt64(data.count)))
        out.append(data)
        return out
    }

    private func encodeVarint(_ raw: UInt64) -> Data {
        var val = raw
        var out = Data()
        while val >= 0x80 {
            out.append(UInt8((val & 0x7F) | 0x80))
            val >>= 7
        }
        out.append(UInt8(val))
        return out
    }
}
