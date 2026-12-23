import Foundation
import os
import SQLite3
import XCTest
@testable import AgyPulseCore

/// DailyUsageTracker 跨天边界、多会话聚合、未终态防重、配额掉额账本与抽屉评估单测
final class DailyUsageTrackerTests: XCTestCase {
    private var tempRootURL = URL(fileURLWithPath: "/tmp")
    private var cacheFileURL = URL(fileURLWithPath: "/tmp")

    override func setUpWithError() throws {
        try super.setUpWithError()
        let unique = "agypulse-daily-usage-tests-\(UUID().uuidString)"
        tempRootURL = FileManager.default.temporaryDirectory.appendingPathComponent(unique)
        try FileManager.default.createDirectory(
            at: tempRootURL.appendingPathComponent("conversations"),
            withIntermediateDirectories: true
        )
        cacheFileURL = tempRootURL.appendingPathComponent("daily-usage-cache.json")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRootURL)
        try super.tearDownWithError()
    }

    func testFiltersOutYesterdayStepsAndAggregatesMultipleTodaySessions() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600) ?? .current
        let todayNoon = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 12, minute: 0)))
        try seedMultiSessionSampleDBs(todayNoon: todayNoon)

        let catalog = ModelCatalog(initialLabels: [1437: "Gemini 2.5 Pro", 1405: "Claude Sonnet 4"])
        let tracker = DailyUsageTracker(
            antigravityDir: tempRootURL,
            modelCatalog: catalog,
            cacheFileURL: cacheFileURL,
            calendar: calendar,
            nowProvider: { todayNoon }
        )
        let snap = tracker.refreshFullScan(force: true)

        XCTAssertEqual(snap.dateKey, "2026-12-15")
        XCTAssertEqual(snap.conversationCount, 2)
        XCTAssertEqual(snap.stepCount, 2)
        XCTAssertEqual(snap.inputTokens, 30_000)
        XCTAssertEqual(snap.cachedTokens, 120_000)
        XCTAssertEqual(snap.outputTokens, 2_000)
        XCTAssertEqual(snap.totalTokens, 152_000)
        XCTAssertEqual(snap.netTokens, 32_000)
        XCTAssertEqual(snap.modelBreakdowns.map(\.modelLabel), ["Claude Sonnet 4", "Gemini 2.5 Pro"])
        XCTAssertEqual(snap.hourlyBuckets.map(\.hour), [9, 12])
        XCTAssertEqual(snap.recentSparkBuckets(limit: 6, currentHour: 12).map(\.totalTokens), [0, 0, 50_500, 0, 0, 101_500])
    }

    func testIncrementalScanDoesNotDoubleCountTransientToTerminalTransition() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 10, minute: 0)))

        let dbURL = try createConversationDB(id: "conv-stream-1")
        try insertPlannerStep(
            dbURL: dbURL,
            spec: DailyTestStepSpec(
                idx: 1, status: 2, modelId: 1437,
                startSec: Int64(now.timeIntervalSince1970),
                input: 5_000, cached: 15_000, output: 120
            )
        )

        let tracker = DailyUsageTracker(
            antigravityDir: tempRootURL,
            cacheFileURL: cacheFileURL,
            calendar: calendar,
            nowProvider: { now }
        )
        let first = tracker.refreshFullScan(force: true)
        XCTAssertEqual(first.stepCount, 1)
        XCTAssertEqual(first.totalTokens, 20_120)

        try executeSQL(dbURL: dbURL, sql: "DELETE FROM steps WHERE idx = 1;")
        try insertPlannerStep(
            dbURL: dbURL,
            spec: DailyTestStepSpec(
                idx: 1, status: 3, modelId: 1437,
                startSec: Int64(now.timeIntervalSince1970),
                input: 5_000, cached: 15_000, output: 450
            )
        )

        let second = try XCTUnwrap(tracker.refreshSingleConversation(conversationId: "conv-stream-1"))
        XCTAssertEqual(second.stepCount, 1)
        XCTAssertEqual(second.outputTokens, 450)
        XCTAssertEqual(second.totalTokens, 20_450)
    }

    func testMidnightRolloverResetsDailyUsageAndQuotaLedgerIgnoresResetJump() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let day1 = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 23, minute: 50)))
        let day2 = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 0, minute: 5)))
        let nowBox = OSAllocatedUnfairLock(initialState: day1)

        let dbURL = try createConversationDB(id: "conv-rollover")
        try insertPlannerStep(
            dbURL: dbURL,
            spec: DailyTestStepSpec(
                idx: 1, status: 3, modelId: 1437,
                startSec: Int64(day1.timeIntervalSince1970),
                input: 4_000, cached: 16_000, output: 300
            )
        )

        let tracker = DailyUsageTracker(
            antigravityDir: tempRootURL,
            cacheFileURL: cacheFileURL,
            calendar: calendar,
            nowProvider: { nowBox.withLock { $0 } }
        )
        _ = tracker.refreshFullScan(force: true)

        _ = tracker.recordQuotas([
            QuotaBucket(id: "gemini-5h", group: "Gemini", window: "5h", remainingPct: 90.0, exactRemainingPct: 90.0, resetTime: "r1"),
            QuotaBucket(id: "gemini-w", group: "Gemini", window: "weekly", remainingPct: 80.0, exactRemainingPct: 80.0, resetTime: "w1"),
        ])
        let afterDrop = try XCTUnwrap(tracker.recordQuotas([
            QuotaBucket(id: "gemini-5h", group: "Gemini", window: "5h", remainingPct: 84.0, exactRemainingPct: 84.0, resetTime: "r1"),
            QuotaBucket(id: "gemini-w", group: "Gemini", window: "weekly", remainingPct: 76.5, exactRemainingPct: 76.5, resetTime: "w1"),
        ]))
        XCTAssertEqual(afterDrop.quotaDrop(forGroupPrefix: "Gemini")?.dropped5hPct ?? 0, 6.0, accuracy: 0.01)
        XCTAssertEqual(afterDrop.quotaDrop(forGroupPrefix: "Gemini")?.droppedWeeklyPct ?? 0, 3.5, accuracy: 0.01)

        // 重置跳升不应计为消耗
        let afterReset = try XCTUnwrap(tracker.recordQuotas([
            QuotaBucket(id: "gemini-5h", group: "Gemini", window: "5h", remainingPct: 100.0, exactRemainingPct: 100.0, resetTime: "r2"),
            QuotaBucket(id: "gemini-w", group: "Gemini", window: "weekly", remainingPct: 76.5, exactRemainingPct: 76.5, resetTime: "w1"),
        ]))
        XCTAssertEqual(afterReset.quotaDrop(forGroupPrefix: "Gemini")?.dropped5hPct ?? 0, 6.0, accuracy: 0.01)

        // 验证重启重载仍保留今日累计值
        let reloaded = DailyUsageTracker(
            antigravityDir: tempRootURL,
            cacheFileURL: cacheFileURL,
            calendar: calendar,
            nowProvider: { nowBox.withLock { $0 } }
        )
        XCTAssertEqual(reloaded.currentSnapshot().totalTokens, 20_300)
        XCTAssertEqual(reloaded.currentSnapshot().quotaDrop(forGroupPrefix: "Gemini")?.droppedWeeklyPct ?? 0, 3.5, accuracy: 0.01)

        // 跨零点自动归零
        nowBox.withLock { $0 = day2 }
        XCTAssertFalse(reloaded.currentSnapshot().hasData)
        XCTAssertTrue(reloaded.isFullScanStale())
    }

    func testDrawerEvaluatesTodayColumnAndWeeklyDrop() throws {
        let now = Date(timeIntervalSince1970: 1_797_326_840)
        let snapshot = makeSampleSnapshot(now: now, daily: makeSampleDailyUsage(now: now))

        L10n.withLanguage(.zhHans) {
            let drawer = ComposerStatusBarDrawerEvaluator.evaluate(snapshot: snapshot, preferences: .defaultPreferences, now: now)
            XCTAssertTrue(drawer.today.hasData)
            XCTAssertEqual(drawer.today.totalTokensText, "184万")
            XCTAssertTrue(drawer.today.subtitleText.contains("31.2万"))
            XCTAssertTrue(drawer.today.subtitleText.contains("11.8万"))
            XCTAssertEqual(drawer.quotaWeekly.dailyDropText?.contains("4.2%"), true)
            XCTAssertNil(drawer.quota5h.dailyDropText)
            XCTAssertNotNil(drawer.today.sessionSharePct)

            XCTAssertTrue(drawer.session.hasData)
            XCTAssertEqual(drawer.session.totalTokens, 216_600)
            XCTAssertEqual(drawer.session.netTokens, 36_600)
            XCTAssertEqual(drawer.session.totalTokensText, "21.7万")
            XCTAssertEqual(drawer.session.netTokensText, "3.7万")
            XCTAssertTrue(drawer.session.subtitleText.contains("2万"))
            XCTAssertTrue(drawer.session.subtitleText.contains("1.7万"))
            XCTAssertNotNil(drawer.session.sessionSharePct)
        }

        L10n.withLanguage(.english) {
            let drawer = ComposerStatusBarDrawerEvaluator.evaluate(snapshot: snapshot, preferences: .defaultPreferences, now: now)
            XCTAssertEqual(drawer.today.totalTokensText, "1.84M")
            XCTAssertTrue(drawer.today.subtitleText.contains("312.0k"))
            XCTAssertTrue(drawer.today.subtitleText.contains("118.0k"))
            XCTAssertEqual(drawer.session.totalTokensText, "216.6k")
        }

        // 跨天老会话（历史全量 > 今日全机总量）不展示误导性“占今日 %”
        let smallerDaily = DailyUsageSnapshot(
            dateKey: DailyUsageSnapshot.dayKey(for: now),
            totalTokens: 50_000,
            inputTokens: 10_000,
            cachedTokens: 35_000,
            outputTokens: 5_000,
            thinkingTokens: 2_000,
            candidateTokens: 3_000,
            stepCount: 2,
            conversationCount: 1
        )
        let crossDaySnap = makeSampleSnapshot(now: now, daily: smallerDaily)
        let crossDayDrawer = ComposerStatusBarDrawerEvaluator.evaluate(
            snapshot: crossDaySnap, preferences: .defaultPreferences, now: now
        )
        XCTAssertNil(crossDayDrawer.today.sessionSharePct)
        XCTAssertNil(crossDayDrawer.session.sessionSharePct)
    }

    func testLegacyTelemetryDecodingWithoutDailyUsageFallsBackToEmpty() throws {
        let now = Date(timeIntervalSince1970: 1_797_326_840)
        let snapshot = makeSampleSnapshot(now: now, daily: .empty)
        let encoded = try JSONEncoder().encode(snapshot)
        var jsonObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        jsonObj.removeValue(forKey: "dailyUsage")
        let legacyData = try JSONSerialization.data(withJSONObject: jsonObj)
        let decoded = try JSONDecoder().decode(TelemetrySnapshot.self, from: legacyData)
        XCTAssertFalse(decoded.dailyUsage.hasData)
    }
}

private extension DailyUsageTrackerTests {
    func seedMultiSessionSampleDBs(todayNoon: Date) throws {
        let yesterdayEvening = todayNoon.addingTimeInterval(-14 * 3600)
        let todayMorning = todayNoon.addingTimeInterval(-3 * 3600)
        let db1 = try createConversationDB(id: "conv-today-1")
        try insertPlannerStep(
            dbURL: db1,
            spec: DailyTestStepSpec(
                idx: 1, status: 3, modelId: 1437,
                startSec: Int64(yesterdayEvening.timeIntervalSince1970),
                input: 50_000, cached: 100_000, output: 1_000
            )
        )
        try insertPlannerStep(
            dbURL: db1,
            spec: DailyTestStepSpec(
                idx: 2, status: 3, modelId: 1437,
                startSec: Int64(todayMorning.timeIntervalSince1970),
                input: 10_000, cached: 40_000, output: 500
            )
        )
        let db2 = try createConversationDB(id: "conv-today-2")
        try insertPlannerStep(
            dbURL: db2,
            spec: DailyTestStepSpec(
                idx: 1, status: 3, modelId: 1405,
                startSec: Int64(todayNoon.timeIntervalSince1970),
                input: 20_000, cached: 80_000, output: 1_500
            )
        )
    }

    func makeSampleDailyUsage(now: Date) -> DailyUsageSnapshot {
        DailyUsageSnapshot(
            dateKey: "2026-12-15",
            totalTokens: 1_840_000, inputTokens: 312_000, cachedTokens: 1_410_000, outputTokens: 118_000,
            thinkingTokens: 80_000, candidateTokens: 38_000, stepCount: 86, conversationCount: 4,
            modelBreakdowns: [
                DailyUsageModelBreakdown(
                    modelId: 1437, modelLabel: "Gemini 2.5 Pro",
                    totalTokens: 1_200_000, inputTokens: 200_000, cachedTokens: 920_000, outputTokens: 80_000, stepCount: 50
                ),
            ],
            hourlyBuckets: [
                DailyUsageHourlyBucket(hour: 15, totalTokens: 600_000, netTokens: 120_000, stepCount: 24),
                DailyUsageHourlyBucket(hour: 17, totalTokens: 1_240_000, netTokens: 310_000, stepCount: 62),
            ],
            quotaDropByGroup: [
                "gemini": DailyQuotaDropRecord(groupKey: "gemini", dropped5hPct: 12.0, droppedWeeklyPct: 4.2),
            ],
            updatedAtSec: now.timeIntervalSince1970
        )
    }

    func makeSampleSnapshot(now: Date, daily: DailyUsageSnapshot) -> TelemetrySnapshot {
        let summary = ConversationSummaryMetrics(
            stepCount: 10, latestStreamTps: 180, latestE2eTps: 150, latestTtftSec: 2.0,
            latestContextTokens: 60_000, latestOutputTokens: 500, avgStreamTps: 160, avgE2eTps: 140,
            peakStreamTps: 200, sumInput: 20_000, sumCached: 180_000, sumOutput: 16_600,
            sumThink: 10_000, sumCandidate: 6_600, cacheHitRate: 90.0
        )
        let stats = ConversationStatsSnapshot(
            conversationId: "conv-1", exists: true, activeModel: "Gemini 2.5 Pro",
            modelsUsed: ["Gemini 2.5 Pro"], liveActivity: .idleWaiting, steps: [], trendSteps: [],
            totalSteps: 10, hasMoreSteps: false, cappedByMaxLimit: false, appliedLimit: 40,
            maxStepLimit: 2000, stepsFingerprint: "fp", summary: summary
        )
        return TelemetrySnapshot(
            conversationId: "conv-1",
            conversationTitle: "Test",
            recentConversations: [],
            stats: stats,
            quotas: [
                QuotaBucket(id: "gemini-5h", group: "Gemini", window: "5h", remainingPct: 85.0),
                QuotaBucket(id: "gemini-w", group: "Gemini", window: "weekly", remainingPct: 78.7),
            ],
            timestampMs: Int64(now.timeIntervalSince1970 * 1000),
            dailyUsage: daily
        )
    }
}

private extension DailyUsageTrackerTests {
    func createConversationDB(id: String) throws -> URL {
        let dbURL = tempRootURL
            .appendingPathComponent("conversations")
            .appendingPathComponent("\(id).db")
        let sql = """
            CREATE TABLE steps (
                idx INTEGER PRIMARY KEY,
                step_type INTEGER NOT NULL,
                status INTEGER NOT NULL,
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
            throw NSError(domain: "DailyUsageTests", code: 1)
        }
        defer { sqlite3_close(validDb) }
        guard sqlite3_exec(validDb, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "DailyUsageTests", code: 2)
        }
    }

    func insertPlannerStep(dbURL: URL, spec: DailyTestStepSpec) throws {
        let usage = TestProtoEncoder.varintField(1, UInt64(spec.modelId))
            + TestProtoEncoder.varintField(2, UInt64(spec.input))
            + TestProtoEncoder.varintField(3, UInt64(spec.output))
            + TestProtoEncoder.varintField(5, UInt64(spec.cached))
            + TestProtoEncoder.varintField(9, UInt64(spec.output / 2))
            + TestProtoEncoder.varintField(10, UInt64(spec.output - spec.output / 2))
        let metadata = TestProtoEncoder.timestampField(1, seconds: spec.startSec)
            + TestProtoEncoder.timestampField(7, seconds: spec.startSec + 2)
            + TestProtoEncoder.dataField(9, usage)

        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let validDb = db else {
            if let validDb = db { sqlite3_close(validDb) }
            throw NSError(domain: "DailyUsageTests", code: 3)
        }
        defer { sqlite3_close(validDb) }

        let sql = "INSERT INTO steps (idx, step_type, status, metadata, step_payload) VALUES (?, 15, ?, ?, NULL);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(validDb, sql, -1, &stmt, nil) == SQLITE_OK, let validStmt = stmt else {
            throw NSError(domain: "DailyUsageTests", code: 4)
        }
        defer { sqlite3_finalize(validStmt) }

        sqlite3_bind_int64(validStmt, 1, sqlite3_int64(spec.idx))
        sqlite3_bind_int64(validStmt, 2, sqlite3_int64(spec.status))
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        _ = metadata.withUnsafeBytes { rawBuf in
            sqlite3_bind_blob(validStmt, 3, rawBuf.baseAddress, Int32(metadata.count), transient)
        }
        guard sqlite3_step(validStmt) == SQLITE_DONE else {
            throw NSError(domain: "DailyUsageTests", code: 5)
        }
    }
}

private struct DailyTestStepSpec {
    let idx: Int
    let status: Int
    let modelId: Int
    let startSec: Int64
    let input: Int
    let cached: Int
    let output: Int
}

extension DailyUsageTrackerTests {
    func testRepeatedQuotaSamplesAndUsageInvalidation() throws {
        let tracker = DailyUsageTracker(antigravityDir: tempRootURL, cacheFileURL: cacheFileURL)
        let sample = [QuotaBucket(id: "gemini-w", group: "Gemini", window: "weekly", remainingPct: 80)]
        XCTAssertNotNil(tracker.recordQuotas(sample))
        XCTAssertNil(tracker.recordQuotas(sample))
        tracker.stateLock.withLock { state in
            XCTAssertEqual(state.sampledQuotas, sample)
            state.remoteShards = []
            XCTAssertTrue(state.sampledQuotas.isEmpty)
        }
        XCTAssertNil(tracker.recordQuotas(sample))
        XCTAssertEqual(tracker.stateLock.withLock { $0.sampledQuotas }, sample)
    }
}
