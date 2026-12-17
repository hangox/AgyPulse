import CoreGraphics
import Foundation
import SQLite3
import XCTest
@testable import AgyPulseCore

/// Swarm「中国龙舟 + Leader 船头擂鼓 + 接力登舟 + 聚光灯点名」单元测试
final class SwarmBoatSpotlightTests: XCTestCase {
    func testBoatSeatsLockCoordinatorFirstUniqueCompanionsAndSixCrewBounds() {
        let coord = SwarmMemberSnapshot(
            name: "coordinator",
            conversationId: "c-main",
            role: "coordinator",
            activity: .working,
            workKind: .thinking,
            workLabel: "拆解协作任务"
        )
        let workers = (1 ... 5).map { idx in
            SwarmMemberSnapshot(
                name: "worker-\(idx)",
                conversationId: "w-\(idx)",
                role: "worker",
                activity: idx <= 3 ? .working : .waiting,
                workKind: idx <= 3 ? .streaming : .idle,
                workLabel: idx <= 3 ? "编辑 File\(idx).swift" : ""
            )
        }
        let snap = SwarmSessionSnapshot(mode: .swarm, coordinatorConversationId: "c-main", members: [coord] + workers)

        var host = ComposerStatusBarPetState(initialX: 200)
        host.activeCompanion = .husky
        var swarmState = ComposerStatusBarPetSwarmState()

        for _ in 0 ..< 100 {
            swarmState.step(
                ComposerStatusBarPetSwarmStepInput(dt: 0.016, barWidth: 760, swarm: snap),
                hostState: &host
            )
        }

        XCTAssertTrue(swarmState.boat.isVisible)
        XCTAssertEqual(swarmState.boat.transitionPhase, .cruising)
        XCTAssertEqual(swarmState.boat.visibility, 1.0, accuracy: 0.001)
        XCTAssertEqual(swarmState.boat.pitch, 0.0, accuracy: 0.0001)
        XCTAssertEqual(swarmState.boat.seats.count, 6)
        XCTAssertEqual(swarmState.boat.seats.first?.memberName, "coordinator")
        XCTAssertTrue(swarmState.boat.seats.first?.isHost == true)
        XCTAssertEqual(swarmState.boat.seats.first?.companion, .husky)
        XCTAssertEqual(swarmState.boat.seatSpacing, 20.5, accuracy: 0.01)

        // Leader 稳居最靠龙头前侧、红鼓在 Leader 与 1 号桨手之间，且与 1 号桨手隔开一个人的空位
        XCTAssertGreaterThan(swarmState.boat.seats[0].localOffsetX, swarmState.boat.drumLocalX)
        XCTAssertGreaterThan(swarmState.boat.drumLocalX, swarmState.boat.seats[1].localOffsetX)
        XCTAssertGreaterThanOrEqual(
            swarmState.boat.seats[0].localOffsetX - swarmState.boat.seats[1].localOffsetX,
            swarmState.boat.seatSpacing * 2.0
        )

        // 零撞衫：6 位船员品种互不相同
        let companions = swarmState.boat.seats.map(\.companion)
        XCTAssertEqual(Set(companions).count, 6)

        // 船宽及中心位置被安全夹紧在状态条范围内
        let halfW = swarmState.boat.hullWidth * 0.5
        XCTAssertGreaterThanOrEqual(swarmState.boat.centerX - halfW, 10.0)
        XCTAssertLessThanOrEqual(swarmState.boat.centerX + halfW, 750.0)
    }

    func testBoatCruiseSpeedSplitGapJumpAndReduceMotionParking() {
        let idleSnap = SwarmSessionSnapshot(
            mode: .swarm,
            coordinatorConversationId: "c0",
            members: [
                SwarmMemberSnapshot(name: "coordinator", conversationId: "c0", role: "coordinator", activity: .waiting),
                SwarmMemberSnapshot(name: "frontend", conversationId: "w1", role: "worker", activity: .waiting)
            ]
        )
        var host = ComposerStatusBarPetState(initialX: 240)
        var idleSwarm = ComposerStatusBarPetSwarmState()
        stepSwarm(&idleSwarm, host: &host, snap: idleSnap, barWidth: 680, steps: (dt: 0.02, count: 75))

        let busySnap = SwarmSessionSnapshot(
            mode: .swarm,
            coordinatorConversationId: "c0",
            members: [
                SwarmMemberSnapshot(
                    name: "coordinator", conversationId: "c0", role: "coordinator",
                    activity: .working, workKind: .thinking, workLabel: "规划分工"
                ),
                SwarmMemberSnapshot(
                    name: "frontend", conversationId: "w1", role: "worker",
                    activity: .working, workKind: .streaming, workLabel: "编辑 View.swift"
                )
            ]
        )
        var busySwarm = ComposerStatusBarPetSwarmState()
        let gap = ComposerStatusBarSplitGap(gapMinXInBar: 310, gapMaxXInBar: 370)
        host.x = 340
        var sawJump = false
        for _ in 0 ..< 90 {
            busySwarm.step(ComposerStatusBarPetSwarmStepInput(dt: 0.02, barWidth: 680, splitGap: gap, swarm: busySnap), hostState: &host)
            if busySwarm.boat.isJumpingGap || busySwarm.boat.jumpY > 1.0 { sawJump = true }
            XCTAssertEqual(busySwarm.boat.pitch, 0.0, accuracy: 0.0001)
        }
        XCTAssertGreaterThan(busySwarm.boat.speed, idleSwarm.boat.speed * 3.0)
        XCTAssertTrue(sawJump)

        var rmSwarm = ComposerStatusBarPetSwarmState()
        rmSwarm.step(
            ComposerStatusBarPetSwarmStepInput(dt: 0.016, barWidth: 680, splitGap: gap, reduceMotion: true, swarm: busySnap),
            hostState: &host
        )
        XCTAssertEqual(rmSwarm.boat.transitionPhase, .cruising)
        XCTAssertEqual(rmSwarm.boat.visibility, 1.0, accuracy: 0.001)
        XCTAssertEqual(rmSwarm.boat.speed, 0)
        XCTAssertEqual(rmSwarm.boat.pitch, 0)
        XCTAssertEqual(rmSwarm.boat.jumpY, 0)
        XCTAssertEqual(rmSwarm.boat.seats.first?.spotlightAlpha ?? 0, 1.0, accuracy: 0.001)
    }

    func testSpotlightConcurrencySweepHandoffAndBlockedShake() {
        let coord = SwarmMemberSnapshot(
            name: "coordinator", conversationId: "c0", role: "coordinator",
            activity: .working, workKind: .thinking, workLabel: "调度子任务"
        )
        let dev = SwarmMemberSnapshot(
            name: "developer", conversationId: "w1", role: "worker",
            activity: .working, workKind: .streaming, workLabel: "编辑 StatusBar.swift"
        )
        let qa = SwarmMemberSnapshot(name: "qa", conversationId: "w2", role: "worker", activity: .waiting)
        let snap1 = SwarmSessionSnapshot(mode: .swarm, coordinatorConversationId: "c0", members: [coord, dev, qa], latestSeq: 10)

        var host = ComposerStatusBarPetState(initialX: 200)
        var swarmState = ComposerStatusBarPetSwarmState()
        stepSwarm(&swarmState, host: &host, snap: snap1, barWidth: 720, steps: (dt: 0.02, count: 65))
        XCTAssertEqual(swarmState.boat.transitionPhase, .cruising)

        XCTAssertGreaterThan(swarmState.boat.seats.first { $0.memberName == "coordinator" }?.spotlightAlpha ?? 0, 0.9)
        XCTAssertGreaterThan(swarmState.boat.seats.first { $0.memberName == "developer" }?.spotlightAlpha ?? 0, 0.9)
        XCTAssertLessThan(swarmState.boat.seats.first { $0.memberName == "qa" }?.spotlightAlpha ?? 1, 0.05)

        let qaBlocked = SwarmMemberSnapshot(
            name: "qa", conversationId: "w2", role: "worker",
            activity: .working, workKind: .blocked, workLabel: "待确认 · 辅助权限"
        )
        let snap2 = SwarmSessionSnapshot(
            mode: .swarm, coordinatorConversationId: "c0", members: [coord, dev, qaBlocked],
            recentInteractions: [
                SwarmInteractionEvent(seq: 11, sender: "developer", targets: ["qa"], kind: .directMessage, summaryText: "交接验收")
            ],
            latestSeq: 11
        )
        swarmState.step(ComposerStatusBarPetSwarmStepInput(dt: 0.016, barWidth: 720, swarm: snap2), hostState: &host)
        XCTAssertEqual(swarmState.boat.activeSweeps.count, 1)
        XCTAssertEqual(swarmState.boat.activeSweeps.first?.targetName, "qa")
        XCTAssertEqual(swarmState.boat.ripples.count, 1)
        XCTAssertGreaterThan(swarmState.boat.shakeTimer, 0.3)

        stepSwarm(&swarmState, host: &host, snap: snap2, barWidth: 720, steps: (dt: 0.016, count: 50))
        XCTAssertTrue(swarmState.boat.activeSweeps.isEmpty)
        let qaSeatAfter = swarmState.boat.seats.first { $0.memberName == "qa" }
        XCTAssertEqual(qaSeatAfter?.workKind, .blocked)
        XCTAssertGreaterThan(qaSeatAfter?.spotlightAlpha ?? 0, 0.9)
    }

    func testDragonBoatCrewParadeTransitionAndDirectionMirroring() {
        let coord = SwarmMemberSnapshot(
            name: "coordinator", conversationId: "c0", role: "coordinator",
            activity: .working, workKind: .thinking, workLabel: "擂鼓集结"
        )
        let workerA = SwarmMemberSnapshot(
            name: "coder", conversationId: "w1", role: "worker",
            activity: .working, workKind: .streaming, workLabel: "编辑 View.swift"
        )
        let workerB = SwarmMemberSnapshot(
            name: "qa", conversationId: "w2", role: "worker",
            activity: .working, workKind: .reading, workLabel: "运行测试"
        )
        let snap = SwarmSessionSnapshot(mode: .swarm, coordinatorConversationId: "c0", members: [coord, workerA, workerB])

        var host = ComposerStatusBarPetState(initialX: 280)
        var swarmState = ComposerStatusBarPetSwarmState()
        swarmState.step(ComposerStatusBarPetSwarmStepInput(dt: 0.02, barWidth: 720, swarm: snap), hostState: &host)
        XCTAssertTrue(swarmState.boat.isVisible)
        XCTAssertEqual(swarmState.boat.transitionPhase, .entering)

        // 推进至入场中后段，验证产生集结鼓波
        var sawDrumWave = false
        for _ in 0 ..< 65 {
            swarmState.step(ComposerStatusBarPetSwarmStepInput(dt: 0.02, barWidth: 720, swarm: snap), hostState: &host)
            if !swarmState.boat.drumWaves.isEmpty { sawDrumWave = true }
        }
        XCTAssertTrue(sawDrumWave)
        XCTAssertEqual(swarmState.boat.transitionPhase, .cruising)

        // 航向向右时 Leader 在最右侧；巡航至右边界调头向左后，Leader 世界坐标镜像到最左侧前端
        XCTAssertGreaterThan(swarmState.boat.seats[0].worldX, swarmState.boat.seats[1].worldX)
        for _ in 0 ..< 550 {
            swarmState.step(ComposerStatusBarPetSwarmStepInput(dt: 0.02, barWidth: 520, swarm: snap), hostState: &host)
            if swarmState.boat.direction < 0 { break }
        }
        XCTAssertLessThan(swarmState.boat.direction, 0)
        XCTAssertLessThan(swarmState.boat.seats[0].worldX, swarmState.boat.seats[1].worldX)

        // 退出组队：经历 .exiting 队友先跳离，最终退回 .hidden 并同步主机落点
        let expectedLandingX = swarmState.boat.seats[0].worldX
        swarmState.step(ComposerStatusBarPetSwarmStepInput(dt: 0.02, barWidth: 520, swarm: nil), hostState: &host)
        XCTAssertTrue(swarmState.boat.isVisible)
        XCTAssertEqual(swarmState.boat.transitionPhase, .exiting)

        for _ in 0 ..< 70 {
            swarmState.step(ComposerStatusBarPetSwarmStepInput(dt: 0.02, barWidth: 520, swarm: nil), hostState: &host)
        }
        XCTAssertFalse(swarmState.boat.isVisible)
        XCTAssertEqual(swarmState.boat.transitionPhase, .hidden)
        XCTAssertEqual(host.x, expectedLandingX, accuracy: 2.0)
    }

    func testReadOnlyProbeLiveActivityAndEnrichmentMapping() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("agypulse-boat-probe-\(UUID().uuidString)", isDirectory: true)
        let convDir = root.appendingPathComponent("conversations", isDirectory: true)
        try FileManager.default.createDirectory(at: convDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let nowSec = 1_750_000_000.0
        let editConvId = "conv-edit-\(UUID().uuidString.prefix(8))"
        let askConvId = "conv-ask-\(UUID().uuidString.prefix(8))"
        let longConvId = "conv-long-\(UUID().uuidString.prefix(8))"
        try seedMockDatabases(convDir: convDir, ids: [editConvId, askConvId, longConvId], nowSec: nowSec)

        let reader = ConversationSQLiteReader(antigravityDir: root, nowProvider: { Date(timeIntervalSince1970: nowSec) })
        XCTAssertEqual(try XCTUnwrap(reader.probeLiveActivity(conversationId: editConvId)).actionKind, .edit)

        let snap = SwarmSessionSnapshot(
            mode: .swarm, coordinatorConversationId: "coord-main",
            members: [
                SwarmMemberSnapshot(name: "coordinator", conversationId: "coord-main", role: "coordinator", activity: .working),
                SwarmMemberSnapshot(name: "frontend", conversationId: editConvId, role: "worker", activity: .working),
                SwarmMemberSnapshot(name: "qa", conversationId: askConvId, role: "worker", activity: .working),
                SwarmMemberSnapshot(name: "docs", conversationId: "missing-db", role: "worker", activity: .working),
                SwarmMemberSnapshot(name: "refactor", conversationId: longConvId, role: "worker", activity: .working)
            ],
            recentInteractions: [
                SwarmInteractionEvent(seq: 1, sender: "coordinator", targets: ["docs"], kind: .directMessage, summaryText: "整理发版说明")
            ],
            latestSeq: 1
        )
        let enriched = SwarmSessionDetector.enrichMemberWorkStatuses(
            in: snap, activeConversationId: "coord-main",
            activeLiveActivity: LiveActivity(state: .thinking, title: "Thinking", elapsedSec: 1.0), summaryStatuses: [:],
            probe: { convId, summary in reader.probeLiveActivity(conversationId: convId, summaryRunStatus: summary) }
        )
        XCTAssertEqual(enriched.members[0].workKind, .thinking)
        XCTAssertEqual(enriched.members[1].workKind, .streaming)
        XCTAssertTrue(enriched.members[1].workLabel.contains("StatusBarView.swif"))
        XCTAssertLessThanOrEqual(enriched.members[1].workLabel.utf16.count, 25)
        XCTAssertEqual(enriched.members[2].workKind, .blocked)
        XCTAssertEqual(enriched.members[3].workLabel, "整理发版说明")
        XCTAssertEqual(enriched.members[4].workKind, .streaming)
        XCTAssertTrue(enriched.members[4].workLabel.hasSuffix("…"))
        XCTAssertLessThanOrEqual(enriched.members[4].workLabel.utf16.count, 25)
    }

    func testDemoDirectorDrivesBoatSpotlightsAndWorkLabels() {
        var director = ComposerStatusBarPetSwarmDemoDirector(initialHostX: 160)
        var sawBoatVisible = false
        var sawWorkLabel = false
        var sawSweep = false

        let steps = Int(ComposerStatusBarPetSwarmDemoDirector.cycleDurationSec / 0.04) + 8
        for _ in 0 ..< steps {
            director.step(dt: 0.04, barWidth: 680, hostCompanion: .husky)
            if director.swarmState.boat.isVisible {
                sawBoatVisible = true
            }
            if director.swarmState.boat.seats.contains(where: { !$0.workLabel.isEmpty }) {
                sawWorkLabel = true
            }
            if !director.swarmState.boat.activeSweeps.isEmpty {
                sawSweep = true
            }
        }
        XCTAssertTrue(sawBoatVisible)
        XCTAssertTrue(sawWorkLabel)
        XCTAssertTrue(sawSweep)
    }
}

private extension SwarmBoatSpotlightTests {
    func stepSwarm(
        _ swarmState: inout ComposerStatusBarPetSwarmState,
        host: inout ComposerStatusBarPetState,
        snap: SwarmSessionSnapshot,
        barWidth: Double,
        steps: (dt: Double, count: Int)
    ) {
        for _ in 0 ..< steps.count {
            swarmState.step(ComposerStatusBarPetSwarmStepInput(dt: steps.dt, barWidth: barWidth, swarm: snap), hostState: &host)
        }
    }

    func seedMockDatabases(
        convDir: URL,
        ids: [String],
        nowSec: Double
    ) throws {
        try createMockStepDatabase(
            at: convDir.appendingPathComponent("\(ids[0]).db"), stepType: 132, status: 1,
            metadata: makeToolMetadata(toolName: "edit_file", rawArgs: "{\"Path\":\"/tmp/StatusBarView.swift\"}", startSec: nowSec - 2.0)
        )
        let longArgs = "{\"Path\":\"/tmp/ComposerStatusBarVeryLongComponentView.swift\"}"
        try createMockStepDatabase(
            at: convDir.appendingPathComponent("\(ids[2]).db"), stepType: 132, status: 1,
            metadata: makeToolMetadata(toolName: "edit_file", rawArgs: longArgs, startSec: nowSec - 1.8)
        )
        try createMockStepDatabase(
            at: convDir.appendingPathComponent("\(ids[1]).db"), stepType: 132, status: 1,
            metadata: makeToolMetadata(
                toolName: "ask_question", rawArgs: "{\"questions\":[{\"question\":\"确认权限\"}]}", startSec: nowSec - 1.5
            )
        )
    }

    func createMockStepDatabase(
        at dbURL: URL,
        stepType: Int,
        status: Int,
        metadata: Data
    ) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        guard let validDb = db else { return }

        let createSQL = """
        CREATE TABLE steps (
            idx INTEGER PRIMARY KEY,
            step_type INTEGER NOT NULL,
            status INTEGER NOT NULL,
            metadata BLOB,
            step_payload BLOB
        );
        """
        XCTAssertEqual(sqlite3_exec(validDb, createSQL, nil, nil, nil), SQLITE_OK)

        let insertSQL = "INSERT INTO steps (idx, step_type, status, metadata, step_payload) VALUES (1, ?, ?, ?, NULL);"
        var stmt: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(validDb, insertSQL, -1, &stmt, nil), SQLITE_OK)
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, sqlite3_int64(stepType))
        sqlite3_bind_int64(stmt, 2, sqlite3_int64(status))
        _ = metadata.withUnsafeBytes { rawBuf in
            sqlite3_bind_blob(stmt, 3, rawBuf.baseAddress, Int32(metadata.count), nil)
        }
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
    }

    func makeToolMetadata(toolName: String, rawArgs: String, startSec: Double) -> Data {
        var toolInner = Data()
        appendLengthDelimited(field: 2, bytes: Data(toolName.utf8), to: &toolInner)
        appendLengthDelimited(field: 3, bytes: Data(rawArgs.utf8), to: &toolInner)

        var tsMsg = Data()
        appendVarint(field: 1, value: UInt64(Int64(startSec)), to: &tsMsg)

        var meta = Data()
        appendLengthDelimited(field: 1, bytes: tsMsg, to: &meta)
        appendLengthDelimited(field: 4, bytes: toolInner, to: &meta)
        return meta
    }

    func appendVarint(field: UInt64, value: UInt64, to data: inout Data) {
        appendRawVarint((field << 3) | 0, to: &data)
        appendRawVarint(value, to: &data)
    }

    func appendLengthDelimited(field: UInt64, bytes: Data, to data: inout Data) {
        appendRawVarint((field << 3) | 2, to: &data)
        appendRawVarint(UInt64(bytes.count), to: &data)
        data.append(bytes)
    }

    func appendRawVarint(_ value: UInt64, to data: inout Data) {
        var v = value
        while v >= 0x80 {
            data.append(UInt8((v & 0x7F) | 0x80))
            v >>= 7
        }
        data.append(UInt8(v))
    }
}
