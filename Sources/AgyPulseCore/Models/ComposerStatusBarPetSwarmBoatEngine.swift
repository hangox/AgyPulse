import Foundation

/// Swarm「中国龙舟 + Leader 船头擂鼓 + 聚光灯点名」纯状态机步进扩展
extension ComposerStatusBarPetSwarmState {
    /// 判定当前会话是否应展示组队共乘载具：原生 `/swarm` 永远展示（活跃/宽限期内），普通 `.subagents` 仅 ≥2 个并发子代理才展示
    static func shouldShowTeamVehicle(for swarm: SwarmSessionSnapshot?) -> Bool {
        guard let swarm else { return false }
        if swarm.mode == .swarm {
            return true
        }
        let workingSubs = swarm.members.filter {
            !$0.isKilled && $0.role != "coordinator" && $0.activity == .working
        }
        return workingSubs.count >= 2
    }

    mutating func stepBoat(
        input: ComposerStatusBarPetSwarmStepInput,
        barWidth: Double,
        hostState: inout ComposerStatusBarPetState,
        newInteractions: [SwarmInteractionEvent]
    ) {
        let dt = min(0.05, max(0.001, input.dt.isFinite ? input.dt : 0.016))
        boat.clockSec += dt

        guard Self.shouldShowTeamVehicle(for: input.swarm) else {
            stepBoatWithoutTeam(dt: dt, barWidth: barWidth, input: input, hostState: &hostState)
            return
        }
        stepBoatWithTeam(
            dt: dt, barWidth: barWidth, input: input, hostState: hostState, newInteractions: newInteractions
        )
    }

    private mutating func stepBoatWithoutTeam(
        dt: Double,
        barWidth: Double,
        input: ComposerStatusBarPetSwarmStepInput,
        hostState: inout ComposerStatusBarPetState
    ) {
        let activeConvId = input.activeConversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard boat.isVisible else {
            observeSoloSession(conversationId: activeConvId, dt: dt)
            return
        }
        if !activeConvId.isEmpty, let boatCoord = activeBoatCoordinatorId, !boatCoord.isEmpty {
            let stayedInSameSwarm = activeConvId == boatCoord
                || boat.seats.contains { $0.conversationId == activeConvId }
            if !stayedInSameSwarm {
                // 切到其他普通单人会话时直接静默收起龙舟，不误播同一会话解散退场动画
                resetBoatState()
                observeSoloSession(conversationId: activeConvId, dt: 0)
                return
            }
        }
        stepBoatExit(
            dt: dt, barWidth: barWidth, petScale: input.petScale,
            reduceMotion: input.reduceMotion, hostState: &hostState
        )
        if !boat.isVisible, !activeConvId.isEmpty {
            observeSoloSession(conversationId: activeConvId, dt: 0)
        }
    }

    private mutating func stepBoatWithTeam(
        dt: Double,
        barWidth: Double,
        input: ComposerStatusBarPetSwarmStepInput,
        hostState: ComposerStatusBarPetState,
        newInteractions: [SwarmInteractionEvent]
    ) {
        let wasVisible = boat.isVisible
        let wasHiddenOrExiting = !boat.isVisible || boat.transitionPhase == .exiting
        let incomingCoordId = input.swarm?.coordinatorConversationId.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if !wasHiddenOrExiting, handleTeamSwitchIfNeeded(incomingCoordId: incomingCoordId) {
            syncBoatSeats(input: input, hostState: hostState, dt: dt)
            stepDragonBoatActivePhase(dt: dt, barWidth: barWidth, input: input)
        } else if wasHiddenOrExiting {
            syncBoatSeats(input: input, hostState: hostState, dt: dt)
            let animateEntry = shouldAnimateDragonBoatEntry(input: input, incomingCoordId: incomingCoordId)
            beginDragonBoatEntry(BoatEntryRequest(
                wasVisible: wasVisible, dt: dt, barWidth: barWidth,
                hostState: hostState, input: input, animateEntry: animateEntry
            ))
        } else {
            syncBoatSeats(input: input, hostState: hostState, dt: dt)
            stepDragonBoatActivePhase(dt: dt, barWidth: barWidth, input: input)
        }

        activeBoatCoordinatorId = incomingCoordId.isEmpty ? nil : incomingCoordId
        observedSoloConversationId = nil
        observedSoloStableSec = 0

        updateSeatWorldCoordinates(petScale: input.petScale)
        let pendingInteractions = boat.transitionPhase == .cruising ? newInteractions : []
        consumeBoatSpotlightsAndSweeps(dt: dt, newInteractions: pendingInteractions, reduceMotion: input.reduceMotion)
    }

    private mutating func handleTeamSwitchIfNeeded(incomingCoordId: String) -> Bool {
        guard let prevCoord = activeBoatCoordinatorId,
              !prevCoord.isEmpty,
              !incomingCoordId.isEmpty,
              prevCoord != incomingCoordId else {
            return false
        }
        boat.activeSweeps.removeAll()
        boat.ripples.removeAll()
        boat.drumWaves.removeAll()
        boat.lastDrumBeatIndex = -1
        boat.transitionPhase = .cruising
        boat.visibility = 1.0
        return true
    }

    private func shouldAnimateDragonBoatEntry(
        input: ComposerStatusBarPetSwarmStepInput,
        incomingCoordId: String
    ) -> Bool {
        guard !input.reduceMotion else { return false }
        let activeConvId = input.activeConversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        if activeConvId.isEmpty {
            return true
        }
        if let prevSolo = observedSoloConversationId,
           !prevSolo.isEmpty,
           observedSoloStableSec >= Self.soloToSwarmAnimateMinStableSec {
            let matchesActive = prevSolo == activeConvId
            let matchesCoord = !incomingCoordId.isEmpty && prevSolo == incomingCoordId
            let matchesMember = input.swarm?.members.contains { $0.conversationId == prevSolo } == true
            if matchesActive || matchesCoord || matchesMember {
                return true
            }
        }
        if boat.transitionPhase == .exiting,
           let prevCoord = activeBoatCoordinatorId,
           !prevCoord.isEmpty,
           prevCoord == incomingCoordId {
            return true
        }
        return false
    }

    mutating func consumeBoatSpotlightsAndSweeps(
        dt: Double,
        newInteractions: [SwarmInteractionEvent],
        reduceMotion: Bool
    ) {
        if !reduceMotion {
            for event in newInteractions {
                dispatchBoatInteraction(event)
            }
        }
        boat.activeSweeps = boat.activeSweeps.compactMap { sweep in
            var next = sweep
            next.elapsed += dt
            return next.elapsed < next.duration ? next : nil
        }
        boat.ripples = boat.ripples.compactMap { ripple in
            var next = ripple
            next.elapsed += dt
            return next.elapsed < next.duration ? next : nil
        }
    }
}

private extension ComposerStatusBarPetSwarmState {
    struct BoatSeatBuildSpec {
        let memberName: String
        let role: String
        let conversationId: String
        let companion: ComposerStatusBarPetCompanion
        let isHost: Bool
        let isCustomHostPet: Bool
        let work: ResolvedSeatWork
        let localOffsetX: Double
        let prev: SwarmBoatSeat?
        let isFocused: Bool
    }

    struct ResolvedSeatWork {
        let activity: SwarmMemberActivity
        let kind: SwarmMemberWorkKind
        let label: String
    }

    mutating func syncBoatSeats(
        input: ComposerStatusBarPetSwarmStepInput,
        hostState: ComposerStatusBarPetState,
        dt: Double
    ) {
        let prevByName = Dictionary(uniqueKeysWithValues: boat.seats.map { ($0.memberName, $0) })
        let activeGuests = guests.filter { !$0.isExiting }
        let totalCount = 1 + activeGuests.count
        let metrics = SwarmDragonBoatMetrics.compute(crewCount: totalCount)
        boat.seatSpacing = metrics.seatSpacing
        boat.hullWidth = metrics.totalWidth
        boat.drumLocalX = metrics.drumLocalX

        let leaderLocalX = metrics.seatLocalXs.first ?? 0.0
        var nextSeats: [SwarmBoatSeat] = [
            buildHostSeat(
                input: input,
                hostState: hostState,
                localOffsetX: leaderLocalX,
                prevByName: prevByName,
                dt: dt
            )
        ]

        let snapshotByName = Dictionary(
            (input.swarm?.members ?? []).map { ($0.name, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        for (idx, guest) in activeGuests.enumerated() {
            let seatIdx = idx + 1
            let offsetX = seatIdx < metrics.seatLocalXs.count ? metrics.seatLocalXs[seatIdx] : 0.0
            let snap = snapshotByName[guest.memberName]
            let work = resolveSeatWork(snapshot: snap, fallbackActivity: guest.activity, input: input)
            nextSeats.append(
                makeSeat(
                    BoatSeatBuildSpec(
                        memberName: guest.memberName,
                        role: snap?.role ?? "worker",
                        conversationId: guest.conversationId,
                        companion: guest.companion,
                        isHost: false,
                        isCustomHostPet: false,
                        work: work,
                        localOffsetX: offsetX,
                        prev: prevByName[guest.memberName],
                        isFocused: focusedMemberName == guest.memberName
                    ),
                    dt: dt,
                    reduceMotion: input.reduceMotion
                )
            )
        }
        boat.seats = nextSeats
    }

    func buildHostSeat(
        input: ComposerStatusBarPetSwarmStepInput,
        hostState: ComposerStatusBarPetState,
        localOffsetX: Double,
        prevByName: [String: SwarmBoatSeat],
        dt: Double
    ) -> SwarmBoatSeat {
        let coordSnapshot = input.swarm.flatMap { Self.resolveCoordinatorMember(in: $0) }
        let coordWork = resolveSeatWork(
            snapshot: coordSnapshot,
            fallbackActivity: hostState.pose == .sleep ? .waiting : .working,
            input: input
        )
        return makeSeat(
            BoatSeatBuildSpec(
                memberName: coordinatorName,
                role: "coordinator",
                conversationId: coordSnapshot?.conversationId ?? trackedCoordinatorConversationId ?? "",
                companion: hostState.activeCompanion,
                isHost: true,
                isCustomHostPet: hostState.activeCustomPet != nil,
                work: coordWork,
                localOffsetX: localOffsetX,
                prev: prevByName[coordinatorName],
                isFocused: focusedMemberName == coordinatorName
            ),
            dt: dt,
            reduceMotion: input.reduceMotion
        )
    }

    func resolveSeatWork(
        snapshot: SwarmMemberSnapshot?,
        fallbackActivity: SwarmMemberActivity,
        input: ComposerStatusBarPetSwarmStepInput
    ) -> ResolvedSeatWork {
        let activity = snapshot?.activity ?? fallbackActivity
        guard activity == .working else {
            return ResolvedSeatWork(activity: activity, kind: .idle, label: "")
        }
        if let snapshot, snapshot.workKind != .idle {
            return ResolvedSeatWork(activity: .working, kind: snapshot.workKind, label: snapshot.workLabel)
        }
        if !input.activeConversationId.isEmpty,
           let snapshot,
           snapshot.conversationId == input.activeConversationId,
           let liveState = input.activeConversationActivity {
            switch liveState {
            case .streaming:
                return ResolvedSeatWork(activity: .working, kind: .streaming, label: L10n.tr("流式输出", en: "Streaming"))
            case .tool, .compacting:
                return ResolvedSeatWork(activity: .working, kind: .tool, label: L10n.tr("执行工具", en: "Running tool"))
            case .thinking:
                return ResolvedSeatWork(activity: .working, kind: .thinking, label: L10n.tr("思考规划", en: "Thinking"))
            case .idle:
                break
            }
        }
        return ResolvedSeatWork(activity: .working, kind: .streaming, label: L10n.tr("处理任务", en: "Working"))
    }

    func makeSeat(_ spec: BoatSeatBuildSpec, dt: Double, reduceMotion: Bool) -> SwarmBoatSeat {
        let targetSpot = spec.work.activity == .working ? 1.0 : 0.0
        let prevSpot = spec.prev?.spotlightAlpha ?? targetSpot
        let nextSpot = reduceMotion ? targetSpot : prevSpot + (targetSpot - prevSpot) * min(1.0, dt * 8.5)
        var nextBounce = max(0.0, (spec.prev?.popBounce ?? 0.0) - dt * 2.6)
        if let prev = spec.prev, prev.activity != .working && spec.work.activity == .working && !reduceMotion {
            nextBounce = 0.85
        }
        let nextPaw = spec.work.activity == .working && !reduceMotion
            ? (spec.prev?.pawPhase ?? 0.0) + dt * 15.0
            : 0.0

        return SwarmBoatSeat(
            memberName: spec.memberName,
            role: spec.role,
            conversationId: spec.conversationId,
            companion: spec.companion,
            isHost: spec.isHost,
            isCustomHostPet: spec.isCustomHostPet,
            activity: spec.work.activity,
            workKind: spec.work.kind,
            workLabel: spec.work.label,
            localOffsetX: spec.localOffsetX,
            worldX: boat.worldX(forLocalOffsetX: spec.localOffsetX, petScale: 1.0),
            spotlightAlpha: nextSpot,
            popBounce: nextBounce,
            pawPhase: nextPaw,
            isFocused: spec.isFocused
        )
    }

    mutating func dispatchBoatInteraction(_ event: SwarmInteractionEvent) {
        guard let senderSeat = boat.seats.first(where: { $0.memberName == event.sender }) else {
            return
        }
        switch event.kind {
        case .directMessage, .briefSpawn:
            for targetName in event.targets {
                guard let targetIdx = boat.seats.firstIndex(where: { $0.memberName == targetName }) else {
                    continue
                }
                let targetSeat = boat.seats[targetIdx]
                let resolvedKind: SwarmMemberWorkKind = targetSeat.workKind == .idle ? .streaming : targetSeat.workKind
                if boat.activeSweeps.count < SwarmBoatState.maxActiveSweeps {
                    boat.activeSweeps.append(
                        SwarmSpotlightSweep(
                            senderName: senderSeat.memberName,
                            targetName: targetSeat.memberName,
                            fromOffsetX: senderSeat.localOffsetX,
                            toOffsetX: targetSeat.localOffsetX,
                            workKind: resolvedKind
                        )
                    )
                }
                boat.seats[targetIdx].popBounce = 1.0
                boat.ripples.append(
                    SwarmSpotlightRipple(
                        memberName: targetSeat.memberName, localOffsetX: targetSeat.localOffsetX, workKind: resolvedKind
                    )
                )
                break
            }
        case .broadcastAll, .broadcast:
            for idx in boat.seats.indices {
                boat.seats[idx].popBounce = max(boat.seats[idx].popBounce, 0.72)
            }
            boat.ripples.append(
                SwarmSpotlightRipple(
                    memberName: senderSeat.memberName,
                    localOffsetX: senderSeat.localOffsetX,
                    workKind: senderSeat.workKind == .idle ? .streaming : senderSeat.workKind
                )
            )
        }
    }
}
