import Foundation

/// 中分篮球鸡（dribbleBounce）独立小篮球物理、运球拍球、指尖转球、3 连击炫技与玩梗双语台词扩展
extension ComposerStatusBarPetState {
    struct BasketballMoveContext {
        let dt: Double
        let minX: Double
        let maxX: Double
        let input: ComposerStatusBarPetStepInput
        let isRun: Bool
        let tpsNorm: Double
        let speedScale: Double
    }

    var isDribbleProfileActive: Bool {
        gaitProfile == .dribbleBounce
    }

    mutating func stepBasketballSecondaryPhysics(dt: Double, activity: LiveActivityState) {
        let jumpPhase = (drawerBounce.isActive && drawerBounce.ownsJumpPose) ? drawerBounce.progress : jumpProgress
        let jumpHairLag = pose == .jump ? cos(jumpPhase * .pi) * 0.24 : 0
        let hairTarget = max(
            -0.42,
            min(
                0.42,
                -direction * speedCurrent * 0.0028 + vy * 0.0018
                    - (pose == .dragged ? dragSwing * 0.42 : 0) + jumpHairLag
            )
        )
        partHairSwingAngle += (hairTarget - partHairSwingAngle) * min(1.0, dt * 12.0)

        guard isDribbleProfileActive else { return }
        basketballScale += (1.0 - basketballScale) * min(1.0, dt * 16.0)

        if pose == .dragged || pose == .falling {
            basketballXOffset = 3.2
            basketballY = 4.6
            basketballSpinAngle = 0
            return
        }
        if fingerSpinTimer > 0 {
            fingerSpinTimer = max(0, fingerSpinTimer - dt)
            stepSpinningBall(dt: dt)
            return
        }
        if pose == .celebrate {
            stepCelebrationBall(dt: dt)
            return
        }
        if pose == .backflip {
            basketballXOffset = 4.5
            basketballY = max(8.0, y * 1.55 + 8.0)
            basketballSpinAngle += dt * 15.0
            return
        }
        stepIdleOrActivityBall(dt: dt, activity: activity)
    }

    private mutating func stepSpinningBall(dt: Double) {
        basketballXOffset = 7.2
        basketballY = 18.5 + sin(gaitPhase * 2.5) * 1.0
        basketballSpinAngle += dt * 18.0
        spawnPeriodicMusicNote(dt: dt, interval: 0.36)
    }

    private mutating func stepCelebrationBall(dt: Double) {
        if celebrationTier == .light {
            basketballXOffset = 7.2
            basketballY = 18.2 + sin(gaitPhase * 2.2) * 1.2
            basketballSpinAngle += dt * 18.0
            spawnPeriodicMusicNote(dt: dt, interval: 0.32)
        } else {
            basketballXOffset = 6.5
            basketballY = max(2.0, y * 1.45 + 12.0)
            basketballSpinAngle += dt * 14.0
            spawnPeriodicMusicNote(dt: dt, interval: 0.28)
        }
    }

    private mutating func stepIdleOrActivityBall(dt: Double, activity: LiveActivityState) {
        if pose == .sleep {
            basketballXOffset = 3.2
            basketballY = 4.0
            basketballSpinAngle = 0
            return
        }
        if pose == .compact || activity == .compacting {
            basketballXOffset = 3.0
            basketballY = 4.6
            basketballSpinAngle = 0
            noteSpawnTimer -= dt
            if noteSpawnTimer <= 0 {
                noteSpawnTimer = 0.9
                floaters.append(
                    ComposerStatusBarPetFloater(
                        kind: .sweat, x: x + direction * 7.0, y: 21,
                        vx: direction * 3.0, vy: -7, life: 0.65, maxLife: 0.65
                    )
                )
            }
            return
        }
        if pose == .paw || activity == .tool {
            basketballXOffset = 7.2
            basketballY = 18.5 + sin(gaitPhase * 1.6) * 0.8
            basketballSpinAngle += dt * 16.0
            spawnPeriodicMusicNote(dt: dt, interval: 0.42)
            return
        }
        if isJumpingGap || (drawerBounce.isActive && drawerBounce.ownsJumpPose) {
            basketballXOffset = 3.5
            basketballY = 6.5
            return
        }
        if pose == .sit {
            basketballXOffset = 7.2
            basketballY = 0
            basketballSpinAngle = 0
        }
    }

    private mutating func spawnPeriodicMusicNote(dt: Double, interval: Double) {
        noteSpawnTimer -= dt
        guard noteSpawnTimer <= 0 else { return }
        noteSpawnTimer = interval
        floaters.append(
            ComposerStatusBarPetFloater(
                kind: .note, x: x + direction * 7.5, y: 26,
                vx: direction * 3.0, vy: 14.0, life: 0.95, maxLife: 0.95
            )
        )
    }

    mutating func stepDribbleLocomotion(_ m: BasketballMoveContext) {
        let baseSpeed = m.isRun ? (70.0 + m.tpsNorm * 96.0) : (m.input.isCriticalContext ? 38.0 : 28.0)
        let targetSpeed = baseSpeed * m.speedScale
        let distToWall = direction > 0 ? (m.maxX - x) : (x - m.minX)
        let desiredVel = distToWall < 15.0 ? max(12.0, targetSpeed * (distToWall / 15.0)) : targetSpeed
        speedCurrent += (desiredVel - speedCurrent) * min(1.0, m.dt * 9.0)
        let nextX = x + direction * speedCurrent * m.dt

        if let gap = m.input.splitGap,
           tryTriggerGapJump(nextX: nextX, gap: gap, minX: m.minX, maxX: m.maxX, isRun: m.isRun) {
            basketballXOffset = 3.5
            basketballY = 6.5
            return
        }
        applyHorizontalAdvance(nextX: nextX, minX: m.minX, maxX: m.maxX)

        let dribbleFreq = (m.isRun ? (10.5 + m.tpsNorm * 7.5) : 5.4) * m.speedScale
        gaitPhase += m.dt * dribbleFreq
        pose = m.isRun ? .run : .walk
        y = abs(sin(gaitPhase)) * (m.isRun ? 1.15 : 0.45)

        if fingerSpinTimer <= 0 {
            let cycle = Int(floor(gaitPhase / .pi))
            basketballXOffset = 8.2
            basketballY = abs(sin(gaitPhase)) * (m.isRun ? 9.5 : 8.0)
            basketballSpinAngle += m.dt * (m.isRun ? 9.0 : 4.5)
            if cycle != previousDribbleCycle {
                previousDribbleCycle = cycle
                basketballScale = 0.78
                ripples.append(
                    ComposerStatusBarPetRipple(
                        x: x + direction * 8.2, radius: 1.5, maxRadius: 8.5, life: 0.30, maxLife: 0.30
                    )
                )
            }
        }
        stepLocomotionExtras(dt: m.dt, isRun: m.isRun, distToWall: distToWall, isCritical: m.input.isCriticalContext)
    }

    /// 摸头互动处理（篮球鸡专用）：单击触发 1.5s 翅尖转球，3 连击触发「运球晃人 → 干拔跳投进筐」连招
    mutating func handleBasketballTapIfSupported(
        context: ComposerStatusBarPetTapContext
    ) -> ComposerStatusBarPetInteractionEvent? {
        let isHoopChick = context.customPet?.behavior.gaitProfile == .dribbleBounce
            || (context.customPet == nil && context.companion == .basketballChick)
        guard isHoopChick, pose != .sleep else { return nil }

        tapComboCount = tapComboResetTimer > 0 ? (tapComboCount + 1) : 1
        tapComboResetTimer = 0.75

        if tapComboCount >= 3 {
            tapComboCount = 0
            tapComboResetTimer = 0
            fingerSpinTimer = 0
            let line = context.customPet?.pickSpeech(for: .comboCheer)
                ?? L10n.tr("运球晃人→干拔跳投进筐！♪", en: "Crossover pull-up swish! ♪")
            startBasketballShot(ShotStartConfig(
                isLongRange: false,
                spawnConfetti: false,
                swishBubble: line,
                barWidth: lastBarWidthForShot,
                splitGap: lastSplitGapForShot
            ))
            return .comboCheer
        }

        return triggerSpinBasketball(companion: context.companion, customPet: context.customPet, context: context)
    }

    /// 指尖转球 1.5s 招牌动作（供单击摸头与右键菜单「指尖转球 🏀」共用）
    @discardableResult
    public mutating func triggerSpinBasketball(
        companion: ComposerStatusBarPetCompanion,
        customPet: CustomPetDefinition? = nil,
        context: ComposerStatusBarPetTapContext? = nil
    ) -> ComposerStatusBarPetInteractionEvent {
        cancelBasketballShotIfNeeded()
        cancelCelebrationIfNeeded()
        activeCompanion = companion
        activeCustomPet = customPet ?? activeCustomPet
        idleTimer = 0
        stretchTimer = 0
        if pose == .sleep {
            pose = .sit
            y = 0
        }
        fingerSpinTimer = 1.5
        basketballXOffset = 7.2
        basketballY = 18.5
        happyTimer = max(happyTimer, 1.5)
        squashX = 1.12
        squashY = 0.88
        floaters.append(
            ComposerStatusBarPetFloater(kind: .note, x: x + direction * 7.5, y: 26, vx: direction * 3, vy: 15, life: 1.0, maxLife: 1.0)
        )
        let bubble = customPet?.pickSpeech(for: .idle) ?? resolveChickLine(context: context)
        showSpeechBubble(bubble)
        return .petHead
    }

    private func resolveChickLine(context: ComposerStatusBarPetTapContext?) -> String {
        guard let context else {
            return L10n.tr("指尖转球等指令返回～ ♪", en: "Spinning ball on wingtip~ ♪")
        }
        if context.isCriticalContext {
            return L10n.tr("护球！别把我上下文断了！", en: "Protect the ball! Context is tight!")
        }
        switch context.activityState {
        case .thinking:
            return L10n.tr("练习时长两年半，理理思路…", en: "Practicing two and a half years, thinking...")
        case .streaming:
            return L10n.tr("快攻推进！节奏拉满 ♪", en: "Fast break! Rhythm at max ♪")
        case .tool:
            return L10n.tr("指尖转球等工具返回～", en: "Finger-spinning while tools run~")
        case .compacting:
            return L10n.tr("护球！别把我上下文断了！", en: "Guard the ball! Compacting...")
        case .idle:
            return L10n.tr("热身运球，随时上场 ♪", en: "Warm-up dribbles, ready to play ♪")
        }
    }
}
