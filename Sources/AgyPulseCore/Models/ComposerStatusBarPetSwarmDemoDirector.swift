import Foundation

/// 纯内存 Swarm 屋顶编队演示编剧器（供设置页预览舞台与黑盒 QA 确定性循环回放完整剧情）
public struct ComposerStatusBarPetSwarmDemoDirector: Equatable, Sendable {
    public static let cycleDurationSec: Double = 18.0
    public static let exitPhaseStartSec: Double = 14.8

    public var elapsedSec: Double = 0
    public var hostState: ComposerStatusBarPetState
    public var swarmState: ComposerStatusBarPetSwarmState
    private var emittedMilestones: Set<Int> = []
    private var seqCounter: Int = 100
    private var accumulatedInteractions: [SwarmInteractionEvent] = []

    public init(initialHostX: Double = 120.0) {
        self.hostState = ComposerStatusBarPetState(initialX: initialHostX)
        self.swarmState = ComposerStatusBarPetSwarmState()
        self.swarmState.observedSoloConversationId = "demo-swarm"
        self.swarmState.observedSoloStableSec = 1.0
    }

    /// 重置演示剧场到 0 秒起跑状态
    public mutating func reset(initialHostX: Double = 120.0) {
        elapsedSec = 0
        hostState = ComposerStatusBarPetState(initialX: initialHostX)
        swarmState = ComposerStatusBarPetSwarmState()
        swarmState.observedSoloConversationId = "demo-swarm"
        swarmState.observedSoloStableSec = 1.0
        emittedMilestones.removeAll()
        seqCounter = 100
        accumulatedInteractions.removeAll()
    }

    /// 步进一帧确定性演示剧情：0s 击鼓聚队 → 协同巡航 → 14.8s 退队收尾 → 单宠踱步 → 循环
    public mutating func step(
        dt: Double,
        barWidth: Double = 520.0,
        hostCompanion: ComposerStatusBarPetCompanion = .husky,
        reduceMotion: Bool = false
    ) {
        let clampedDt = min(0.05, max(0.001, dt.isFinite ? dt : 0.016))
        advanceCycleClock(dt: clampedDt)

        let cycleTime = elapsedSec
        let isExitPhase = cycleTime >= Self.exitPhaseStartSec
        let isBoatExiting = swarmState.boat.isVisible && swarmState.boat.transitionPhase == .exiting
        if !isBoatExiting {
            stepHostForDemo(
                dt: clampedDt,
                barWidth: barWidth,
                activity: Self.hostActivity(atCycleTime: cycleTime),
                companion: hostCompanion,
                reduceMotion: reduceMotion
            )
        }

        if isExitPhase {
            let exitInput = ComposerStatusBarPetSwarmStepInput(
                dt: clampedDt, barWidth: barWidth, splitGap: nil, reduceMotion: reduceMotion,
                swarm: nil, petScale: 1.0, activeConversationId: "demo-swarm"
            )
            swarmState.step(exitInput, hostState: &hostState)
            return
        }

        let milestoneAction = triggerMilestoneIfNeeded(at: cycleTime)
        let snapshot = Self.snapshot(atCycleTime: cycleTime, interactions: accumulatedInteractions, latestSeq: seqCounter)
        primeSwarmCursorIfNeeded(cycleTime: cycleTime, members: snapshot.members, barWidth: barWidth, reduceMotion: reduceMotion)
        applyDemoChoreographyHint(milestoneAction, barWidth: barWidth, reduceMotion: reduceMotion)
        let swarmInput = ComposerStatusBarPetSwarmStepInput(
            dt: clampedDt, barWidth: barWidth, splitGap: nil, reduceMotion: reduceMotion,
            swarm: snapshot, petScale: 1.0, activeConversationId: "demo-swarm"
        )
        swarmState.step(swarmInput, hostState: &hostState)
    }

    /// 按周期内时间戳生成静态演示 Swarm 快照（供单元测试及无状态预览校验）
    public static func snapshot(
        atCycleTime cycleTime: Double,
        interactions: [SwarmInteractionEvent] = [],
        latestSeq: Int = 100
    ) -> SwarmSessionSnapshot {
        let members = [
            makeDemoCoord(at: cycleTime),
            makeDemoDeveloper(at: cycleTime),
            makeDemoQA(at: cycleTime),
            makeDemoDesigner(at: cycleTime)
        ]
        return SwarmSessionSnapshot(
            mode: .swarm,
            coordinatorConversationId: "demo-swarm",
            title: "Swarm Demo",
            members: members,
            recentInteractions: interactions,
            latestSeq: latestSeq
        )
    }

    private static func makeDemoCoord(at cycleTime: Double) -> SwarmMemberSnapshot {
        let working = cycleTime < 14.5
        let kind: SwarmMemberWorkKind = working ? (cycleTime < 5.0 ? .thinking : .streaming) : .idle
        let label = working
            ? (cycleTime < 5.0 ? L10n.tr("拆解协作任务", en: "Planning tasks") : L10n.tr("汇总验收", en: "Reviewing"))
            : ""
        return SwarmMemberSnapshot(
            name: "coordinator", conversationId: "demo-swarm", role: "coordinator",
            activity: working ? .working : .waiting, workKind: kind, workLabel: label
        )
    }

    private static func makeDemoDeveloper(at cycleTime: Double) -> SwarmMemberSnapshot {
        let working = cycleTime >= 1.0 && cycleTime < 14.8
        return SwarmMemberSnapshot(
            name: "developer", conversationId: "demo-dev", role: "worker",
            activity: working ? .working : .waiting,
            workKind: working ? .streaming : .idle,
            workLabel: working ? L10n.tr("编辑 StatusBar.swift", en: "Edit StatusBar.swift") : ""
        )
    }

    private static func makeDemoQA(at cycleTime: Double) -> SwarmMemberSnapshot {
        let working = cycleTime >= 6.4 && cycleTime < 14.5
        let blocked = cycleTime >= 11.0 && cycleTime < 12.6
        let label = working
            ? (blocked ? L10n.tr("待确认 · 权限检查", en: "Confirm · Access") : L10n.tr("终端 swift test", en: "Shell swift test"))
            : ""
        return SwarmMemberSnapshot(
            name: "qa", conversationId: "demo-qa", role: "worker",
            activity: working ? .working : .waiting,
            workKind: working ? (blocked ? .blocked : .tool) : .idle,
            workLabel: label
        )
    }

    private static func makeDemoDesigner(at cycleTime: Double) -> SwarmMemberSnapshot {
        let working = cycleTime >= 1.2 && cycleTime < 14.0
        return SwarmMemberSnapshot(
            name: "designer", conversationId: "demo-design", role: "worker",
            activity: working ? .working : .waiting,
            workKind: working ? .reading : .idle,
            workLabel: working ? L10n.tr("读取 SemanticTokens", en: "Read SemanticTokens") : ""
        )
    }

    private static func hostActivity(atCycleTime cycleTime: Double) -> LiveActivityState {
        if cycleTime >= 13.4 { return .idle }
        if cycleTime >= 1.5 && cycleTime < 5.0 { return .streaming }
        return .thinking
    }
}

private extension ComposerStatusBarPetSwarmDemoDirector {
    enum Milestone {
        case none
        case spawnBrief
        case coordToDev
        case devWakeQa
        case closeMeet
        case broadcastAll
        case qaCompleteReport
        case hostCelebrate
    }

    mutating func triggerMilestoneIfNeeded(at cycleTime: Double) -> Milestone {
        if cycleTime >= 0.15 && emittedMilestones.insert(1).inserted {
            appendEvent(
                sender: "coordinator", targets: ["developer", "qa", "designer"],
                kind: .briefSpawn, summaryText: L10n.tr("全员登船分工", en: "Board & assign")
            )
            return .spawnBrief
        }
        if cycleTime >= 3.8 && emittedMilestones.insert(2).inserted {
            appendEvent(
                sender: "coordinator", targets: ["developer"],
                kind: .directMessage, summaryText: L10n.tr("交接状态条绘制", en: "Handoff bar UI")
            )
            return .coordToDev
        }
        if cycleTime >= 6.2 && emittedMilestones.insert(3).inserted {
            appendEvent(
                sender: "developer", targets: ["qa"],
                kind: .directMessage, summaryText: L10n.tr("交接测试验收", en: "Handoff QA tests")
            )
            return .devWakeQa
        }
        if cycleTime >= 8.6 && emittedMilestones.insert(4).inserted {
            appendEvent(
                sender: "developer", targets: ["designer"],
                kind: .directMessage, summaryText: L10n.tr("对齐双外观色板", en: "Check palette")
            )
            return .closeMeet
        }
        if cycleTime >= 10.8 && emittedMilestones.insert(5).inserted {
            appendEvent(
                sender: "coordinator", targets: [],
                kind: .broadcastAll, summaryText: L10n.tr("同步最新进度", en: "Sync progress")
            )
            return .broadcastAll
        }
        if cycleTime >= 13.0 && emittedMilestones.insert(6).inserted {
            appendEvent(
                sender: "qa",
                targets: ["coordinator"],
                kind: .directMessage,
                isCompletionHint: true,
                summaryText: L10n.tr("验收全部通过", en: "All tests passed")
            )
            return .qaCompleteReport
        }
        if cycleTime >= 13.5 && emittedMilestones.insert(7).inserted {
            return .hostCelebrate
        }
        return .none
    }

    mutating func appendEvent(
        sender: String,
        targets: [String],
        kind: SwarmInteractionKind,
        isCompletionHint: Bool = false,
        summaryText: String = ""
    ) {
        seqCounter += 1
        accumulatedInteractions.append(
            SwarmInteractionEvent(
                seq: seqCounter,
                sender: sender,
                targets: targets,
                kind: kind,
                timestampSec: elapsedSec,
                isCompletionHint: isCompletionHint,
                summaryText: summaryText
            )
        )
        if accumulatedInteractions.count > 24 {
            accumulatedInteractions.removeFirst(accumulatedInteractions.count - 24)
        }
    }

    mutating func advanceCycleClock(dt: Double) {
        let prevTime = elapsedSec
        elapsedSec += dt
        if elapsedSec >= Self.cycleDurationSec {
            elapsedSec = elapsedSec.truncatingRemainder(dividingBy: Self.cycleDurationSec)
            emittedMilestones.removeAll()
            accumulatedInteractions.removeAll()
            swarmState.guests.removeAll()
            swarmState.projectiles.removeAll()
            swarmState.broadcastWaves.removeAll()
            swarmState.overflowCount = 0
            swarmState.focusedMemberName = nil
            swarmState.lastConsumedSeq = nil
            swarmState.trackedCoordinatorConversationId = nil
            swarmState.observedSoloConversationId = "demo-swarm"
            swarmState.observedSoloStableSec = max(swarmState.observedSoloStableSec, 1.0)
        } else if elapsedSec < prevTime {
            emittedMilestones.removeAll()
        }
    }

    mutating func stepHostForDemo(
        dt: Double,
        barWidth: Double,
        activity: LiveActivityState,
        companion: ComposerStatusBarPetCompanion,
        reduceMotion: Bool
    ) {
        let hostInput = ComposerStatusBarPetStepInput(
            dt: dt,
            barWidth: barWidth,
            activityState: activity,
            streamTps: activity == .streaming ? 64.0 : 0,
            splitGap: nil,
            isCriticalContext: false,
            reduceMotion: reduceMotion,
            sessionSwitchToken: 0,
            conversationId: "demo-swarm",
            celebrationStyle: .tieredCeremony,
            customPet: nil,
            companion: companion,
            petScale: 1.0,
            aobaiPullMode: .defaultMode
        )
        hostState.step(hostInput)
    }

    mutating func primeSwarmCursorIfNeeded(
        cycleTime: Double,
        members: [SwarmMemberSnapshot],
        barWidth: Double,
        reduceMotion: Bool
    ) {
        guard cycleTime >= 0.05 && cycleTime < Self.exitPhaseStartSec && swarmState.lastConsumedSeq == nil else { return }
        let initSnapshot = SwarmSessionSnapshot(
            mode: .swarm,
            coordinatorConversationId: "demo-swarm",
            title: "Swarm Demo",
            members: members,
            recentInteractions: [],
            latestSeq: 99
        )
        let primeInput = ComposerStatusBarPetSwarmStepInput(
            dt: 0.001,
            barWidth: barWidth,
            reduceMotion: reduceMotion,
            swarm: initSnapshot,
            activeConversationId: "demo-swarm"
        )
        swarmState.step(primeInput, hostState: &hostState)
    }

    mutating func applyDemoChoreographyHint(
        _ milestone: Milestone,
        barWidth: Double,
        reduceMotion: Bool
    ) {
        switch milestone {
        case .coordToDev:
            separateGuestFromHost("developer", minGap: 60.0, barWidth: barWidth)
        case .devWakeQa:
            prepareSleepingQaForWake(barWidth: barWidth)
        case .closeMeet:
            bringPairTogether(first: "developer", second: "designer", barWidth: barWidth)
        case .qaCompleteReport:
            separateGuestFromHost("qa", minGap: 60.0, barWidth: barWidth)
        case .hostCelebrate:
            hostState.startCelebration(tier: .light, style: .tieredCeremony, reduceMotion: reduceMotion)
        case .none, .spawnBrief, .broadcastAll:
            break
        }
    }

    mutating func separateGuestFromHost(_ guestName: String, minGap: Double, barWidth: Double) {
        guard let idx = swarmState.guests.firstIndex(where: { $0.memberName == guestName }),
              abs(hostState.x - swarmState.guests[idx].state.x) < minGap else {
            return
        }
        swarmState.guests[idx].state.x = hostState.x > barWidth * 0.5 ? 60.0 : max(120.0, barWidth - 60.0)
    }

    mutating func prepareSleepingQaForWake(barWidth: Double) {
        guard let idx = swarmState.guests.firstIndex(where: { $0.memberName == "qa" }) else { return }
        swarmState.guests[idx].state.pose = .sleep
        swarmState.guests[idx].state.idleTimer = 22.0
        guard let devIdx = swarmState.guests.firstIndex(where: { $0.memberName == "developer" }),
              abs(swarmState.guests[devIdx].state.x - swarmState.guests[idx].state.x) < 60.0 else {
            return
        }
        swarmState.guests[idx].state.x = swarmState.guests[devIdx].state.x > barWidth * 0.5
            ? 72.0
            : max(120.0, barWidth - 72.0)
    }

    mutating func bringPairTogether(first: String, second: String, barWidth: Double) {
        guard let firstIdx = swarmState.guests.firstIndex(where: { $0.memberName == first }),
              let secondIdx = swarmState.guests.firstIndex(where: { $0.memberName == second }) else {
            return
        }
        let targetX = min(max(40.0, swarmState.guests[firstIdx].state.x + 22.0), barWidth - 40.0)
        swarmState.guests[secondIdx].state.x = targetX
    }
}
