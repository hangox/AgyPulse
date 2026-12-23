import Foundation
import SQLite3
import XCTest
@testable import AgyPulseCore

/// 会话树（主会话 + Swarm/Subagent 衍生子会话）增量汇总、统一口径与抽屉拆解单测
final class SessionTreeUsageTests: XCTestCase {
    private var tempRootURL = URL(fileURLWithPath: "/tmp")

    override func setUpWithError() throws {
        try super.setUpWithError()
        let unique = "agypulse-session-tree-tests-\(UUID().uuidString)"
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

    func testAggregatesMultiDepthSubagentsAndSwarmMembersSortedByTokens() throws {
        let rootId = "root-conv-1"
        let devId = "worker-dev-1"
        let qaId = "worker-qa-1"
        let deepId = "subagent-deep-1"

        try seedDB(id: devId, steps: [TestStepRow(idx: 1, status: 3, input: 50_000, cached: 440_000, output: 10_000)])
        try seedDB(id: qaId, steps: [TestStepRow(idx: 1, status: 3, input: 10_000, cached: 88_000, output: 2_000)])
        try seedDB(id: deepId, steps: [TestStepRow(idx: 1, status: 3, input: 30_000, cached: 265_000, output: 5_000)])

        let statuses: [String: ConversationSummaryRunStatus] = [
            rootId: makeStatus(status: "CASCADE_RUN_STATUS_IDLE", parentId: "", agentName: ""),
            devId: makeStatus(status: "CASCADE_RUN_STATUS_RUNNING", parentId: rootId, agentName: "developer"),
            qaId: makeStatus(status: "CASCADE_RUN_STATUS_IDLE", parentId: rootId, agentName: "qa"),
            deepId: makeStatus(status: "CASCADE_RUN_STATUS_IDLE", parentId: qaId, agentName: "deep-helper"),
        ]
        let swarm = SwarmSessionSnapshot(
            mode: .swarm,
            coordinatorConversationId: rootId,
            title: "Team",
            members: [
                SwarmMemberSnapshot(name: "coordinator", conversationId: rootId, role: "coordinator", activity: .waiting),
                SwarmMemberSnapshot(name: "developer", conversationId: devId, role: "worker", activity: .working),
                SwarmMemberSnapshot(name: "qa", conversationId: qaId, role: "worker", activity: .waiting),
            ]
        )

        let tracker = SessionTreeUsageTracker(antigravityDir: tempRootURL)
        let tree = tracker.resolveTreeUsage(
            rootConversationId: rootId,
            summaryStatuses: statuses,
            swarmSession: swarm
        )

        XCTAssertEqual(tree.childCount, 3)
        XCTAssertEqual(tree.children.map(\.conversationId), [devId, deepId, qaId])
        XCTAssertEqual(tree.children.map(\.totalTokens), [500_000, 300_000, 100_000])
        XCTAssertEqual(tree.children[0].isSwarmMember, true)
        XCTAssertEqual(tree.children[0].isRunning, true)
        XCTAssertEqual(tree.children[1].depth, 2)
        XCTAssertEqual(tree.children[1].isSwarmMember, false)
        XCTAssertEqual(tree.derivedStepCount, 3)
        XCTAssertEqual(tree.derivedTotalTokens, 900_000)

        let snapshot = makeSnapshot(
            SnapshotSeedSpec(
                convId: rootId, mainIn: 20_000, mainCache: 175_000, mainOut: 5_000,
                dailyTotalTokens: 0, tree: tree
            )
        )
        let effective = snapshot.effectiveSessionUsage
        XCTAssertEqual(effective.mainTotalTokens, 200_000)
        XCTAssertEqual(effective.derivedTotalTokens, 900_000)
        XCTAssertEqual(effective.totalTokens, 1_100_000)
        XCTAssertEqual(effective.totalStepCount, 5)
    }

    func testSelectionIsStableOverBudgetAndKeepsRunningChild() {
        let idle = makeStatus(status: "CASCADE_RUN_STATUS_IDLE", parentId: "root", agentName: "")
        let busy = makeStatus(status: "CASCADE_RUN_STATUS_RUNNING", parentId: "root", agentName: "")
        var rows: [SessionTreeUsageTracker.ChildStatus] = (0...80).map { ("child-\($0)", idle) }
        rows.append(("worker", busy))
        let first = SessionTreeUsageTracker.orderedChildren(rows).prefix(64).map(\.id)
        let second = SessionTreeUsageTracker.orderedChildren(rows.reversed()).prefix(64).map(\.id)
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.first, "worker")
    }

    func testIncrementalScanHandlesTransientToTerminalWithoutDoubleCount() throws {
        let rootId = "root-inc"
        let childId = "child-inc"
        let dbURL = try createDB(id: childId)
        try insertStep(dbURL: dbURL, step: TestStepRow(idx: 1, status: 3, input: 10_000, cached: 90_000, output: 1_000))
        try insertStep(dbURL: dbURL, step: TestStepRow(idx: 2, status: 2, input: 5_000, cached: 45_000, output: 200))

        let statuses = [
            childId: makeStatus(status: "CASCADE_RUN_STATUS_RUNNING", parentId: rootId, agentName: "worker-a"),
        ]
        let tracker = SessionTreeUsageTracker(antigravityDir: tempRootURL)

        let first = tracker.resolveTreeUsage(rootConversationId: rootId, summaryStatuses: statuses, swarmSession: nil)
        XCTAssertEqual(first.derivedTotalTokens, 151_200)
        XCTAssertEqual(first.derivedStepCount, 2)
        XCTAssertEqual(tracker.cachedEntryCount(), 1)

        // 文件未变更时命中缓存，结果保持一致
        let cached = tracker.resolveTreeUsage(rootConversationId: rootId, summaryStatuses: statuses, swarmSession: nil)
        XCTAssertEqual(cached, first)

        // 非终态步骤 2 完成并新增步骤 3
        try executeSQL(dbURL: dbURL, sql: "DELETE FROM steps WHERE idx = 2;")
        try insertStep(dbURL: dbURL, step: TestStepRow(idx: 2, status: 3, input: 5_000, cached: 45_000, output: 800))
        try insertStep(dbURL: dbURL, step: TestStepRow(idx: 3, status: 3, input: 2_000, cached: 18_000, output: 500))

        let updated = tracker.resolveTreeUsage(rootConversationId: rootId, summaryStatuses: statuses, swarmSession: nil)
        XCTAssertEqual(updated.derivedStepCount, 3)
        XCTAssertEqual(updated.derivedTotalTokens, 172_300)
    }

    func testSubagentViewDoesNotIncludeParentOrSiblingUsage() throws {
        let rootId = "root-view"
        let qaId = "worker-qa"
        let devId = "worker-dev"
        let subId = "qa-subagent"

        try seedDB(id: rootId, steps: [TestStepRow(idx: 1, status: 3, input: 20_000, cached: 180_000, output: 1_000)])
        try seedDB(id: devId, steps: [TestStepRow(idx: 1, status: 3, input: 40_000, cached: 400_000, output: 5_000)])
        try seedDB(id: qaId, steps: [TestStepRow(idx: 1, status: 3, input: 10_000, cached: 90_000, output: 1_000)])
        try seedDB(id: subId, steps: [TestStepRow(idx: 1, status: 3, input: 30_000, cached: 260_000, output: 10_000)])

        let statuses: [String: ConversationSummaryRunStatus] = [
            rootId: makeStatus(status: "CASCADE_RUN_STATUS_IDLE", parentId: "", agentName: ""),
            devId: makeStatus(status: "CASCADE_RUN_STATUS_IDLE", parentId: rootId, agentName: "developer"),
            qaId: makeStatus(status: "CASCADE_RUN_STATUS_IDLE", parentId: rootId, agentName: "qa"),
            subId: makeStatus(status: "CASCADE_RUN_STATUS_IDLE", parentId: qaId, agentName: "qa-leaf"),
        ]

        let tracker = SessionTreeUsageTracker(antigravityDir: tempRootURL)
        let qaTree = tracker.resolveTreeUsage(rootConversationId: qaId, summaryStatuses: statuses, swarmSession: nil)
        XCTAssertEqual(qaTree.children.map(\.conversationId), [subId])
        XCTAssertEqual(qaTree.derivedTotalTokens, 300_000)
    }

    func testEvaluatorDrawerShareAndBackwardCompatibility() throws {
        let children = [
            DerivedChildSessionUsage(
                conversationId: "w-1", displayName: "developer", isSwarmMember: true,
                isRunning: true, stepCount: 10, inputTokens: 80_000, cachedTokens: 800_000, outputTokens: 20_000
            ),
            DerivedChildSessionUsage(
                conversationId: "w-2", displayName: "qa", isSwarmMember: true,
                isRunning: false, stepCount: 4, inputTokens: 10_000, cachedTokens: 88_000, outputTokens: 2_000
            ),
        ]
        let tree = SessionTreeUsageSnapshot(children: children)
        let snapshot = makeSnapshot(
            SnapshotSeedSpec(
                convId: "root-eval", mainIn: 10_000, mainCache: 88_000, mainOut: 2_000,
                dailyTotalTokens: 2_200_000, tree: tree
            )
        )

        let barModel = ComposerStatusBarEvaluator.evaluate(
            snapshot: snapshot, preferences: DropletDisplayPreferences(), availableWidth: 1200
        )
        let sessSeg = try XCTUnwrap(barModel.segments.first { $0.id == "session" })
        XCTAssertEqual(
            sessSeg.value,
            TelemetryCopyFormatter.formatCompactVolumeTokens(1_100_000)
        )
        XCTAssertTrue(barModel.tooltipText.contains(TelemetryCopyFormatter.formatCompactVolumeTokens(1_100_000)))
        XCTAssertTrue(barModel.tooltipText.contains("2"))

        let drawer = ComposerStatusBarDrawerEvaluator.evaluate(
            snapshot: snapshot, preferences: DropletDisplayPreferences()
        )
        XCTAssertEqual(drawer.session.totalTokens, 1_100_000)
        XCTAssertEqual(drawer.session.mainTotalTokens, 100_000)
        XCTAssertEqual(drawer.session.derivedTotalTokens, 1_000_000)
        XCTAssertEqual(drawer.session.derivedChildCount, 2)
        XCTAssertEqual(drawer.session.stepCount, 16)
        XCTAssertEqual(try XCTUnwrap(drawer.session.sessionSharePct), 50.0, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(drawer.today.sessionSharePct), 50.0, accuracy: 0.1)

        // 向后兼容解码 + hasSameDisplayContent 检测
        let sameCopy = snapshot
        XCTAssertTrue(snapshot.hasSameDisplayContent(as: sameCopy))

        var mutated = snapshot
        mutated.sessionTreeUsage = .empty
        XCTAssertFalse(snapshot.hasSameDisplayContent(as: mutated))

        let encoded = try JSONEncoder().encode(mutated)
        let decoded = try JSONDecoder().decode(TelemetrySnapshot.self, from: encoded)
        XCTAssertEqual(decoded.sessionTreeUsage, .empty)
    }
}

private extension SessionTreeUsageTests {
    struct TestStepRow {
        let idx: Int
        let status: Int
        let input: Int
        let cached: Int
        let output: Int
    }

    struct SnapshotSeedSpec {
        let convId: String
        let mainIn: Int
        let mainCache: Int
        let mainOut: Int
        let dailyTotalTokens: Int
        let tree: SessionTreeUsageSnapshot
    }

    func makeStatus(status: String, parentId: String, agentName: String) -> ConversationSummaryRunStatus {
        ConversationSummaryRunStatus(
            status: status, notFullyIdle: false, killed: false, stepCount: 1,
            lastModifiedSec: 1_797_500_000, parentConversationId: parentId, agentName: agentName, nestingDepth: 1
        )
    }

    func makeSnapshot(_ spec: SnapshotSeedSpec) -> TelemetrySnapshot {
        let summary = ConversationSummaryMetrics(
            stepCount: 2, latestStreamTps: 120, latestE2eTps: 100, latestTtftSec: 1.2,
            latestContextTokens: spec.mainIn + spec.mainCache, latestOutputTokens: 500,
            avgStreamTps: 110, avgE2eTps: 95, peakStreamTps: 140,
            sumInput: spec.mainIn, sumCached: spec.mainCache, sumOutput: spec.mainOut,
            sumThink: spec.mainOut / 2, sumCandidate: spec.mainOut / 2, cacheHitRate: 90.0, totalDurationSec: 5.0
        )
        let stats = ConversationStatsSnapshot(
            conversationId: spec.convId, exists: true, activeModel: "Gemini 2.5 Pro",
            modelsUsed: ["Gemini 2.5 Pro"], liveActivity: .idleWaiting, steps: [], trendSteps: [],
            totalSteps: 2, hasMoreSteps: false, cappedByMaxLimit: false, appliedLimit: 40,
            maxStepLimit: 2000, stepsFingerprint: "fp", summary: summary
        )
        var daily: DailyUsageSnapshot = .empty
        if spec.dailyTotalTokens > 0 {
            let tenPct = spec.dailyTotalTokens / 10
            let eightyPct = (spec.dailyTotalTokens * 8) / 10
            daily = DailyUsageSnapshot(
                dateKey: "2026-12-17", totalTokens: spec.dailyTotalTokens,
                inputTokens: tenPct, cachedTokens: eightyPct,
                outputTokens: tenPct, thinkingTokens: 0, candidateTokens: 0,
                stepCount: 20, conversationCount: 3
            )
        }
        return TelemetrySnapshot(
            conversationId: spec.convId, conversationTitle: "Swarm Root",
            recentConversations: [], stats: stats, quotas: [], timestampMs: 1_797_500_000_000,
            dailyUsage: daily, sessionTreeUsage: spec.tree
        )
    }

    func seedDB(id: String, steps: [TestStepRow]) throws {
        let url = try createDB(id: id)
        for step in steps {
            try insertStep(dbURL: url, step: step)
        }
    }

    func createDB(id: String) throws -> URL {
        let dbURL = tempRootURL.appendingPathComponent("conversations").appendingPathComponent("\(id).db")
        let sql = "CREATE TABLE steps (idx INTEGER PRIMARY KEY, step_type INTEGER NOT NULL, status INTEGER NOT NULL, metadata BLOB);"
        try executeSQL(dbURL: dbURL, sql: sql)
        return dbURL
    }

    func executeSQL(dbURL: URL, sql: String) throws {
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let validDb = db else {
            if let validDb = db { sqlite3_close(validDb) }
            throw NSError(domain: "SessionTreeUsageTests", code: 1)
        }
        defer { sqlite3_close(validDb) }
        guard sqlite3_exec(validDb, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "SessionTreeUsageTests", code: 2)
        }
    }

    func insertStep(dbURL: URL, step: TestStepRow) throws {
        var usage = TestProtoEncoder.varintField(1, 1437)
        usage.append(TestProtoEncoder.varintField(2, UInt64(step.input)))
        usage.append(TestProtoEncoder.varintField(3, UInt64(step.output)))
        usage.append(TestProtoEncoder.varintField(5, UInt64(step.cached)))
        usage.append(TestProtoEncoder.varintField(9, UInt64(step.output / 2)))
        usage.append(TestProtoEncoder.varintField(10, UInt64(step.output - step.output / 2)))
        var meta = TestProtoEncoder.timestampField(1, seconds: 1_797_500_000)
        meta.append(TestProtoEncoder.timestampField(7, seconds: 1_797_500_002))
        meta.append(TestProtoEncoder.dataField(9, usage))

        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let validDb = db else {
            if let validDb = db { sqlite3_close(validDb) }
            throw NSError(domain: "SessionTreeUsageTests", code: 3)
        }
        defer { sqlite3_close(validDb) }
        let sql = "INSERT INTO steps (idx, step_type, status, metadata) VALUES (?, 15, ?, ?);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(validDb, sql, -1, &stmt, nil) == SQLITE_OK, let validStmt = stmt else {
            throw NSError(domain: "SessionTreeUsageTests", code: 4)
        }
        defer { sqlite3_finalize(validStmt) }
        sqlite3_bind_int64(validStmt, 1, sqlite3_int64(step.idx))
        sqlite3_bind_int64(validStmt, 2, sqlite3_int64(step.status))
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        _ = meta.withUnsafeBytes { sqlite3_bind_blob(validStmt, 3, $0.baseAddress, Int32(meta.count), transient) }
        guard sqlite3_step(validStmt) == SQLITE_DONE else {
            throw NSError(domain: "SessionTreeUsageTests", code: 5)
        }
    }
}
