import Foundation
import os
import SQLite3
import XCTest
@testable import AgyPulseCore

/// 周重置精准拆解、动态配额汇率自校准与按设备单文件 iCloud Drive 同步单测
final class DailyUsageSyncAndCalibrationTests: XCTestCase {
    private var tempRootURL = URL(fileURLWithPath: "/tmp")
    private var syncDirURL = URL(fileURLWithPath: "/tmp")
    private var cacheFileURL = URL(fileURLWithPath: "/tmp")

    override func setUpWithError() throws {
        try super.setUpWithError()
        let unique = "agypulse-sync-cal-tests-\(UUID().uuidString)"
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

    func testWeeklyCycleResetSplitsBeforeAndAfterUsageWithoutMissingPostResetDrop() throws {
        let now = Date(timeIntervalSince1970: 1_797_326_840)
        let iso = ISO8601DateFormatter()
        let reset1 = iso.string(from: now.addingTimeInterval(3600))
        let reset2 = iso.string(from: now.addingTimeInterval(7 * 86400 + 3600))

        let tracker = DailyUsageTracker(antigravityDir: tempRootURL, cacheFileURL: cacheFileURL, nowProvider: { now })
        _ = tracker.recordQuotas([
            QuotaBucket(id: "g-w", group: "Gemini", window: "weekly", remainingPct: 85.0, exactRemainingPct: 85.0, resetTime: reset1),
        ])
        _ = tracker.recordQuotas([
            QuotaBucket(id: "g-w", group: "Gemini", window: "weekly", remainingPct: 70.0, exactRemainingPct: 70.0, resetTime: reset1),
        ])

        // 官方重置跨周期跳变（跳过 100% 瞬间直接采到 95.0%），应拆出重置前 15% + 重置后 5%
        let afterReset = try XCTUnwrap(tracker.recordQuotas([
            QuotaBucket(id: "g-w", group: "Gemini", window: "weekly", remainingPct: 95.0, exactRemainingPct: 95.0, resetTime: reset2),
        ]))
        let rec = try XCTUnwrap(afterReset.quotaDrop(forGroupPrefix: "Gemini"))
        XCTAssertEqual(rec.weeklyResetCountToday, 1)
        XCTAssertEqual(rec.droppedWeeklyBeforeResetPct, 15.0, accuracy: 0.01)
        XCTAssertEqual(rec.droppedWeeklyAfterResetPct, 5.0, accuracy: 0.01)
        XCTAssertEqual(rec.droppedWeeklyPct, 20.0, accuracy: 0.01)

        let snap = TelemetrySnapshot(
            conversationId: "c1", conversationTitle: "t", recentConversations: [],
            stats: .empty(), quotas: [QuotaBucket(id: "g-w", group: "Gemini", window: "weekly", remainingPct: 95.0)],
            timestampMs: 0, dailyUsage: afterReset
        )
        let drawer = ComposerStatusBarDrawerEvaluator.evaluate(snapshot: snap, preferences: .defaultPreferences, now: now)
        XCTAssertTrue(drawer.quotaWeekly.dailyDropText?.contains("20.0%") == true)
        XCTAssertTrue(drawer.quotaWeekly.dailyDropText?.contains("15.0") == true)
        XCTAssertTrue(drawer.quotaWeekly.dailyDropText?.contains("5.0") == true)
        XCTAssertNotNil(drawer.today.weeklyResetDetailText)
    }

    func testSameCycleJitterAndSmallDriftDoNotTriggerFalseWeeklyReset() throws {
        let now = Date(timeIntervalSince1970: 1_797_326_840)
        let iso = ISO8601DateFormatter()
        let reset1 = iso.string(from: now.addingTimeInterval(3600))
        let resetJitter = iso.string(from: now.addingTimeInterval(3600 + 45))

        let tracker = DailyUsageTracker(antigravityDir: tempRootURL, cacheFileURL: cacheFileURL, nowProvider: { now })
        _ = tracker.recordQuotas([
            QuotaBucket(id: "g-w", group: "Gemini", window: "weekly", remainingPct: 80.0, exactRemainingPct: 80.0, resetTime: reset1),
        ])
        _ = tracker.recordQuotas([
            QuotaBucket(id: "g-w", group: "Gemini", window: "weekly", remainingPct: 81.2, exactRemainingPct: 81.2, resetTime: resetJitter),
        ])
        let snap = tracker.currentSnapshot()
        XCTAssertEqual(snap.quotaDrop(forGroupPrefix: "Gemini")?.weeklyResetCountToday ?? 0, 0)
        XCTAssertEqual(snap.quotaDrop(forGroupPrefix: "Gemini")?.droppedWeeklyPct ?? 0, 0, accuracy: 0.01)
    }

    func testBurnRateEstimatorColdStartNoiseFilterAndRecencyDecay() throws {
        let nowSec: Double = 1_797_326_840
        let few = QuotaBurnRateEstimator.buildProfile(observations: [
            makeObs(at: nowSec, deltaPct: 1.0, deltaEq: 500_000),
            makeObs(at: nowSec, deltaPct: 1.0, deltaEq: 500_000),
        ], nowSec: nowSec)
        XCTAssertNil(few.resolveEstimate(modelId: 1437, groupKey: "gemini"))

        // 含 15 天前旧汇率（2.0%/M）与今日新汇率（5.0%/M），以及超限脏样本（5000%/M 自动过滤）
        let observations = [
            makeObs(at: nowSec - 15 * 86400, deltaPct: 2.0, deltaEq: 1_000_000),
            makeObs(at: nowSec - 14 * 86400, deltaPct: 2.0, deltaEq: 1_000_000),
            makeObs(at: nowSec - 300, deltaPct: 5.0, deltaEq: 1_000_000),
            makeObs(at: nowSec - 200, deltaPct: 5.0, deltaEq: 1_000_000),
            makeObs(at: nowSec - 100, deltaPct: 5.0, deltaEq: 1_000_000),
            makeObs(at: nowSec - 50, deltaPct: 5.0, deltaEq: 1_000),
        ]
        let profile = QuotaBurnRateEstimator.buildProfile(observations: observations, nowSec: nowSec)
        let est = try XCTUnwrap(profile.resolveEstimate(modelId: 1437, groupKey: "gemini"))
        XCTAssertEqual(est.sampleCount, 5)
        XCTAssertEqual(est.pctPerMillionEqTokens, 5.0, accuracy: 0.2)

        var summary = ConversationSummaryMetrics.empty
        summary.sumInput = 100_000
        summary.sumCached = 200_000
        summary.sumOutput = 14_000
        // 等效 = 100_000 + 30_000 + 70_000 = 200_000 -> 0.2M * 5.0%/M = 1.0%
        let estSession = try XCTUnwrap(profile.estimateWeeklyPct(summary: summary, modelId: 1437, groupKey: "gemini"))
        XCTAssertEqual(estSession.pct, 1.0, accuracy: 0.1)
    }

    func testPerDeviceSingleFileSyncMergesRemoteDevicesDedupsAndSkipsStaleDays() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600) ?? .current
        let today = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 15, minute: 0)))
        let todayKey = DailyUsageSnapshot.dayKey(for: today, calendar: calendar)

        let localDB = try createConversationDB(id: "conv-local-1")
        try insertStep(
            dbURL: localDB,
            spec: SyncCalStepSpec(
                idx: 1, modelId: 1437, startSec: Int64(today.timeIntervalSince1970),
                input: 10_000, cached: 40_000, output: 500
            )
        )
        writeSampleRemoteAndStaleShards(today: today, todayKey: todayKey)

        let prefs = DailyUsageSyncPreferences(
            isEnabled: true,
            deviceId: "macbook-01",
            deviceDisplayName: "MacBook Pro",
            customSyncDirectoryPath: syncDirURL.path
        )
        let tracker = DailyUsageTracker(
            antigravityDir: tempRootURL, cacheFileURL: cacheFileURL,
            syncPreferences: prefs, calendar: calendar, nowProvider: { today }
        )
        let snap = tracker.syncNow()

        XCTAssertEqual(snap.conversationCount, 2)
        // 去重后 conv-local-1 取 stepCount=2 的 65_700 + conv-remote-1 的 81_000 = 146_700
        XCTAssertEqual(snap.totalTokens, 146_700)
        XCTAssertEqual(snap.deviceBreakdowns.map(\.deviceName), ["Mac mini", "MacBook Pro"])

        // 校验同步目录仅有设备单文件，没有任何日期子文件夹
        let items = try FileManager.default.contentsOfDirectory(atPath: syncDirURL.path)
        XCTAssertEqual(Set(items), Set(["macbook-01.json", "mac-mini-02.json", "mac-old-03.json"]))
    }

    func testRecentDaysRollingWindowCapsAtSevenEntries() {
        var existing: [DailyUsageDayBrief] = (1...8).map { day in
            DailyUsageDayBrief(
                dateKey: String(format: "2026-12-%02d", day),
                totalTokens: day * 1000, inputTokens: day * 500, cachedTokens: 0, outputTokens: day * 500,
                stepCount: 1, conversationCount: 1
            )
        }
        existing = DailyUsageSyncEngine.mergeRecentDays(
            existing: existing,
            todayBrief: DailyUsageDayBrief(
                dateKey: "2026-12-15", totalTokens: 5000, inputTokens: 2000, cachedTokens: 2000, outputTokens: 1000,
                stepCount: 4, conversationCount: 2
            )
        )
        XCTAssertEqual(existing.count, DailyUsageDeviceShard.maxRecentDaysCount)
        XCTAssertEqual(existing.first?.dateKey, "2026-12-15")
    }
}

private extension DailyUsageSyncAndCalibrationTests {
    func writeSampleRemoteAndStaleShards(today: Date, todayKey: String) {
        let remoteAcc1 = makeAccumulator(
            modelId: 1437, hour: 11,
            spec: SyncCalAccSpec(input: 20_000, cached: 60_000, output: 1_000, stepCount: 3)
        )
        let dupAcc = makeAccumulator(
            modelId: 1437, hour: 15,
            spec: SyncCalAccSpec(input: 15_000, cached: 50_000, output: 700, stepCount: 2)
        )
        let remoteShard = DailyUsageDeviceShard(
            deviceId: "mac-mini-02",
            deviceName: "Mac mini",
            dateKey: todayKey,
            updatedAtSec: today.timeIntervalSince1970,
            conversations: ["conv-remote-1": remoteAcc1, "conv-local-1": dupAcc],
            recentDays: []
        )
        DailyUsageSyncEngine.writeShardAtomically(remoteShard, to: syncDirURL)

        let staleAcc = makeAccumulator(
            modelId: 1437, hour: 10,
            spec: SyncCalAccSpec(input: 99_000, cached: 0, output: 0, stepCount: 1)
        )
        let staleShard = DailyUsageDeviceShard(
            deviceId: "mac-old-03",
            deviceName: "Old Mac",
            dateKey: "2026-12-14",
            updatedAtSec: today.timeIntervalSince1970 - 86400,
            conversations: ["conv-stale": staleAcc],
            recentDays: []
        )
        DailyUsageSyncEngine.writeShardAtomically(staleShard, to: syncDirURL)
    }

    func makeObs(at sec: Double, deltaPct: Double, deltaEq: Int) -> QuotaBurnRateObservation {
        QuotaBurnRateObservation(
            observedAtSec: sec, groupKey: "gemini", modelId: 1437,
            deltaWeeklyPct: deltaPct, deltaEquivalentTokens: deltaEq
        )
    }

    func makeAccumulator(
        modelId: Int,
        hour: Int,
        spec: SyncCalAccSpec
    ) -> DailyUsageSessionAccumulator {
        var acc = DailyUsageSessionAccumulator()
        for idx in 0..<spec.stepCount {
            let shareIn = idx == 0 ? spec.input : 0
            let shareCached = idx == 0 ? spec.cached : 0
            let shareOut = idx == 0 ? spec.output : 0
            acc.appendStep(DailyParsedStepUsage(
                idx: idx + 1, isTerminal: true, modelId: modelId, hour: hour,
                inputTokens: shareIn, cachedTokens: shareCached, outputTokens: shareOut,
                thinkingTokens: 0, candidateTokens: shareOut
            ))
        }
        return acc
    }

    func createConversationDB(id: String) throws -> URL {
        let dbURL = tempRootURL.appendingPathComponent("conversations/\(id).db")
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let validDb = db else {
            if let validDb = db { sqlite3_close(validDb) }
            throw NSError(domain: "SyncCalTests", code: 1)
        }
        defer { sqlite3_close(validDb) }
        let sql = "CREATE TABLE steps (idx INTEGER PRIMARY KEY, step_type INTEGER NOT NULL, "
            + "status INTEGER NOT NULL, metadata BLOB, step_payload BLOB);"
        guard sqlite3_exec(validDb, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "SyncCalTests", code: 2)
        }
        return dbURL
    }

    func insertStep(dbURL: URL, spec: SyncCalStepSpec) throws {
        let usage = TestProtoEncoder.varintField(1, UInt64(spec.modelId))
            + TestProtoEncoder.varintField(2, UInt64(spec.input))
            + TestProtoEncoder.varintField(3, UInt64(spec.output))
            + TestProtoEncoder.varintField(5, UInt64(spec.cached))
        let metadata = TestProtoEncoder.timestampField(1, seconds: spec.startSec)
            + TestProtoEncoder.timestampField(7, seconds: spec.startSec + 2)
            + TestProtoEncoder.dataField(9, usage)
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let validDb = db else {
            if let validDb = db { sqlite3_close(validDb) }
            throw NSError(domain: "SyncCalTests", code: 3)
        }
        defer { sqlite3_close(validDb) }
        var stmt: OpaquePointer?
        let sql = "INSERT INTO steps (idx, step_type, status, metadata, step_payload) VALUES (?, 15, 3, ?, NULL);"
        guard sqlite3_prepare_v2(validDb, sql, -1, &stmt, nil) == SQLITE_OK, let validStmt = stmt else {
            throw NSError(domain: "SyncCalTests", code: 4)
        }
        defer { sqlite3_finalize(validStmt) }
        sqlite3_bind_int64(validStmt, 1, sqlite3_int64(spec.idx))
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        _ = metadata.withUnsafeBytes { rawBuf in
            sqlite3_bind_blob(validStmt, 2, rawBuf.baseAddress, Int32(metadata.count), transient)
        }
        guard sqlite3_step(validStmt) == SQLITE_DONE else {
            throw NSError(domain: "SyncCalTests", code: 5)
        }
    }
}

private struct SyncCalAccSpec {
    let input: Int
    let cached: Int
    let output: Int
    let stepCount: Int
}

private struct SyncCalStepSpec {
    let idx: Int
    let modelId: Int
    let startSec: Int64
    let input: Int
    let cached: Int
    let output: Int
}
