import Foundation
import XCTest
@testable import AgyPulseCore

/// 验证龙舟转场仅在同一会话内「单人稳定 → 开启 Swarm」或「同会话解散」时播放，切换会话直接就位
final class SwarmBoatSessionTransitionTests: XCTestCase {
    func testColdStartInSwarmEntersCruisingWithoutTransitionAnimation() {
        let snap = makeSwarm(coordId: "conv-b", workerNames: ["coder", "qa"])
        var host = ComposerStatusBarPetState(initialX: 240)
        var swarmState = ComposerStatusBarPetSwarmState()

        swarmState.step(
            ComposerStatusBarPetSwarmStepInput(dt: 0.02, barWidth: 720, swarm: snap, activeConversationId: "conv-b"),
            hostState: &host
        )
        XCTAssertTrue(swarmState.boat.isVisible)
        XCTAssertEqual(swarmState.boat.transitionPhase, .cruising)
        XCTAssertEqual(swarmState.boat.visibility, 1.0, accuracy: 0.001)
    }

    func testSoloStableThenEnableSwarmInSameSessionPlaysEnteringAnimation() {
        var host = ComposerStatusBarPetState(initialX: 260)
        var swarmState = ComposerStatusBarPetSwarmState()

        // 同一会话 conv-a 单人持续聊天 0.6s（超过 0.45s 门槛）
        for _ in 0 ..< 30 {
            swarmState.observeSoloSession(conversationId: "conv-a", dt: 0.02)
        }
        let snap = makeSwarm(coordId: "conv-a", workerNames: ["coder", "qa"])
        swarmState.step(
            ComposerStatusBarPetSwarmStepInput(dt: 0.02, barWidth: 720, swarm: snap, activeConversationId: "conv-a"),
            hostState: &host
        )
        XCTAssertTrue(swarmState.boat.isVisible)
        XCTAssertEqual(swarmState.boat.transitionPhase, .entering)
    }

    func testSwitchFromSoloSessionAToSwarmSessionBSkipsEnteringAnimation() {
        var host = ComposerStatusBarPetState(initialX: 260)
        var swarmState = ComposerStatusBarPetSwarmState()

        // 在会话 A 单人聊天稳定后，直接切换到已组队的会话 B
        for _ in 0 ..< 40 {
            swarmState.observeSoloSession(conversationId: "conv-a", dt: 0.02)
        }
        let snapB = makeSwarm(coordId: "conv-b", workerNames: ["coder", "qa"])
        swarmState.step(
            ComposerStatusBarPetSwarmStepInput(dt: 0.02, barWidth: 720, swarm: snapB, activeConversationId: "conv-b"),
            hostState: &host
        )
        XCTAssertTrue(swarmState.boat.isVisible)
        XCTAssertEqual(swarmState.boat.transitionPhase, .cruising)
        XCTAssertEqual(swarmState.boat.visibility, 1.0, accuracy: 0.001)
    }

    func testSwitchToSwarmSessionBWithBriefNilDebounceSkipsEnteringAnimation() {
        var host = ComposerStatusBarPetState(initialX: 260)
        var swarmState = ComposerStatusBarPetSwarmState()

        // 切换到会话 B，前 0.1s 探测快照尚未抵达（swarm == nil），之后收到 conv-b 的 Swarm 快照
        for _ in 0 ..< 5 {
            swarmState.observeSoloSession(conversationId: "conv-b", dt: 0.02)
        }
        let snapB = makeSwarm(coordId: "conv-b", workerNames: ["coder", "qa"])
        swarmState.step(
            ComposerStatusBarPetSwarmStepInput(dt: 0.02, barWidth: 720, swarm: snapB, activeConversationId: "conv-b"),
            hostState: &host
        )
        XCTAssertEqual(swarmState.boat.transitionPhase, .cruising)
    }

    func testSwitchFromSwarmSessionBToSoloSessionAResetsSilentlyWithoutExiting() {
        var host = ComposerStatusBarPetState(initialX: 260)
        var swarmState = ComposerStatusBarPetSwarmState()
        let snapB = makeSwarm(coordId: "conv-b", workerNames: ["coder", "qa"])
        swarmState.step(
            ComposerStatusBarPetSwarmStepInput(dt: 0.02, barWidth: 720, swarm: snapB, activeConversationId: "conv-b"),
            hostState: &host
        )
        XCTAssertEqual(swarmState.boat.transitionPhase, .cruising)

        // 切换到普通单人会话 A（swarm == nil 且 activeConversationId == "conv-a"）
        swarmState.step(
            ComposerStatusBarPetSwarmStepInput(dt: 0.02, barWidth: 720, swarm: nil, activeConversationId: "conv-a"),
            hostState: &host
        )
        XCTAssertFalse(swarmState.boat.isVisible)
        XCTAssertEqual(swarmState.boat.transitionPhase, .hidden)
    }

    func testSameSwarmSessionBEndsStillPlaysExitingAnimationThenResets() {
        var host = ComposerStatusBarPetState(initialX: 260)
        var swarmState = ComposerStatusBarPetSwarmState()
        let snapB = makeSwarm(coordId: "conv-b", workerNames: ["coder", "qa"])
        swarmState.step(
            ComposerStatusBarPetSwarmStepInput(dt: 0.02, barWidth: 720, swarm: snapB, activeConversationId: "conv-b"),
            hostState: &host
        )
        XCTAssertEqual(swarmState.boat.transitionPhase, .cruising)

        // 仍停留在 conv-b 内，只是 Swarm 结束变为 nil
        swarmState.step(
            ComposerStatusBarPetSwarmStepInput(dt: 0.02, barWidth: 720, swarm: nil, activeConversationId: "conv-b"),
            hostState: &host
        )
        XCTAssertTrue(swarmState.boat.isVisible)
        XCTAssertEqual(swarmState.boat.transitionPhase, .exiting)

        for _ in 0 ..< 70 {
            swarmState.step(
                ComposerStatusBarPetSwarmStepInput(dt: 0.02, barWidth: 720, swarm: nil, activeConversationId: "conv-b"),
                hostState: &host
            )
        }
        XCTAssertFalse(swarmState.boat.isVisible)
        XCTAssertEqual(swarmState.boat.transitionPhase, .hidden)
    }

    func testSwitchBetweenSwarmBAndSwarmCStaysCruisingWithoutReentering() {
        var host = ComposerStatusBarPetState(initialX: 260)
        var swarmState = ComposerStatusBarPetSwarmState()
        let snapB = makeSwarm(coordId: "conv-b", workerNames: ["coder"])
        swarmState.step(
            ComposerStatusBarPetSwarmStepInput(dt: 0.02, barWidth: 720, swarm: snapB, activeConversationId: "conv-b"),
            hostState: &host
        )
        swarmState.boat.drumWaves.append(SwarmDrumWave(elapsed: 0, duration: 99.0))
        swarmState.boat.activeSweeps.append(
            SwarmSpotlightSweep(senderName: "coordinator", targetName: "coder", fromOffsetX: 20, toOffsetX: -20, workKind: .streaming)
        )
        XCTAssertEqual(swarmState.boat.transitionPhase, .cruising)

        let snapC = makeSwarm(coordId: "conv-c", workerNames: ["qa", "reviewer", "ui"])
        swarmState.step(
            ComposerStatusBarPetSwarmStepInput(dt: 0.02, barWidth: 720, swarm: snapC, activeConversationId: "conv-c"),
            hostState: &host
        )
        XCTAssertEqual(swarmState.boat.transitionPhase, .cruising)
        XCTAssertFalse(swarmState.boat.drumWaves.contains { $0.duration > 10.0 })
        XCTAssertTrue(swarmState.boat.activeSweeps.isEmpty)
        XCTAssertEqual(swarmState.boat.seats.count, 4)
        XCTAssertEqual(swarmState.activeBoatCoordinatorId, "conv-c")
    }

    func testWorkerSubSessionReturningToDisbandedCoordinatorPlaysExitAndLandsHost() {
        var host = ComposerStatusBarPetState(initialX: 260)
        var swarmState = ComposerStatusBarPetSwarmState()
        let snap = makeSwarm(coordId: "conv-b", workerNames: ["coder", "qa"])
        swarmState.step(
            ComposerStatusBarPetSwarmStepInput(dt: 0.02, barWidth: 720, swarm: snap, activeConversationId: "conv-b-w0"),
            hostState: &host
        )
        XCTAssertTrue(swarmState.boat.isVisible)
        XCTAssertTrue(swarmState.belongsToActiveBoat(conversationId: "conv-b"))
        XCTAssertTrue(swarmState.belongsToActiveBoat(conversationId: "conv-b-w0"))
        XCTAssertFalse(swarmState.belongsToActiveBoat(conversationId: "other-solo"))

        // 从 worker 子会话切回 coordinator，且此时队伍已解散（swarm == nil）
        swarmState.step(
            ComposerStatusBarPetSwarmStepInput(dt: 0.02, barWidth: 720, swarm: nil, activeConversationId: "conv-b"),
            hostState: &host
        )
        XCTAssertTrue(swarmState.boat.isVisible)
        XCTAssertEqual(swarmState.boat.transitionPhase, .exiting)

        for _ in 0 ..< 70 {
            swarmState.step(
                ComposerStatusBarPetSwarmStepInput(dt: 0.02, barWidth: 720, swarm: nil, activeConversationId: "conv-b"),
                hostState: &host
            )
        }
        XCTAssertFalse(swarmState.boat.isVisible)
        XCTAssertEqual(swarmState.boat.transitionPhase, .hidden)
        XCTAssertEqual(host.pose, .sit)
        XCTAssertEqual(host.speedCurrent, 0)
        XCTAssertFalse(host.landingDust.isEmpty)
    }

    func testForcedRequestBoatExitPlaysThroughEvenForDifferentSessionAndRespectsReduceMotion() {
        var host = ComposerStatusBarPetState(initialX: 260)
        var swarmState = ComposerStatusBarPetSwarmState()
        let snap = makeSwarm(coordId: "conv-b", workerNames: ["coder", "qa"])
        swarmState.step(
            ComposerStatusBarPetSwarmStepInput(dt: 0.02, barWidth: 720, swarm: snap, activeConversationId: "conv-b"),
            hostState: &host
        )
        XCTAssertEqual(swarmState.boat.transitionPhase, .cruising)

        swarmState.requestBoatExit(reduceMotion: false, barWidth: 720, hostState: &host)
        XCTAssertTrue(swarmState.boat.isVisible)
        XCTAssertTrue(swarmState.boat.isForcedExit)
        XCTAssertEqual(swarmState.boat.transitionPhase, .exiting)

        // 强制退场期间即使 activeConversationId 处于空或跨会话，也应播完退场再归位
        for _ in 0 ..< 70 {
            swarmState.step(
                ComposerStatusBarPetSwarmStepInput(dt: 0.02, barWidth: 720, swarm: nil, activeConversationId: "conv-other"),
                hostState: &host
            )
        }
        XCTAssertFalse(swarmState.boat.isVisible)
        XCTAssertFalse(swarmState.boat.isForcedExit)
        XCTAssertEqual(host.pose, .sit)

        // reduceMotion == true 时立即同步落点并隐藏
        swarmState.step(
            ComposerStatusBarPetSwarmStepInput(dt: 0.02, barWidth: 720, swarm: snap, activeConversationId: "conv-b"),
            hostState: &host
        )
        XCTAssertTrue(swarmState.boat.isVisible)
        swarmState.requestBoatExit(reduceMotion: true, barWidth: 720, hostState: &host)
        XCTAssertFalse(swarmState.boat.isVisible)
        XCTAssertEqual(swarmState.boat.transitionPhase, .hidden)
    }

    func testSubagentsDroppingBelowTwoPlaysExitAnimation() {
        let mainId = "sub-main"
        let twoSubs = SwarmSessionSnapshot(
            mode: .subagents, coordinatorConversationId: mainId,
            members: [
                SwarmMemberSnapshot(name: "coordinator", conversationId: mainId, role: "coordinator", activity: .working),
                SwarmMemberSnapshot(name: "research", conversationId: "s1", role: "worker", activity: .working),
                SwarmMemberSnapshot(name: "reviewer", conversationId: "s2", role: "worker", activity: .working)
            ]
        )
        let oneSub = SwarmSessionSnapshot(
            mode: .subagents, coordinatorConversationId: mainId, members: Array(twoSubs.members.prefix(2))
        )
        var host = ComposerStatusBarPetState(initialX: 240)
        var swarmState = ComposerStatusBarPetSwarmState()
        let twoInput = ComposerStatusBarPetSwarmStepInput(
            dt: 0.02, barWidth: 720, swarm: twoSubs, activeConversationId: mainId
        )
        swarmState.step(twoInput, hostState: &host)
        XCTAssertTrue(swarmState.boat.isVisible)

        let oneInput = ComposerStatusBarPetSwarmStepInput(
            dt: 0.02, barWidth: 720, swarm: oneSub, activeConversationId: mainId
        )
        swarmState.step(oneInput, hostState: &host)
        XCTAssertEqual(swarmState.boat.transitionPhase, .exiting)
        for _ in 0 ..< 70 {
            swarmState.step(oneInput, hostState: &host)
        }
        XCTAssertFalse(swarmState.boat.isVisible)
        XCTAssertEqual(swarmState.boat.transitionPhase, .hidden)
    }

    private func makeSwarm(coordId: String, workerNames: [String]) -> SwarmSessionSnapshot {
        let coord = SwarmMemberSnapshot(
            name: "coordinator", conversationId: coordId, role: "coordinator",
            activity: .working, workKind: .thinking, workLabel: "协同调度"
        )
        let workers = workerNames.enumerated().map { idx, name in
            SwarmMemberSnapshot(
                name: name, conversationId: "\(coordId)-w\(idx)", role: "worker",
                activity: .working, workKind: .streaming, workLabel: "处理中"
            )
        }
        return SwarmSessionSnapshot(
            mode: .swarm, coordinatorConversationId: coordId, members: [coord] + workers
        )
    }
}

final class SwarmBoatDemoCycleTests: XCTestCase {
    func testDemoDirectorCoversEnteringCruisingExitingHiddenAndReEnteringLoop() {
        var director = ComposerStatusBarPetSwarmDemoDirector(initialHostX: 160)
        var (sawEntering, sawCruising, sawExiting, sawHidden, sawReEntering) = (false, false, false, false, false)
        let totalSteps = Int((ComposerStatusBarPetSwarmDemoDirector.cycleDurationSec + 1.0) / 0.02)
        for stepIdx in 0 ..< totalSteps {
            director.step(dt: 0.02, barWidth: 680, hostCompanion: .husky)
            switch director.swarmState.boat.transitionPhase {
            case .entering where !sawExiting: sawEntering = true
            case .cruising where !sawExiting: sawCruising = true
            case .exiting where !sawExiting: sawExiting = true
            case .hidden where sawExiting: sawHidden = true
            case .entering where sawHidden && stepIdx > 800: sawReEntering = true
            default: break
            }
        }
        XCTAssertTrue(sawEntering && sawCruising && sawExiting && sawHidden && sawReEntering)
    }
}
