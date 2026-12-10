import CoreGraphics
import Foundation

/// 屋顶 3D 萌宠鼠标交互状态机扩展（摸头/叫醒/3连击/悬停撸毛/喂零食/拎后颈拖拽/状态短气泡/命中热区）
extension ComposerStatusBarPetState {
    /// 计算宠物在 flipped 屋顶视图中的交互热区矩形（普通单宠 40×30pt，雪橇编队 96×34pt，按 petScale 同步缩放）
    public func petHitRectInBar(roofHeight: Double, petScale: Double = 1.0) -> CGRect {
        let ps = max(0.5, petScale)
        let hitWidth = (isWideSleighCanvas ? 96.0 : 40.0) * ps
        let hitHeight = (isWideSleighCanvas ? 34.0 : 30.0) * ps
        return CGRect(
            x: x - hitWidth * 0.5,
            y: roofHeight - totalElevationY * ps - hitHeight + 2.0 * ps,
            width: hitWidth,
            height: hitHeight
        )
    }

    /// 触发一次单击摸头 / 唤醒 / 3 连击蹦高翻转
    @discardableResult
    public mutating func triggerTapInteraction(
        context: ComposerStatusBarPetTapContext
    ) -> ComposerStatusBarPetInteractionEvent {
        cancelBasketballShotIfNeeded()
        cancelCelebrationIfNeeded()
        activeCompanion = context.companion
        activeCustomPet = context.customPet ?? activeCustomPet
        aobaiPullMode = context.aobaiPullMode
        idleTimer = 0
        stretchTimer = 0

        if let talismanEvent = handleTalismanTapIfSupported(context: context) {
            return talismanEvent
        }
        if context.companion == .westernZombie {
            lostBandageTimer = 1.6
        }

        if pose == .sleep {
            return wakeFromSleepByTap(context: context)
        }
        if let hoopEvent = handleBasketballTapIfSupported(context: context) {
            return hoopEvent
        }

        tapComboCount = tapComboResetTimer > 0 ? (tapComboCount + 1) : 1
        tapComboResetTimer = 0.75

        if tapComboCount >= 3 {
            tapComboCount = 0
            tapComboResetTimer = 0
            triggerBackflip()
            if context.companion.isSleigh && context.customPet == nil {
                spawnSleighCelebrationBurst(tier: .light)
            }
            let comboLine = context.customPet?.pickSpeech(for: .comboCheer)
                ?? resolveComboDefaultLine(context: context)
            showSpeechBubble(comboLine)
            return .comboCheer
        }

        triggerHappyReaction()
        let bubble = resolveZombieTapBubbleText(context: context)
            ?? resolveSleighTapBubbleText(context: context)
            ?? resolveContextualBubbleText(context: context)
        showSpeechBubble(bubble)
        return .petHead
    }

    private mutating func wakeFromSleepByTap(context: ComposerStatusBarPetTapContext) -> ComposerStatusBarPetInteractionEvent {
        pose = .falling
        y = max(y, 5.0)
        vy = -65.0
        squashX = 0.88
        squashY = 1.16
        happyTimer = 1.25
        tapComboCount = 1
        tapComboResetTimer = 0.75
        floaters.append(
            ComposerStatusBarPetFloater(kind: .bang, x: x, y: 26, vx: 0, vy: 15, life: 0.75, maxLife: 0.75)
        )
        let wakeLine = context.customPet?.pickSpeech(for: .wakeUp)
            ?? L10n.tr("再眯 5 分钟嘛…", en: "Five more mins...")
        showSpeechBubble(wakeLine)
        return .petHead
    }

    /// 悬停张望与左右来回撸毛检测（每次完成有效抚摸冷却后返回 true 记入今日计数）
    @discardableResult
    public mutating func updateHoverStroke(
        localX: Double,
        isInsidePet: Bool,
        dx: Double,
        dt: Double
    ) -> Bool {
        if pose != .sleep && pose != .dragged {
            let deltaX = localX - x
            if abs(deltaX) > 3.5 {
                direction = deltaX >= 0 ? 1 : -1
                hoverLookTimer = 0.45
            } else if isInsidePet {
                hoverLookTimer = 0.35
            }
        }

        guard isInsidePet, pose != .dragged else {
            strokeDistance = max(0, strokeDistance - dt * 18.0)
            return false
        }

        strokeDistance += abs(dx)
        guard strokeDistance >= 26.0, strokeReactionCooldown <= 0 else {
            return false
        }
        strokeDistance = 0
        strokeReactionCooldown = 0.72
        idleTimer = 0
        stretchTimer = 0
        happyTimer = max(happyTimer, 1.35)
        squashX = 1.09
        squashY = 0.91
        floaters.append(
            ComposerStatusBarPetFloater(
                kind: .heart, x: x + direction * 5, y: y + 23,
                vx: direction * 2.5, vy: 16, life: 0.95, maxLife: 0.95
            )
        )
        return true
    }

    /// 投放专属小零食（猫小鱼干 / 狗小骨头 / 节日姜饼人&冰糖葫芦 / 自定义零食），自动避开裂口并引导小跑啃食
    @discardableResult
    public mutating func triggerFeedTreat(
        companion: ComposerStatusBarPetCompanion,
        barWidth: Double,
        splitGap: ComposerStatusBarSplitGap?,
        customPet: CustomPetDefinition? = nil
    ) -> ComposerStatusBarPetInteractionEvent {
        cancelBasketballShotIfNeeded()
        cancelCelebrationIfNeeded()
        activeCompanion = companion
        activeCustomPet = customPet ?? activeCustomPet
        let bounds = resolveHorizontalBounds(barWidth: barWidth)
        let minX = max(30.0, bounds.minX)
        let maxX = max(minX + 20.0, min(barWidth - 30.0, bounds.maxX))
        let throwDist = isWideSleighCanvas ? 64.0 : 28.0
        var targetX = min(maxX, max(minX, x + direction * throwDist))
        if abs(targetX - x) < (isWideSleighCanvas ? 36.0 : 12.0) {
            targetX = x + throwDist <= maxX ? x + throwDist : max(minX, x - throwDist)
        }
        if let gap = splitGap {
            let left = Double(gap.gapMinXInBar)
            let right = Double(gap.gapMaxXInBar)
            let gapBuffer = isWideSleighCanvas ? resolveGapClearance(barWidth: barWidth).landMargin : 18.0
            if targetX >= left - 8.0 && targetX <= right + 8.0 {
                let candidateLeft = max(minX, left - gapBuffer)
                let candidateRight = min(maxX, right + gapBuffer)
                targetX = abs(x - candidateLeft) <= abs(x - candidateRight) ? candidateLeft : candidateRight
            }
        }

        let kind: ComposerStatusBarPetTreatKind = customPet?.effectiveTreatKind ?? (companion.isDog ? .bone : .fish)
        let treatEmoji = customPet?.effectiveTreatEmoji ?? companion.defaultTreatEmoji
        let treatLabel = customPet?.treat.label ?? companion.defaultTreatLabel
        activeTreat = ComposerStatusBarPetTreat(
            kind: kind, x: targetX, y: 24.0, vy: 0, landed: false, eatProgress: 0,
            customEmoji: treatEmoji, customLabel: treatLabel
        )
        eatTimer = 0
        idleTimer = 0
        stretchTimer = 0
        isJumpingGap = false
        direction = targetX >= x ? 1 : -1
        let defaultMsg = resolveFeedTreatDefaultMessage(companion: companion, kind: kind, customPet: customPet)
        showSpeechBubble(customPet?.pickSpeech(for: .treat) ?? defaultMsg, duration: 1.5)
        return .feedTreat
    }

    private func resolveFeedTreatDefaultMessage(
        companion: ComposerStatusBarPetCompanion,
        kind: ComposerStatusBarPetTreatKind,
        customPet: CustomPetDefinition?
    ) -> String {
        if customPet == nil {
            if let sleighMsg = resolveSleighTreatMessage(companion: companion, finished: false) { return sleighMsg }
            if companion == .westernZombie { return L10n.tr("啊呜！小脑子满血 🧠", en: "Nom! Brain boost 🧠") }
            if companion == .chineseZombie { return L10n.tr("糯米真香，灵力恢复 🍡", en: "Sweet rice ball 🍡") }
            if companion == .basketballChick { return L10n.tr("嘎嘣脆！香酥玉米粒 🌽", en: "Crunchy sweet corn! 🌽") }
        }
        return kind == .fish ? L10n.tr("小鱼干来啦！", en: "Yummy fish!") : L10n.tr("香香大骨头！", en: "Tasty bone!")
    }

    /// 开始或更新拎后颈拖拽位置
    public mutating func beginOrUpdateDrag(
        x nextX: Double,
        yOffset nextY: Double,
        barWidth: Double,
        maxLiftHeight: Double = 30.0
    ) {
        cancelBasketballShotIfNeeded()
        cancelCelebrationIfNeeded()
        let prevX = x
        let bounds = resolveHorizontalBounds(barWidth: barWidth)
        x = min(bounds.maxX, max(bounds.minX, nextX))
        y = min(maxLiftHeight, max(2.0, nextY))
        vy = 0; flipAngle = 0; pose = .dragged; isJumpingGap = false
        drawerBounce = ComposerStatusBarPetDrawerBounceState()
        activeTreat = nil; eatTimer = 0; idleTimer = 0; stretchTimer = 0
        let delta = x - prevX
        dragSwing = max(-1.2, min(1.2, dragSwing * 0.72 + delta * 0.08))
        if isSleighProfileActive {
            sleighLanternVelocity -= delta * 0.32
            sleighPitch = dragSwing * 0.22
        }
        squashX = 0.94; squashY = 1.08
        if hoverLookTimer <= 0 && abs(delta) > 0.4 { direction = delta > 0 ? 1 : -1 }
    }

    /// 松开鼠标结束拖拽，进入自由落体（若在裂口正上方则自动滑向最近一侧玻璃翼）
    public mutating func endDrag(barWidth: Double, splitGap: ComposerStatusBarSplitGap?) {
        guard pose == .dragged else { return }
        let bounds = resolveHorizontalBounds(barWidth: barWidth)
        let clampedX = min(bounds.maxX, max(bounds.minX, x))
        safeFallTargetX = nil
        if let gap = splitGap {
            let left = Double(gap.gapMinXInBar)
            let right = Double(gap.gapMaxXInBar)
            let clearance = resolveGapClearance(barWidth: barWidth)
            let checkBuf = isWideSleighCanvas ? clearance.insideBuffer : 6.0
            let safeOffset = isWideSleighCanvas ? clearance.landMargin : 16.0
            if clampedX >= left - checkBuf && clampedX <= right + checkBuf {
                let leftSafe = max(bounds.minX, left - safeOffset)
                let rightSafe = min(bounds.maxX, right + safeOffset)
                let leftFits = (left - safeOffset) >= bounds.minX
                let rightFits = (right + safeOffset) <= bounds.maxX
                let chooseLeft = (leftFits != rightFits) ? leftFits : (abs(clampedX - leftSafe) <= abs(clampedX - rightSafe))
                safeFallTargetX = chooseLeft ? leftSafe : rightSafe
                direction = chooseLeft ? -1 : 1
            }
        }
        pose = .falling; vy = 0; dragSwing = 0
    }

    /// 菜单指令：立刻伸懒腰进入团睡打盹
    public mutating func triggerNapNow() {
        cancelBasketballShotIfNeeded()
        cancelCelebrationIfNeeded()
        pose = .sleep; y = 0; vy = 0; flipAngle = 0
        sleighPitch = 0; sleighHoverOffset = 0; isSleighLowFlying = false
        dragSwing = 0; activeTreat = nil; eatTimer = 0; isJumpingGap = false
        idleTimer = Self.idleToSleepThresholdSec + Self.stretchDurationSec + 1.0
        let msg: String
        if activeCustomPet == nil, let sleighNap = resolveSleighNapMessage(companion: activeCompanion) {
            msg = sleighNap
        } else if activeCompanion == .westernZombie && activeCustomPet == nil {
            msg = L10n.tr("啪叽！躺平装死中…", en: "Plop! Playing dead...")
        } else if activeCompanion == .chineseZombie && activeCustomPet == nil {
            msg = L10n.tr("立正闭眼，原地定身…", en: "Standing still...")
        } else if activeCompanion == .basketballChick && activeCustomPet == nil {
            msg = L10n.tr("抱球眯一会～ Zzz", en: "Napping with my ball~ Zzz")
        } else {
            msg = L10n.tr("晚安，眯一会儿～", en: "Nap time~")
        }
        showSpeechBubble(msg, duration: 1.5)
    }

    /// 触发原地蹦高翻跟头 + 多颗爱心
    public mutating func triggerBackflip() {
        pose = .backflip
        y = max(y, 1.0)
        vy = 140.0
        flipAngle = 0
        happyTimer = 1.65
        isJumpingGap = false
        for offset in [-8.0, 0.0, 8.0] {
            floaters.append(
                ComposerStatusBarPetFloater(
                    kind: .heart, x: x + offset, y: y + 24,
                    vx: offset * 0.8, vy: 19.0 + abs(offset) * 0.4, life: 1.15, maxLife: 1.15
                )
            )
        }
    }

    mutating func showSpeechBubble(_ text: String, duration: Double = 1.95) {
        guard activeCustomPet?.behavior.enableBubbles ?? true else { return }
        speechBubble = ComposerStatusBarPetSpeechBubble(text: text, life: duration, maxLife: duration)
    }

    private func resolveComboDefaultLine(context: ComposerStatusBarPetTapContext) -> String {
        if context.customPet == nil {
            if context.companion == .westernSantaSleigh {
                return L10n.tr("Ho Ho Ho! 驯鹿起飞啦 ✨", en: "Ho Ho Ho! Reindeer takeoff! ✨")
            }
            if context.companion == .aobaiSleigh {
                return L10n.tr("我全都要！满载起飞 🧧", en: "I want them all! Full takeoff 🧧")
            }
        }
        let isDog = context.customPet.map { $0.species == .dog } ?? context.companion.isDog
        return isDog
            ? L10n.tr("汪！超开心飞起来啦！", en: "Woof! So happy!")
            : L10n.tr("呼噜～开心转圈圈！", en: "Purr~ happy flip!")
    }

    private func resolveContextualBubbleText(context: ComposerStatusBarPetTapContext) -> String {
        if context.isCriticalContext {
            return context.customPet?.pickSpeech(for: .criticalContext)
                ?? L10n.tr("上下文快满啦，记得开新会话喔", en: "Context almost full, consider a new chat")
        }
        switch context.activityState {
        case .streaming:
            if context.streamTps >= 80 {
                return context.customPet?.pickSpeech(for: .streamingFast)
                    ?? L10n.tr("好快好快，跑不过来啦！", en: "Whoa, sprinting fast!")
            }
            return context.customPet?.pickSpeech(for: .streaming)
                ?? L10n.tr("输出好顺滑，冲呀！", en: "Smooth streaming!")
        case .thinking:
            return context.customPet?.pickSpeech(for: .thinking)
                ?? L10n.tr("在认真想方案呢…", en: "Thinking carefully...")
        case .tool:
            return context.customPet?.pickSpeech(for: .tool)
                ?? L10n.tr("帮手正在干活啦！", en: "Running tools!")
        case .compacting:
            return context.customPet?.pickSpeech(for: .compacting)
                ?? L10n.tr("踩实踩实～省内存！", en: "Compacting context~")
        case .idle:
            if let line = context.customPet?.pickSpeech(for: .idle) { return line }
            let isDog = context.customPet.map { $0.species == .dog } ?? context.companion.isDog
            return isDog
                ? L10n.tr("摇尾巴陪你写代码！", en: "Wagging beside your code!")
                : L10n.tr("蹭蹭～陪你写代码呀", en: "Purr~ coding with you")
        }
    }

    mutating func stepInteractionTimers(dt: Double) {
        if tapComboResetTimer > 0 {
            tapComboResetTimer = max(0, tapComboResetTimer - dt)
            if tapComboResetTimer <= 0 { tapComboCount = 0 }
        }
        if hoverLookTimer > 0 { hoverLookTimer = max(0, hoverLookTimer - dt) }
        if strokeReactionCooldown > 0 { strokeReactionCooldown = max(0, strokeReactionCooldown - dt) }
        if pose != .dragged { dragSwing *= max(0, 1.0 - dt * 10.0) }
        if var bubble = speechBubble {
            bubble.life -= dt
            speechBubble = bubble.life > 0 ? bubble : nil
        }
    }

    /// 处理交互专属强接管态（返回 true 表示已消费本帧物理更新）
    mutating func stepPriorityInteraction(
        dt: Double,
        minX: Double,
        maxX: Double,
        input: ComposerStatusBarPetStepInput
    ) -> Bool {
        if pose == .frozen {
            stepFrozenPose(dt: dt, activity: input.activityState)
            return true
        }
        if pose == .shooting, stepBasketballShot(dt: dt, activity: input.activityState) {
            return true
        }
        if pose == .dragged {
            speedCurrent = 0
            gaitPhase += dt * 7.2
            return true
        }
        if pose == .falling {
            stepFalling(dt: dt, activity: input.activityState)
            return true
        }
        if pose == .backflip {
            stepBackflip(dt: dt, activity: input.activityState)
            return true
        }
        if activeTreat != nil || pose == .eating {
            stepTreatAndEating(dt: dt, minX: minX, maxX: maxX, activity: input.activityState)
            return true
        }
        if hoverLookTimer > 0 && input.activityState == .idle && pose == .sit {
            speedCurrent = 0
            gaitPhase += dt * 3.8
            return true
        }
        return false
    }
}
