import Foundation

/// 龙舟「Leader 先擂鼓·队友接力登舟」入场/退场转场与平稳巡航物理扩展
extension ComposerStatusBarPetSwarmState {
    static let soloToSwarmAnimateMinStableSec: Double = 0.45

    struct BoatEntryRequest {
        let wasVisible: Bool
        let dt: Double
        let barWidth: Double
        let hostState: ComposerStatusBarPetState
        let input: ComposerStatusBarPetSwarmStepInput
        let animateEntry: Bool
    }

    /// 在纯单人会话或切换至普通会话时累计稳定观察时间（防止切会话短暂延迟误判为原地开启 Swarm）
    public mutating func observeSoloSession(conversationId: String, dt: Double) {
        let trimmed = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if observedSoloConversationId == trimmed {
            observedSoloStableSec = min(10.0, observedSoloStableSec + max(0.0, dt))
        } else {
            observedSoloConversationId = trimmed
            observedSoloStableSec = 0
        }
    }

    /// 判定指定会话 ID 是否属于当前正在展示的龙舟队伍（含 Coordinator 或任一船员子会话）
    public func belongsToActiveBoat(conversationId: String) -> Bool {
        let trimmed = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if let boatCoord = activeBoatCoordinatorId, !boatCoord.isEmpty, trimmed == boatCoord {
            return true
        }
        return boat.seats.contains { $0.conversationId == trimmed }
    }

    /// 主动请求当前龙舟播放收队退场动画（用于关闭开关或退出演示剧场）
    public mutating func requestBoatExit(
        reduceMotion: Bool,
        barWidth: Double,
        hostState: inout ComposerStatusBarPetState
    ) {
        guard boat.isVisible else {
            resetBoatState()
            return
        }
        if reduceMotion {
            syncHostLandingBeforeReset(barWidth: barWidth, reduceMotion: true, hostState: &hostState)
            resetBoatState()
            return
        }
        boat.isForcedExit = true
        if boat.transitionPhase != .exiting {
            boat.transitionPhase = .exiting
            boat.transitionElapsed = 0
            boat.activeExitDuration = SwarmBoatState.effectiveExitDuration(crewCount: boat.seats.count)
            boat.speed = 0
            boat.pitch = 0
            boat.isJumpingGap = false
            boat.jumpY = 0
            boat.jumpProgress = 0
        }
        projectiles.removeAll()
        broadcastWaves.removeAll()
        overflowCount = 0
        for idx in guests.indices {
            guests[idx].isExiting = true
        }
    }

    mutating func beginDragonBoatEntry(_ request: BoatEntryRequest) {
        let ps = max(0.75, min(2.0, request.input.petScale))
        boat.isVisible = true
        boat.isForcedExit = false
        boat.activeEnterDuration = SwarmBoatState.effectiveEnterDuration(crewCount: boat.seats.count)
        boat.speed = 0
        boat.pitch = 0
        boat.isJumpingGap = false
        boat.jumpY = 0
        boat.jumpProgress = 0
        boat.drumWaves.removeAll()
        boat.lastDrumBeatIndex = -1

        if !request.wasVisible {
            boat.direction = 1
            let leaderOffset = boat.seats.first?.localOffsetX ?? 0.0
            let desiredCX = request.hostState.x - leaderOffset * ps
            boat.centerX = clampBoatCenter(
                desiredCX, barWidth: request.barWidth, hullWidth: boat.hullWidth, petScale: ps
            )
        }

        if request.input.reduceMotion || !request.animateEntry {
            boat.transitionPhase = .cruising
            boat.transitionElapsed = boat.activeEnterDuration
            boat.visibility = 1.0
            if request.input.reduceMotion {
                boat.centerX = resolveReduceMotionCenter(barWidth: request.barWidth, input: request.input)
            }
            return
        }

        boat.transitionPhase = .entering
        boat.transitionElapsed = request.dt
        boat.visibility = min(1.0, boat.transitionProgress / 0.26)
    }

    mutating func stepDragonBoatActivePhase(
        dt: Double,
        barWidth: Double,
        input: ComposerStatusBarPetSwarmStepInput
    ) {
        if boat.transitionPhase == .entering {
            if input.reduceMotion {
                boat.transitionPhase = .cruising
                boat.transitionElapsed = boat.activeEnterDuration
                boat.visibility = 1.0
                boat.centerX = resolveReduceMotionCenter(barWidth: barWidth, input: input)
                return
            }
            boat.transitionElapsed += dt
            let progress = boat.transitionProgress
            boat.visibility = min(1.0, progress / 0.26)
            boat.speed = 0
            boat.pitch = 0
            stepDrumWaves(dt: dt, isDrumming: progress >= 0.20, reduceMotion: false)
            if boat.transitionElapsed >= boat.activeEnterDuration {
                boat.transitionPhase = .cruising
                boat.visibility = 1.0
            }
            return
        }

        boat.transitionPhase = .cruising
        boat.visibility = 1.0
        stepBoatCruisePhysics(dt: dt, barWidth: barWidth, input: input)
        let anyWorking = boat.seats.contains { $0.activity == .working }
        stepDrumWaves(dt: dt, isDrumming: anyWorking, reduceMotion: input.reduceMotion)
    }

    mutating func stepBoatExit(
        dt: Double,
        barWidth: Double,
        petScale: Double,
        reduceMotion: Bool,
        hostState: inout ComposerStatusBarPetState
    ) {
        guard boat.isVisible else { return }
        if reduceMotion {
            syncHostLandingBeforeReset(barWidth: barWidth, reduceMotion: true, hostState: &hostState)
            resetBoatState()
            return
        }
        if boat.transitionPhase != .exiting {
            boat.transitionPhase = .exiting
            boat.transitionElapsed = 0
            boat.activeExitDuration = SwarmBoatState.effectiveExitDuration(crewCount: boat.seats.count)
            boat.speed = 0
            boat.pitch = 0
            boat.isJumpingGap = false
            boat.jumpY = 0
            boat.jumpProgress = 0
        }
        boat.transitionElapsed += dt
        let progress = boat.transitionProgress
        boat.visibility = progress <= 0.52
            ? 1.0
            : max(0.0, 1.0 - easeInOutCubic((progress - 0.52) / 0.48))
        stepDrumWaves(dt: dt, isDrumming: false, reduceMotion: false)
        consumeBoatSpotlightsAndSweeps(dt: dt, newInteractions: [], reduceMotion: false)
        updateSeatWorldCoordinates(petScale: petScale)

        if boat.transitionElapsed >= boat.activeExitDuration {
            syncHostLandingBeforeReset(barWidth: barWidth, reduceMotion: false, hostState: &hostState)
            resetBoatState()
        }
    }

    mutating func resetBoatState() {
        boat.isVisible = false
        boat.visibility = 0
        boat.transitionPhase = .hidden
        boat.transitionElapsed = 0
        boat.activeExitDuration = SwarmBoatState.exitDuration
        boat.isForcedExit = false
        boat.speed = 0
        boat.pitch = 0
        boat.seats.removeAll()
        boat.activeSweeps.removeAll()
        boat.ripples.removeAll()
        boat.drumWaves.removeAll()
        boat.lastDrumBeatIndex = -1
        boat.isJumpingGap = false
        boat.jumpY = 0
        boat.jumpProgress = 0
        boat.shakeTimer = 0
        activeBoatCoordinatorId = nil
    }

    mutating func updateSeatWorldCoordinates(petScale: Double) {
        for idx in boat.seats.indices {
            boat.seats[idx].worldX = boat.worldX(
                forLocalOffsetX: boat.seats[idx].localOffsetX,
                petScale: petScale
            )
        }
    }

    func clampBoatCenter(_ rawX: Double, barWidth: Double, hullWidth: Double, petScale: Double) -> Double {
        let ps = max(0.75, min(2.0, petScale))
        let halfW = hullWidth * 0.5 * ps
        let minCX = min(barWidth * 0.5, halfW + 14.0)
        let maxCX = max(barWidth * 0.5, barWidth - halfW - 14.0)
        return min(maxCX, max(minCX, rawX))
    }
}

private extension ComposerStatusBarPetSwarmState {
    mutating func stepBoatCruisePhysics(
        dt: Double,
        barWidth: Double,
        input: ComposerStatusBarPetSwarmStepInput
    ) {
        let ps = max(0.75, min(2.0, input.petScale))
        let halfW = boat.hullWidth * 0.5 * ps
        let minCX = min(barWidth * 0.5, halfW + 14.0)
        let maxCX = max(barWidth * 0.5, barWidth - halfW - 14.0)

        let hasBlocked = boat.seats.contains { $0.workKind == .blocked }
        if hasBlocked && boat.shakeTimer <= 0 && !input.reduceMotion {
            boat.shakeTimer = 0.45
        } else if boat.shakeTimer > 0 {
            boat.shakeTimer = max(0.0, boat.shakeTimer - dt)
        }

        // 平稳龙舟红线：任何时候保持 0 船身倾斜
        boat.pitch = 0

        if input.reduceMotion {
            boat.centerX = resolveReduceMotionCenter(barWidth: barWidth, input: input)
            boat.speed = 0
            boat.jumpY = 0
            boat.jumpProgress = 0
            boat.isJumpingGap = false
            return
        }

        let activeCount = boat.seats.filter { $0.activity == .working }.count
        let targetSpeed = activeCount > 0 ? min(58.0, 22.0 + Double(activeCount) * 11.0) : (hasBlocked ? 8.0 : 5.0)
        boat.speed += (targetSpeed - boat.speed) * min(1.0, dt * 4.0)
        boat.centerX += boat.directionSign * boat.speed * dt
        if boat.centerX >= maxCX {
            boat.centerX = maxCX
            boat.direction = -1
        } else if boat.centerX <= minCX {
            boat.centerX = minCX
            boat.direction = 1
        }

        stepBoatSplitGapJump(dt: dt, splitGap: input.splitGap)
        boat.bobPhase += dt * (activeCount > 0 ? 2.4 : 1.4)
    }

    mutating func stepBoatSplitGapJump(dt: Double, splitGap: ComposerStatusBarSplitGap?) {
        if let gap = splitGap, !boat.isJumpingGap && boat.speed > 7.0 {
            let gapCenter = Double(gap.gapCenterXInBar)
            if abs(boat.centerX - gapCenter) < 22.0 {
                boat.isJumpingGap = true
                boat.jumpProgress = 0
            }
        }
        if boat.isJumpingGap {
            boat.jumpProgress += dt / 0.56
            if boat.jumpProgress >= 1.0 {
                boat.isJumpingGap = false
                boat.jumpProgress = 0
                boat.jumpY = 0
            } else {
                boat.jumpY = sin(boat.jumpProgress * .pi) * 10.0
            }
        } else {
            boat.jumpY *= 0.85
        }
    }

    mutating func stepDrumWaves(dt: Double, isDrumming: Bool, reduceMotion: Bool) {
        if isDrumming && !reduceMotion {
            let beatIndex = Int(floor((boat.clockSec * 4.8) / .pi))
            if beatIndex != boat.lastDrumBeatIndex {
                boat.lastDrumBeatIndex = beatIndex
                if boat.drumWaves.count < SwarmBoatState.maxDrumWaves {
                    boat.drumWaves.append(SwarmDrumWave())
                }
            }
        }
        boat.drumWaves = boat.drumWaves.compactMap { wave in
            var next = wave
            next.elapsed += dt
            return next.elapsed < next.duration ? next : nil
        }
    }

    mutating func syncHostLandingBeforeReset(
        barWidth: Double,
        reduceMotion: Bool,
        hostState: inout ComposerStatusBarPetState
    ) {
        guard let leaderSeat = boat.seats.first else { return }
        hostState.x = min(max(24.0, leaderSeat.worldX), max(24.0, barWidth - 24.0))
        hostState.y = 0
        hostState.direction = boat.directionSign
        hostState.speedCurrent = 0
        hostState.isJumpingGap = false
        hostState.pose = .sit
        hostState.idleTimer = 0
        if !reduceMotion {
            hostState.squashX = 1.12
            hostState.squashY = 0.88
            hostState.spawnLandingDust(at: hostState.x)
        }
    }

    func resolveReduceMotionCenter(barWidth: Double, input: ComposerStatusBarPetSwarmStepInput) -> Double {
        let ps = max(0.75, min(2.0, input.petScale))
        let halfW = boat.hullWidth * 0.5 * ps
        let minCX = min(barWidth * 0.5, halfW + 14.0)
        let maxCX = max(barWidth * 0.5, barWidth - halfW - 14.0)
        let mid = barWidth * 0.5
        guard let gap = input.splitGap else { return min(maxCX, max(minCX, mid)) }
        let gapMin = Double(gap.gapMinXInBar) - halfW - 8.0
        let gapMax = Double(gap.gapMaxXInBar) + halfW + 8.0
        if mid >= gapMin && mid <= gapMax {
            if gapMin >= minCX { return max(minCX, gapMin) }
            if gapMax <= maxCX { return min(maxCX, gapMax) }
        }
        return min(maxCX, max(minCX, mid))
    }

    func easeInOutCubic(_ t: Double) -> Double {
        let x = min(1.0, max(0.0, t))
        return x < 0.5 ? 4.0 * x * x * x : 1.0 - pow(-2.0 * x + 2.0, 3.0) / 2.0
    }
}
