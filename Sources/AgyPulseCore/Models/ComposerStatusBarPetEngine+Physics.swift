import Foundation

/// 屋顶萌宠物理弹跳、自由落体、后空翻、小零食追逐与粒子系统步进扩展
extension ComposerStatusBarPetState {
    mutating func stepActiveGapJump(dt: Double, activity: LiveActivityState) {
        jumpProgress += dt / max(0.1, jumpDuration)
        if jumpProgress >= 1.0 {
            isJumpingGap = false
            x = jumpTargetX
            y = 0
            pose = activity == .idle ? .sit : (activity == .streaming ? .run : .walk)
            squashX = 1.20
            squashY = 0.80
            spawnLandingDust(at: x)
        } else {
            let t = jumpProgress
            x = jumpStartX + (jumpTargetX - jumpStartX) * t
            y = sin(t * .pi) * jumpArcHeight
            pose = .jump
            gaitPhase += dt * 8.0
        }
    }

    mutating func checkInsideOpeningGap(
        gap: ComposerStatusBarSplitGap,
        minX: Double,
        maxX: Double
    ) -> Bool {
        let left = Double(gap.gapMinXInBar)
        let right = Double(gap.gapMaxXInBar)
        guard x > left - 3.0 && x < right + 3.0 else { return false }
        floaters.append(
            ComposerStatusBarPetFloater(kind: .bang, x: x, y: 25, vx: 0, vy: 14, life: 0.65, maxLife: 0.65)
        )
        let goLeft = abs(x - left) < abs(x - right)
        direction = goLeft ? -1 : 1
        isJumpingGap = true
        jumpStartX = x
        jumpTargetX = goLeft ? max(minX, left - 14.0) : min(maxX, right + 14.0)
        jumpProgress = 0
        jumpDuration = 0.30
        jumpArcHeight = 16.0
        return true
    }

    mutating func stepFalling(dt: Double, activity: LiveActivityState) {
        vy += 420.0 * dt
        y -= vy * dt
        if let safeX = safeFallTargetX {
            x += (safeX - x) * min(1.0, dt * 12.0)
        }
        gaitPhase += dt * 10.0
        if y <= 0 {
            y = 0
            vy = 0
            if let safeX = safeFallTargetX {
                x = safeX
                safeFallTargetX = nil
                showSpeechBubble(L10n.tr("哎呀，稳稳落地！", en: "Safe landing!"), duration: 1.4)
            }
            pose = activity == .idle ? .sit : .walk
            squashX = 1.24
            squashY = 0.76
            spawnLandingDust(at: x)
        }
    }

    mutating func stepBackflip(dt: Double, activity: LiveActivityState) {
        y += vy * dt
        vy -= 470.0 * dt
        flipAngle -= (.pi * 2.0) * (dt / 0.58)
        gaitPhase += dt * 12.0
        if y <= 0 {
            y = 0
            vy = 0
            flipAngle = 0
            pose = activity == .idle ? .sit : (activity == .streaming ? .run : .walk)
            squashX = 1.22
            squashY = 0.78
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
        if abs(delta) > 9.0 {
            direction = delta >= 0 ? 1 : -1
            let stepX = direction * min(abs(delta), 108.0 * dt)
            x += stepX
            pose = .run
            gaitPhase += dt * 13.5
            y = max(0.0, sin(gaitPhase) * 0.5)
        } else {
            direction = delta >= 0 ? 1 : -1
            y = 0
            pose = .eating
            gaitPhase += dt * 14.0
            eatTimer += dt
            treat.eatProgress = min(1.0, eatTimer / 1.2)
            if eatTimer >= 1.2 {
                activeTreat = nil
                eatTimer = 0
                triggerBackflip()
                showSpeechBubble(L10n.tr("真香～能量满格！", en: "So good! Energized!"), duration: 1.7)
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
