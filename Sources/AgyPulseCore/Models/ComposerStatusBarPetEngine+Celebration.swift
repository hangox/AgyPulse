import Foundation

/// 屋顶萌宠任务完成庆祝物理编排、防秒闪/切会话防误触、打断收敛与撒花粒子扩展
extension ComposerStatusBarPetState {
    private struct CelebrationBounds {
        let minX: Double
        let maxX: Double
    }

    /// 跟踪会话活跃时长与切换，决定是否在任务收尾时触发完成庆祝或打断进行中的庆祝
    mutating func trackSessionAndCelebrationTrigger(input: ComposerStatusBarPetStepInput) {
        if trackedSessionSwitchToken == nil {
            trackedSessionSwitchToken = input.sessionSwitchToken
            trackedConversationId = input.conversationId
        } else {
            let tokenChanged = trackedSessionSwitchToken != input.sessionSwitchToken
            let convChanged = !input.conversationId.isEmpty && trackedConversationId != input.conversationId
            if tokenChanged || convChanged {
                trackedSessionSwitchToken = input.sessionSwitchToken
                trackedConversationId = input.conversationId
                activeWorkDuration = 0
                hadHeavyWorkInRun = false
                wasActiveInSession = false
                cancelBasketballShotIfNeeded()
                cancelCelebrationIfNeeded()
                applyIdleSleepOnSessionSwitchIfEligible(input: input)
                return
            }
        }

        if input.activityState != .idle {
            cancelCelebrationIfNeeded()
            wasActiveInSession = true
            activeWorkDuration += input.dt
            if input.activityState == .compacting || input.activityState == .tool {
                hadHeavyWorkInRun = true
            }
            return
        }

        guard wasActiveInSession else { return }
        let duration = activeWorkDuration
        let hadHeavy = hadHeavyWorkInRun
        wasActiveInSession = false
        activeWorkDuration = 0
        hadHeavyWorkInRun = false

        let effectiveStyle = input.customPet?.behavior.celebrationStyle ?? input.celebrationStyle
        guard duration >= 2.5,
              celebrationCooldown <= 0,
              effectiveStyle != .off,
              !isInteractingPose,
              !isJumpingGap else {
            return
        }

        let tier: ComposerStatusBarPetCelebrationTier = (duration >= 18.0 || hadHeavy) ? .heavy : .light
        startCelebration(
            tier: tier,
            style: effectiveStyle,
            reduceMotion: input.reduceMotion,
            customPet: input.customPet
        )
    }

    /// 启动任务完成庆祝动作（供完成触发器、设置页试玩按钮与 Star 感谢彩蛋共用）
    public mutating func startCelebration(
        tier: ComposerStatusBarPetCelebrationTier,
        style: ComposerStatusBarPetCelebrationStyle,
        reduceMotion: Bool,
        customPet: CustomPetDefinition? = nil,
        customBubbleText: String? = nil
    ) {
        guard style != .off else { return }
        activeCustomPet = customPet
        celebrationTier = tier
        celebrationStyleActive = style
        celebrationCooldown = 4.0
        idleTimer = 0
        stretchTimer = 0
        flipAngle = 0
        vy = 0
        celebrationSprintOriginX = x
        let trimmedCustomBubble = customBubbleText?.trimmingCharacters(in: .whitespacesAndNewlines)
        let bubbleText: String?
        if let trimmedCustomBubble, !trimmedCustomBubble.isEmpty {
            bubbleText = trimmedCustomBubble
        } else {
            let speechKey: CustomPetSpeechKey = tier == .heavy ? .completedHeavy : .completedLight
            bubbleText = resolveCelebrationBubbleText(tier: tier, key: speechKey, customPet: customPet)
        }
        if isDribbleProfileActive {
            startDribbleCelebrationShot(tier: tier, reduceMotion: reduceMotion, bubbleText: bubbleText)
            return
        }

        pose = .celebrate
        happyTimer = max(happyTimer, 1.4)
        if let bubbleText {
            showSpeechBubble(bubbleText, duration: 2.0)
        }

        if reduceMotion {
            celebrationDuration = 1.4
            celebrationTimer = 1.4
            return
        }

        applyNonDribbleCelebrationStyle(style: style, tier: tier)
    }

    private mutating func startDribbleCelebrationShot(
        tier: ComposerStatusBarPetCelebrationTier,
        reduceMotion: Bool,
        bubbleText: String?
    ) {
        if reduceMotion {
            pose = .celebrate
            happyTimer = max(happyTimer, 1.4)
            celebrationDuration = 1.4
            celebrationTimer = 1.4
            if let bubbleText { showSpeechBubble(bubbleText, duration: 2.0) }
            triggerHappyReaction()
            return
        }
        startBasketballShot(ShotStartConfig(
            isLongRange: tier == .heavy,
            spawnConfetti: tier == .heavy,
            isCompletionCelebration: true,
            swishBubble: bubbleText,
            barWidth: lastBarWidthForShot,
            splitGap: lastSplitGapForShot
        ))
    }

    private mutating func applyNonDribbleCelebrationStyle(
        style: ComposerStatusBarPetCelebrationStyle,
        tier: ComposerStatusBarPetCelebrationTier
    ) {
        switch style {
        case .tieredCeremony:
            celebrationDuration = tier == .heavy ? (isSleighProfileActive ? 2.4 : 2.1) : 1.35
            celebrationTimer = celebrationDuration
            if isSleighProfileActive {
                if tier == .heavy {
                    y = 1.0
                    vy = 112.0
                }
                spawnSleighCelebrationBurst(tier: tier)
            } else if tier == .heavy {
                y = 0.6
                vy = 136.0
            } else {
                y = 0.5
                vy = 94.0
                spawnCelebrationBurst(count: 2, confetti: false)
            }
        case .gentleBow:
            celebrationDuration = 1.15
            celebrationTimer = 1.15
            if isSleighProfileActive {
                spawnSleighCelebrationBurst(tier: .light)
            } else {
                spawnCelebrationBurst(count: 2, confetti: false)
            }
        case .joyfulSprint:
            celebrationDuration = 1.9
            celebrationTimer = 1.9
        case .off:
            celebrationTimer = 0
            pose = .sit
        }
    }

    /// 鼠标高优交互或新任务启动时立即中断未完成的庆祝并平稳归零姿态（仅中断完成庆祝发起的投篮）
    mutating func cancelCelebrationIfNeeded() {
        if activeShot?.isCompletionCelebration == true {
            cancelBasketballShotIfNeeded()
        }
        guard pose == .celebrate || celebrationTimer > 0 else { return }
        celebrationTimer = 0
        celebrationDuration = 0
        flipAngle = 0
        sleighPitch = 0
        vy = 0
        if pose == .celebrate {
            y = 0
            pose = .sit
        }
    }

    mutating func stepActiveCelebration(
        dt: Double,
        minX: Double,
        maxX: Double,
        input: ComposerStatusBarPetStepInput
    ) -> Bool {
        guard pose == .celebrate && celebrationTimer > 0 else { return false }
        celebrationTimer -= dt
        if celebrationTimer <= 0 {
            celebrationTimer = 0
            celebrationDuration = 0
            flipAngle = 0
            vy = 0
            y = 0
            pose = .sit
            squashX = 1.12
            squashY = 0.88
            return true
        }

        if input.reduceMotion {
            y = 0
            flipAngle = 0
            gaitPhase += dt * 4.0
            happyTimer = max(happyTimer, 0.25)
            return true
        }

        let bounds = CelebrationBounds(minX: minX, maxX: maxX)
        switch celebrationStyleActive {
        case .tieredCeremony:
            stepTieredCeremonyFrame(dt: dt)
        case .gentleBow:
            y = 0
            flipAngle = 0
            gaitPhase += dt * 5.2
            happyTimer = max(happyTimer, 0.25)
        case .joyfulSprint:
            stepJoyfulSprintFrame(dt: dt, bounds: bounds, splitGap: input.splitGap)
        case .off:
            cancelCelebrationIfNeeded()
        }
        return true
    }

    private mutating func stepTieredCeremonyFrame(dt: Double) {
        let elapsed = celebrationDuration - celebrationTimer
        if elapsed < 0.08 && y <= 1.0 {
            squashX = 1.12; squashY = 0.88; gaitPhase += dt * 6.0
            return
        }
        if y > 0 || vy > 0 {
            y += vy * dt
            vy -= (isSleighProfileActive ? 420.0 : 480.0) * dt
            if isSleighProfileActive {
                flipAngle = 0
                sleighPitch = sin(gaitPhase * 0.8) * 0.08
            } else if celebrationTier == .heavy {
                flipAngle -= (.pi * 2.0) * (dt / 0.56)
                if gaitProfile == .jiangshiHop || activeCompanion == .chineseZombie {
                    talismanDetachedOffsetY = max(0, y * 0.65)
                }
            }
            gaitPhase += dt * (isSleighProfileActive ? 8.0 : 11.0)
            if y <= 0 { finishTieredCeremonyLanding() }
            return
        }
        flipAngle = 0
        if isSleighProfileActive { sleighPitch = sin(gaitPhase * 0.8) * 0.06 }
        happyTimer = max(happyTimer, 0.3)
        gaitPhase += dt * (celebrationTier == .heavy ? 9.5 : 5.5)
    }

    private mutating func finishTieredCeremonyLanding() {
        y = 0; vy = 0; flipAngle = 0; sleighPitch = 0; talismanDetachedOffsetY = 0
        squashX = 1.22; squashY = 0.78
        spawnLandingDust(at: x)
        if isSleighProfileActive {
            sleighLanternVelocity += 3.6
            ripples.append(ComposerStatusBarPetRipple(x: x, radius: 6.0, maxRadius: 42.0, life: 0.5, maxLife: 0.5))
        } else if celebrationTier == .heavy {
            spawnCelebrationBurst(count: 5, confetti: true)
            if isDribbleProfileActive {
                floaters.append(ComposerStatusBarPetFloater(kind: .note, x: x - 5, y: 24, vx: -6, vy: 18, life: 1.0, maxLife: 1.0))
                floaters.append(ComposerStatusBarPetFloater(kind: .sparkle, x: x + 6, y: 25, vx: 6, vy: 18, life: 1.0, maxLife: 1.0))
            }
        }
    }

    private mutating func stepJoyfulSprintFrame(
        dt: Double,
        bounds: CelebrationBounds,
        splitGap: ComposerStatusBarSplitGap?
    ) {
        let elapsed = celebrationDuration - celebrationTimer
        let wing = resolveSafeWingBounds(for: x, bounds: bounds, splitGap: splitGap)
        if elapsed < 0.78 {
            let nextX = x + direction * 96.0 * dt
            if nextX >= wing.maxX {
                x = wing.maxX
                direction = -1
            } else if nextX <= wing.minX {
                x = wing.minX
                direction = 1
            } else {
                x = nextX
            }
            gaitPhase += dt * 15.0
            y = max(0, sin(gaitPhase) * 0.5)
            return
        }
        if elapsed < 0.84 && y <= 0.1 {
            y = 0.5
            vy = 110.0
            spawnCelebrationBurst(count: 4, confetti: true)
        }
        if y > 0 || vy > 0 {
            y += vy * dt
            vy -= 440.0 * dt
            if y <= 0 {
                y = 0
                vy = 0
                squashX = 1.2
                squashY = 0.8
                spawnLandingDust(at: x)
            }
        }
        gaitPhase += dt * 9.0
        happyTimer = max(happyTimer, 0.25)
    }

    private func resolveSafeWingBounds(
        for currentX: Double,
        bounds: CelebrationBounds,
        splitGap: ComposerStatusBarSplitGap?
    ) -> CelebrationBounds {
        guard let gap = splitGap else { return bounds }
        let wingGapMargin = isWideSleighCanvas ? resolveGapClearance(barWidth: lastBarWidthForShot).landMargin : 16.0
        let leftLimit = max(bounds.minX, Double(gap.gapMinXInBar) - wingGapMargin)
        let rightLimit = min(bounds.maxX, Double(gap.gapMaxXInBar) + wingGapMargin)
        if currentX <= Double(gap.gapMinXInBar) && leftLimit > bounds.minX + 12.0 {
            return CelebrationBounds(minX: bounds.minX, maxX: leftLimit)
        }
        if bounds.maxX > rightLimit + 12.0 {
            return CelebrationBounds(minX: rightLimit, maxX: bounds.maxX)
        }
        return bounds
    }

    mutating func spawnCelebrationBurst(count: Int, confetti: Bool) {
        let palette: [UInt32] = [0xFBBF24, 0x34D399, 0x38BDF8, 0xF472B6, 0xA78BFA]
        for idx in 0..<max(1, count) {
            let spread = Double(idx) - Double(max(0, count - 1)) * 0.5
            let kind: PetCelebrationParticleKind = confetti && idx % 2 == 1 ? .confetti : .star
            celebrationParticles.append(ComposerStatusBarPetCelebrationParticle(
                kind: kind, x: x + spread * 4.0, y: max(12.0, y + 18.0),
                vx: spread * 14.0, vy: confetti ? (28.0 + Double(idx % 3) * 10.0) : (18.0 + Double(idx % 2) * 6.0),
                colorHex: palette[idx % palette.count], size: kind == .star ? 3.8 : 2.8, life: 1.05, maxLife: 1.05
            ))
        }
    }

    mutating func stepCelebrationParticles(dt: Double) {
        if celebrationCooldown > 0 { celebrationCooldown = max(0, celebrationCooldown - dt) }
        celebrationParticles = celebrationParticles.compactMap { item in
            var next = item
            next.x += next.vx * dt; next.y += next.vy * dt; next.vy -= 52.0 * dt; next.life -= dt
            return next.life > 0 && next.y >= -2.0 ? next : nil
        }
    }

    private func resolveCelebrationBubbleText(
        tier: ComposerStatusBarPetCelebrationTier,
        key: CustomPetSpeechKey,
        customPet: CustomPetDefinition?
    ) -> String? {
        if let customPet {
            guard customPet.behavior.enableBubbles else { return nil }
            if let line = customPet.pickSpeech(for: key) { return line }
            if tier == .light {
                return L10n.tr("搞定啦 ✨", en: "Done ✨")
            }
            if customPet.species == .dog {
                return L10n.tr("大工程搞定！汪！", en: "Big win! Woof!")
            }
            if customPet.species == .cat {
                return L10n.tr("大功告成，快夸我～", en: "Purrfect finish~")
            }
            return L10n.tr("大功告成！✨", en: "Mission complete! ✨")
        }
        if activeCompanion == .basketballChick {
            return tier == .light
                ? L10n.tr("漂亮，轻松上篮！🏀", en: "Swish! Easy layup! 🏀")
                : L10n.tr("压哨绝杀！两年半就等这一刻 ✨", en: "Buzzer-beater slam! Worth the practice ✨")
        }
        if let zombieLine = resolveZombieCelebrationText(companion: activeCompanion, tier: tier) {
            return zombieLine
        }
        if let sleighLine = resolveSleighCelebrationText(companion: activeCompanion, tier: tier) {
            return sleighLine
        }
        if tier == .light {
            return L10n.tr("搞定啦 ✨", en: "Done ✨")
        }
        return L10n.tr("大功告成！✨", en: "Mission complete! ✨")
    }
}
