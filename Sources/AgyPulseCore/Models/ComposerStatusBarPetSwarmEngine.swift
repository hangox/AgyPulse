import Foundation

/// 屋顶多宠编队与传信互动物理引擎（纯状态机，可在无 UI 的 AgyPulseCoreTests 中完整步进）
public struct ComposerStatusBarPetSwarmState: Equatable, Sendable {
    public static let wideBarWidthThreshold: Double = 680.0
    public static let maxInFlightProjectiles: Int = 2
    public static let memberInteractionCooldownSec: Double = 1.2
    public static let closeMeetDistanceThreshold: Double = 36.0
    public static let closeMeetPauseDuration: Double = 0.45
    public static let maxProjectileArcHeight: Double = 36.0
    public static let defaultNameTagDuration: Double = 2.4
    public static let spawnDropHeight: Double = 26.0

    public var guests: [SwarmPetMemberRuntime] = []
    public var projectiles: [SwarmPetProjectile] = []
    public var broadcastWaves: [SwarmPetBroadcastWave] = []
    public var overflowCount: Int = 0
    public var coordinatorName: String = "coordinator"
    public var focusedMemberName: String?
    public var lastConsumedSeq: Int?
    public var trackedCoordinatorConversationId: String?
    public var hostNameTagTimer: Double = 0
    public var hostMeetPauseTimer: Double = 0
    public var hostInteractionCooldown: Double = 0
    /// 方案 C：3D 软绒萌宠观光艇 + 聚光灯点名状态机
    public var boat: SwarmBoatState = SwarmBoatState()
    /// 最近观察到的连续单人会话 ID 与稳定停留时长（用于区分「同会话原地开 Swarm」与「切换会话」）
    public var observedSoloConversationId: String?
    public var observedSoloStableSec: Double = 0
    /// 当前龙舟实例所属的 coordinatorConversationId
    public var activeBoatCoordinatorId: String?

    public init() {}

    /// 计算当前状态条宽度与主宠品种允许的屋顶总宠数（含主宠）
    public static func maxVisibleMembers(
        barWidth: Double,
        hostCompanion: ComposerStatusBarPetCompanion,
        hostCustomPet: CustomPetDefinition? = nil
    ) -> Int {
        if hostCustomPet == nil && hostCompanion.isSleigh {
            return 3
        }
        return barWidth >= wideBarWidthThreshold ? 6 : 4
    }

    /// 按成员名称做确定性 FNV-1a 哈希，分配非雪橇单宠并避开主宠当前品种
    public static func stableCompanion(
        for memberName: String,
        avoiding hostCompanion: ComposerStatusBarPetCompanion,
        hostCustomPet: CustomPetDefinition? = nil
    ) -> ComposerStatusBarPetCompanion {
        let singles = ComposerStatusBarPetCompanion.enabledCases.filter { !$0.isSleigh }
        let pool: [ComposerStatusBarPetCompanion]
        if hostCustomPet == nil {
            let filtered = singles.filter { $0 != hostCompanion }
            pool = filtered.isEmpty ? singles : filtered
        } else {
            pool = singles
        }
        let hash = fnv1a64(memberName)
        return pool[Int(hash % UInt64(pool.count))]
    }

    /// 按成员名称生成 0.88...1.12 之间的确定性步频/速度个性倍率
    public static func stableSpeedFactor(for memberName: String) -> Double {
        let hash = fnv1a64("\(memberName)#speed")
        return 0.88 + Double(hash % 25) * 0.01
    }

    /// 步进一帧多宠编队同步、客宠运动学、传信飞行物与广播波纹
    public mutating func step(
        _ input: ComposerStatusBarPetSwarmStepInput,
        hostState: inout ComposerStatusBarPetState
    ) {
        let dt = min(0.05, max(0.001, input.dt.isFinite ? input.dt : 0.016))
        let width = max(120.0, input.barWidth)

        stepHostTimers(dt: dt, hostState: &hostState)
        syncMembers(input: input, barWidth: width, hostState: &hostState)
        let newInteractions = consumeInteractions(
            swarm: input.swarm,
            hostState: &hostState,
            reduceMotion: input.reduceMotion
        )
        if input.reduceMotion {
            stepReduceMotionGuests(dt: dt, barWidth: width, input: input, hostState: hostState)
        } else {
            stepGuests(dt: dt, barWidth: width, input: input)
        }
        stepProjectilesAndWaves(dt: dt, hostState: &hostState)
        stepBoat(
            input: input,
            barWidth: width,
            hostState: &hostState,
            newInteractions: newInteractions
        )
    }

    static func fnv1a64(_ text: String) -> UInt64 {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return hash
    }
}

private extension ComposerStatusBarPetSwarmState {
    mutating func stepHostTimers(dt: Double, hostState: inout ComposerStatusBarPetState) {
        if hostInteractionCooldown > 0 {
            hostInteractionCooldown = max(0, hostInteractionCooldown - dt)
        }
        if hostNameTagTimer > 0 {
            hostNameTagTimer = max(0, hostNameTagTimer - dt)
        }
        if hostMeetPauseTimer > 0 {
            hostMeetPauseTimer = max(0, hostMeetPauseTimer - dt)
            hostState.speedCurrent = 0
            if hostState.pose == .walk || hostState.pose == .run {
                hostState.pose = .sit
            }
        }
    }

    struct GuestUpsertContext {
        let barWidth: Double
        let splitGap: ComposerStatusBarSplitGap?
        let reduceMotion: Bool
        let isSessionSwitch: Bool
    }

    mutating func syncMembers(
        input: ComposerStatusBarPetSwarmStepInput,
        barWidth: Double,
        hostState: inout ComposerStatusBarPetState
    ) {
        guard let swarm = input.swarm, Self.shouldShowTeamVehicle(for: swarm) else {
            markAllGuestsExiting()
            overflowCount = 0
            focusedMemberName = nil
            if guests.isEmpty && projectiles.isEmpty && broadcastWaves.isEmpty {
                trackedCoordinatorConversationId = nil
                lastConsumedSeq = nil
            }
            return
        }

        let hadActiveGuestsBefore = guests.contains { !$0.isExiting }
        let isSessionSwitch = trackedCoordinatorConversationId != swarm.coordinatorConversationId
        if isSessionSwitch {
            guests.removeAll()
            projectiles.removeAll()
            broadcastWaves.removeAll()
            trackedCoordinatorConversationId = swarm.coordinatorConversationId
            lastConsumedSeq = nil
            applyHostSleepOnSwarmSwitch(swarm: swarm, hostState: &hostState)
        }

        let resolvedCoord = Self.resolveCoordinatorMember(in: swarm)?.name ?? "coordinator"
        let aliveWorkers = swarm.members.filter {
            !$0.isKilled && $0.name != resolvedCoord && $0.role != "coordinator"
                && (swarm.coordinatorConversationId.isEmpty || $0.conversationId != swarm.coordinatorConversationId)
        }
        let maxGuests = max(
            0,
            Self.maxVisibleMembers(
                barWidth: barWidth, hostCompanion: hostState.activeCompanion, hostCustomPet: hostState.activeCustomPet
            ) - 1
        )
        let selected = Self.selectVisibleWorkers(aliveWorkers, maxGuests: maxGuests, focusedConversationId: input.activeConversationId)
        overflowCount = max(0, aliveWorkers.count - selected.count)

        let selectedNames = Set(selected.map(\.name))
        for idx in guests.indices where !selectedNames.contains(guests[idx].memberName) {
            guests[idx].isExiting = true
        }

        let upsertCtx = GuestUpsertContext(
            barWidth: barWidth, splitGap: input.splitGap, reduceMotion: input.reduceMotion, isSessionSwitch: isSessionSwitch
        )
        for worker in selected {
            upsertGuest(worker, context: upsertCtx, hostState: hostState)
        }
        syncCoordinatorAndFocusMetadata(
            swarm: swarm, coordinatorName: resolvedCoord, activeConversationId: input.activeConversationId,
            hadActiveGuestsBefore: hadActiveGuestsBefore, hostState: hostState
        )
    }

    mutating func markAllGuestsExiting() {
        for idx in guests.indices {
            guests[idx].isExiting = true
        }
    }

    mutating func upsertGuest(
        _ worker: SwarmMemberSnapshot,
        context: GuestUpsertContext,
        hostState: ComposerStatusBarPetState
    ) {
        if let idx = guests.firstIndex(where: { $0.memberName == worker.name }) {
            refreshExistingGuest(at: idx, worker: worker, hostState: hostState)
            return
        }

        let used = collectUsedCompanions(excluding: nil, hostState: hostState)
        let companion = Self.resolveUniqueCompanion(for: worker.name, avoiding: used)
        let spawnX = resolveSpawnX(for: worker.name, barWidth: context.barWidth, splitGap: context.splitGap, hostX: hostState.x)
        var state = ComposerStatusBarPetState(initialX: spawnX)
        state.activeCompanion = companion
        state.gaitProfile = companion.defaultGaitProfile
        state.direction = spawnX >= hostState.x ? -1 : 1
        let startAsleep = context.isSessionSwitch && worker.activity == .waiting
        if startAsleep {
            Self.applySleepingBaseline(to: &state, staggerKey: worker.name)
        } else if worker.activity == .waiting {
            state.idleTimer = ComposerStatusBarPetState.idleToSleepThresholdSec - 2.5
        }
        let immediateOnRoof = context.reduceMotion || startAsleep
        guests.append(
            SwarmPetMemberRuntime(
                memberName: worker.name, companion: companion, state: state, activity: worker.activity,
                speedFactor: Self.stableSpeedFactor(for: worker.name),
                spawnDropOffsetY: immediateOnRoof ? 0 : -SwarmPetMemberRuntime.spawnRiseDepth,
                alpha: 1.0, isExiting: false, nameTagTimer: startAsleep ? 0 : Self.defaultNameTagDuration,
                conversationId: worker.conversationId, emergeProgress: immediateOnRoof ? 1.0 : 0.0, exitProgress: 0.0
            )
        )
    }

    mutating func stepGuests(
        dt: Double,
        barWidth: Double,
        input: ComposerStatusBarPetSwarmStepInput
    ) {
        var remaining: [SwarmPetMemberRuntime] = []
        remaining.reserveCapacity(guests.count)

        for var guest in guests {
            if guest.isExiting {
                if stepExitingGuest(&guest, dt: dt) {
                    remaining.append(guest)
                }
                continue
            }
            stepActiveGuest(&guest, dt: dt, barWidth: barWidth, input: input)
            remaining.append(guest)
        }
        guests = remaining
    }

    /// 步进正在从屋顶沉入底部消失的客宠（返回 false 表示已完全沉入可移除）
    mutating func stepExitingGuest(_ guest: inout SwarmPetMemberRuntime, dt: Double) -> Bool {
        guest.state.speedCurrent = 0
        guest.state.y = max(0, guest.state.y - dt * 60.0)
        guest.exitProgress = min(1.0, guest.exitProgress + dt / SwarmPetMemberRuntime.exitSinkDuration)
        if guest.exitProgress < 0.18 {
            guest.state.squashX = 1.08
            guest.state.squashY = 0.90
        } else {
            guest.state.squashX = 1.0
            guest.state.squashY = 1.0
        }
        guest.spawnDropOffsetY = SwarmPetMemberRuntime.exitOffsetY(progress: guest.exitProgress)
        guest.alpha = SwarmPetMemberRuntime.exitAlpha(progress: guest.exitProgress)
        return guest.exitProgress < 1.0 && guest.alpha > 0.01
    }

    mutating func stepReduceMotionGuests(
        dt: Double,
        barWidth: Double,
        input: ComposerStatusBarPetSwarmStepInput,
        hostState: ComposerStatusBarPetState
    ) {
        let activeCount = guests.filter { !$0.isExiting }.count
        let slots = Self.resolveReduceMotionSlots(
            count: activeCount,
            barWidth: barWidth,
            splitGap: input.splitGap,
            hostState: hostState
        )

        var remaining: [SwarmPetMemberRuntime] = []
        remaining.reserveCapacity(guests.count)
        var slotIdx = 0

        for var guest in guests {
            if guest.isExiting {
                guest.alpha = max(0, guest.alpha - dt * 2.5)
                if guest.alpha > 0.01 {
                    remaining.append(guest)
                }
                continue
            }
            let targetX = slotIdx < slots.count ? slots[slotIdx] : guest.state.x
            slotIdx += 1
            applyReduceMotionGuestStep(&guest, slotX: targetX, dt: dt, input: input, hostX: hostState.x)
            remaining.append(guest)
        }
        guests = remaining
    }

    mutating func applyReduceMotionGuestStep(
        _ guest: inout SwarmPetMemberRuntime,
        slotX: Double,
        dt: Double,
        input: ComposerStatusBarPetSwarmStepInput,
        hostX: Double
    ) {
        if guest.nameTagTimer > 0 {
            guest.nameTagTimer = max(0, guest.nameTagTimer - dt)
        }
        if guest.interactionCooldown > 0 {
            guest.interactionCooldown = max(0, guest.interactionCooldown - dt)
        }
        guest.spawnDropOffsetY = 0
        guest.emergeProgress = 1.0
        guest.exitProgress = 0.0
        guest.meetPauseTimer = 0
        guest.state.activeCompanion = guest.companion
        guest.state.gaitProfile = guest.companion.defaultGaitProfile
        guest.state.x = slotX
        guest.state.y = 0
        guest.state.speedCurrent = 0
        guest.state.isJumpingGap = false
        guest.state.direction = hostX >= slotX ? 1 : -1
        guest.state.pose = Self.resolveReduceMotionGuestPose(for: guest, input: input)
        guest.state.floaters.removeAll()
        guest.state.footprints.removeAll()
        guest.state.landingDust.removeAll()
        guest.state.ripples.removeAll()
        _ = input.petScale
    }

    mutating func stepActiveGuest(
        _ guest: inout SwarmPetMemberRuntime,
        dt: Double,
        barWidth: Double,
        input: ComposerStatusBarPetSwarmStepInput
    ) {
        if guest.nameTagTimer > 0 {
            guest.nameTagTimer = max(0, guest.nameTagTimer - dt)
        }
        if guest.interactionCooldown > 0 {
            guest.interactionCooldown = max(0, guest.interactionCooldown - dt)
        }
        if guest.emergeProgress < 1.0 {
            guest.emergeProgress = min(1.0, guest.emergeProgress + dt / SwarmPetMemberRuntime.spawnRiseDuration)
            guest.spawnDropOffsetY = SwarmPetMemberRuntime.emergeOffsetY(progress: guest.emergeProgress)
            if guest.emergeProgress < 1.0 {
                guest.state.speedCurrent = 0
                guest.state.pose = .sit
                guest.state.stepBlinkAndTimers(dt: dt)
                guest.state.stepParticles(dt: dt)
                return
            }
            guest.spawnDropOffsetY = 0
            guest.state.squashX = 1.12
            guest.state.squashY = 0.88
        }

        if guest.meetPauseTimer > 0 {
            guest.meetPauseTimer = max(0, guest.meetPauseTimer - dt)
            guest.state.pose = .sit
            guest.state.speedCurrent = 0
            guest.state.gaitPhase += dt * 3.0
            guest.state.stepBlinkAndTimers(dt: dt)
            guest.state.stepParticles(dt: dt)
            return
        }

        let activity = Self.resolveGuestLiveActivity(for: &guest, input: input, dt: dt)
        let guestTps = Self.resolveGuestStreamTps(for: guest, activity: activity, input: input)
        let guestInput = ComposerStatusBarPetStepInput(
            dt: min(0.05, dt * guest.speedFactor),
            barWidth: barWidth,
            activityState: activity,
            streamTps: guestTps,
            splitGap: input.splitGap,
            isCriticalContext: false,
            reduceMotion: input.reduceMotion,
            sessionSwitchToken: 0,
            conversationId: "",
            celebrationStyle: .off,
            customPet: nil,
            companion: guest.companion,
            petScale: input.petScale,
            aobaiPullMode: .defaultMode
        )
        guest.state.step(guestInput)
    }
}
