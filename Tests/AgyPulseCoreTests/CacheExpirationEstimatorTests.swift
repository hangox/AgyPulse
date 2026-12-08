import Foundation
import SQLite3
import XCTest
@testable import AgyPulseCore

/// 动态 Prompt Cache TTL 学习算法、增量只读扫描、状态条与 Tooltip 集成单测
final class CacheExpirationEstimatorTests: XCTestCase {
    private var tempRootURL = URL(fileURLWithPath: "/tmp")

    override func setUpWithError() throws {
        try super.setUpWithError()
        let unique = "agypulse-cache-ttl-tests-\(UUID().uuidString)"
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

    func testDynamicEstimatorDistinguishesShortAndLongTTLModels() throws {
        let nowSec: Double = 1_796_000_000
        let shortObs = makeSyntheticObservations(
            nowSec: nowSec,
            ageDays: 1,
            gapsAndExpired: [
                (90, false), (120, false), (150, false), (210, false), (260, false),
                (310, true), (360, true), (450, true), (600, true), (900, true),
                (1200, true), (1800, true),
            ]
        )
        let longObs = makeSyntheticObservations(
            nowSec: nowSec,
            ageDays: 1,
            gapsAndExpired: [
                (120, false), (240, false), (360, false), (480, false), (600, false),
                (840, false), (1080, false), (1320, true), (1560, true), (1900, true),
                (2400, true), (3000, true),
            ]
        )

        let profile = CacheTTLEstimator.buildProfile(
            observationsByModel: [1525: shortObs, 1532: longObs],
            nowSec: nowSec
        )
        let shortEst = try XCTUnwrap(profile.byModelId[1525])
        let longEst = try XCTUnwrap(profile.byModelId[1532])

        XCTAssertEqual(shortEst.source, .modelDynamic)
        XCTAssertEqual(longEst.source, .modelDynamic)
        XCTAssertEqual(shortEst.thresholdSec, 300, accuracy: 60)
        XCTAssertGreaterThanOrEqual(longEst.thresholdSec, 1140)
        XCTAssertLessThanOrEqual(longEst.thresholdSec, 1380)
    }

    func testRecencyHalfLifeDriftsThresholdWhenVendorChangesTTL() throws {
        let nowSec: Double = 1_796_000_000
        let oldShortObs = makeSyntheticObservations(
            nowSec: nowSec,
            ageDays: 42,
            gapsAndExpired: [
                (120, false), (200, false), (310, true), (340, true), (400, true),
                (500, true), (700, true), (900, true),
            ]
        )
        let recentLongObs = makeSyntheticObservations(
            nowSec: nowSec,
            ageDays: 1,
            gapsAndExpired: [
                (180, false), (300, false), (420, false), (540, false), (720, false),
                (960, false), (1140, false), (1380, true), (1620, true), (1920, true),
                (2400, true), (3000, true),
            ]
        )
        let est = try XCTUnwrap(
            CacheTTLEstimator.estimateThreshold(
                observations: oldShortObs + recentLongObs,
                nowSec: nowSec,
                source: .modelDynamic
            )
        )
        XCTAssertGreaterThanOrEqual(est.thresholdSec, 900)
    }

    func testColdStartFallsBackToGlobalThenDefault() {
        let nowSec: Double = 1_796_000_000
        let insufficientObs = makeSyntheticObservations(
            nowSec: nowSec,
            ageDays: 1,
            gapsAndExpired: [(120, false), (400, true), (600, true)]
        )
        let emptyProfile = CacheTTLEstimator.buildProfile(
            observationsByModel: [999: insufficientObs],
            nowSec: nowSec
        )
        let fallbackEst = emptyProfile.resolveEstimate(forModelId: 999)
        XCTAssertEqual(fallbackEst.source, .defaultFallback)
        XCTAssertEqual(fallbackEst.thresholdSec, 300)

        let globalObs = makeSyntheticObservations(
            nowSec: nowSec,
            ageDays: 1,
            gapsAndExpired: [
                (120, false), (240, false), (360, false), (480, false), (600, false),
                (720, false), (900, true), (1080, true), (1260, true), (1500, true),
                (1800, true), (2400, true),
            ]
        )
        let profileWithGlobal = CacheTTLEstimator.buildProfile(
            observationsByModel: [1532: globalObs, 999: insufficientObs],
            nowSec: nowSec
        )
        let resolvedForNewModel = profileWithGlobal.resolveEstimate(forModelId: 999)
        XCTAssertEqual(resolvedForNewModel.source, .globalDynamic)
        XCTAssertGreaterThanOrEqual(resolvedForNewModel.thresholdSec, 720)
    }

    func testFreshnessEvaluatorAndStatusBarMinimalDisplay() throws {
        let endSec: Double = 1_796_000_000
        let snapshot = makeIdleSnapshot(endSec: endSec, ttlThresholdSec: 300, samples: 64)

        let warmBar = ComposerStatusBarEvaluator.evaluate(
            snapshot: snapshot,
            preferences: .defaultPreferences,
            availableWidth: 960,
            now: Date(timeIntervalSince1970: endSec + 120)
        )
        let warmCache = try XCTUnwrap(warmBar.segments.first { $0.id == "cache" })
        XCTAssertNil(warmCache.detail)
        XCTAssertEqual(warmCache.tone, .healthy)

        let staleBar = ComposerStatusBarEvaluator.evaluate(
            snapshot: snapshot,
            preferences: .defaultPreferences,
            availableWidth: 960,
            now: Date(timeIntervalSince1970: endSec + 480)
        )
        let staleCache = try XCTUnwrap(staleBar.segments.first { $0.id == "cache" })
        XCTAssertEqual(staleCache.detail, L10n.tr("可能过期", en: "Stale"))
        XCTAssertEqual(staleCache.tone, .warning)
        XCTAssertTrue(
            staleBar.tooltipText.contains("64")
                && (staleBar.tooltipText.contains("动态估算") || staleBar.tooltipText.contains("model est."))
        )

        var runningSnapshot = snapshot
        runningSnapshot.stats.liveActivity = LiveActivity(state: .streaming, title: "Streaming")
        let runningBar = ComposerStatusBarEvaluator.evaluate(
            snapshot: runningSnapshot,
            preferences: .defaultPreferences,
            availableWidth: 960,
            now: Date(timeIntervalSince1970: endSec + 900)
        )
        let runningCache = try XCTUnwrap(runningBar.segments.first { $0.id == "cache" })
        XCTAssertNil(runningCache.detail)
        XCTAssertEqual(runningCache.tone, .healthy)
    }

    func testTrackerIncrementalSQLiteScanAndPersistence() throws {
        let nowSec: Double = 1_796_000_000
        let dbURL = try createConversationDB(id: "conv-ttl-tracker")
        let seedResult = try seedSyntheticConversation(dbURL: dbURL, nowSec: nowSec)

        let cacheFileURL = tempRootURL.appendingPathComponent("cache-ttl-profile.json")
        let tracker = CacheTTLProfileTracker(
            antigravityDir: tempRootURL,
            cacheFileURL: cacheFileURL,
            nowProvider: { Date(timeIntervalSince1970: nowSec) }
        )
        let profile = tracker.refreshFullScan(force: true)
        let modelEst = try XCTUnwrap(profile.byModelId[1525])
        XCTAssertEqual(modelEst.sampleCount, 14)
        XCTAssertEqual(modelEst.expiredSampleCount, 8)
        XCTAssertEqual(modelEst.thresholdSec, 300, accuracy: 60)

        let reloaded = CacheTTLProfileTracker(
            antigravityDir: tempRootURL,
            cacheFileURL: cacheFileURL,
            nowProvider: { Date(timeIntervalSince1970: nowSec) }
        )
        XCTAssertEqual(reloaded.currentProfile().byModelId[1525], modelEst)
        XCTAssertNil(reloaded.refreshSingleConversation(conversationId: "conv-ttl-tracker"))

        try insertStepRow(
            dbURL: dbURL,
            row: SyntheticStepSpec(
                idx: seedResult.nextIdx, stepType: 15, modelId: 1525,
                startSec: seedResult.cursorTime + 450, endSec: seedResult.cursorTime + 452,
                input: 10000, cached: 0
            )
        )
        let updated = try XCTUnwrap(reloaded.refreshSingleConversation(conversationId: "conv-ttl-tracker"))
        XCTAssertEqual(updated.byModelId[1525]?.sampleCount, 15)
    }
}

private extension CacheExpirationEstimatorTests {
    struct SyntheticInterval {
        let gap: Double
        let cached: Int
        let input: Int
    }

    struct SyntheticStepSpec {
        let idx: Int
        let stepType: Int
        let modelId: Int
        let startSec: Double
        let endSec: Double
        let input: Int
        let cached: Int
    }

    func makeSyntheticObservations(
        nowSec: Double,
        ageDays: Double,
        gapsAndExpired: [(Double, Bool)]
    ) -> [CacheTTLObservation] {
        let obsTime = nowSec - ageDays * 86400.0
        return gapsAndExpired.map { gap, expired in
            CacheTTLObservation(observedAtSec: obsTime, gapSec: gap, isExpired: expired)
        }
    }

    func makeIdleSnapshot(endSec: Double, ttlThresholdSec: Double, samples: Int) -> TelemetrySnapshot {
        let profile = CacheTTLProfileSnapshot(
            byModelId: [
                1525: CacheTTLEstimate(
                    thresholdSec: ttlThresholdSec,
                    sampleCount: samples,
                    expiredSampleCount: 20,
                    source: .modelDynamic
                ),
            ],
            globalEstimate: .defaultFallback,
            updatedAtSec: endSec
        )
        let steps = [
            makeStep(idx: 1, modelId: 1525, input: 10000, cached: 0, endedAtSec: endSec - 30),
            makeStep(idx: 2, modelId: 1525, input: 1000, cached: 9000, endedAtSec: endSec),
        ]
        let summary = ConversationSummaryMetrics(
            stepCount: 2, latestStreamTps: 60, latestE2eTps: 50, latestTtftSec: 1.0,
            latestContextTokens: 10000, latestOutputTokens: 200, avgStreamTps: 60, avgE2eTps: 50,
            peakStreamTps: 60, sumInput: 11000, sumCached: 9000, sumOutput: 200,
            sumThink: 0, sumCandidate: 200, cacheHitRate: 90.0,
            latestStepEndedAtSec: endSec, latestStepModelId: 1525
        )
        let stats = ConversationStatsSnapshot(
            conversationId: "conv-fresh", exists: true, activeModel: "Model A", modelsUsed: ["Model A"],
            liveActivity: .idleWaiting, steps: steps, trendSteps: steps, totalSteps: 2,
            hasMoreSteps: false, cappedByMaxLimit: false, appliedLimit: 40, maxStepLimit: 2000,
            stepsFingerprint: "fp", summary: summary
        )
        return TelemetrySnapshot(
            conversationId: "conv-fresh", conversationTitle: "Test", recentConversations: [],
            stats: stats, quotas: [], timestampMs: Int64(endSec * 1000), cacheTTLProfile: profile
        )
    }

    func seedSyntheticConversation(dbURL: URL, nowSec: Double) throws -> (cursorTime: Double, nextIdx: Int) {
        var cursorTime = nowSec - 15000
        var stepIdx = 1
        let warmGaps: [Double] = [90, 110, 130, 150, 180, 220]
        let coldGaps: [Double] = [320, 360, 420, 500, 650, 800, 950, 1200]
        let intervals = warmGaps.map { SyntheticInterval(gap: $0, cached: 9000, input: 1000) }
            + coldGaps.map { SyntheticInterval(gap: $0, cached: 0, input: 10000) }
        try insertSeedAnchor(dbURL: dbURL, idx: stepIdx, time: cursorTime)
        cursorTime += 2
        for (offset, item) in intervals.enumerated() {
            if offset == 3 {
                stepIdx += 1
                try insertStepRow(
                    dbURL: dbURL,
                    row: SyntheticStepSpec(
                        idx: stepIdx, stepType: 23, modelId: 0,
                        startSec: cursorTime + 500, endSec: cursorTime + 510, input: 0, cached: 0
                    )
                )
                stepIdx += 1
                cursorTime += 520
                try insertSeedAnchor(dbURL: dbURL, idx: stepIdx, time: cursorTime)
                cursorTime += 2
            }
            stepIdx += 1
            let nextStart = cursorTime + item.gap
            try insertStepRow(
                dbURL: dbURL,
                row: SyntheticStepSpec(
                    idx: stepIdx, stepType: 15, modelId: 1525,
                    startSec: nextStart, endSec: nextStart + 2, input: item.input, cached: item.cached
                )
            )
            cursorTime = nextStart + 2
        }
        return (cursorTime, stepIdx + 1)
    }

    func insertSeedAnchor(dbURL: URL, idx: Int, time: Double) throws {
        try insertStepRow(
            dbURL: dbURL,
            row: SyntheticStepSpec(
                idx: idx, stepType: 15, modelId: 1525,
                startSec: time, endSec: time + 2, input: 10000, cached: 0
            )
        )
    }

    func makeStep(idx: Int, modelId: Int, input: Int, cached: Int, endedAtSec: Double) -> StepMetrics {
        StepMetrics(
            idx: idx, modelId: modelId, modelLabel: "Model \(modelId)",
            ttftSec: 0.5, streamSec: 1.0, totalSec: 1.5,
            inputTokens: input, cachedTokens: cached, contextTokens: input + cached,
            thinkingTokens: 0, candidateTokens: 100, outputTokens: 100,
            streamTps: 100, e2eTps: 66.7, displayTps: 100, isOneShot: false,
            actions: [], thinkingPreview: "",
            startedAtSec: endedAtSec - 1.5, endedAtSec: endedAtSec
        )
    }

    func createConversationDB(id: String) throws -> URL {
        let dbURL = tempRootURL.appendingPathComponent("conversations/\(id).db")
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let validDb = db else {
            if let validDb = db { sqlite3_close(validDb) }
            throw NSError(domain: "TestSQLite", code: 1)
        }
        defer { sqlite3_close(validDb) }
        let sql = """
            CREATE TABLE steps (
                idx INTEGER PRIMARY KEY,
                step_type INTEGER NOT NULL,
                status INTEGER NOT NULL,
                metadata BLOB,
                step_payload BLOB
            );
            """
        guard sqlite3_exec(validDb, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "TestSQLite", code: 2)
        }
        return dbURL
    }

    func insertStepRow(dbURL: URL, row: SyntheticStepSpec) throws {
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let validDb = db else {
            if let validDb = db { sqlite3_close(validDb) }
            throw NSError(domain: "TestSQLite", code: 3)
        }
        defer { sqlite3_close(validDb) }

        let metaData: Data
        if row.stepType == 23 {
            metaData = TestProtoEncoder.timestampField(1, seconds: Int64(row.startSec))
        } else {
            let usage = TestProtoEncoder.varintField(1, UInt64(row.modelId))
                + TestProtoEncoder.varintField(2, UInt64(row.input))
                + TestProtoEncoder.varintField(3, 100)
                + TestProtoEncoder.varintField(5, UInt64(row.cached))
            metaData = TestProtoEncoder.timestampField(1, seconds: Int64(row.startSec))
                + TestProtoEncoder.timestampField(7, seconds: Int64(row.endSec))
                + TestProtoEncoder.dataField(9, usage)
        }

        let sql = "INSERT INTO steps (idx, step_type, status, metadata, step_payload) VALUES (?, ?, 3, ?, NULL);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(validDb, sql, -1, &stmt, nil) == SQLITE_OK, let validStmt = stmt else {
            throw NSError(domain: "TestSQLite", code: 4)
        }
        defer { sqlite3_finalize(validStmt) }
        sqlite3_bind_int64(validStmt, 1, sqlite3_int64(row.idx))
        sqlite3_bind_int64(validStmt, 2, sqlite3_int64(row.stepType))
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        _ = metaData.withUnsafeBytes { buf in
            sqlite3_bind_blob(validStmt, 3, buf.baseAddress, Int32(metaData.count), transient)
        }
        guard sqlite3_step(validStmt) == SQLITE_DONE else {
            throw NSError(domain: "TestSQLite", code: 5)
        }
    }
}
