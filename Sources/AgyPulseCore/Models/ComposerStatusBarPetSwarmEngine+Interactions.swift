import Foundation

/// 屋顶多宠编队交互事件消费、传信物飞行、近距碰头与全员广播呼应扩展
extension ComposerStatusBarPetSwarmState {
    @discardableResult
    mutating func consumeInteractions(
        swarm: SwarmSessionSnapshot?,
        hostState: inout ComposerStatusBarPetState,
        reduceMotion: Bool
    ) -> [SwarmInteractionEvent] {
        guard let swarm else { return [] }
        let headSeq = max(swarm.latestSeq, swarm.recentInteractions.map(\.seq).max() ?? 0)

        guard let cursor = lastConsumedSeq else {
            // 首帧对齐历史游标，避免冷启动瞬间回放旧消息
            lastConsumedSeq = headSeq
            return []
        }
        if headSeq < cursor {
            lastConsumedSeq = headSeq
            return []
        }

        let newEvents = swarm.recentInteractions
            .filter { $0.seq > cursor }
            .sorted { $0.seq < $1.seq }
        guard !newEvents.isEmpty else { return [] }
        lastConsumedSeq = max(cursor, newEvents.last?.seq ?? cursor)

        guard !reduceMotion else { return [] }
        for event in newEvents {
            dispatchInteractionEvent(event, hostState: &hostState)
        }
        return newEvents
    }

    mutating func stepProjectilesAndWaves(
        dt: Double,
        hostState: inout ComposerStatusBarPetState
    ) {
        broadcastWaves = broadcastWaves.compactMap { wave in
            var next = wave
            next.life -= dt
            guard next.life > 0 else { return nil }
            next.radius = next.maxRadius * (1.0 - next.life / max(0.01, next.maxLife))
            return next
        }

        var activeProjectiles: [SwarmPetProjectile] = []
        activeProjectiles.reserveCapacity(projectiles.count)
        for var projectile in projectiles {
            if let currentTargetX = positionX(for: projectile.targetName, hostState: hostState) {
                projectile.endX = currentTargetX
            }
            projectile.progress += dt / max(0.1, projectile.duration)
            if projectile.progress >= 1.0 {
                applyProjectileImpact(projectile, hostState: &hostState)
                continue
            }
            let t = projectile.progress
            projectile.x = projectile.startX + (projectile.endX - projectile.startX) * t
            projectile.y = sin(t * .pi) * projectile.arcHeight
            let spinRate = projectile.kind == .basketballPass ? 10.5 : 2.6
            projectile.spinAngle += dt * spinRate
            activeProjectiles.append(projectile)
        }
        projectiles = activeProjectiles
    }
}

private extension ComposerStatusBarPetSwarmState {
    mutating func dispatchInteractionEvent(
        _ event: SwarmInteractionEvent,
        hostState: inout ComposerStatusBarPetState
    ) {
        guard let senderX = positionX(for: event.sender, hostState: hostState),
              cooldownFor(memberName: event.sender) <= 0 else {
            return
        }

        switch event.kind {
        case .directMessage:
            handleDirectMessage(event, senderX: senderX, hostState: &hostState)
        case .briefSpawn:
            handleBriefSpawn(event, senderX: senderX, hostState: &hostState)
        case .broadcastAll, .broadcast:
            handleBroadcast(event, senderX: senderX, hostState: &hostState)
        }
    }

    mutating func handleDirectMessage(
        _ event: SwarmInteractionEvent,
        senderX: Double,
        hostState: inout ComposerStatusBarPetState
    ) {
        guard let targetName = event.targets.first(where: {
            positionX(for: $0, hostState: hostState) != nil
        }),
              let targetX = positionX(for: targetName, hostState: hostState) else {
            return
        }

        setCooldown(Self.memberInteractionCooldownSec, for: event.sender)
        highlightAndWake(memberName: event.sender, faceTowardX: targetX, hostState: &hostState)

        let distance = abs(senderX - targetX)
        if distance <= Self.closeMeetDistanceThreshold {
            triggerCloseMeet(
                senderName: event.sender,
                senderX: senderX,
                targetName: targetName,
                targetX: targetX,
                hostState: &hostState
            )
            return
        }

        guard projectiles.count < Self.maxInFlightProjectiles else { return }
        let kind = resolveProjectileKind(senderName: event.sender, event: event, hostState: hostState)
        let duration = min(0.85, max(0.42, distance / 260.0))
        let arcHeight = min(Self.maxProjectileArcHeight, max(16.0, 14.0 + distance * 0.08))
        projectiles.append(
            SwarmPetProjectile(
                kind: kind,
                senderName: event.sender,
                targetName: targetName,
                startX: senderX,
                endX: targetX,
                x: senderX,
                y: 8.0,
                progress: 0,
                duration: duration,
                arcHeight: arcHeight,
                spinAngle: 0,
                isCompletionHint: event.isCompletionHint
            )
        )
    }

    mutating func handleBriefSpawn(
        _ event: SwarmInteractionEvent,
        senderX: Double,
        hostState: inout ComposerStatusBarPetState
    ) {
        setCooldown(Self.memberInteractionCooldownSec, for: event.sender)
        mutateMemberState(named: event.sender, hostState: &hostState) { state in
            Self.wakeMemberState(&state)
            state.squashX = 0.90
            state.squashY = 1.14
            state.floaters.append(
                ComposerStatusBarPetFloater(
                    kind: .bang, x: state.x, y: max(24.0, state.y + 24.0),
                    vx: 0, vy: 15, life: 0.85, maxLife: 0.85
                )
            )
        }
        setNameTagTimer(Self.defaultNameTagDuration, for: event.sender)

        for target in event.targets {
            setNameTagTimer(Self.defaultNameTagDuration, for: target)
            mutateMemberState(named: target, hostState: &hostState) { state in
                state.direction = senderX >= state.x ? 1 : -1
                state.floaters.append(
                    ComposerStatusBarPetFloater(
                        kind: .sparkle, x: state.x, y: max(22.0, state.y + 22.0),
                        vx: 0, vy: 14, life: 0.8, maxLife: 0.8
                    )
                )
            }
        }
    }

    mutating func handleBroadcast(
        _ event: SwarmInteractionEvent,
        senderX: Double,
        hostState: inout ComposerStatusBarPetState
    ) {
        setCooldown(Self.memberInteractionCooldownSec, for: event.sender)
        setNameTagTimer(Self.defaultNameTagDuration, for: event.sender)
        broadcastWaves.append(
            SwarmPetBroadcastWave(x: senderX, radius: 4.0, maxRadius: 56.0, life: 0.65, maxLife: 0.65)
        )

        if event.sender != coordinatorName {
            respondToBroadcast(memberName: coordinatorName, senderX: senderX, hostState: &hostState)
        }
        for idx in guests.indices where !guests[idx].isExiting && guests[idx].memberName != event.sender {
            let guestName = guests[idx].memberName
            respondToBroadcast(memberName: guestName, senderX: senderX, hostState: &hostState)
        }
    }

    mutating func respondToBroadcast(
        memberName: String,
        senderX: Double,
        hostState: inout ComposerStatusBarPetState
    ) {
        mutateMemberState(named: memberName, hostState: &hostState) { state in
            Self.wakeMemberState(&state)
            state.direction = senderX >= state.x ? 1 : -1
            state.squashX = 1.10
            state.squashY = 0.90
            state.happyTimer = max(state.happyTimer, 0.75)
            state.floaters.append(
                ComposerStatusBarPetFloater(
                    kind: .note, x: state.x + state.direction * 4.0, y: max(22.0, state.y + 22.0),
                    vx: state.direction * 2.5, vy: 16, life: 0.85, maxLife: 0.85
                )
            )
        }
    }

    mutating func triggerCloseMeet(
        senderName: String,
        senderX: Double,
        targetName: String,
        targetX: Double,
        hostState: inout ComposerStatusBarPetState
    ) {
        applyMeetPause(memberName: senderName, pause: Self.closeMeetPauseDuration)
        applyMeetPause(memberName: targetName, pause: Self.closeMeetPauseDuration)
        setNameTagTimer(Self.defaultNameTagDuration, for: senderName)
        setNameTagTimer(Self.defaultNameTagDuration, for: targetName)

        mutateMemberState(named: senderName, hostState: &hostState) { state in
            Self.wakeMemberState(&state)
            state.direction = targetX >= state.x ? 1 : -1
            state.squashX = 1.12
            state.squashY = 0.88
            state.floaters.append(
                ComposerStatusBarPetFloater(
                    kind: .sparkle, x: (senderX + targetX) * 0.5, y: max(22.0, state.y + 22.0),
                    vx: 0, vy: 15, life: 0.8, maxLife: 0.8
                )
            )
        }
        mutateMemberState(named: targetName, hostState: &hostState) { state in
            Self.wakeMemberState(&state)
            state.direction = senderX >= state.x ? 1 : -1
            state.squashX = 1.12
            state.squashY = 0.88
            state.floaters.append(
                ComposerStatusBarPetFloater(
                    kind: .note, x: state.x, y: max(22.0, state.y + 22.0),
                    vx: state.direction * 2.0, vy: 15, life: 0.8, maxLife: 0.8
                )
            )
        }
    }

    mutating func applyProjectileImpact(
        _ projectile: SwarmPetProjectile,
        hostState: inout ComposerStatusBarPetState
    ) {
        let senderX = positionX(for: projectile.senderName, hostState: hostState) ?? projectile.startX
        setNameTagTimer(Self.defaultNameTagDuration, for: projectile.targetName)
        mutateMemberState(named: projectile.targetName, hostState: &hostState) { state in
            let wasSleeping = state.pose == .sleep || state.pose == .stretch
            Self.wakeMemberState(&state)
            state.direction = senderX >= state.x ? 1 : -1
            if wasSleeping {
                state.pose = .falling
                state.y = max(state.y, 5.0)
                state.vy = -55.0
                state.squashX = 0.88
                state.squashY = 1.16
                state.floaters.append(
                    ComposerStatusBarPetFloater(
                        kind: .bang, x: state.x, y: 26, vx: 0, vy: 16, life: 0.8, maxLife: 0.8
                    )
                )
            } else {
                state.happyTimer = max(state.happyTimer, 1.0)
                state.squashX = 1.14
                state.squashY = 0.86
                let kind: ComposerStatusBarPetFloaterKind = projectile.isCompletionHint ? .sparkle : .heart
                state.floaters.append(
                    ComposerStatusBarPetFloater(
                        kind: kind, x: state.x + state.direction * 4.0, y: max(22.0, state.y + 22.0),
                        vx: state.direction * 2.5, vy: 17, life: 0.95, maxLife: 0.95
                    )
                )
            }
        }
    }

    func resolveProjectileKind(
        senderName: String,
        event: SwarmInteractionEvent,
        hostState: ComposerStatusBarPetState
    ) -> SwarmPetProjectileKind {
        let senderCompanion: ComposerStatusBarPetCompanion?
        if senderName == coordinatorName {
            senderCompanion = hostState.activeCustomPet == nil ? hostState.activeCompanion : nil
        } else {
            senderCompanion = guests.first(where: { $0.memberName == senderName })?.companion
        }
        if senderCompanion == .basketballChick {
            return .basketballPass
        }
        if senderName != coordinatorName && event.isCompletionHint {
            return .starEnvelope
        }
        return .paperPlane
    }

    func positionX(for memberName: String, hostState: ComposerStatusBarPetState) -> Double? {
        if memberName == coordinatorName {
            return hostState.x
        }
        return guests.first(where: { $0.memberName == memberName && !$0.isExiting })?.state.x
    }

    func cooldownFor(memberName: String) -> Double {
        if memberName == coordinatorName {
            return hostInteractionCooldown
        }
        return guests.first(where: { $0.memberName == memberName })?.interactionCooldown ?? 0
    }

    mutating func setCooldown(_ seconds: Double, for memberName: String) {
        if memberName == coordinatorName {
            hostInteractionCooldown = seconds
            return
        }
        if let idx = guests.firstIndex(where: { $0.memberName == memberName }) {
            guests[idx].interactionCooldown = seconds
        }
    }

    mutating func setNameTagTimer(_ seconds: Double, for memberName: String) {
        if memberName == coordinatorName {
            hostNameTagTimer = max(hostNameTagTimer, seconds)
            return
        }
        if let idx = guests.firstIndex(where: { $0.memberName == memberName }) {
            guests[idx].nameTagTimer = max(guests[idx].nameTagTimer, seconds)
        }
    }

    mutating func applyMeetPause(memberName: String, pause: Double) {
        if memberName == coordinatorName {
            hostMeetPauseTimer = max(hostMeetPauseTimer, pause)
            return
        }
        if let idx = guests.firstIndex(where: { $0.memberName == memberName }) {
            guests[idx].meetPauseTimer = max(guests[idx].meetPauseTimer, pause)
        }
    }

    mutating func highlightAndWake(
        memberName: String,
        faceTowardX: Double,
        hostState: inout ComposerStatusBarPetState
    ) {
        setNameTagTimer(Self.defaultNameTagDuration, for: memberName)
        mutateMemberState(named: memberName, hostState: &hostState) { state in
            Self.wakeMemberState(&state)
            state.direction = faceTowardX >= state.x ? 1 : -1
        }
    }

    mutating func mutateMemberState(
        named memberName: String,
        hostState: inout ComposerStatusBarPetState,
        _ mutate: (inout ComposerStatusBarPetState) -> Void
    ) {
        if memberName == coordinatorName {
            mutate(&hostState)
            return
        }
        if let idx = guests.firstIndex(where: { $0.memberName == memberName && !$0.isExiting }) {
            mutate(&guests[idx].state)
        }
    }

    static func wakeMemberState(_ state: inout ComposerStatusBarPetState) {
        state.idleTimer = 0
        state.stretchTimer = 0
        state.floaters.removeAll { $0.kind == .zzz }
    }
}
