import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// 屋顶多宠编队与传信互动物理引擎及演示编剧器单元测试
final class ComposerStatusBarPetSwarmTests: XCTestCase {
    func testCapacityLimitsAndWorkingPriorityOverflow() {
        XCTAssertEqual(ComposerStatusBarPetSwarmState.maxVisibleMembers(barWidth: 520, hostCompanion: .husky), 4)
        XCTAssertEqual(ComposerStatusBarPetSwarmState.maxVisibleMembers(barWidth: 680, hostCompanion: .husky), 6)
        XCTAssertEqual(ComposerStatusBarPetSwarmState.maxVisibleMembers(barWidth: 820, hostCompanion: .westernSantaSleigh), 3)
        XCTAssertEqual(ComposerStatusBarPetSwarmState.maxVisibleMembers(barWidth: 820, hostCompanion: .aobaiSleigh), 3)

        let workers = [
            SwarmMemberSnapshot(name: "wait-1", conversationId: "w1", role: "worker", activity: .waiting),
            SwarmMemberSnapshot(name: "work-1", conversationId: "w2", role: "worker", activity: .working),
            SwarmMemberSnapshot(name: "wait-2", conversationId: "w3", role: "worker", activity: .waiting),
            SwarmMemberSnapshot(name: "work-2", conversationId: "w4", role: "worker", activity: .working),
            SwarmMemberSnapshot(name: "work-3", conversationId: "w5", role: "worker", activity: .working)
        ]
        let coord = SwarmMemberSnapshot(name: "coordinator", conversationId: "c0", role: "coordinator", activity: .working)
        let snap = SwarmSessionSnapshot(mode: .swarm, coordinatorConversationId: "c0", members: [coord] + workers)

        var host = ComposerStatusBarPetState(initialX: 160)
        host.activeCompanion = .husky
        var swarmState = ComposerStatusBarPetSwarmState()
        swarmState.step(ComposerStatusBarPetSwarmStepInput(dt: 0.016, barWidth: 520, swarm: snap), hostState: &host)

        // 窄条 4 只（1 主 + 3 客），优先留下 3 个 working
        XCTAssertEqual(swarmState.guests.count, 3)
        XCTAssertEqual(swarmState.overflowCount, 2)
        XCTAssertEqual(Set(swarmState.guests.map(\.memberName)), ["work-1", "work-2", "work-3"])
    }

    func testStableCompanionAvoidsHostAndSleighsAndSpeedInRange() {
        for name in ["dev", "qa", "designer", "reviewer", "ops", "alpha", "beta"] {
            for host in ComposerStatusBarPetCompanion.enabledCases where !host.isSleigh {
                let assigned = ComposerStatusBarPetSwarmState.stableCompanion(for: name, avoiding: host)
                XCTAssertFalse(assigned.isSleigh)
                XCTAssertNotEqual(assigned, host)
                XCTAssertEqual(assigned, ComposerStatusBarPetSwarmState.stableCompanion(for: name, avoiding: host))
            }
            let speed = ComposerStatusBarPetSwarmState.stableSpeedFactor(for: name)
            XCTAssertGreaterThanOrEqual(speed, 0.88)
            XCTAssertLessThanOrEqual(speed, 1.12)
        }
    }

    func testSpawnDropSplitGapAvoidanceAndKillFadeOut() {
        let gap = ComposerStatusBarSplitGap(
            gapMinXInBar: 200,
            gapMaxXInBar: 300
        )
        let coord = SwarmMemberSnapshot(name: "coordinator", conversationId: "c0", role: "coordinator", activity: .working)
        let dev = SwarmMemberSnapshot(name: "dev", conversationId: "d1", role: "worker", activity: .working)
        let snap = SwarmSessionSnapshot(mode: .swarm, coordinatorConversationId: "c0", members: [coord, dev])

        var host = ComposerStatusBarPetState(initialX: 100)
        var swarmState = ComposerStatusBarPetSwarmState()
        swarmState.step(
            ComposerStatusBarPetSwarmStepInput(dt: 0.016, barWidth: 520, splitGap: gap, swarm: snap),
            hostState: &host
        )

        XCTAssertEqual(swarmState.guests.count, 1)
        let guest = swarmState.guests[0]
        XCTAssertLessThan(guest.spawnDropOffsetY, -20.0)
        XCTAssertLessThan(guest.emergeProgress, 0.2)
        XCTAssertEqual(guest.state.speedCurrent, 0)
        XCTAssertGreaterThan(guest.nameTagTimer, 2.0)
        XCTAssertTrue(guest.state.x < 190 || guest.state.x > 310)

        // 步进 25 帧（0.40s）至完全钻出并稳站屋顶
        for _ in 0 ..< 25 {
            swarmState.step(
                ComposerStatusBarPetSwarmStepInput(dt: 0.016, barWidth: 520, splitGap: gap, swarm: snap),
                hostState: &host
            )
        }
        XCTAssertEqual(swarmState.guests[0].emergeProgress, 1.0, accuracy: 0.001)
        XCTAssertEqual(swarmState.guests[0].spawnDropOffsetY, 0, accuracy: 0.001)

        // 成员被 kill 后向屋顶底下沉入消失，最终移除
        let killedSnap = SwarmSessionSnapshot(mode: .swarm, coordinatorConversationId: "c0", members: [coord])
        swarmState.step(
            ComposerStatusBarPetSwarmStepInput(dt: 0.016, barWidth: 520, splitGap: gap, swarm: killedSnap),
            hostState: &host
        )
        XCTAssertTrue(swarmState.guests.first?.isExiting == true)
        for _ in 0 ..< 10 {
            swarmState.step(
                ComposerStatusBarPetSwarmStepInput(dt: 0.016, barWidth: 520, splitGap: gap, swarm: killedSnap),
                hostState: &host
            )
        }
        XCTAssertLessThan(swarmState.guests.first?.spawnDropOffsetY ?? 0, -5.0)
        for _ in 0 ..< 20 {
            swarmState.step(
                ComposerStatusBarPetSwarmStepInput(dt: 0.016, barWidth: 520, splitGap: gap, swarm: killedSnap),
                hostState: &host
            )
        }
        XCTAssertTrue(swarmState.guests.isEmpty)
    }

    func testDirectMessageProjectilesWakeAndRespectLimits() {
        let coord = SwarmMemberSnapshot(name: "coordinator", conversationId: "c0", role: "coordinator", activity: .working)
        let qa = SwarmMemberSnapshot(name: "qa", conversationId: "q1", role: "worker", activity: .waiting)
        let dev = SwarmMemberSnapshot(name: "dev", conversationId: "d1", role: "worker", activity: .working)
        let ops = SwarmMemberSnapshot(name: "ops", conversationId: "o1", role: "worker", activity: .working)

        // 首帧历史消息不应直接炸出传信物
        let initialSnap = SwarmSessionSnapshot(
            mode: .swarm,
            coordinatorConversationId: "c0",
            members: [coord, qa, dev, ops],
            recentInteractions: [
                SwarmInteractionEvent(seq: 1, sender: "coordinator", targets: ["qa"], kind: .directMessage)
            ],
            latestSeq: 1
        )
        var host = ComposerStatusBarPetState(initialX: 60)
        host.activeCompanion = .basketballChick
        var swarmState = ComposerStatusBarPetSwarmState()
        swarmState.step(ComposerStatusBarPetSwarmStepInput(dt: 0.016, barWidth: 680, swarm: initialSnap), hostState: &host)
        XCTAssertTrue(swarmState.projectiles.isEmpty)
        XCTAssertEqual(swarmState.lastConsumedSeq, 1)

        // 拉开成员距离并让 qa 进入睡眠，验证篮球传球、星光信封、同屏上限 2 及命中惊醒
        setGuestX(&swarmState, name: "qa", x: 580, sleep: true)
        setGuestX(&swarmState, name: "dev", x: 460, sleep: false)
        setGuestX(&swarmState, name: "ops", x: 340, sleep: false)

        let burstSnap = SwarmSessionSnapshot(
            mode: .swarm,
            coordinatorConversationId: "c0",
            members: [coord, qa, dev, ops],
            recentInteractions: [
                SwarmInteractionEvent(seq: 2, sender: "coordinator", targets: ["qa"], kind: .directMessage),
                SwarmInteractionEvent(seq: 3, sender: "dev", targets: ["coordinator"], kind: .directMessage, isCompletionHint: true),
                SwarmInteractionEvent(seq: 4, sender: "ops", targets: ["qa"], kind: .directMessage)
            ],
            latestSeq: 4
        )
        swarmState.step(ComposerStatusBarPetSwarmStepInput(dt: 0.016, barWidth: 680, swarm: burstSnap), hostState: &host)
        XCTAssertEqual(swarmState.projectiles.count, 2)
        XCTAssertEqual(swarmState.projectiles[0].kind, .basketballPass)
        XCTAssertEqual(swarmState.projectiles[1].kind, .starEnvelope)
        XCTAssertTrue(swarmState.projectiles.allSatisfy { $0.arcHeight <= 36.0 })

        // 推进至命中目标，验证 qa 被惊醒清 Zzz
        for _ in 0 ..< 70 {
            swarmState.step(ComposerStatusBarPetSwarmStepInput(dt: 0.016, barWidth: 680, swarm: burstSnap), hostState: &host)
        }
        XCTAssertTrue(swarmState.projectiles.isEmpty)
        let qaState = swarmState.guests.first(where: { $0.memberName == "qa" })?.state
        XCTAssertNotEqual(qaState?.pose, .sleep)
        XCTAssertFalse(qaState?.floaters.contains(where: { $0.kind == .zzz }) ?? true)
    }

    func testCloseMeetPauseAndBroadcastWaveAndCooldown() {
        let coord = SwarmMemberSnapshot(name: "coordinator", conversationId: "c0", role: "coordinator", activity: .working)
        let dev = SwarmMemberSnapshot(name: "dev", conversationId: "d1", role: "worker", activity: .working)
        let baseSnap = SwarmSessionSnapshot(mode: .swarm, coordinatorConversationId: "c0", members: [coord, dev], latestSeq: 5)

        var host = ComposerStatusBarPetState(initialX: 200)
        var swarmState = ComposerStatusBarPetSwarmState()
        swarmState.step(ComposerStatusBarPetSwarmStepInput(dt: 0.016, barWidth: 520, swarm: baseSnap), hostState: &host)
        setGuestX(&swarmState, name: "dev", x: 222, sleep: false)

        // 近距 <= 36pt 面对面碰鼻停顿 + 冷却内二次事件不重复发
        let meetSnap = SwarmSessionSnapshot(
            mode: .swarm,
            coordinatorConversationId: "c0",
            members: [coord, dev],
            recentInteractions: [
                SwarmInteractionEvent(seq: 6, sender: "coordinator", targets: ["dev"], kind: .directMessage),
                SwarmInteractionEvent(seq: 7, sender: "coordinator", targets: ["dev"], kind: .broadcastAll)
            ],
            latestSeq: 7
        )
        swarmState.step(ComposerStatusBarPetSwarmStepInput(dt: 0.016, barWidth: 520, swarm: meetSnap), hostState: &host)
        XCTAssertTrue(swarmState.projectiles.isEmpty)
        XCTAssertGreaterThan(swarmState.hostMeetPauseTimer, 0.35)
        XCTAssertGreaterThan(swarmState.guests[0].meetPauseTimer, 0.35)
        XCTAssertTrue(swarmState.broadcastWaves.isEmpty)

        // 等过 1.2s 冷却后发送 @all 产生广播波纹
        for _ in 0 ..< 80 {
            swarmState.step(ComposerStatusBarPetSwarmStepInput(dt: 0.016, barWidth: 520, swarm: meetSnap), hostState: &host)
        }
        let allSnap = SwarmSessionSnapshot(
            mode: .swarm,
            coordinatorConversationId: "c0",
            members: [coord, dev],
            recentInteractions: [SwarmInteractionEvent(seq: 8, sender: "coordinator", targets: [], kind: .broadcastAll)],
            latestSeq: 8
        )
        swarmState.step(ComposerStatusBarPetSwarmStepInput(dt: 0.016, barWidth: 520, swarm: allSnap), hostState: &host)
        XCTAssertEqual(swarmState.broadcastWaves.count, 1)
    }

    func testDemoDirectorCompletesFullCycleDeterministically() {
        var director = ComposerStatusBarPetSwarmDemoDirector(initialHostX: 140)
        var sawPaperPlane = false
        var sawStarEnvelope = false
        var sawBroadcastWave = false
        var sawMeetPause = false
        var sawCelebration = false

        let steps = Int(ComposerStatusBarPetSwarmDemoDirector.cycleDurationSec / 0.04) + 10
        for _ in 0 ..< steps {
            director.step(dt: 0.04, barWidth: 520, hostCompanion: .husky)
            if director.swarmState.projectiles.contains(where: { $0.kind == .paperPlane }) {
                sawPaperPlane = true
            }
            if director.swarmState.projectiles.contains(where: { $0.kind == .starEnvelope }) {
                sawStarEnvelope = true
            }
            if !director.swarmState.broadcastWaves.isEmpty {
                sawBroadcastWave = true
            }
            if director.swarmState.guests.contains(where: { $0.meetPauseTimer > 0 }) {
                sawMeetPause = true
            }
            if director.hostState.pose == .celebrate {
                sawCelebration = true
            }
        }

        XCTAssertTrue(sawPaperPlane)
        XCTAssertTrue(sawStarEnvelope)
        XCTAssertTrue(sawBroadcastWave)
        XCTAssertTrue(sawMeetPause)
        XCTAssertTrue(sawCelebration)
        XCTAssertLessThan(director.elapsedSec, ComposerStatusBarPetSwarmDemoDirector.cycleDurationSec)
    }
}

/// 屋顶多宠 Reduce Motion 列队、切换即时入睡与零撞衫断言测试套件
final class ComposerStatusBarPetSwarmTransitionTests: XCTestCase {
    func testReduceMotionSpreadsGuestsWithoutOverlapAndAvoidsSplitGap() {
        let coord = SwarmMemberSnapshot(name: "coordinator", conversationId: "c0", role: "coordinator", activity: .working)
        let workers = (1 ... 5).map { idx in
            SwarmMemberSnapshot(
                name: "worker-\(idx)",
                conversationId: "w\(idx)",
                role: "worker",
                activity: idx % 2 == 0 ? .waiting : .working
            )
        }
        let snap = SwarmSessionSnapshot(mode: .swarm, coordinatorConversationId: "c0", members: [coord] + workers)
        let gap = ComposerStatusBarSplitGap(gapMinXInBar: 260, gapMaxXInBar: 360)

        var host = ComposerStatusBarPetState(initialX: 120)
        var swarmState = ComposerStatusBarPetSwarmState()

        for _ in 0 ..< 10 {
            let hostInput = ComposerStatusBarPetStepInput(
                dt: 0.016, barWidth: 720, activityState: .streaming, streamTps: 60,
                splitGap: gap, isCriticalContext: false, reduceMotion: true
            )
            host.step(hostInput)
            let swarmInput = ComposerStatusBarPetSwarmStepInput(
                dt: 0.016, barWidth: 720, splitGap: gap, reduceMotion: true, swarm: snap
            )
            swarmState.step(swarmInput, hostState: &host)
        }

        XCTAssertEqual(swarmState.guests.count, 5)
        XCTAssertTrue(swarmState.projectiles.isEmpty)
        XCTAssertTrue(swarmState.broadcastWaves.isEmpty)

        var allPositions = swarmState.guests.map(\.state.x) + [host.x]
        allPositions.sort()
        for idx in 1 ..< allPositions.count {
            XCTAssertGreaterThanOrEqual(allPositions[idx] - allPositions[idx - 1], 36.0)
        }
        for guest in swarmState.guests {
            XCTAssertEqual(guest.spawnDropOffsetY, 0)
            XCTAssertTrue(guest.state.x <= 245.0 || guest.state.x >= 375.0)
            XCTAssertEqual(guest.state.pose, guest.activity == .working ? .paw : .sleep)
        }
    }

    func testSessionSwitchToWaitingSwarmSleepsImmediatelyWithUniqueCompanions() {
        let coord = SwarmMemberSnapshot(name: "coordinator", conversationId: "c-sleep", role: "coordinator", activity: .waiting)
        let workers = ["dev", "qa", "designer", "reviewer", "monitor"].enumerated().map { idx, name in
            SwarmMemberSnapshot(name: name, conversationId: "w-\(idx)", role: "worker", activity: .waiting)
        }
        let waitingSnap = SwarmSessionSnapshot(
            mode: .swarm,
            coordinatorConversationId: "c-sleep",
            members: [coord] + workers
        )

        var host = ComposerStatusBarPetState(initialX: 160)
        host.activeCompanion = .husky
        var swarmState = ComposerStatusBarPetSwarmState()
        swarmState.step(
            ComposerStatusBarPetSwarmStepInput(dt: 0.016, barWidth: 720, swarm: waitingSnap),
            hostState: &host
        )

        XCTAssertEqual(host.pose, .sleep)
        XCTAssertEqual(swarmState.guests.count, 5)
        for guest in swarmState.guests {
            XCTAssertEqual(guest.state.pose, .sleep)
            XCTAssertEqual(guest.spawnDropOffsetY, 0)
            XCTAssertEqual(guest.nameTagTimer, 0)
        }
        let allCompanions = [host.activeCompanion] + swarmState.guests.map(\.companion)
        XCTAssertEqual(Set(allCompanions).count, 6)

        // 活跃中的客宠转为 waiting 后，约 4 秒内完成伸懒腰并进入 sleep 态
        let activeCoord = SwarmMemberSnapshot(name: "coordinator", conversationId: "c-active", role: "coordinator", activity: .working)
        let devWorking = SwarmMemberSnapshot(name: "dev", conversationId: "w-dev", role: "worker", activity: .working)
        let activeSnap = SwarmSessionSnapshot(
            mode: .swarm,
            coordinatorConversationId: "c-active",
            members: [activeCoord, devWorking]
        )
        var host2 = ComposerStatusBarPetState(initialX: 160)
        var swarm2 = ComposerStatusBarPetSwarmState()
        for _ in 0 ..< 10 {
            swarm2.step(ComposerStatusBarPetSwarmStepInput(dt: 0.02, barWidth: 520, swarm: activeSnap), hostState: &host2)
        }
        XCTAssertNotEqual(swarm2.guests.first?.state.pose, .sleep)

        let devWaiting = SwarmMemberSnapshot(name: "dev", conversationId: "w-dev", role: "worker", activity: .waiting)
        let pauseSnap = SwarmSessionSnapshot(
            mode: .swarm,
            coordinatorConversationId: "c-active",
            members: [activeCoord, devWaiting]
        )
        for _ in 0 ..< 220 {
            swarm2.step(ComposerStatusBarPetSwarmStepInput(dt: 0.02, barWidth: 520, swarm: pauseSnap), hostState: &host2)
        }
        XCTAssertEqual(swarm2.guests.first?.state.pose, .sleep)
    }
}

private extension ComposerStatusBarPetSwarmTests {
    func setGuestX(_ swarmState: inout ComposerStatusBarPetSwarmState, name: String, x: Double, sleep: Bool) {
        guard let idx = swarmState.guests.firstIndex(where: { $0.memberName == name }) else { return }
        swarmState.guests[idx].state.x = x
        if sleep {
            swarmState.guests[idx].state.pose = .sleep
            swarmState.guests[idx].state.idleTimer = 25.0
            swarmState.guests[idx].state.floaters.append(
                ComposerStatusBarPetFloater(kind: .zzz, x: x, y: 16, vx: 4, vy: 11, life: 1.5, maxLife: 1.5)
            )
        }
    }
}
