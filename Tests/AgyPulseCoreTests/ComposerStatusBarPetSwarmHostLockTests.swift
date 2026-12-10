import Foundation
import XCTest
@testable import AgyPulseCore

/// 状态栏 Swarm 主会话动物固定绑定（如鸡哥永远代表主会话 coordinator）单元测试
final class ComposerStatusBarPetSwarmHostLockTests: XCTestCase {
    func testSelectedCompanionStaysLockedToCoordinatorWhenViewingRunningWorker() {
        let coord = SwarmMemberSnapshot(name: "coordinator", conversationId: "main-conv", role: "coordinator", activity: .waiting)
        let dev = SwarmMemberSnapshot(name: "dev", conversationId: "worker-dev", role: "worker", activity: .working)
        let qa = SwarmMemberSnapshot(name: "qa", conversationId: "worker-qa", role: "worker", activity: .working)
        let snap = SwarmSessionSnapshot(mode: .swarm, coordinatorConversationId: "main-conv", members: [coord, dev, qa])

        // 正在查看子会话 worker-dev（正在 streaming @ 72 tps），但主会话 coordinator 实际在 waiting
        let hostDriver = ComposerStatusBarPetSwarmState.resolveHostDriver(
            swarm: snap,
            activeConversationId: "worker-dev",
            activeActivity: .streaming,
            activeStreamTps: 72.0,
            clockSec: 1.0
        )
        XCTAssertFalse(hostDriver.isViewingCoordinator)
        XCTAssertEqual(hostDriver.conversationId, "main-conv")
        XCTAssertEqual(hostDriver.activityState, .idle)
        XCTAssertEqual(hostDriver.streamTps, 0)
        XCTAssertEqual(hostDriver.focusedMemberName, "dev")

        var host = ComposerStatusBarPetState(initialX: 160)
        host.activeCompanion = .basketballChick
        var swarmState = ComposerStatusBarPetSwarmState()

        let hostStepIn = ComposerStatusBarPetStepInput(
            dt: 0.016, barWidth: 680, activityState: hostDriver.activityState, streamTps: hostDriver.streamTps,
            conversationId: hostDriver.conversationId, celebrationStyle: .off, companion: .basketballChick
        )
        host.step(hostStepIn)
        let swarmIn = ComposerStatusBarPetSwarmStepInput(
            dt: 0.016, barWidth: 680, swarm: snap,
            activeConversationId: "worker-dev", activeConversationActivity: .streaming, activeConversationStreamTps: 72.0
        )
        swarmState.step(swarmIn, hostState: &host)
        XCTAssertEqual(host.activeCompanion, .basketballChick)
        // 主会话 coordinator 为 waiting 时，鸡哥在首帧切入 Swarm 即刻进入 sleep（绝不被 streaming 中的 worker 劫持成 run）
        XCTAssertEqual(host.pose, .sleep)
        XCTAssertTrue(swarmState.guests.allSatisfy { $0.companion != .basketballChick })
        XCTAssertEqual(swarmState.focusedMemberName, "dev")
        XCTAssertGreaterThan(swarmState.hostNameTagTimer, 2.0)

        for _ in 0 ..< 25 {
            host.step(hostStepIn)
            swarmState.step(swarmIn, hostState: &host)
        }
        let devGuest = swarmState.guests.first(where: { $0.memberName == "dev" })
        XCTAssertEqual(devGuest?.conversationId, "worker-dev")
        XCTAssertEqual(devGuest?.state.pose, .run)
        XCTAssertEqual(host.pose, .sleep)
        XCTAssertGreaterThan(devGuest?.nameTagTimer ?? 0, 1.5)
    }

    func testCoordinatorNotPollutedByNotFullyIdleAndSubagentResolvesRoot() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("agypulse-swarm-isolation-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let coordId = "coord-idle-parent"
        let workerId = "worker-running-child"
        let swarmDir = root.appendingPathComponent("brain/\(coordId)/.system_generated/swarm")
        try FileManager.default.createDirectory(at: swarmDir, withIntermediateDirectories: true)
        let membersJSON: [String: Any] = [
            "title": "Main Session Isolation",
            "members": [
                "coordinator": ["conversation_id": coordId, "role": "coordinator", "wake_mode": "mentions"],
                "dev": ["conversation_id": workerId, "role": "worker", "wake_mode": "mentions"]
            ]
        ]
        try JSONSerialization.data(withJSONObject: membersJSON, options: [.sortedKeys])
            .write(to: swarmDir.appendingPathComponent("members.json"))

        var summaries: [String: ConversationSummaryRunStatus] = [
            coordId: ConversationSummaryRunStatus(
                status: "CASCADE_RUN_STATUS_IDLE", notFullyIdle: true, killed: false, stepCount: 10, lastModifiedSec: 300
            ),
            workerId: ConversationSummaryRunStatus(
                status: "CASCADE_RUN_STATUS_IDLE", notFullyIdle: true, killed: false, stepCount: 4,
                lastModifiedSec: 310, parentConversationId: coordId, agentName: "dev", nestingDepth: 1
            )
        ]

        let detector = SwarmSessionDetector()
        let swarmSnap = try XCTUnwrap(
            detector.detect(antigravityDir: root, conversationId: coordId, summaryStatuses: summaries)
        )
        XCTAssertEqual(swarmSnap.members.first(where: { $0.role == "coordinator" })?.activity, .waiting)
        XCTAssertEqual(swarmSnap.members.first(where: { $0.name == "dev" })?.activity, .working)

        summaries[coordId] = ConversationSummaryRunStatus(
            status: "CASCADE_RUN_STATUS_RUNNING", notFullyIdle: true, killed: false, stepCount: 11, lastModifiedSec: 320
        )
        let runningSnap = try XCTUnwrap(
            detector.detect(antigravityDir: root, conversationId: coordId, summaryStatuses: summaries)
        )
        XCTAssertEqual(runningSnap.members.first(where: { $0.role == "coordinator" })?.activity, .working)
    }

    func testSubagentDetectionResolvesRootCoordinatorWhenViewingChild() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("agypulse-subagent-root-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let rootMainId = "root-main-conv"
        let subViewingId = "sub-viewing-conv"
        let subSiblingId = "sub-sibling-conv"
        let summaries: [String: ConversationSummaryRunStatus] = [
            rootMainId: ConversationSummaryRunStatus(
                status: "CASCADE_RUN_STATUS_IDLE", notFullyIdle: true, killed: false, stepCount: 8, lastModifiedSec: 400
            ),
            subViewingId: ConversationSummaryRunStatus(
                status: "CASCADE_RUN_STATUS_RUNNING", notFullyIdle: true, killed: false, stepCount: 2,
                lastModifiedSec: 410, parentConversationId: rootMainId, agentName: "research", nestingDepth: 1
            ),
            subSiblingId: ConversationSummaryRunStatus(
                status: "CASCADE_RUN_STATUS_RUNNING", notFullyIdle: true, killed: false, stepCount: 3,
                lastModifiedSec: 415, parentConversationId: rootMainId, agentName: "qa", nestingDepth: 1
            )
        ]
        let detector = SwarmSessionDetector()
        let snap = try XCTUnwrap(
            detector.detect(antigravityDir: root, conversationId: subViewingId, summaryStatuses: summaries)
        )
        XCTAssertEqual(snap.mode, .subagents)
        XCTAssertEqual(snap.coordinatorConversationId, rootMainId)
        XCTAssertEqual(snap.members.first(where: { $0.role == "coordinator" })?.activity, .waiting)
        let workerIds = Set(snap.members.filter { $0.role == "worker" }.map(\.conversationId))
        XCTAssertEqual(workerIds, [subViewingId, subSiblingId])
    }

    func testFocusedWorkerSurvivesOverflowAndGuestsAvoidReassignedHostCompanion() {
        let coord = SwarmMemberSnapshot(name: "coordinator", conversationId: "main-conv", role: "coordinator", activity: .working)
        let workers = [
            SwarmMemberSnapshot(name: "w1", conversationId: "cw-1", role: "worker", activity: .working),
            SwarmMemberSnapshot(name: "w2", conversationId: "cw-2", role: "worker", activity: .working),
            SwarmMemberSnapshot(name: "w3", conversationId: "cw-3", role: "worker", activity: .working),
            SwarmMemberSnapshot(name: "w4", conversationId: "cw-4", role: "worker", activity: .working),
            SwarmMemberSnapshot(name: "w-focus", conversationId: "cw-focus", role: "worker", activity: .waiting)
        ]
        let snap = SwarmSessionSnapshot(mode: .swarm, coordinatorConversationId: "main-conv", members: [coord] + workers)

        // 窄条 520pt 最多 3 只客宠，但当前聚焦在末尾 waiting 的 cw-focus，不能被折叠进 +N
        var host = ComposerStatusBarPetState(initialX: 160)
        host.activeCompanion = .husky
        var swarmState = ComposerStatusBarPetSwarmState()
        swarmState.step(
            ComposerStatusBarPetSwarmStepInput(
                dt: 0.016, barWidth: 520, swarm: snap,
                activeConversationId: "cw-focus", activeConversationActivity: .idle, activeConversationStreamTps: 0
            ),
            hostState: &host
        )

        XCTAssertEqual(swarmState.guests.count, 3)
        XCTAssertEqual(swarmState.overflowCount, 2)
        XCTAssertTrue(swarmState.guests.contains(where: { $0.memberName == "w-focus" }))

        // 运行中用户把主宠切换到某个客宠正在使用的动物，该客宠应立即让位切换为其他动物
        guard let takenByGuest = swarmState.guests.first?.companion else {
            return XCTFail("应该存在活跃客宠")
        }
        host.activeCompanion = takenByGuest
        swarmState.step(
            ComposerStatusBarPetSwarmStepInput(
                dt: 0.016, barWidth: 520, swarm: snap,
                activeConversationId: "cw-focus", activeConversationActivity: .idle, activeConversationStreamTps: 0
            ),
            hostState: &host
        )
        XCTAssertTrue(swarmState.guests.allSatisfy { $0.companion != takenByGuest })
    }

    func testHostDriverTracksActiveConversationWhenSwarmDisabled() {
        let hostDriver = ComposerStatusBarPetSwarmState.resolveHostDriver(
            swarm: nil,
            activeConversationId: "worker-dev",
            activeActivity: .streaming,
            activeStreamTps: 68.5,
            clockSec: 2.0
        )
        XCTAssertTrue(hostDriver.isViewingCoordinator)
        XCTAssertEqual(hostDriver.conversationId, "worker-dev")
        XCTAssertEqual(hostDriver.activityState, .streaming)
        XCTAssertEqual(hostDriver.streamTps, 68.5, accuracy: 0.001)
        XCTAssertNil(hostDriver.focusedMemberName)
    }
}
