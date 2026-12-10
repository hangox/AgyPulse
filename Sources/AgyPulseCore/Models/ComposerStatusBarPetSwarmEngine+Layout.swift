import Foundation

/// 屋顶多宠编队水平出生点分配、回底球裂口避让与 Reduce Motion 静态列队布局扩展
extension ComposerStatusBarPetSwarmState {
    func resolveSpawnX(
        for name: String,
        barWidth: Double,
        splitGap: ComposerStatusBarSplitGap?,
        hostX: Double
    ) -> Double {
        let minX = 28.0
        let maxX = max(minX + 20.0, barWidth - 28.0)
        var occupied = guests.filter { !$0.isExiting }.map(\.state.x)
        occupied.append(hostX)

        let hash = Self.fnv1a64("\(name)#spawn")
        let baseRatio = Double(hash % 1000) / 1000.0
        var bestX = minX + (maxX - minX) * baseRatio
        var bestScore = -1.0

        for step in 0 ..< 9 {
            let offsetRatio = (baseRatio + Double(step) * 0.13).truncatingRemainder(dividingBy: 1.0)
            let raw = minX + (maxX - minX) * offsetRatio
            let safe = avoidSplitGap(raw, minX: minX, maxX: maxX, splitGap: splitGap)
            let minDist = occupied.map { abs($0 - safe) }.min() ?? 999.0
            if minDist > bestScore {
                bestScore = minDist
                bestX = safe
            }
            if minDist >= 34.0 {
                return safe
            }
        }
        return bestX
    }

    func avoidSplitGap(
        _ candidateX: Double,
        minX: Double,
        maxX: Double,
        splitGap: ComposerStatusBarSplitGap?
    ) -> Double {
        guard let gap = splitGap else { return candidateX }
        let left = Double(gap.gapMinXInBar) - 18.0
        let right = Double(gap.gapMaxXInBar) + 18.0
        guard candidateX >= left && candidateX <= right else {
            return candidateX
        }
        let leftSafe = max(minX, left - 12.0)
        let rightSafe = min(maxX, right + 12.0)
        let leftValid = (left - 12.0) >= minX
        let rightValid = (right + 12.0) <= maxX
        if leftValid != rightValid {
            return leftValid ? leftSafe : rightSafe
        }
        return abs(candidateX - leftSafe) <= abs(candidateX - rightSafe) ? leftSafe : rightSafe
    }

    /// 为 Reduce Motion 模式计算均匀错开、避开主宠与裂口的客宠静态列队 X 坐标
    static func resolveReduceMotionSlots(
        count: Int,
        barWidth: Double,
        splitGap: ComposerStatusBarSplitGap?,
        hostState: ComposerStatusBarPetState
    ) -> [Double] {
        guard count > 0 else { return [] }
        let minX = 28.0
        let maxX = max(minX + 20.0, barWidth - 28.0)

        let hostHalf = ComposerStatusBarPetBodyCanvas.horizontalSafeHalfWidth(
            companion: hostState.activeCompanion,
            customPet: hostState.activeCustomPet,
            petScale: hostState.activePetScale
        )
        let hostPad = max(42.0, hostHalf + 22.0)
        var blocked: [(start: Double, end: Double)] = [
            (hostState.x - hostPad, hostState.x + hostPad)
        ]
        if let gap = splitGap {
            blocked.append((Double(gap.gapMinXInBar) - 20.0, Double(gap.gapMaxXInBar) + 20.0))
        }

        let segments = subtractBlockedIntervals(minX: minX, maxX: maxX, blocked: blocked)
        let safeSegments = segments.isEmpty
            ? [(start: minX, end: max(minX + 12.0, min(maxX, hostState.x - 36.0)))]
            : segments
        let totalLen = safeSegments.reduce(0.0) { $0 + ($1.end - $1.start) }

        return (0 ..< count).map { idx in
            let offset = (Double(idx) + 0.5) / Double(count) * totalLen
            return mapOffset(offset, into: safeSegments)
        }
    }

    private static func subtractBlockedIntervals(
        minX: Double,
        maxX: Double,
        blocked: [(start: Double, end: Double)]
    ) -> [(start: Double, end: Double)] {
        let sorted = blocked
            .map { (start: max(minX, $0.start), end: min(maxX, $0.end)) }
            .filter { $0.end > $0.start }
            .sorted { $0.start < $1.start }

        var cursor = minX
        var result: [(start: Double, end: Double)] = []
        for interval in sorted {
            if interval.start - cursor >= 12.0 {
                result.append((start: cursor, end: interval.start))
            }
            cursor = max(cursor, interval.end)
        }
        if maxX - cursor >= 12.0 {
            result.append((start: cursor, end: maxX))
        }
        return result
    }

    private static func mapOffset(
        _ offset: Double,
        into segments: [(start: Double, end: Double)]
    ) -> Double {
        var remaining = max(0, offset)
        for seg in segments {
            let len = seg.end - seg.start
            if remaining <= len {
                return seg.start + remaining
            }
            remaining -= len
        }
        return segments.last?.end ?? 28.0
    }

    /// 定位 Swarm 快照中的主会话成员（优先匹配 coordinatorConversationId，兜底 role == "coordinator"）
    public static func resolveCoordinatorMember(in swarm: SwarmSessionSnapshot) -> SwarmMemberSnapshot? {
        if !swarm.coordinatorConversationId.isEmpty,
           let matched = swarm.members.first(where: { $0.conversationId == swarm.coordinatorConversationId }) {
            return matched
        }
        return swarm.members.first(where: { $0.role == "coordinator" })
    }

    /// 锁定主宠代表主会话：即使当前切到子代理/worker 视图，主宠仍由主会话驱动
    public static func resolveHostDriver(
        swarm: SwarmSessionSnapshot?,
        activeConversationId: String,
        activeActivity: LiveActivityState,
        activeStreamTps: Double,
        clockSec: Double
    ) -> SwarmHostDriverResolution {
        guard let swarm else {
            return SwarmHostDriverResolution(
                activityState: activeActivity,
                streamTps: activeStreamTps,
                conversationId: activeConversationId,
                isViewingCoordinator: true,
                focusedMemberName: nil
            )
        }
        let coord = resolveCoordinatorMember(in: swarm)
        let coordId = swarm.coordinatorConversationId.isEmpty ? (coord?.conversationId ?? "") : swarm.coordinatorConversationId
        let coordName = coord?.name ?? "coordinator"
        let isViewingCoord = activeConversationId.isEmpty || coordId.isEmpty || activeConversationId == coordId
        if isViewingCoord {
            return SwarmHostDriverResolution(
                activityState: activeActivity,
                streamTps: activeStreamTps,
                conversationId: coordId,
                isViewingCoordinator: true,
                focusedMemberName: coordName
            )
        }
        let focusedName = resolveFocusedMemberName(
            in: swarm,
            activeConversationId: activeConversationId,
            coordinatorName: coordName
        )
        let hostActivity: LiveActivityState
        let hostTps: Double
        if coord?.activity == .working {
            let phase = max(0, clockSec).truncatingRemainder(dividingBy: 4.4)
            hostActivity = phase < 2.4 ? .streaming : .thinking
            hostTps = phase < 2.4 ? 42.0 : 0.0
        } else {
            hostActivity = .idle
            hostTps = 0.0
        }
        return SwarmHostDriverResolution(
            activityState: hostActivity,
            streamTps: hostTps,
            conversationId: coordId,
            isViewingCoordinator: false,
            focusedMemberName: focusedName
        )
    }

    static func resolveFocusedMemberName(
        in swarm: SwarmSessionSnapshot,
        activeConversationId: String,
        coordinatorName: String
    ) -> String? {
        guard !activeConversationId.isEmpty else { return coordinatorName }
        if !swarm.coordinatorConversationId.isEmpty && activeConversationId == swarm.coordinatorConversationId {
            return coordinatorName
        }
        return swarm.members.first(where: { $0.conversationId == activeConversationId })?.name
    }

    static func selectVisibleWorkers(
        _ workers: [SwarmMemberSnapshot],
        maxGuests: Int,
        focusedConversationId: String
    ) -> [SwarmMemberSnapshot] {
        guard workers.count > maxGuests else { return workers }
        let sorted = workers.enumerated().sorted { lhs, rhs in
            let lhsFocused = !focusedConversationId.isEmpty && lhs.element.conversationId == focusedConversationId
            let rhsFocused = !focusedConversationId.isEmpty && rhs.element.conversationId == focusedConversationId
            if lhsFocused != rhsFocused { return lhsFocused }
            let lhsWorking = lhs.element.activity == .working
            let rhsWorking = rhs.element.activity == .working
            if lhsWorking != rhsWorking { return lhsWorking }
            return lhs.offset < rhs.offset
        }
        return Array(sorted.prefix(maxGuests).map(\.element))
    }

    static func resolveGuestLiveActivity(
        for guest: inout SwarmPetMemberRuntime,
        input: ComposerStatusBarPetSwarmStepInput,
        dt: Double
    ) -> LiveActivityState {
        if !input.activeConversationId.isEmpty,
           guest.conversationId == input.activeConversationId,
           let liveActivity = input.activeConversationActivity {
            return liveActivity
        }
        guard guest.activity == .working else {
            return .idle
        }
        guest.workingPhaseTimer += dt
        let offset = Double(fnv1a64(guest.memberName) % 7) * 0.45
        let phase = (guest.workingPhaseTimer + offset).truncatingRemainder(dividingBy: 5.0)
        if phase < 2.2 { return .streaming }
        if phase < 4.1 { return .thinking }
        return .tool
    }

    static func resolveGuestStreamTps(
        for guest: SwarmPetMemberRuntime,
        activity: LiveActivityState,
        input: ComposerStatusBarPetSwarmStepInput
    ) -> Double {
        if !input.activeConversationId.isEmpty,
           guest.conversationId == input.activeConversationId,
           input.activeConversationActivity != nil {
            return input.activeConversationStreamTps
        }
        return activity == .streaming ? 48.0 * guest.speedFactor : 0
    }

    static func resolveReduceMotionGuestPose(
        for guest: SwarmPetMemberRuntime,
        input: ComposerStatusBarPetSwarmStepInput
    ) -> ComposerStatusBarPetPose {
        if !input.activeConversationId.isEmpty,
           guest.conversationId == input.activeConversationId,
           let liveActivity = input.activeConversationActivity {
            return liveActivity == .idle ? .sleep : .paw
        }
        return guest.activity == .working ? .paw : .sleep
    }

    /// 避开主宠及同场其他存活客宠已占用物种，为新成员分配唯一单宠伴侣（零撞衫）
    static func resolveUniqueCompanion(
        for memberName: String,
        avoiding used: Set<ComposerStatusBarPetCompanion>
    ) -> ComposerStatusBarPetCompanion {
        let singles = ComposerStatusBarPetCompanion.enabledCases.filter { !$0.isSleigh }
        let available = singles.filter { !used.contains($0) }
        let pool = available.isEmpty ? singles : available
        let hash = fnv1a64(memberName)
        return pool[Int(hash % UInt64(pool.count))]
    }

    /// 收集当前屋顶主宠与全部未退场客宠已占用的品种集合（始终排除用户选中的主宠品种）
    func collectUsedCompanions(
        excluding memberName: String?,
        hostState: ComposerStatusBarPetState
    ) -> Set<ComposerStatusBarPetCompanion> {
        var used = Set<ComposerStatusBarPetCompanion>()
        if hostState.activeCompanion.isEnabled && !hostState.activeCompanion.isSleigh {
            used.insert(hostState.activeCompanion)
        }
        for guest in guests where !guest.isExiting && guest.memberName != memberName {
            used.insert(guest.companion)
        }
        return used
    }

    /// 同步主宠/聚焦成员元数据并在首次展示多宠或切换焦点时短暂亮起主会话名牌
    mutating func syncCoordinatorAndFocusMetadata(
        swarm: SwarmSessionSnapshot,
        coordinatorName resolvedCoord: String,
        activeConversationId: String,
        hadActiveGuestsBefore: Bool,
        hostState: ComposerStatusBarPetState
    ) {
        coordinatorName = resolvedCoord
        let nextFocused = Self.resolveFocusedMemberName(
            in: swarm,
            activeConversationId: activeConversationId,
            coordinatorName: resolvedCoord
        )
        let hasActiveGuestsNow = guests.contains { !$0.isExiting }
        let focusChanged = focusedMemberName != nextFocused
        let enteredGuestPresence = !hadActiveGuestsBefore && hasActiveGuestsNow
        focusedMemberName = nextFocused

        let shouldRevealFocusTag = (focusChanged || enteredGuestPresence) && hasActiveGuestsNow
        guard shouldRevealFocusTag else { return }
        let quietSleepBaseline = hostState.pose == .sleep && guests.allSatisfy { $0.state.pose == .sleep }
        guard !quietSleepBaseline else { return }

        hostNameTagTimer = max(hostNameTagTimer, Self.defaultNameTagDuration)
        if let nextFocused,
           nextFocused != resolvedCoord,
           let idx = guests.firstIndex(where: { $0.memberName == nextFocused && !$0.isExiting }) {
            guests[idx].nameTagTimer = max(guests[idx].nameTagTimer, Self.defaultNameTagDuration)
        }
    }

    /// 将处于待命状态的宠物直接置为安静打盹态（错峰微调 Zzz 气泡计时）
    static func applySleepingBaseline(to state: inout ComposerStatusBarPetState, staggerKey: String) {
        state.pose = .sleep
        state.y = 0
        state.vy = 0
        state.speedCurrent = 0
        state.stretchTimer = 0
        state.idleTimer = ComposerStatusBarPetState.idleToSleepThresholdSec
            + ComposerStatusBarPetState.stretchDurationSec + 1.0
        state.floaterSpawnTimer = 0.25 + Double(fnv1a64("\(staggerKey)#zzz") % 10) * 0.10
    }

    /// 刚切换至 Swarm 会话时若协调者本身处于待命态，主宠同步立即进入打盹状态
    mutating func applyHostSleepOnSwarmSwitch(
        swarm: SwarmSessionSnapshot,
        hostState: inout ComposerStatusBarPetState
    ) {
        guard let coord = Self.resolveCoordinatorMember(in: swarm),
              coord.activity == .waiting,
              !hostState.isInteractingPose,
              hostState.activeTreat == nil,
              !hostState.isJumpingGap,
              !hostState.drawerBounce.isActive else {
            return
        }
        Self.applySleepingBaseline(to: &hostState, staggerKey: swarm.coordinatorConversationId)
    }

    /// 刷新已存在或正在钻回的客宠（支持退场中途平滑复位重新钻出）
    mutating func refreshExistingGuest(
        at idx: Int,
        worker: SwarmMemberSnapshot,
        hostState: ComposerStatusBarPetState
    ) {
        let wasWorking = guests[idx].activity == .working
        if guests[idx].isExiting {
            let ratio = 1.0 + guests[idx].spawnDropOffsetY / SwarmPetMemberRuntime.spawnRiseDepth
            guests[idx].emergeProgress = max(0.0, min(1.0, ratio))
        }
        guests[idx].activity = worker.activity
        guests[idx].conversationId = worker.conversationId
        guests[idx].isExiting = false
        guests[idx].exitProgress = 0.0
        guests[idx].alpha = 1.0
        if wasWorking && worker.activity == .waiting {
            guests[idx].state.idleTimer = max(
                guests[idx].state.idleTimer,
                ComposerStatusBarPetState.idleToSleepThresholdSec - 2.5
            )
        }
        let used = collectUsedCompanions(excluding: worker.name, hostState: hostState)
        if used.contains(guests[idx].companion) {
            guests[idx].companion = Self.resolveUniqueCompanion(for: worker.name, avoiding: used)
            guests[idx].state.activeCompanion = guests[idx].companion
            guests[idx].state.gaitProfile = guests[idx].companion.defaultGaitProfile
        }
    }
}
