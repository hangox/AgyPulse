import Foundation

/// 圣诞中西双雪橇（.sleighGlide）物理步态、高速低空飞行、灯笼二阶弹簧、宽画布安全半宽与节日台词扩展
extension ComposerStatusBarPetState {
    /// 触发低空飞行的输出速率阈值（TPS ≥ 240 t/s 离地 2~4pt 低飞）
    public static let sleighLowFlightTpsThreshold: Double = 240.0

    struct SleighGapClearance {
        let triggerLead: Double
        let landMargin: Double
        let insideBuffer: Double
    }

    var isSleighProfileActive: Bool {
        gaitProfile == .sleighGlide || (activeCustomPet == nil && activeCompanion.isSleigh)
    }

    var isWideSleighCanvas: Bool {
        activeCustomPet == nil && activeCompanion.isSleigh
    }

    /// 计算当前角色在给定状态条宽度下的水平安全边距（单宠恒定 24pt，雪橇按 118×68 宽画布动态护栏）
    func effectiveHorizontalPadding(for barWidth: Double) -> Double {
        let desired = ComposerStatusBarPetBodyCanvas.horizontalSafeHalfWidth(
            companion: activeCompanion,
            customPet: activeCustomPet,
            petScale: activePetScale
        )
        return min(desired, max(24.0, (barWidth - 24.0) * 0.45))
    }

    func resolveHorizontalBounds(barWidth: Double) -> (minX: Double, maxX: Double) {
        let pad = effectiveHorizontalPadding(for: barWidth)
        let minX = pad
        let maxX = max(minX + 20.0, barWidth - pad)
        return (minX, maxX)
    }

    func resolveGapClearance(barWidth: Double) -> SleighGapClearance {
        guard isWideSleighCanvas else {
            return SleighGapClearance(triggerLead: 8.0, landMargin: 14.0, insideBuffer: 3.0)
        }
        let half = effectiveHorizontalPadding(for: barWidth)
        return SleighGapClearance(
            triggerLead: min(30.0, max(18.0, half * 0.45)),
            landMargin: min(38.0, max(26.0, half * 0.58)),
            insideBuffer: min(28.0, max(16.0, half * 0.44))
        )
    }

    mutating func configureGapJumpArc(isRun: Bool) {
        if isSleighProfileActive {
            jumpDuration = isRun ? 0.52 : 0.62
            jumpArcHeight = min(28.0, max(20.0, abs(jumpTargetX - jumpStartX) * 0.24))
            ripples.append(ComposerStatusBarPetRipple(x: x, radius: 5.0, maxRadius: 30.0, life: 0.45, maxLife: 0.45))
        } else {
            jumpDuration = isRun ? 0.34 : 0.44
            jumpArcHeight = min(21.5, max(16.5, abs(jumpTargetX - jumpStartX) * 0.28))
        }
    }

    /// 雪橇二阶弹簧灯笼物理、非行进态低飞高度平滑回落与俯仰角同步
    mutating func stepSleighSecondaryPhysics(dt: Double, input: ComposerStatusBarPetStepInput) {
        guard isSleighProfileActive else {
            sleighHoverOffset = 0
            sleighPitch = 0
            isSleighLowFlying = false
            sleighLanternAngle = 0
            sleighLanternVelocity = 0
            sleighPreviousVx = 0
            return
        }

        let currentVx = direction * speedCurrent
        let accel = (currentVx - sleighPreviousVx) / max(0.016, dt)
        sleighPreviousVx = currentVx

        if pose != .run && pose != .walk {
            isSleighLowFlying = false
            sleighHoverOffset += (0 - sleighHoverOffset) * min(1.0, dt * 9.0)
        }
        if pose == .sit || pose == .sleep || pose == .paw {
            sleighPitch += (0 - sleighPitch) * min(1.0, dt * 10.0)
        } else if pose == .dragged {
            sleighPitch = dragSwing * 0.22
        }

        let targetLanternAngle = resolveLanternTargetAngle(accel: accel)
        let lanternAcc = -38.0 * (sleighLanternAngle - targetLanternAngle) - 5.2 * sleighLanternVelocity
        sleighLanternVelocity += lanternAcc * dt
        sleighLanternAngle = max(-0.95, min(0.95, sleighLanternAngle + sleighLanternVelocity * dt))

        if input.activityState != .streaming {
            isSleighLowFlying = false
        }
    }

    private func resolveLanternTargetAngle(accel: Double) -> Double {
        switch pose {
        case .dragged:
            return max(-0.85, min(0.85, -dragSwing * 0.75))
        case .compact:
            return 0.48
        case .jump:
            return -0.45 - sleighPitch * 0.8
        case .celebrate:
            return sin(gaitPhase) * 0.35
        case .falling:
            return 0.35
        case .sit, .sleep, .paw:
            return 0
        default:
            let speedDrag = -(abs(speedCurrent) / 260.0) * 0.52
            let accelKick = max(-0.5, min(0.5, -accel * 0.0008))
            return max(-0.85, min(0.85, speedDrag + accelKick))
        }
    }

    /// `.sleighGlide` 行进步态（思考平稳滑行 / 流式疾驰 / TPS ≥ 240 离地 2~4pt 低空飞行）
    mutating func stepSleighLocomotion(
        dt: Double,
        minX: Double,
        maxX: Double,
        input: ComposerStatusBarPetStepInput
    ) {
        idleTimer = 0
        stretchTimer = 0
        let isRun = input.activityState == .streaming
        let speedScale = min(1.8, max(0.5, input.customPet?.behavior.speedMultiplier ?? 1.0))

        if !isRun && pauseTimer > 0 {
            pauseTimer -= dt
            pose = .sit
            speedCurrent = 0
            isSleighLowFlying = false
            sleighHoverOffset += (0 - sleighHoverOffset) * min(1.0, dt * 10.0)
            sleighPitch += (0 - sleighPitch) * min(1.0, dt * 10.0)
            y = sleighHoverOffset
            gaitPhase += dt * 2.8
            return
        }

        let tps = max(0, input.streamTps)
        let speedBoost = max(0.0, min(1.0, (tps - 60.0) / 420.0))
        let baseSpeed = isRun ? (96.0 + speedBoost * 130.0) : (input.isCriticalContext ? 62.0 : 52.0)
        let targetSpeed = baseSpeed * speedScale
        let distToWall = direction > 0 ? (maxX - x) : (x - minX)
        let desiredVel = distToWall < 18.0 ? max(16.0, targetSpeed * (distToWall / 18.0)) : targetSpeed
        speedCurrent += (desiredVel - speedCurrent) * min(1.0, dt * 9.0)
        let nextX = x + direction * speedCurrent * dt

        if let gap = input.splitGap,
           tryTriggerGapJump(nextX: nextX, gap: gap, minX: minX, maxX: maxX, isRun: isRun) {
            return
        }
        applyHorizontalAdvance(nextX: nextX, minX: minX, maxX: maxX)

        pose = isRun ? .run : .walk
        gaitPhase += dt * (isRun ? (8.5 + speedBoost * 5.5) : 5.2)
        updateSleighFlightKinematics(dt: dt, isRun: isRun, tps: tps)
        emitSleighTrail(dt: dt, isJump: false)
        stepLocomotionExtras(dt: dt, isRun: isRun, distToWall: distToWall, isCritical: input.isCriticalContext)
    }

    private mutating func updateSleighFlightKinematics(dt: Double, isRun: Bool, tps: Double) {
        let targetHover: Double
        let targetPitch: Double
        if isRun && tps >= Self.sleighLowFlightTpsThreshold {
            isSleighLowFlying = true
            let flyFactor = min(1.0, (tps - Self.sleighLowFlightTpsThreshold) / 260.0)
            targetHover = 2.0 + flyFactor * 2.0 + sin(gaitPhase * 0.65) * 0.4
            targetPitch = -0.055 * (0.6 + flyFactor * 0.4)
        } else if isRun {
            isSleighLowFlying = false
            targetHover = 0.65 + sin(gaitPhase) * 0.25
            targetPitch = 0
        } else {
            isSleighLowFlying = false
            targetHover = 0.3 + sin(gaitPhase * 1.2) * 0.2
            targetPitch = 0
        }
        sleighHoverOffset += (targetHover - sleighHoverOffset) * min(1.0, dt * 8.5)
        sleighPitch += (targetPitch - sleighPitch) * min(1.0, dt * 10.0)
        y = max(0, sleighHoverOffset)
    }

    /// 压缩急刹姿态：平稳贴地、车头微扬、车前铲出小雪堆
    mutating func stepSleighCompacting(dt: Double) {
        idleTimer = 0
        stretchTimer = 0
        speedCurrent = 0
        isSleighLowFlying = false
        sleighHoverOffset = 0
        y = 0
        pose = .compact
        gaitPhase += dt * 3.5
        sleighPitch += (-0.08 - sleighPitch) * min(1.0, dt * 10.0)
        squashX = 1.04
        squashY = 0.96
    }

    /// 高速低空飞行与滑行尾迹（西方圣诞：鲁道夫红鼻星尘雪花 / 鳌拜：大氅暖金星火）
    mutating func emitSleighTrail(dt: Double, isJump: Bool) {
        guard isSleighProfileActive else { return }
        sleighTrailTimer -= dt
        guard sleighTrailTimer <= 0 else { return }

        let fast = isSleighLowFlying || isJump
        sleighTrailTimer = fast ? 0.08 : 0.22
        let tailOffset = direction * 38.0 * max(0.75, min(1.5, activePetScale))
        let isWest = activeCompanion == .westernSantaSleigh

        let spawnX: Double
        if isWest && fast && celebrationParticles.count % 2 == 0 {
            spawnX = x + direction * 34.0 * max(0.75, min(1.5, activePetScale))
        } else {
            spawnX = x - tailOffset
        }
        let spawnY = y + (fast ? 10.0 : 3.5)
        let kind: PetCelebrationParticleKind
        let hex: UInt32
        if isWest {
            let useSnow = fast && celebrationParticles.count % 3 == 0
            kind = useSnow ? .snowflake : .sparkDot
            hex = fast ? (useSnow ? 0x93C5FD : 0xFEF08A) : 0xBAE6FD
        } else {
            let useStar = fast && celebrationParticles.count % 3 == 0
            kind = useStar ? .star : .sparkDot
            hex = fast ? (celebrationParticles.count % 2 == 0 ? 0xFBBF24 : 0xF87171) : 0xFDE68A
        }

        if celebrationParticles.count < 42 {
            celebrationParticles.append(
                ComposerStatusBarPetCelebrationParticle(
                    kind: kind,
                    x: spawnX,
                    y: spawnY,
                    vx: -direction * (fast ? 34.0 : 20.0),
                    vy: fast ? 14.0 : 8.0,
                    colorHex: hex,
                    size: fast ? 3.4 : 2.2,
                    life: 0.72,
                    maxLife: 0.72
                )
            )
        }
    }

    /// 圣诞双雪橇专属庆祝抛洒（轻档原地亮星 / 重档腾空满载抛洒礼盒拐杖糖或金元宝小红包）
    mutating func spawnSleighCelebrationBurst(tier: ComposerStatusBarPetCelebrationTier) {
        let isWest = activeCompanion == .westernSantaSleigh
        let count = tier == .heavy ? 20 : 9
        let westKinds: [PetCelebrationParticleKind] = [.giftBox, .candyCane, .snowflake, .star]
        let eastKinds: [PetCelebrationParticleKind] = [.goldIngot, .redPacket, .star, .sparkDot]
        let westColors: [UInt32] = [0xEF4444, 0x38BDF8, 0x22C55E, 0xFACC15, 0x93C5FD]
        let eastColors: [UInt32] = [0xFACC15, 0xDC2626, 0xF59E0B, 0xFDE047, 0xEF4444]
        let kinds = isWest ? westKinds : eastKinds
        let colors = isWest ? westColors : eastColors

        for idx in 0..<count {
            let ratio = count > 1 ? Double(idx) / Double(count - 1) : 0.5
            let spread = (ratio - 0.5) * 2.0
            let speed = (tier == .heavy ? 58.0 : 34.0) + Double(idx % 3) * 14.0
            let kind = kinds[idx % kinds.count]
            let size: Double = (kind == .giftBox || kind == .goldIngot || kind == .redPacket || kind == .candyCane)
                ? (tier == .heavy ? 5.6 : 4.6)
                : (tier == .heavy ? 4.2 : 3.2)
            celebrationParticles.append(
                ComposerStatusBarPetCelebrationParticle(
                    kind: kind,
                    x: x + spread * 26.0,
                    y: max(12.0, y + 16.0 + Double(idx % 3) * 4.0),
                    vx: spread * speed * 1.15,
                    vy: (tier == .heavy ? 48.0 : 28.0) + (1.0 - abs(spread)) * 22.0,
                    colorHex: colors[idx % colors.count],
                    size: size,
                    life: tier == .heavy ? 1.55 : 1.05,
                    maxLife: tier == .heavy ? 1.55 : 1.05
                )
            )
        }
        ripples.append(
            ComposerStatusBarPetRipple(
                x: x, radius: 5.0, maxRadius: tier == .heavy ? 44.0 : 28.0, life: 0.55, maxLife: 0.55
            )
        )
    }

    // MARK: - 圣诞双雪橇专属双语互动台词（英文严格零 CJK）

    mutating func resolveSleighTapBubbleText(context: ComposerStatusBarPetTapContext) -> String? {
        guard context.companion.isSleigh, context.customPet == nil else { return nil }
        let pool: [String]
        if context.companion == .westernSantaSleigh {
            pool = [
                L10n.tr("Ho Ho Ho!", en: "Ho Ho Ho!"),
                L10n.tr("红鼻子导航中 ✨", en: "Red-nose radar active ✨"),
                L10n.tr("驯鹿今日满血出发！", en: "Rudolph at full charge!"),
                L10n.tr("圣诞袜准备好了吗？", en: "Stockings ready?"),
                L10n.tr("踏雪低飞，礼物准时达！", en: "Snowflight delivery on time!"),
            ]
        } else if context.aobaiPullMode == .warrior {
            pool = [
                L10n.tr("我全都要！", en: "I want them all!"),
                L10n.tr("第一勇士，拉车如飞！", en: "Top warrior pulling at full speed!"),
                L10n.tr("圣诞快乐，免礼！", en: "Merry Christmas, at ease!"),
                L10n.tr("这活我亲自来拉！", en: "I'll pull this load myself!"),
                L10n.tr("满车元宝，稳得很！", en: "Full sleigh of ingots, rock steady!"),
            ]
        } else {
            pool = [
                L10n.tr("我全都要！", en: "I want them all!"),
                L10n.tr("圣诞快乐，免礼！", en: "Merry Christmas, at ease!"),
                L10n.tr("瑞兽开道，百无禁忌！", en: "Lucky beast leads the way!"),
                L10n.tr("元宝管够，继续写码！", en: "Plenty of gold, keep coding!"),
                L10n.tr("这雪橇比八抬大轿快！", en: "Faster than an imperial palanquin!"),
            ]
        }
        let line = pool[sleighQuoteIndex % pool.count]
        sleighQuoteIndex &+= 1
        return line
    }

    func resolveSleighCelebrationText(
        companion: ComposerStatusBarPetCompanion,
        tier: ComposerStatusBarPetCelebrationTier
    ) -> String? {
        if companion == .westernSantaSleigh {
            return tier == .light
                ? L10n.tr("任务完成，叮叮当！🔔", en: "Task complete, jingle bells! 🔔")
                : L10n.tr("Ho Ho Ho! 圣诞大礼满载发放 🎁", en: "Ho Ho Ho! Holiday gifts delivered 🎁")
        }
        if companion == .aobaiSleigh {
            return tier == .light
                ? L10n.tr("不错不错，赏金元宝！💰", en: "Well done, gold ingots for you! 💰")
                : L10n.tr("大功告成！元宝红包全都要！🧧", en: "Mission complete! Ingots & red packets for all! 🧧")
        }
        return nil
    }

    func resolveSleighTreatMessage(companion: ComposerStatusBarPetCompanion, finished: Bool) -> String? {
        if companion == .westernSantaSleigh {
            return finished
                ? L10n.tr("真香！姜饼人能量满格 🍪✨", en: "Yum! Gingerbread power maxed 🍪✨")
                : L10n.tr("哇！香喷喷的姜饼人 🍪", en: "Ooh! Fresh gingerbread man 🍪")
        }
        if companion == .aobaiSleigh {
            return finished
                ? L10n.tr("冰糖葫芦酸甜酥脆，本王笑纳！🍡", en: "Crispy sweet tanghulu, graciously accepted! 🍡")
                : L10n.tr("冰糖葫芦！加速冲过去 🍡", en: "Tanghulu ahead! Full speed! 🍡")
        }
        return nil
    }

    func resolveSleighNapMessage(companion: ComposerStatusBarPetCompanion) -> String? {
        if companion == .westernSantaSleigh {
            return L10n.tr("靠着礼物袋眯一会儿… Zzz", en: "Napping by the gift sack... Zzz")
        }
        if companion == .aobaiSleigh {
            return L10n.tr("靠着金元宝小憩片刻… Zzz", en: "Resting by the gold ingots... Zzz")
        }
        return nil
    }
}
