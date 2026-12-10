import Foundation

/// 抽屉展开/收起触发的屋顶整块舞台垂直弹跳状态（独立于宠物内部姿态与 y，保证宠物+篮筐+飞球+道具+特效一整块同步跳动）
public struct ComposerStatusBarPetDrawerBounceState: Equatable, Sendable {
    public var isActive: Bool = false
    public var offsetY: Double = 0
    public var progress: Double = 0
    public var duration: Double = 0.42
    public var arcHeight: Double = 0
    var ownsJumpPose: Bool = false
}

/// 屋顶萌宠物理弹跳、自由落体、后空翻、小零食追逐与粒子系统步进扩展
extension ComposerStatusBarPetState {
    public var drawerBounceOffsetY: Double { drawerBounce.offsetY }
    public var isDrawerBouncing: Bool { drawerBounce.isActive }
    public var totalElevationY: Double { y + drawerBounce.offsetY }

    /// 触发状态条展开/收起抽屉联动原地跳跃（整块舞台垂直弹跳，高优交互/投篮/庆祝等不丢原动作）
    public mutating func triggerDrawerBounce(isExpanding: Bool, reduceMotion: Bool = false) {
        guard !reduceMotion else { return }
        guard pose != .dragged else { return }

        let wasSleeping = (pose == .sleep || pose == .stretch)
        let arcHeight: Double = isExpanding
            ? (isSleighProfileActive ? 19.0 : 17.5)
            : (isSleighProfileActive ? 12.0 : 10.5)
        let duration: Double = isExpanding
            ? (isSleighProfileActive ? 0.48 : 0.42)
            : (isSleighProfileActive ? 0.34 : 0.30)
        let clampedRatio = drawerBounce.offsetY > 0.5
            ? min(0.65, max(0.0, drawerBounce.offsetY / arcHeight))
            : 0.0
        let initialProgress = clampedRatio > 0 ? asin(clampedRatio) / .pi : 0.0
        let startOffset = initialProgress > 0 ? sin(initialProgress * .pi) * arcHeight : 0.5
        let canOwnPose = !isInteractingPose && activeTreat == nil && pose != .celebrate && !isJumpingGap

        drawerBounce = ComposerStatusBarPetDrawerBounceState(
            isActive: true,
            offsetY: startOffset,
            progress: initialProgress,
            duration: duration,
            arcHeight: arcHeight,
            ownsJumpPose: canOwnPose
        )

        if canOwnPose {
            applyOwnedDrawerBounceStart(isExpanding: isExpanding, wasSleeping: wasSleeping)
        } else if isExpanding && isSleighProfileActive {
            sleighLanternVelocity -= 1.8
        }
    }

    private mutating func applyOwnedDrawerBounceStart(isExpanding: Bool, wasSleeping: Bool) {
        idleTimer = 0
        stretchTimer = 0
        pauseTimer = 0
        floaters.removeAll { $0.kind == .zzz }
        pose = .jump

        if isExpanding {
            squashX = 0.85
            squashY = 1.18
            happyTimer = max(happyTimer, 1.05)
            let floater: ComposerStatusBarPetFloater = wasSleeping
                ? ComposerStatusBarPetFloater(
                    kind: .bang, x: x, y: max(22.0, y + 22.0),
                    vx: 0, vy: 15, life: 0.72, maxLife: 0.72
                )
                : ComposerStatusBarPetFloater(
                    kind: .heart, x: x + direction * 5.0, y: max(22.0, y + 22.0),
                    vx: direction * 2.5, vy: 17, life: 0.95, maxLife: 0.95
                )
            floaters.append(floater)
            if isSleighProfileActive {
                sleighLanternVelocity -= 1.8
                ripples.append(
                    ComposerStatusBarPetRipple(x: x, radius: 4.0, maxRadius: 24.0, life: 0.42, maxLife: 0.42)
                )
            }
        } else {
            squashX = 0.91
            squashY = 1.10
        }
    }

    /// 切换至新空闲会话时主宠立即进入安静打盹态（免去干坐等待）
    mutating func applyIdleSleepOnSessionSwitchIfEligible(input: ComposerStatusBarPetStepInput) {
        guard input.activityState == .idle,
              !input.reduceMotion,
              !isInteractingPose,
              activeTreat == nil,
              !isJumpingGap,
              !drawerBounce.isActive else {
            return
        }
        pose = .sleep
        y = 0
        vy = 0
        speedCurrent = 0
        stretchTimer = 0
        idleTimer = Self.idleToSleepThresholdSec + Self.stretchDurationSec + 1.0
        floaterSpawnTimer = 0.45
    }

    mutating func stepDrawerBounce(dt: Double, activity: LiveActivityState, reduceMotion: Bool) {
        guard !reduceMotion, pose != .dragged else {
            drawerBounce = ComposerStatusBarPetDrawerBounceState()
            return
        }
        guard drawerBounce.isActive else {
            drawerBounce.offsetY = 0
            return
        }
        if drawerBounce.ownsJumpPose,
           isInteractingPose || activeTreat != nil || pose == .celebrate || isJumpingGap {
            drawerBounce.ownsJumpPose = false
        }

        drawerBounce.progress += dt / max(0.1, drawerBounce.duration)
        if drawerBounce.progress >= 1.0 {
            let owned = drawerBounce.ownsJumpPose
            drawerBounce = ComposerStatusBarPetDrawerBounceState()
            spawnLandingDust(at: x)
            if owned {
                sleighPitch = 0
                pose = Self.landingPose(for: activity)
                squashX = 1.20
                squashY = 0.80
                if isSleighProfileActive {
                    sleighLanternVelocity += 3.2
                    ripples.append(
                        ComposerStatusBarPetRipple(x: x, radius: 6.0, maxRadius: 40.0, life: 0.55, maxLife: 0.55)
                    )
                }
            }
            return
        }

        let t = drawerBounce.progress
        drawerBounce.offsetY = sin(t * .pi) * drawerBounce.arcHeight
        if drawerBounce.ownsJumpPose {
            pose = .jump
            gaitPhase += dt * (isSleighProfileActive ? 9.0 : 8.0)
            if isSleighProfileActive {
                // 起跳车头上扬(-0.34) -> 顶点平飞 -> 落地微俯冲(+0.22)
                sleighPitch = -0.34 * (1.0 - t) + 0.22 * t
                emitSleighTrail(dt: dt, isJump: true)
            }
        }
    }

    mutating func stepActiveGapJump(dt: Double, activity: LiveActivityState) {
        jumpProgress += dt / max(0.1, jumpDuration)
        if jumpProgress >= 1.0 {
            isJumpingGap = false
            x = jumpTargetX
            y = 0
            sleighPitch = 0
            pose = Self.landingPose(for: activity)
            squashX = 1.20
            squashY = 0.80
            if isSleighProfileActive {
                sleighLanternVelocity += 3.2
                ripples.append(ComposerStatusBarPetRipple(x: x, radius: 6.0, maxRadius: 40.0, life: 0.55, maxLife: 0.55))
            }
            spawnLandingDust(at: x)
        } else {
            let t = jumpProgress
            x = jumpStartX + (jumpTargetX - jumpStartX) * t
            y = sin(t * .pi) * jumpArcHeight
            pose = .jump
            gaitPhase += dt * (isSleighProfileActive ? 9.0 : 8.0)
            if isSleighProfileActive {
                // 起跳车头上扬(-0.34) -> 顶点平飞 -> 落地微俯冲(+0.22)
                sleighPitch = -0.34 * (1.0 - t) + 0.22 * t
                emitSleighTrail(dt: dt, isJump: true)
            }
        }
    }

    private static func landingPose(for activity: LiveActivityState) -> ComposerStatusBarPetPose {
        switch activity {
        case .idle:
            return .sit
        case .tool:
            return .paw
        case .compacting:
            return .compact
        case .streaming:
            return .run
        case .thinking:
            return .walk
        }
    }

    mutating func checkInsideOpeningGap(
        gap: ComposerStatusBarSplitGap,
        minX: Double,
        maxX: Double
    ) -> Bool {
        let left = Double(gap.gapMinXInBar)
        let right = Double(gap.gapMaxXInBar)
        let clearance = resolveGapClearance(barWidth: lastBarWidthForShot)
        guard x > left - clearance.insideBuffer && x < right + clearance.insideBuffer else { return false }
        floaters.append(
            ComposerStatusBarPetFloater(kind: .bang, x: x, y: 25, vx: 0, vy: 14, life: 0.65, maxLife: 0.65)
        )
        let leftCandidate = left - clearance.landMargin
        let rightCandidate = right + clearance.landMargin
        let leftFits = leftCandidate >= minX
        let rightFits = rightCandidate <= maxX
        let goLeft: Bool
        if leftFits != rightFits {
            goLeft = leftFits
        } else {
            goLeft = abs(x - left) < abs(x - right)
        }
        direction = goLeft ? -1 : 1
        isJumpingGap = true
        jumpStartX = x
        jumpTargetX = goLeft ? max(minX, leftCandidate) : min(maxX, rightCandidate)
        jumpProgress = 0
        jumpDuration = isSleighProfileActive ? 0.42 : 0.30
        jumpArcHeight = isSleighProfileActive ? 22.0 : 16.0
        return true
    }

    mutating func stepFalling(dt: Double, activity: LiveActivityState) {
        vy += 420.0 * dt
        y -= vy * dt
        if let safeX = safeFallTargetX {
            x += (safeX - x) * min(1.0, dt * 12.0)
        }
        if isSleighProfileActive {
            sleighPitch = 0.20
        }
        gaitPhase += dt * 10.0
        if y <= 0 {
            y = 0
            vy = 0
            sleighPitch = 0
            if let safeX = safeFallTargetX {
                x = safeX
                safeFallTargetX = nil
                showSpeechBubble(L10n.tr("哎呀，稳稳落地！", en: "Safe landing!"), duration: 1.4)
            }
            pose = activity == .idle ? .sit : .walk
            squashX = 1.24
            squashY = 0.76
            if isSleighProfileActive {
                sleighLanternVelocity += 4.2
                ripples.append(ComposerStatusBarPetRipple(x: x, radius: 6.0, maxRadius: 48.0, life: 0.55, maxLife: 0.55))
            }
            spawnLandingDust(at: x)
        }
    }

    mutating func stepBackflip(dt: Double, activity: LiveActivityState) {
        y += vy * dt
        vy -= 470.0 * dt
        if isSleighProfileActive {
            flipAngle = 0
            sleighPitch = -0.18 * max(-1.0, min(1.0, vy / 120.0))
        } else {
            flipAngle -= (.pi * 2.0) * (dt / 0.58)
        }
        gaitPhase += dt * 12.0
        if y <= 0 {
            y = 0
            vy = 0
            flipAngle = 0
            sleighPitch = 0
            pose = activity == .idle ? .sit : (activity == .streaming ? .run : .walk)
            squashX = 1.22
            squashY = 0.78
            if isSleighProfileActive {
                sleighLanternVelocity += 3.0
                ripples.append(ComposerStatusBarPetRipple(x: x, radius: 5.0, maxRadius: 36.0, life: 0.50, maxLife: 0.50))
            }
            spawnLandingDust(at: x)
        }
    }

    mutating func stepTreatAndEating(
        dt: Double,
        minX: Double,
        maxX: Double,
        activity: LiveActivityState
    ) {
        guard var treat = activeTreat else {
            pose = activity == .idle ? .sit : .walk
            eatTimer = 0
            return
        }
        if !treat.landed {
            treat.vy += 280.0 * dt
            treat.y -= treat.vy * dt
            if treat.y <= 0 {
                treat.y = 0
                treat.vy = 0
                treat.landed = true
            }
        }
        let targetX = min(maxX, max(minX, treat.x))
        let delta = targetX - x
        let stopDist = isWideSleighCanvas ? 30.0 : 9.0
        if abs(delta) > stopDist {
            direction = delta >= 0 ? 1 : -1
            let chaseSpeed = isSleighProfileActive ? 148.0 : 108.0
            let stepX = direction * min(abs(delta), chaseSpeed * dt)
            x += stepX
            speedCurrent = chaseSpeed
            pose = .run
            gaitPhase += dt * (isSleighProfileActive ? 11.0 : 13.5)
            y = max(0.0, sin(gaitPhase) * 0.5)
        } else {
            direction = delta >= 0 ? 1 : -1
            speedCurrent = 0
            y = 0
            pose = .eating
            gaitPhase += dt * (isSleighProfileActive ? 9.0 : 14.0)
            eatTimer += dt
            treat.eatProgress = min(1.0, eatTimer / 1.2)
            if eatTimer >= 1.2 {
                activeTreat = nil
                eatTimer = 0
                triggerBackflip()
                let doneMsg = activeCustomPet == nil
                    ? resolveSleighTreatMessage(companion: activeCompanion, finished: true)
                    : nil
                showSpeechBubble(doneMsg ?? L10n.tr("真香～能量满格！", en: "So good! Energized!"), duration: 1.7)
                return
            }
        }
        activeTreat = treat
    }

    mutating func spawnLandingDust(at originX: Double) {
        let offsets = [-3.5, -1.5, 1.5, 3.5]
        for (idx, dx) in offsets.enumerated() {
            let sign = idx < 2 ? -1.0 : 1.0
            landingDust.append(
                ComposerStatusBarPetDust(
                    x: originX + dx, y: 1.5,
                    vx: sign * (12.0 + Double(idx) * 2.5), vy: 8.0 + Double(idx % 2) * 5.0,
                    radius: 1.6, life: 0.34, maxLife: 0.34
                )
            )
        }
    }

    mutating func stepParticles(dt: Double) {
        landingDust = landingDust.compactMap { item in
            var next = item
            next.x += next.vx * dt
            next.y += next.vy * dt
            next.vy -= 26.0 * dt
            next.life -= dt
            return next.life > 0 ? next : nil
        }
        footprints = footprints.compactMap { item in
            var next = item
            next.life -= dt
            return next.life > 0 ? next : nil
        }
        ripples = ripples.compactMap { item in
            var next = item
            next.life -= dt
            next.radius = next.maxRadius * (1.0 - next.life / next.maxLife)
            return next.life > 0 ? next : nil
        }
        floaters = floaters.compactMap { item in
            var next = item
            next.x += next.vx * dt
            next.y += next.vy * dt
            next.life -= dt
            return next.life > 0 ? next : nil
        }
    }
}
