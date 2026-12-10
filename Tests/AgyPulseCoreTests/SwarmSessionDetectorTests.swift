import Foundation
import SQLite3
import XCTest
@testable import AgyPulseCore

/// SwarmSessionDetector、SQLite 层级运行态与 TelemetrySnapshot 接线单元测试
final class SwarmSessionDetectorTests: XCTestCase {
    func testNativeSwarmMembersBoardTailMentionsAndCompletion() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let coordId = "coord-session-1"
        let devId = "dev-session-2"
        let qaId = "qa-session-3"
        let oldId = "old-session-4"
        let swarmDir = root.appendingPathComponent("brain/\(coordId)/.system_generated/swarm")
        try FileManager.default.createDirectory(at: swarmDir, withIntermediateDirectories: true)

        let membersJSON: [String: Any] = [
            "title": "Build Swarm Pets",
            "members": [
                "coordinator": ["conversation_id": coordId, "role": "coordinator", "wake_mode": "waiting", "last_read_seq": 2],
                "dev-core": ["conversation_id": devId, "role": "worker", "wake_mode": "working", "last_read_seq": 1],
                "qa": ["conversation_id": qaId, "role": "worker", "phase": "WAITING", "wake_mode": "waiting", "last_read_seq": 0],
                "retired": ["conversation_id": oldId, "role": "worker", "phase": "KILLED", "killed": true, "last_read_seq": 1]
            ]
        ]
        try writeJSON(membersJSON, to: swarmDir.appendingPathComponent("members.json"))

        let line1 = #"{"seq":1,"agent":"coordinator","text":"@dev-core please implement","time":"2026-12-09T07:00:00Z","kind":"brief"}"#
        let line2 = #"{"seq":2,"agent":"dev-core","text":"@qa @unknown @dev-core ready","time":"2026-12-09T07:01:00Z"}"#
        let boardURL = swarmDir.appendingPathComponent("board.jsonl")
        try "\(line1)\n\(line2)\n".write(to: boardURL, atomically: true, encoding: .utf8)

        let summaries: [String: ConversationSummaryRunStatus] = [
            qaId: ConversationSummaryRunStatus(
                status: "CASCADE_RUN_STATUS_RUNNING", notFullyIdle: true, killed: false, stepCount: 5,
                lastModifiedSec: 1000, parentConversationId: coordId, agentName: "qa", nestingDepth: 1
            )
        ]

        let detector = SwarmSessionDetector()
        let snap1 = try XCTUnwrap(detector.detect(antigravityDir: root, conversationId: coordId, summaryStatuses: summaries))
        XCTAssertEqual(snap1.mode, .swarm)
        XCTAssertEqual(snap1.title, "Build Swarm Pets")
        XCTAssertEqual(snap1.latestSeq, 2)
        XCTAssertEqual(snap1.members.first(where: { $0.name == "dev-core" })?.activity, .working)
        XCTAssertEqual(snap1.members.first(where: { $0.name == "qa" })?.activity, .working)
        XCTAssertEqual(snap1.members.first(where: { $0.name == "retired" })?.isKilled, true)
        XCTAssertEqual(snap1.recentInteractions.map(\.kind), [.briefSpawn, .directMessage])
        XCTAssertEqual(snap1.recentInteractions[1].targets, ["qa"])

        // 增量追加 @all 与完成汇报消息
        let line3 = #"{"seq":3,"agent":"coordinator","text":"@all sync status","time":1700000120}"#
        let line4 = #"{"seq":4,"agent":"qa","text":"@coordinator [done] QA passed 验收通过","time":1700000180}"#
        let existing = try Data(contentsOf: boardURL)
        var appended = existing
        appended.append(Data("\(line3)\n\(line4)\n".utf8))
        try appended.write(to: boardURL)

        let snap2 = try XCTUnwrap(detector.detect(antigravityDir: root, conversationId: qaId, summaryStatuses: summaries))
        XCTAssertEqual(snap2.coordinatorConversationId, coordId)
        XCTAssertEqual(snap2.recentInteractions.count, 4)
        XCTAssertEqual(snap2.recentInteractions[2].kind, .broadcastAll)
        XCTAssertEqual(snap2.recentInteractions[3].kind, .directMessage)
        XCTAssertTrue(snap2.recentInteractions[3].isCompletionHint)
    }

    func testBoardTruncationResetsOffsetAndKeepsLatest24Events() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let coordId = "coord-trunc"
        let swarmDir = root.appendingPathComponent("brain/\(coordId)/.system_generated/swarm")
        try FileManager.default.createDirectory(at: swarmDir, withIntermediateDirectories: true)
        let membersJSON: [String: Any] = [
            "title": "Tail Cap",
            "members": [
                "coordinator": ["conversation_id": coordId, "role": "coordinator"],
                "worker-a": ["conversation_id": "w1", "role": "worker", "wake_mode": "working"]
            ]
        ]
        try writeJSON(membersJSON, to: swarmDir.appendingPathComponent("members.json"))

        let boardURL = swarmDir.appendingPathComponent("board.jsonl")
        let lines = (1 ... 30).map { idx in
            #"{"seq":\#(idx),"agent":"coordinator","text":"@worker-a msg \#(idx)","time":1700000000}"#
        }
        try (lines.joined(separator: "\n") + "\n").write(to: boardURL, atomically: true, encoding: .utf8)

        let detector = SwarmSessionDetector()
        let first = try XCTUnwrap(detector.detect(antigravityDir: root, conversationId: coordId, summaryStatuses: [:]))
        XCTAssertEqual(first.recentInteractions.count, 24)
        XCTAssertEqual(first.recentInteractions.first?.seq, 7)
        XCTAssertEqual(first.recentInteractions.last?.seq, 30)

        // 截断文件为更小的 1 条消息（模拟重写或轮转）
        let resetLine = #"{"seq":1,"agent":"worker-a","text":"restarted done","time":1700000500}"#
        try (resetLine + "\n").write(to: boardURL, atomically: true, encoding: .utf8)

        let second = try XCTUnwrap(detector.detect(antigravityDir: root, conversationId: coordId, summaryStatuses: [:]))
        XCTAssertEqual(second.recentInteractions.count, 1)
        XCTAssertEqual(second.recentInteractions.first?.kind, .broadcast)
        XCTAssertTrue(second.recentInteractions.first?.isCompletionHint == true)
    }

    func testReturnsNilWhenAllWorkersKilledAndSupportsSubagentFallback() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let coordId = "coord-killed"
        let swarmDir = root.appendingPathComponent("brain/\(coordId)/.system_generated/swarm")
        try FileManager.default.createDirectory(at: swarmDir, withIntermediateDirectories: true)
        let membersJSON: [String: Any] = [
            "title": "Done Swarm",
            "members": [
                "coordinator": ["conversation_id": coordId, "role": "coordinator", "killed": false],
                "worker-a": ["conversation_id": "wa", "role": "worker", "killed": true]
            ]
        ]
        try writeJSON(membersJSON, to: swarmDir.appendingPathComponent("members.json"))

        let detector = SwarmSessionDetector()
        XCTAssertNil(detector.detect(antigravityDir: root, conversationId: coordId, summaryStatuses: [:]))

        // 普通 invoke_subagent 探测（仅展示运行中活跃子代理，已完成 IDLE 但未 killed 的历史子代理自动过滤）
        let mainId = "main-parent-1"
        var summaries: [String: ConversationSummaryRunStatus] = [
            mainId: ConversationSummaryRunStatus(
                status: "CASCADE_RUN_STATUS_RUNNING", notFullyIdle: true, killed: false, stepCount: 3, lastModifiedSec: 200
            ),
            "sub-1": ConversationSummaryRunStatus(
                status: "CASCADE_RUN_STATUS_RUNNING", notFullyIdle: true, killed: false, stepCount: 2,
                lastModifiedSec: 210, parentConversationId: mainId, agentName: "explorer", nestingDepth: 1
            ),
            "sub-idle-history": ConversationSummaryRunStatus(
                status: "CASCADE_RUN_STATUS_IDLE", notFullyIdle: false, killed: false, stepCount: 4,
                lastModifiedSec: 205, parentConversationId: mainId, agentName: "image-generator", nestingDepth: 1
            ),
            "sub-dead": ConversationSummaryRunStatus(
                status: "CASCADE_RUN_STATUS_IDLE", notFullyIdle: false, killed: true, stepCount: 1,
                lastModifiedSec: 190, parentConversationId: mainId, agentName: "dead", nestingDepth: 1
            )
        ]
        let subSnap = try XCTUnwrap(detector.detect(antigravityDir: root, conversationId: mainId, summaryStatuses: summaries))
        XCTAssertEqual(subSnap.mode, .subagents)
        XCTAssertEqual(subSnap.members.map(\.name), ["coordinator", "explorer"])
        XCTAssertEqual(subSnap.members[1].activity, .working)

        // 当全部普通子代理跑完变为 IDLE（即使 killed == false），也应立即恢复单宠态返回 nil
        summaries["sub-1"] = ConversationSummaryRunStatus(
            status: "CASCADE_RUN_STATUS_IDLE", notFullyIdle: false, killed: false, stepCount: 3,
            lastModifiedSec: 220, parentConversationId: mainId, agentName: "explorer", nestingDepth: 1
        )
        XCTAssertNil(detector.detect(antigravityDir: root, conversationId: mainId, summaryStatuses: summaries))
    }

    func testSQLiteHierarchyColumnsAndLegacyFallback() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let dbURL = root.appendingPathComponent("conversation_summaries.db")

        // 1. 新表结构（9 列）
        try executeSQL(
            at: dbURL,
            sql: """
            CREATE TABLE conversation_summaries (
                conversation_id TEXT PRIMARY KEY, status TEXT, not_fully_idle INTEGER,
                killed INTEGER, step_count INTEGER, last_modified_time TEXT,
                parent_conversation_id TEXT, agent_name TEXT, nesting_depth INTEGER
            );
            INSERT INTO conversation_summaries VALUES ('c1', 'CASCADE_RUN_STATUS_RUNNING', 1, 0, 10,
                '2026-12-09T07:00:00Z', 'p0', 'reviewer', 2);
            """
        )
        let modern = SQLiteDatabaseHelper.readSummaryRunStatuses(in: root)
        XCTAssertEqual(modern["c1"]?.parentConversationId, "p0")
        XCTAssertEqual(modern["c1"]?.agentName, "reviewer")
        XCTAssertEqual(modern["c1"]?.nestingDepth, 2)

        // 2. 缺列旧表结构（6 列降级兼容）
        try FileManager.default.removeItem(at: dbURL)
        try executeSQL(
            at: dbURL,
            sql: """
            CREATE TABLE conversation_summaries (
                conversation_id TEXT PRIMARY KEY, status TEXT, not_fully_idle INTEGER,
                killed INTEGER, step_count INTEGER, last_modified_time TEXT
            );
            INSERT INTO conversation_summaries VALUES ('c2', 'CASCADE_RUN_STATUS_IDLE', 0, 0, 5, '2026-12-09T07:00:00Z');
            """
        )
        let legacy = SQLiteDatabaseHelper.readSummaryRunStatuses(in: root)
        XCTAssertEqual(legacy["c2"]?.stepCount, 5)
        XCTAssertEqual(legacy["c2"]?.parentConversationId, "")
        XCTAssertEqual(legacy["c2"]?.nestingDepth, 0)
    }

    func testPreferencesTelemetrySnapshotAndServiceIntegration() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        // DropletDisplayPreferences 旧配置兼容 + 默认 true
        let legacyData = Data(#"{"showDroplet":true}"#.utf8)
        let decodedPrefs = try JSONDecoder().decode(DropletDisplayPreferences.self, from: legacyData)
        XCTAssertTrue(decodedPrefs.statusBarPetSwarmEnabled)

        // 关闭 Swarm 多宠开关后编解码往返保留 false
        let disabledPrefs = DropletDisplayPreferences(statusBarPetSwarmEnabled: false)
        let disabledData = try JSONEncoder().encode(disabledPrefs)
        let decodedDisabled = try JSONDecoder().decode(DropletDisplayPreferences.self, from: disabledData)
        XCTAssertFalse(decodedDisabled.statusBarPetSwarmEnabled)

        // TelemetryService 集成探测 SwarmSnapshot
        let coordId = "svc-coord-1"
        let convDir = root.appendingPathComponent("conversations")
        let swarmDir = root.appendingPathComponent("brain/\(coordId)/.system_generated/swarm")
        try FileManager.default.createDirectory(at: convDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: swarmDir, withIntermediateDirectories: true)
        try Data().write(to: convDir.appendingPathComponent("\(coordId).db"))
        try writeJSON(
            [
                "title": "Service Integration",
                "members": [
                    "coordinator": ["conversation_id": coordId, "role": "coordinator"],
                    "dev": ["conversation_id": "svc-dev", "role": "worker", "wake_mode": "working"]
                ]
            ],
            to: swarmDir.appendingPathComponent("members.json")
        )

        let service = TelemetryService(antigravityDir: root)
        let snapshot = await service.fetchSnapshot(conversationId: coordId)
        XCTAssertEqual(snapshot.swarmSession?.mode, .swarm)
        XCTAssertEqual(snapshot.swarmSession?.members.count, 2)

        // TelemetrySnapshot 编解码及 hasSameDisplayContent 验证
        let encoded = try JSONEncoder().encode(snapshot)
        let decodedSnap = try JSONDecoder().decode(TelemetrySnapshot.self, from: encoded)
        XCTAssertTrue(snapshot.hasSameDisplayContent(as: decodedSnap))
        var mutated = decodedSnap
        mutated.swarmSession = nil
        XCTAssertFalse(snapshot.hasSameDisplayContent(as: mutated))
    }
}

private extension SwarmSessionDetectorTests {
    func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agypulse-swarm-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func writeJSON(_ object: [String: Any], to url: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        try data.write(to: url)
    }

    func executeSQL(at dbURL: URL, sql: String) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if let errMsg { sqlite3_free(errMsg) }
        XCTAssertEqual(rc, SQLITE_OK)
    }
}
