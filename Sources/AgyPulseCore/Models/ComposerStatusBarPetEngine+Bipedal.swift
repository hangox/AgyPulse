import Foundation

/// 双足僵尸物理步态（丧尸蹒跚 / 僵尸双脚蹦跳）、贴符定身、摇铃叫醒与黄符惯性摆动扩展
extension ComposerStatusBarPetState {
    mutating func stepBipedalSecondaryPhysics(dt: Double) {
        let dragInfluence = pose == .dragged ? (-dragSwing * 0.65) : 0
        let horizontalLag = -direction * min(0.55, speedCurrent * 0.0042)
        let verticalLag = vy * 0.0022
        let hopExtra = (gaitProfile == .jiangshiHop && y > 0.5) ? (-direction * 0.14) : 0
        let targetAngle = max(-0.85, min(0.85, horizontalLag + verticalLag + dragInfluence + hopExtra))
        talismanFlutterAngle += (targetAngle - talismanFlutterAngle) * min(1.0, dt * 11.0)

        if lostBandageTimer > 0 {
            lostBandageTimer = max(0, lostBandageTimer - dt)
        }
        if pose != .celebrate && talismanDetachedOffsetY > 0 {
            talismanDetachedOffsetY = max(0, talismanDetachedOffsetY - dt * 26.0)
        }
    }

    private struct BipedalMoveContext {
        let dt: Double
        let minX: Double
        let maxX: Double
        let input: ComposerStatusBarPetStepInput
        let isRun: Bool
        let tpsNorm: Double
        let speedScale: Double
    }

    mutating func stepBipedalLocomotion(
        dt: Double,
        minX: Double,
        maxX: Double,
        input: ComposerStatusBarPetStepInput
    ) {
        idleTimer = 0
        stretchTimer = 0
        let moveCtx = BipedalMoveContext(
            dt: dt,
            minX: minX,
            maxX: maxX,
            input: input,
            isRun: input.activityState == .streaming,
            tpsNorm: min(1.0, max(0.0, (input.streamTps - 12.0) / 108.0)),
            speedScale: min(1.8, max(0.5, input.customPet?.behavior.speedMultiplier ?? 1.0))
        )

        switch gaitProfile {
        case .zombieShuffle:
            stepZombieShuffle(moveCtx)
        case .jiangshiHop:
            stepJiangshiHop(moveCtx)
        case .dribbleBounce:
            stepDribbleLocomotion(BasketballMoveContext(
                dt: dt, minX: minX, maxX: maxX, input: input,
                isRun: moveCtx.isRun, tpsNorm: moveCtx.tpsNorm, speedScale: moveCtx.speedScale
            ))
        case .sleighGlide:
            stepSleighLocomotion(dt: dt, minX: minX, maxX: maxX, input: input)
        case .quadruped:
            break
        }
    }

    private mutating func stepZombieShuffle(_ m: BipedalMoveContext) {
        let baseSpeed = m.isRun ? (58.0 + m.tpsNorm * 82.0) : (m.input.isCriticalContext ? 34.0 : 24.0)
        let limpBias = m.isRun ? 1.0 : (0.55 + 0.65 * max(0.0, sin(gaitPhase)))
        let targetSpeed = baseSpeed * m.speedScale * limpBias

        let distToWall = direction > 0 ? (m.maxX - x) : (x - m.minX)
        let desiredVel = distToWall < 14.0 ? max(10.0, targetSpeed * (distToWall / 14.0)) : targetSpeed
        speedCurrent += (desiredVel - speedCurrent) * min(1.0, m.dt * 8.5)
        let nextX = x + direction * speedCurrent * m.dt

        if let gap = m.input.splitGap,
           tryTriggerGapJump(nextX: nextX, gap: gap, minX: m.minX, maxX: m.maxX, isRun: m.isRun) {
            return
        }
        applyHorizontalAdvance(nextX: nextX, minX: m.minX, maxX: m.maxX)

        pose = m.isRun ? .run : .walk
        gaitPhase += m.dt * (m.isRun ? (12.5 + m.tpsNorm * 7.5) : 5.2)
        y = m.isRun ? max(0, sin(gaitPhase) * 0.65) : abs(sin(gaitPhase * 0.5)) * 0.45
        stepLocomotionExtras(dt: m.dt, isRun: m.isRun, distToWall: distToWall, isCritical: m.input.isCriticalContext)
    }

    private mutating func stepJiangshiHop(_ m: BipedalMoveContext) {
        let hopFreq = (m.isRun ? (9.4 + m.tpsNorm * 4.8) : 5.4) * m.speedScale
        gaitPhase += m.dt * hopFreq
        let cycle = Int(floor(gaitPhase / .pi))
        let lift = abs(sin(gaitPhase))
        let hopHeight = m.isRun ? 7.6 : 5.2

        let baseSpeed = m.isRun ? (72.0 + m.tpsNorm * 92.0) : (m.input.isCriticalContext ? 42.0 : 30.0)
        let airborneBoost = lift > 0.16 ? 1.28 : 0.25
        let targetSpeed = baseSpeed * m.speedScale * airborneBoost

        let distToWall = direction > 0 ? (m.maxX - x) : (x - m.minX)
        speedCurrent += (targetSpeed - speedCurrent) * min(1.0, m.dt * 10.0)
        let nextX = x + direction * speedCurrent * m.dt

        if let gap = m.input.splitGap,
           tryTriggerGapJump(nextX: nextX, gap: gap, minX: m.minX, maxX: m.maxX, isRun: m.isRun) {
            return
        }
        applyHorizontalAdvance(nextX: nextX, minX: m.minX, maxX: m.maxX)

        if cycle != previousHopCycle {
            previousHopCycle = cycle
            squashX = 1.16
            squashY = 0.84
            spawnLandingDust(at: x)
        }
        pose = m.isRun ? .run : .walk
        y = lift * hopHeight
        stepLocomotionExtras(dt: m.dt, isRun: m.isRun, distToWall: distToWall, isCritical: m.input.isCriticalContext)
    }

    /// 中国僵尸 / 开启 supportsTalismanFreeze 的角色单击摸头：
    /// 首次「啪！」贴符定身 1.5s，定身期间再点一下立刻揭符满血蹦起
    mutating func handleTalismanTapIfSupported(
        context: ComposerStatusBarPetTapContext
    ) -> ComposerStatusBarPetInteractionEvent? {
        let supported = context.customPet?.behavior.supportsTalismanFreeze ?? (context.companion == .chineseZombie)
        guard supported, pose != .sleep else { return nil }

        if pose == .frozen || talismanFreezeTimer > 0 {
            talismanFreezeTimer = 0
            pose = .falling
            y = 2.5
            vy = -125.0
            squashX = 0.86
            squashY = 1.18
            happyTimer = 1.45
            talismanDetachedOffsetY = 5.5
            for offset in [-6.0, 0.0, 6.0] {
                floaters.append(
                    ComposerStatusBarPetFloater(
                        kind: .heart, x: x + offset, y: 24,
                        vx: offset * 0.7, vy: 18, life: 1.05, maxLife: 1.05
                    )
                )
            }
            let unsealLine = context.customPet?.pickSpeech(for: .comboCheer)
                ?? L10n.tr("解封！满血复活继续蹦～", en: "Unsealed! Back in action~")
            showSpeechBubble(unsealLine)
            return .comboCheer
        }

        talismanFreezeTimer = 1.5
        pose = .frozen
        speedCurrent = 0
        y = 0
        vy = 0
        squashX = 1.15
        squashY = 0.85
        talismanFlutterAngle = -0.12
        floaters.append(
            ComposerStatusBarPetFloater(kind: .bang, x: x, y: 27, vx: 0, vy: 12, life: 0.75, maxLife: 0.75)
        )
        let freezeLine = context.customPet?.pickSpeech(for: .idle)
            ?? L10n.tr("啪！镇尸定身 1.5 秒…", en: "Pat! Sealed for 1.5s...")
        showSpeechBubble(freezeLine, duration: 1.5)
        return .petHead
    }

    mutating func stepFrozenPose(dt: Double, activity: LiveActivityState) {
        speedCurrent = 0
        y = 0
        idleTimer = 0
        stretchTimer = 0
        talismanFreezeTimer = max(0, talismanFreezeTimer - dt)
        if talismanFreezeTimer <= 0 {
            pose = .falling
            y = 1.5
            vy = -85.0
            happyTimer = 0.8
            squashX = 0.90
            squashY = 1.12
            showSpeechBubble(L10n.tr("呼～定身自动解除！", en: "Seal wore off~"), duration: 1.2)
            if activity == .idle {
                spawnLandingDust(at: x)
            }
        }
    }

    /// 右键「摇铃叫醒」指令：唤醒休眠/定身态并激起小铜铃波纹
    @discardableResult
    public mutating func triggerRingBellWake(
        companion: ComposerStatusBarPetCompanion,
        customPet: CustomPetDefinition? = nil
    ) -> ComposerStatusBarPetInteractionEvent {
        cancelCelebrationIfNeeded()
        activeCompanion = companion
        activeCustomPet = customPet ?? activeCustomPet
        talismanFreezeTimer = 0
        idleTimer = 0
        stretchTimer = 0
        activeTreat = nil
        eatTimer = 0
        isJumpingGap = false
        pose = .falling
        y = max(y, 2.0)
        vy = -110.0
        happyTimer = 1.35
        squashX = 0.88
        squashY = 1.16
        ripples.append(ComposerStatusBarPetRipple(x: x, radius: 3, maxRadius: 20, life: 0.5, maxLife: 0.5))
        floaters.append(ComposerStatusBarPetFloater(kind: .bang, x: x, y: 26, vx: 0, vy: 15, life: 0.75, maxLife: 0.75))
        let msg = customPet?.pickSpeech(for: .wakeUp)
            ?? L10n.tr("叮铃铃～ 醒来继续蹦跳！", en: "Ding-ling~ Awake now!")
        showSpeechBubble(msg, duration: 1.7)
        return .petHead
    }

    func resolveZombieTapBubbleText(context: ComposerStatusBarPetTapContext) -> String? {
        guard context.companion.isBipedalZombie, context.customPet == nil else { return nil }
        if context.companion == .westernZombie {
            switch context.activityState {
            case .thinking:
                return L10n.tr("缺 Token… 脑子转不动了…", en: "Low tokens... brain lagging...")
            case .streaming:
                return L10n.tr("Brains… 还有好多代码流 🧠", en: "Brains... and code stream!")
            case .tool:
                return L10n.tr("笨手笨脚拍打工具中…", en: "Clumsy tool tapping...")
            case .compacting:
                return L10n.tr("别压缩我的小脑子！", en: "Don't compact my brain!")
            case .idle:
                return L10n.tr("哎呀创可贴掉了… 再摸摸…", en: "Oops bandage fell... more pats...")
            }
        }
        return L10n.tr("双脚蹦跳赶代码！", en: "Hopping along with your code!")
    }

    func resolveZombieCelebrationText(
        companion: ComposerStatusBarPetCompanion,
        tier: ComposerStatusBarPetCelebrationTier
    ) -> String? {
        if companion == .westernZombie {
            return tier == .light
                ? L10n.tr("歪头比耶 ✌️ 搞定！", en: "Peace ✌️ Done!")
                : L10n.tr("扶正脑袋！大功告成 🎉", en: "Head straight! Big win 🎉")
        }
        if companion == .chineseZombie {
            return tier == .light
                ? L10n.tr("承让承让 🙏 小事搞定！", en: "Humbly yours 🙏 Done!")
                : L10n.tr("啪！符纸归位，全剧终收工！", en: "Talisman back! Grand finish!")
        }
        return nil
    }
}
