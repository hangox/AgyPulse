import CoreGraphics
import Foundation
import SQLite3
import XCTest
@testable import AgyPulseCore

/// ComposerStatusBarEvaluator 响应式裁剪、配额匹配与 SQLite 压缩次数/耗时聚合测试
final class ComposerStatusBarEvaluatorTests: XCTestCase {
    private let fixedNow = Date(timeIntervalSince1970: 1_795_400_000)

    func testWideTierAndGeminiQuotaMatching() {
        let snapshot = makeSnapshot(
            model: "Gemini 2.5 Pro (XHigh)",
            compactCount: 2,
            lastCompactDurationSec: 58.0
        )
        let wide = ComposerStatusBarEvaluator.evaluate(
            snapshot: snapshot,
            preferences: DropletDisplayPreferences(contextCapMode: .practical500k),
            availableWidth: 756,
            now: fixedNow
        )

        XCTAssertEqual(
            wide.segments.map(\.id),
            ["context", "quota_5h", "quota_weekly", "cache", "compact", "session", "speed"]
        )
        XCTAssertEqual(wide.segments[0].value, "65%")
        XCTAssertEqual(wide.segments[0].detail, "325.0k/500.0k")
        XCTAssertEqual(wide.segments[1].label, "Gemini 5h")
        XCTAssertEqual(wide.segments[1].value, "剩97.0%")
        XCTAssertEqual(wide.segments[1].detail, "3h39m")
        XCTAssertEqual(wide.segments[1].tone, .healthy)
        XCTAssertEqual(wide.segments[2].label, "周")
        XCTAssertEqual(wide.segments[2].value, "剩42.0%")
        XCTAssertEqual(wide.segments[2].detail, "4d18h")
        XCTAssertEqual(wide.segments[2].tone, .warning)
        XCTAssertEqual(wide.segments[4].label, "压缩")
        XCTAssertEqual(wide.segments[4].value, "2(58s)")
        XCTAssertEqual(wide.segments[4].tone, .compacting)
        XCTAssertNil(wide.segments[5].detail)
        XCTAssertEqual(wide.segments[6].value, "112 t/s")
        XCTAssertTrue(wide.tooltipText.contains("Gemini"))
        XCTAssertTrue(wide.tooltipText.contains("Claude/GPT"))
        XCTAssertTrue(wide.tooltipText.contains("压缩 2 次（上次 58s）"))
    }

    func testFourWidthTierResponsiveTruncation() {
        let snapshot = makeSnapshot(model: "Gemini 2.5 Pro (XHigh)", compactCount: 1)
        let noCompactSnap = makeSnapshot(model: "Gemini 2.5 Pro (XHigh)", compactCount: 0)
        let prefs = DropletDisplayPreferences(contextCapMode: .practical500k)

        let wideNoCompact = ComposerStatusBarEvaluator.evaluate(
            snapshot: noCompactSnap, preferences: prefs, availableWidth: 700, now: fixedNow
        )
        XCTAssertEqual(
            wideNoCompact.segments.map(\.id),
            ["context", "quota_5h", "quota_weekly", "cache", "session", "speed"]
        )

        let wideWithCompact = ComposerStatusBarEvaluator.evaluate(
            snapshot: snapshot, preferences: prefs, availableWidth: 740, now: fixedNow
        )
        XCTAssertEqual(
            wideWithCompact.segments.map(\.id),
            ["context", "quota_5h", "quota_weekly", "cache", "compact", "session", "speed"]
        )

        let mid = ComposerStatusBarEvaluator.evaluate(
            snapshot: snapshot, preferences: prefs, availableWidth: 600, now: fixedNow
        )
        XCTAssertEqual(
            mid.segments.map(\.id),
            ["context", "quota_5h", "quota_weekly", "cache", "compact", "speed"]
        )
        XCTAssertEqual(mid.segments[4].value, "1次")
        XCTAssertEqual(mid.segments[0].detail, "325.0k/500.0k")

        let compactMed = ComposerStatusBarEvaluator.evaluate(
            snapshot: snapshot, preferences: prefs, availableWidth: 500, now: fixedNow
        )
        XCTAssertEqual(compactMed.segments.map(\.id), ["context", "quota_5h", "quota_weekly", "cache", "speed"])
        XCTAssertNil(compactMed.segments[0].detail)
        XCTAssertEqual(compactMed.segments[1].label, "Gemini 5h")
        XCTAssertNotNil(compactMed.segments[1].detail)

        let narrow = ComposerStatusBarEvaluator.evaluate(
            snapshot: snapshot, preferences: prefs, availableWidth: 340, now: fixedNow
        )
        XCTAssertEqual(narrow.segments.map(\.id), ["context", "quota_5h", "quota_weekly", "speed"])
        XCTAssertNil(narrow.segments[0].detail)
        XCTAssertEqual(narrow.segments[1].label, "5h")
        XCTAssertNil(narrow.segments[1].detail)
        XCTAssertNil(narrow.segments[2].detail)
    }

    func testClaudeQuotaAndCompactingState() {
        let prefs = DropletDisplayPreferences(contextCapMode: .practical500k)
        let claudeSnap = makeSnapshot(model: "Claude Opus 4 (High)")
        let claudeEval = ComposerStatusBarEvaluator.evaluate(
            snapshot: claudeSnap,
            preferences: prefs,
            availableWidth: 756,
            now: fixedNow
        )
        XCTAssertEqual(claudeEval.segments[1].label, "Claude 5h")
        XCTAssertEqual(claudeEval.segments[2].value, "剩15.0%")
        XCTAssertEqual(claudeEval.segments[2].tone, .critical)

        let compactSnap = makeSnapshot(
            model: "Gemini 2.5 Pro (XHigh)",
            activity: LiveActivity(state: .compacting, stepIdx: 13, title: "压缩中", elapsedSec: 18.2)
        )
        let compactEval = ComposerStatusBarEvaluator.evaluate(
            snapshot: compactSnap,
            preferences: prefs,
            availableWidth: 756,
            now: fixedNow
        )
        XCTAssertEqual(compactEval.segments[0].label, "压缩中")
        XCTAssertEqual(compactEval.segments[0].value, "18s")
        XCTAssertEqual(compactEval.segments[0].tone, .compacting)
    }

    func testCompletedCompactCountAndTotalDurationFromSQLite() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agypulse-bar-sqlite-\(UUID().uuidString)")
        let convDir = tempDir.appendingPathComponent("conversations")
        try FileManager.default.createDirectory(at: convDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let convId = "conv-compact-duration"
        let dbURL = convDir.appendingPathComponent("\(convId).db")
        try buildTestConversationDatabase(at: dbURL)

        let reader = ConversationSQLiteReader(antigravityDir: tempDir)
        let snap = reader.parseConversationStats(conversationId: convId, stepLimit: 40)
        XCTAssertEqual(snap.summary.compactCount, 2)
        XCTAssertEqual(snap.summary.lastCompactDurationSec ?? -1, 58.0, accuracy: 0.05)
        XCTAssertEqual(snap.summary.totalDurationSec, 10.5, accuracy: 0.05)
    }

    func testFormatQuotaPercentBoundariesAndRounding() {
        XCTAssertEqual(TelemetryCopyFormatter.formatQuotaPercent(-1.5), "0%")
        XCTAssertEqual(TelemetryCopyFormatter.formatQuotaPercent(0.0), "0%")
        XCTAssertEqual(TelemetryCopyFormatter.formatQuotaPercent(0.04), "0%")
        XCTAssertEqual(TelemetryCopyFormatter.formatQuotaPercent(64.1), "64.1%")
        XCTAssertEqual(TelemetryCopyFormatter.formatQuotaPercent(86.85), "86.9%")
        XCTAssertEqual(TelemetryCopyFormatter.formatQuotaPercent(97.0), "97.0%")
        XCTAssertEqual(TelemetryCopyFormatter.formatQuotaPercent(99.96), "100%")
        XCTAssertEqual(TelemetryCopyFormatter.formatQuotaPercent(100.0), "100%")
        XCTAssertEqual(TelemetryCopyFormatter.formatQuotaPercent(102.3), "100%")

        XCTAssertEqual(TelemetryCopyFormatter.formatQuotaPercent(0.0, showDecimals: false), "0%")
        XCTAssertEqual(TelemetryCopyFormatter.formatQuotaPercent(64.1, showDecimals: false), "64%")
        XCTAssertEqual(TelemetryCopyFormatter.formatQuotaPercent(86.85, showDecimals: false), "87%")
        XCTAssertEqual(TelemetryCopyFormatter.formatQuotaPercent(99.96, showDecimals: false), "100%")
    }

    func testNarrowWidth480ThresholdForQuotaDetailAndCache() {
        let snapshot = makeSnapshot(model: "Gemini 2.5 Pro (XHigh)", compactCount: 0)
        let prefs = DropletDisplayPreferences(contextCapMode: .practical500k)

        let belowThreshold = ComposerStatusBarEvaluator.evaluate(
            snapshot: snapshot, preferences: prefs, availableWidth: 470, now: fixedNow
        )
        XCTAssertEqual(belowThreshold.segments.map(\.id), ["context", "quota_5h", "quota_weekly", "speed"])
        XCTAssertEqual(belowThreshold.segments[1].label, "5h")
        XCTAssertNil(belowThreshold.segments[1].detail)
        XCTAssertNil(belowThreshold.segments[2].detail)

        let atThreshold = ComposerStatusBarEvaluator.evaluate(
            snapshot: snapshot, preferences: prefs, availableWidth: 480, now: fixedNow
        )
        XCTAssertEqual(atThreshold.segments.map(\.id), ["context", "quota_5h", "quota_weekly", "cache", "speed"])
        XCTAssertEqual(atThreshold.segments[1].label, "Gemini 5h")
        XCTAssertNotNil(atThreshold.segments[1].detail)
        XCTAssertNotNil(atThreshold.segments[2].detail)
    }

    func testQuotaDecimalsDisabledOutputsIntegersAndUses450Threshold() throws {
        let snapshot = makeSnapshot(model: "Gemini 2.5 Pro (XHigh)", compactCount: 0)
        let prefs = DropletDisplayPreferences(contextCapMode: .practical500k, showQuotaDecimals: false)

        let at460 = ComposerStatusBarEvaluator.evaluate(
            snapshot: snapshot, preferences: prefs, availableWidth: 460, now: fixedNow
        )
        XCTAssertEqual(at460.segments.map(\.id), ["context", "quota_5h", "quota_weekly", "cache", "speed"])
        XCTAssertEqual(at460.segments[1].label, "Gemini 5h")
        XCTAssertEqual(at460.segments[1].value, "剩97%")
        XCTAssertNotNil(at460.segments[1].detail)
        XCTAssertEqual(at460.segments[2].value, "剩42%")
        XCTAssertTrue(at460.tooltipText.contains("剩 97%"))
        XCTAssertTrue(at460.tooltipText.contains("剩 42%"))

        let legacyJSON = #"{"contrastMode":"auto"}"#
        let decodedLegacy = try JSONDecoder().decode(
            DropletDisplayPreferences.self, from: Data(legacyJSON.utf8)
        )
        XCTAssertTrue(decodedLegacy.showQuotaDecimals)

        let encoded = try JSONEncoder().encode(prefs)
        let roundTrip = try JSONDecoder().decode(DropletDisplayPreferences.self, from: encoded)
        XCTAssertFalse(roundTrip.showQuotaDecimals)
    }
}

private extension ComposerStatusBarEvaluatorTests {
    func makeSnapshot(
        model: String,
        compactCount: Int = 0,
        lastCompactDurationSec: Double? = nil,
        activity: LiveActivity = .idleWaiting
    ) -> TelemetrySnapshot {
        let stats = makeSampleStats(
            model: model,
            compactCount: compactCount,
            lastCompactDurationSec: lastCompactDurationSec,
            activity: activity
        )
        return TelemetrySnapshot(
            conversationId: "conv-eval",
            conversationTitle: "评估测试",
            recentConversations: [],
            stats: stats,
            quotas: makeSampleQuotas(),
            timestampMs: 0
        )
    }

    func makeSampleQuotas() -> [QuotaBucket] {
        [
            QuotaBucket(id: "gemini-5h", group: "Gemini Models", window: "5h",
                        remainingPct: 97, resetTime: isoAfter(3 * 3600 + 39 * 60)),
            QuotaBucket(id: "gemini-weekly", group: "Gemini Models", window: "weekly",
                        remainingPct: 42, resetTime: isoAfter(4 * 86400 + 18 * 3600)),
            QuotaBucket(id: "3p-5h", group: "Claude and GPT models", window: "5h",
                        remainingPct: 100, resetTime: isoAfter(4 * 3600 + 50 * 60)),
            QuotaBucket(id: "3p-weekly", group: "Claude and GPT models", window: "weekly",
                        remainingPct: 15, resetTime: isoAfter(86400 + 9 * 3600)),
        ]
    }

    func makeSampleStats(
        model: String,
        compactCount: Int,
        lastCompactDurationSec: Double?,
        activity: LiveActivity
    ) -> ConversationStatsSnapshot {
        let summary = makeSampleSummary(
            compactCount: compactCount,
            lastCompactDurationSec: lastCompactDurationSec
        )
        let step = makeSampleStep(model: model)
        return ConversationStatsSnapshot(
            conversationId: "conv-eval",
            exists: true,
            activeModel: model,
            modelsUsed: [model],
            liveActivity: activity,
            steps: [step],
            trendSteps: [],
            totalSteps: 12,
            hasMoreSteps: false,
            cappedByMaxLimit: false,
            appliedLimit: 40,
            maxStepLimit: 2000,
            stepsFingerprint: "fp",
            summary: summary,
            orchestrator: nil
        )
    }

    func makeSampleSummary(
        compactCount: Int,
        lastCompactDurationSec: Double?
    ) -> ConversationSummaryMetrics {
        ConversationSummaryMetrics(
            stepCount: 12,
            latestStreamTps: 112.4,
            latestE2eTps: 84.0,
            latestTtftSec: 1.5,
            latestContextTokens: 325_000,
            latestOutputTokens: 850,
            avgStreamTps: 98.5,
            avgE2eTps: 72.1,
            peakStreamTps: 145.0,
            sumInput: 180_000,
            sumCached: 4_200_000,
            sumOutput: 42_000,
            sumThink: 15_000,
            sumCandidate: 27_000,
            cacheHitRate: 92.3,
            totalDurationSec: 365.0,
            compactCount: compactCount,
            lastCompactDurationSec: lastCompactDurationSec
        )
    }

    func makeSampleStep(model: String) -> StepMetrics {
        StepMetrics(
            idx: 12,
            modelId: 1437,
            modelLabel: model,
            ttftSec: 1.5,
            streamSec: 4.0,
            totalSec: 5.5,
            inputTokens: 8000,
            cachedTokens: 317_000,
            contextTokens: 325_000,
            thinkingTokens: 300,
            candidateTokens: 550,
            outputTokens: 850,
            streamTps: 112.4,
            e2eTps: 84.0,
            displayTps: 112.4,
            isOneShot: false,
            actions: [],
            thinkingPreview: ""
        )
    }

    func isoAfter(_ seconds: TimeInterval) -> String {
        ISO8601DateFormatter().string(from: fixedNow.addingTimeInterval(seconds))
    }

    func buildTestConversationDatabase(at dbURL: URL) throws {
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let validDb = db else {
            if let validDb = db { sqlite3_close(validDb) }
            throw NSError(domain: "BarSQLiteTest", code: 1)
        }
        defer { sqlite3_close(validDb) }
        let ddl = """
            CREATE TABLE steps (
                idx INTEGER PRIMARY KEY,
                step_type INTEGER NOT NULL,
                status INTEGER NOT NULL,
                metadata BLOB,
                step_payload BLOB
            );
            """
        guard sqlite3_exec(validDb, ddl, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "BarSQLiteTest", code: 2)
        }
        let meta1 = makePlannerMeta(start: 1000, first: 1002, end: 1006)
        let meta2 = TestProtoEncoder.timestampField(1, seconds: 1010)
            + TestProtoEncoder.timestampField(7, seconds: 1020)
        let meta3 = makePlannerMeta(start: 1020, first: 1021, end: 1024, endNanos: 500_000_000)
        let meta4 = TestProtoEncoder.timestampField(1, seconds: 2000)
            + TestProtoEncoder.timestampField(8, seconds: 2058)
        try insertStep(validDb, idx: 1, stepType: 15, status: 3, meta: meta1)
        try insertStep(validDb, idx: 2, stepType: 23, status: 3, meta: meta2)
        try insertStep(validDb, idx: 3, stepType: 15, status: 3, meta: meta3)
        try insertStep(validDb, idx: 4, stepType: 23, status: 3, meta: meta4)
    }

    func makePlannerMeta(start: Int64, first: Int64, end: Int64, endNanos: Int64 = 0) -> Data {
        let usage = TestProtoEncoder.varintField(1, 1437)
            + TestProtoEncoder.varintField(2, 1000)
            + TestProtoEncoder.varintField(3, 200)
            + TestProtoEncoder.varintField(5, 4000)
        return TestProtoEncoder.timestampField(1, seconds: start)
            + TestProtoEncoder.timestampField(6, seconds: first)
            + TestProtoEncoder.timestampField(7, seconds: end, nanos: endNanos)
            + TestProtoEncoder.dataField(9, usage)
    }

    func insertStep(_ db: OpaquePointer, idx: Int, stepType: Int, status: Int, meta: Data?) throws {
        let sql = "INSERT INTO steps (idx, step_type, status, metadata, step_payload) VALUES (?, ?, ?, ?, NULL);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let validStmt = stmt else {
            throw NSError(domain: "BarSQLiteTest", code: 3)
        }
        defer { sqlite3_finalize(validStmt) }
        sqlite3_bind_int64(validStmt, 1, sqlite3_int64(idx))
        sqlite3_bind_int64(validStmt, 2, sqlite3_int64(stepType))
        sqlite3_bind_int64(validStmt, 3, sqlite3_int64(status))
        if let meta {
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            _ = meta.withUnsafeBytes {
                sqlite3_bind_blob(validStmt, 4, $0.baseAddress, Int32(meta.count), transient)
            }
        } else {
            sqlite3_bind_null(validStmt, 4)
        }
        guard sqlite3_step(validStmt) == SQLITE_DONE else {
            throw NSError(domain: "BarSQLiteTest", code: 4)
        }
    }
}
