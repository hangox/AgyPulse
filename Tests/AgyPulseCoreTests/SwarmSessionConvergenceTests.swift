import Foundation
import XCTest
@testable import AgyPulseCore

/// 非队友会话收敛、历史 Swarm 超时隐退与切换会话即时清零单元测试
final class SwarmSessionConvergenceTests: XCTestCase {
    func testSingleSubagentAndIdleNotFullyIdleDoNotTriggerTrain() {
        let mainId = "solo-main"
        let ghostStatuses: [String: ConversationSummaryRunStatus] = [
            mainId: ConversationSummaryRunStatus(
                status: "CASCADE_RUN_STATUS_IDLE", notFullyIdle: false, killed: false, stepCount: 3, lastModifiedSec: 100
            ),
            "ghost-sub": ConversationSummaryRunStatus(
                status: "CASCADE_RUN_STATUS_IDLE", notFullyIdle: true, killed: false, stepCount: 2,
                lastModifiedSec: 110, parentConversationId: mainId, agentName: "browser", nestingDepth: 1
            )
        ]
        let detector = SwarmSessionDetector()
        let fakeRoot = URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)")
        XCTAssertNil(detector.detect(antigravityDir: fakeRoot, conversationId: mainId, summaryStatuses: ghostStatuses))

        let singleSub = SwarmSessionSnapshot(
            mode: .subagents, coordinatorConversationId: mainId,
            members: [
                SwarmMemberSnapshot(name: "coordinator", conversationId: mainId, role: "coordinator", activity: .waiting),
                SwarmMemberSnapshot(name: "browser", conversationId: "s1", role: "worker", activity: .working)
            ]
        )
        var host = ComposerStatusBarPetState(initialX: 200)
        var swarm = ComposerStatusBarPetSwarmState()
        swarm.step(ComposerStatusBarPetSwarmStepInput(dt: 0.016, barWidth: 720, swarm: singleSub), hostState: &host)
        XCTAssertFalse(swarm.boat.isVisible)
        XCTAssertTrue(swarm.guests.isEmpty)

        let dualSub = SwarmSessionSnapshot(
            mode: .subagents, coordinatorConversationId: mainId,
            members: singleSub.members + [
                SwarmMemberSnapshot(name: "research", conversationId: "s2", role: "worker", activity: .working)
            ]
        )
        swarm.step(ComposerStatusBarPetSwarmStepInput(dt: 0.016, barWidth: 720, swarm: dualSub), hostState: &host)
        XCTAssertTrue(swarm.boat.isVisible)
    }

    func testStaleIdleNativeSwarmExpiresAndNilClearsTrain() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("agypulse-stale-swarm-\(UUID().uuidString)", isDirectory: true)
        let swarmDir = root.appendingPathComponent("brain/coord-idle/.system_generated/swarm", isDirectory: true)
        try FileManager.default.createDirectory(at: swarmDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let membersURL = swarmDir.appendingPathComponent("members.json")
        let payload: [String: Any] = [
            "title": "Old Swarm",
            "members": [
                "coordinator": ["conversation_id": "coord-idle", "role": "coordinator", "wake_mode": "waiting"],
                "worker-a": ["conversation_id": "wa-idle", "role": "worker", "wake_mode": "waiting"]
            ]
        ]
        try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]).write(to: membersURL)

        let recentDetector = SwarmSessionDetector()
        XCTAssertNotNil(recentDetector.detect(antigravityDir: root, conversationId: "coord-idle", summaryStatuses: [:]))

        let expiredDate = Date().addingTimeInterval(SwarmSessionDetector.idleSwarmGracePeriodSec + 120.0)
        let expiredDetector = SwarmSessionDetector(nowProvider: { expiredDate })
        XCTAssertNil(expiredDetector.detect(antigravityDir: root, conversationId: "coord-idle", summaryStatuses: [:]))

        let activeSnap = try XCTUnwrap(
            recentDetector.detect(antigravityDir: root, conversationId: "coord-idle", summaryStatuses: [:])
        )
        var host = ComposerStatusBarPetState(initialX: 200)
        var swarm = ComposerStatusBarPetSwarmState()
        for _ in 0 ..< 20 {
            swarm.step(ComposerStatusBarPetSwarmStepInput(dt: 0.02, barWidth: 700, swarm: activeSnap), hostState: &host)
        }
        XCTAssertTrue(swarm.boat.isVisible)

        swarm.step(ComposerStatusBarPetSwarmStepInput(dt: 0.016, barWidth: 700, reduceMotion: true, swarm: nil), hostState: &host)
        XCTAssertFalse(swarm.boat.isVisible)
    }
}
