import Foundation
import os
import SQLite3
import XCTest
@testable import AgyPulseCore

/// 近 7 天历史补全、今日 0 步时昨日回退切换、当前周周期切片合计与多端离线历史合并单测
final class DailyUsageHistoryAndCycleTests: XCTestCase {
    private var tempRootURL = URL(fileURLWithPath: "/tmp")
    private var syncDirURL = URL(fileURLWithPath: "/tmp")
    private var cacheFileURL = URL(fileURLWithPath: "/tmp")

    override func setUpWithError() throws {
        try super.setUpWithError()
        let unique = "agypulse-history-cycle-tests-\(UUID().uuidString)"
        tempRootURL = FileManager.default.temporaryDirectory.appendingPathComponent(unique)
        syncDirURL = tempRootURL.appendingPathComponent("sync/devices", isDirectory: true)
        cacheFileURL = tempRootURL.appendingPathComponent("daily-usage-cache.json")
        try FileManager.default.createDirectory(
            at: tempRootURL.appendingPathComponent("conversations"),
            withIntermediateDirectories: true
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRootURL)
        try super.tearDownWithError()
    }

    func testScansLocalSixDayHistoryAndBuildsSevenDayRecentDays() throws {
        let calendar = Self.utcCalendar()
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 1, minute: 0)))

        // 写入昨天 (12-15)、4天前 (12-12) 与超出窗口的 8天前 (12-08) 记录
        let yesterdayDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 18)))
        let earlierDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 14)))
        let outOfWindowDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 10)))

        let dbYest = try createConversationDB(id: "conv-hist-yest")
        try insertStep(dbURL: dbYest, spec: HistoryStepSpec(
            idx: 1, startSec: Int64(yesterdayDate.timeIntervalSince1970),
            input: 40_000, cached: 150_000, output: 10_000
        ), mtime: now)

        let dbEarly = try createConversationDB(id: "conv-hist-early")
        try insertStep(dbURL: dbEarly, spec: HistoryStepSpec(
            idx: 1, startSec: Int64(earlierDate.timeIntervalSince1970),
            input: 20_000, cached: 75_000, output: 5_000
        ), mtime: now)
        try insertStep(dbURL: dbEarly, spec: HistoryStepSpec(
            idx: 2, startSec: Int64(outOfWindowDate.timeIntervalSince1970),
            input: 900_000, cached: 0, output: 0
        ), mtime: now)

        let tracker = DailyUsageTracker(
            antigravityDir: tempRootURL, cacheFileURL: cacheFileURL, calendar: calendar, nowProvider: { now }
        )
        let snap = tracker.refreshFullScan(force: true)

        XCTAssertFalse(snap.hasData)
        XCTAssertEqual(snap.recentDays.map(\.dateKey), [
            "2026-12-10", "2026-12-11", "2026-12-12", "2026-12-13", "2026-12-14", "2026-12-15", "2026-12-16"
        ])
        XCTAssertEqual(snap.recentDays.first(where: { $0.dateKey == "2026-12-12" })?.totalTokens, 100_000)
        XCTAssertEqual(snap.yesterdayBrief?.dateKey, "2026-12-15")
        XCTAssertEqual(snap.yesterdayBrief?.totalTokens, 200_000)
        XCTAssertEqual(snap.recentDays.reduce(0) { $0 + $1.totalTokens }, 300_000)
    }

    func testYesterdayFallbackSwitchesToTodayWhenFirstStepArrives() throws {
        let calendar = Self.utcCalendar()
        let morningNow = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 1, minute: 0)))
        let yesterday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 21)))
        let clock = OSAllocatedUnfairLock(initialState: morningNow)

        let dbURL = try createConversationDB(id: "conv-rollover")
        try insertStep(dbURL: dbURL, spec: HistoryStepSpec(
            idx: 1, startSec: Int64(yesterday.timeIntervalSince1970),
            input: 30_000, cached: 160_000, output: 10_000
        ), mtime: morningNow)

        let tracker = DailyUsageTracker(
            antigravityDir: tempRootURL, cacheFileURL: cacheFileURL, calendar: calendar,
            nowProvider: { clock.withLock { $0 } }
        )
        let morningSnap = tracker.refreshFullScan(force: true)
        let morningDrawer = ComposerStatusBarDrawerEvaluator.evaluate(
            snapshot: makeTelemetrySnapshot(daily: morningSnap, now: morningNow),
            preferences: .defaultPreferences,
            now: morningNow
        )

        XCTAssertFalse(morningDrawer.today.hasData)
        XCTAssertTrue(morningDrawer.today.isShowingYesterdayFallback)
        XCTAssertTrue(morningDrawer.today.hasAnyDisplayData)
        XCTAssertEqual(morningDrawer.today.columnTitle, L10n.tr("昨日消耗", en: "Yesterday"))
        XCTAssertEqual(morningDrawer.today.metaBadgeText, L10n.tr("今日暂无", en: "0 today"))
        XCTAssertEqual(morningDrawer.today.totalTokens, 200_000)
        XCTAssertEqual(morningDrawer.today.recentSevenDaysTotalTokens, 200_000)
        XCTAssertEqual(morningDrawer.today.hourlySparkValues.count, 6)

        // 今日新增第一步后立即切回今日消耗
        let todayStepTime = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 1, minute: 5)))
        let activeNow = todayStepTime.addingTimeInterval(30)
        clock.withLock { $0 = activeNow }
        try insertStep(dbURL: dbURL, spec: HistoryStepSpec(
            idx: 2, startSec: Int64(todayStepTime.timeIntervalSince1970),
            input: 12_000, cached: 36_000, output: 2_000
        ), mtime: activeNow)

        let activeSnap = tracker.refreshFullScan(force: true)
        let activeDrawer = ComposerStatusBarDrawerEvaluator.evaluate(
            snapshot: makeTelemetrySnapshot(daily: activeSnap, now: activeNow),
            preferences: .defaultPreferences,
            now: activeNow
        )

        XCTAssertTrue(activeDrawer.today.hasData)
        XCTAssertFalse(activeDrawer.today.isShowingYesterdayFallback)
        XCTAssertEqual(activeDrawer.today.columnTitle, L10n.tr("今日消耗", en: "Today"))
        XCTAssertEqual(activeDrawer.today.totalTokens, 50_000)
        XCTAssertEqual(activeDrawer.today.recentSevenDaysTotalTokens, 250_000)
    }

    func testCycleTotalTokensSlicesStrictlyFromWeeklyResetStart() throws {
        let calendar = Self.utcCalendar()
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 1, minute: 0)))
        // 下次重置 2026-12-19 06:00Z -> 当前周周期起点 = 2026-12-12 06:00Z
        let resetDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 6, minute: 0)))
        let resetISO = ISO8601DateFormatter().string(from: resetDate)

        let beforeCycle = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 4, minute: 0)))
        let inCycleDay1 = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 8, minute: 0)))
        let inCycleToday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 0, minute: 30)))

        let dbURL = try createConversationDB(id: "conv-cycle")
        try insertStep(dbURL: dbURL, spec: HistoryStepSpec(
            idx: 1, startSec: Int64(beforeCycle.timeIntervalSince1970), input: 500_000, cached: 0, output: 0
        ), mtime: now)
        try insertStep(dbURL: dbURL, spec: HistoryStepSpec(
            idx: 2, startSec: Int64(inCycleDay1.timeIntervalSince1970), input: 120_000, cached: 0, output: 0
        ), mtime: now)
        try insertStep(dbURL: dbURL, spec: HistoryStepSpec(
            idx: 3, startSec: Int64(inCycleToday.timeIntervalSince1970), input: 80_000, cached: 0, output: 0
        ), mtime: now)

        let tracker = DailyUsageTracker(
            antigravityDir: tempRootURL, cacheFileURL: cacheFileURL, calendar: calendar, nowProvider: { now }
        )
        let snap = tracker.refreshFullScan(force: true)

        XCTAssertEqual(snap.recentDays.reduce(0) { $0 + $1.totalTokens }, 700_000)
        XCTAssertEqual(snap.cycleTotalTokens(weeklyResetISO: resetISO, now: now, calendar: calendar), 200_000)

        L10n.withLanguage(.zhHans) {
            let drawer = ComposerStatusBarDrawerEvaluator.evaluate(
                snapshot: makeTelemetrySnapshot(daily: snap, weeklyResetISO: resetISO, now: now),
                preferences: .defaultPreferences,
                now: now
            )
            XCTAssertEqual(drawer.today.currentCycleTokensText, "20万")
        }
        L10n.withLanguage(.english) {
            let drawer = ComposerStatusBarDrawerEvaluator.evaluate(
                snapshot: makeTelemetrySnapshot(daily: snap, weeklyResetISO: resetISO, now: now),
                preferences: .defaultPreferences,
                now: now
            )
            XCTAssertEqual(drawer.today.currentCycleTokensText, "200.0k")
        }
    }

    func testMergesOfflineRemoteDeviceRecentDaysWithoutInflatingTodayCount() throws {
        let calendar = Self.utcCalendar()
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 2, minute: 0)))
        let yesterday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 16, minute: 0)))

        let dbURL = try createConversationDB(id: "conv-local-yest")
        try insertStep(dbURL: dbURL, spec: HistoryStepSpec(
            idx: 1, startSec: Int64(yesterday.timeIntervalSince1970),
            input: 50_000, cached: 140_000, output: 10_000
        ), mtime: now)

        // 另一台 Mac 昨日 (12-15) 有 500k 消耗，今日 (12-16) 尚未开机同步
        let remoteShard = DailyUsageDeviceShard(
            deviceId: "mac-mini-offline",
            deviceName: "Mac mini",
            dateKey: "2026-12-15",
            updatedAtSec: yesterday.timeIntervalSince1970,
            conversations: [:],
            recentDays: [
                DailyUsageDayBrief(
                    dateKey: "2026-12-15",
                    totalTokens: 500_000, inputTokens: 100_000, cachedTokens: 380_000, outputTokens: 20_000,
                    stepCount: 5, conversationCount: 2
                ),
            ]
        )
        DailyUsageSyncEngine.writeShardAtomically(remoteShard, to: syncDirURL)

        let prefs = DailyUsageSyncPreferences(
            isEnabled: true,
            deviceId: "macbook-main",
            deviceDisplayName: "MacBook Pro",
            customSyncDirectoryPath: syncDirURL.path
        )
        let tracker = DailyUsageTracker(
            antigravityDir: tempRootURL, cacheFileURL: cacheFileURL,
            syncPreferences: prefs, calendar: calendar, nowProvider: { now }
        )
        let snap = tracker.refreshFullScan(force: true)

        XCTAssertFalse(snap.hasData)
        XCTAssertEqual(snap.conversationCount, 0)
        XCTAssertEqual(snap.yesterdayBrief?.totalTokens, 700_000)
        XCTAssertEqual(snap.yesterdayBrief?.conversationCount, 3)
    }
}

private struct HistoryStepSpec {
    let idx: Int
    let startSec: Int64
    let input: Int
    let cached: Int
    let output: Int
}

private extension DailyUsageHistoryAndCycleTests {
    static func utcCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }

    func makeTelemetrySnapshot(
        daily: DailyUsageSnapshot,
        weeklyResetISO: String? = nil,
        now: Date
    ) -> TelemetrySnapshot {
        TelemetrySnapshot(
            conversationId: "conv-eval",
            conversationTitle: "Test",
            recentConversations: [],
            stats: .empty(),
            quotas: [
                QuotaBucket(id: "gemini-5h", group: "Gemini", window: "5h", remainingPct: 90.0),
                QuotaBucket(
                    id: "gemini-w",
                    group: "Gemini",
                    window: "weekly",
                    remainingPct: 75.0,
                    resetTime: weeklyResetISO
                ),
            ],
            timestampMs: Int64(now.timeIntervalSince1970 * 1000),
            dailyUsage: daily
        )
    }

    func createConversationDB(id: String) throws -> URL {
        let dbURL = tempRootURL.appendingPathComponent("conversations/\(id).db")
        let sql = """
            CREATE TABLE steps (
                idx INTEGER PRIMARY KEY,
                step_type INTEGER NOT NULL,
                status INTEGER NOT NULL,
                metadata BLOB,
                step_payload BLOB
            );
            """
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let validDb = db else {
            if let validDb = db { sqlite3_close(validDb) }
            throw NSError(domain: "HistoryTests", code: 1)
        }
        defer { sqlite3_close(validDb) }
        guard sqlite3_exec(validDb, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "HistoryTests", code: 2)
        }
        return dbURL
    }

    func insertStep(dbURL: URL, spec: HistoryStepSpec, mtime: Date) throws {
        let usage = TestProtoEncoder.varintField(1, 1437)
            + TestProtoEncoder.varintField(2, UInt64(spec.input))
            + TestProtoEncoder.varintField(3, UInt64(spec.output))
            + TestProtoEncoder.varintField(5, UInt64(spec.cached))
        let metadata = TestProtoEncoder.timestampField(1, seconds: spec.startSec)
            + TestProtoEncoder.timestampField(7, seconds: spec.startSec + 2)
            + TestProtoEncoder.dataField(9, usage)

        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let validDb = db else {
            if let validDb = db { sqlite3_close(validDb) }
            throw NSError(domain: "HistoryTests", code: 3)
        }
        defer { sqlite3_close(validDb) }

        let sql = "INSERT INTO steps (idx, step_type, status, metadata, step_payload) VALUES (?, 15, 2, ?, NULL);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(validDb, sql, -1, &stmt, nil) == SQLITE_OK, let validStmt = stmt else {
            throw NSError(domain: "HistoryTests", code: 4)
        }
        defer { sqlite3_finalize(validStmt) }

        sqlite3_bind_int64(validStmt, 1, sqlite3_int64(spec.idx))
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        _ = metadata.withUnsafeBytes { rawBuf in
            sqlite3_bind_blob(validStmt, 2, rawBuf.baseAddress, Int32(metadata.count), transient)
        }
        guard sqlite3_step(validStmt) == SQLITE_DONE else {
            throw NSError(domain: "HistoryTests", code: 5)
        }
        try FileManager.default.setAttributes([.modificationDate: mtime], ofItemAtPath: dbURL.path)
    }
}
