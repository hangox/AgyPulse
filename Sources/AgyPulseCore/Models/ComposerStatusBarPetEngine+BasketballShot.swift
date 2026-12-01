import CoreGraphics
import Foundation

/// 4 幕连贯投篮与迷你篮筐物理状态模型（世界坐标，严格限制 peakY ≤ 40pt 不切顶）
public struct ComposerStatusBarBasketballShot: Equatable, Sendable {
    public let isLongRange: Bool
    public let spawnConfettiOnSwish: Bool
    public let isCompletionCelebration: Bool
    public let swishBubbleText: String?
    public let totalDuration: Double
    public var elapsed: Double = 0
    public let hoopX: Double
    public let hoopRimY: Double = 22.0
    public var hoopAppearProgress: Double = 0
    public var shooterStartX: Double
    public var releaseX: Double
    public var releaseY: Double = 16.0
    public var ballWorldX: Double
    public var ballWorldY: Double = 6.0
    public var shotPitch: Double = 0
    public var isFollowThroughPose: Bool = false
    public var swishTriggered: Bool = false
    public var swishTimer: Double = 0
    public var trailPoints: [CGPoint] = []

    /// 4 幕演出总时长固定 1.95s
    public static let defaultDuration: Double = 1.95
}

/// 中分篮球鸡 4 幕完整投篮与流式热手跳投扩展
extension ComposerStatusBarPetState {
    struct ShotStartConfig {
        let isLongRange: Bool
        let spawnConfetti: Bool
        let isCompletionCelebration: Bool
        let swishBubble: String?
        let barWidth: Double
        let splitGap: ComposerStatusBarSplitGap?

        init(
            isLongRange: Bool,
            spawnConfetti: Bool,
            isCompletionCelebration: Bool = false,
            swishBubble: String?,
            barWidth: Double,
            splitGap: ComposerStatusBarSplitGap?
        ) {
            self.isLongRange = isLongRange
            self.spawnConfetti = spawnConfetti
            self.isCompletionCelebration = isCompletionCelebration
            self.swishBubble = swishBubble
            self.barWidth = barWidth
            self.splitGap = splitGap
        }
    }

    /// 触发右键「投个三分 🏀」指令（支持远程干拔后仰三分，reduceMotion 时温和退让）
    @discardableResult
    public mutating func triggerThreePointShot(
        companion: ComposerStatusBarPetCompanion,
        customPet: CustomPetDefinition? = nil,
        reduceMotion: Bool = false,
        barWidth: Double? = nil,
        splitGap: ComposerStatusBarSplitGap? = nil
    ) -> ComposerStatusBarPetInteractionEvent {
        activeCompanion = companion
        activeCustomPet = customPet ?? activeCustomPet
        gaitProfile = customPet?.behavior.gaitProfile ?? companion.defaultGaitProfile
        let w = barWidth ?? lastBarWidthForShot
        let g = splitGap ?? lastSplitGapForShot
        if reduceMotion {
            let line = customPet?.pickSpeech(for: .completedHeavy)
                ?? L10n.tr("压哨三分绝杀！✨", en: "Buzzer-beater three! Swish ✨")
            showSpeechBubble(line)
            triggerHappyReaction()
            return .comboCheer
        }
        startBasketballShot(ShotStartConfig(
            isLongRange: true,
            spawnConfetti: true,
            swishBubble: customPet?.pickSpeech(for: .completedHeavy)
                ?? L10n.tr("压哨三分绝杀！✨", en: "Buzzer-beater three! Swish ✨"),
            barWidth: w,
            splitGap: g
        ))
        return .comboCheer
    }

    /// 在 AI streaming 连续生成累计 ~25s 且安全时触发热手跳投；退出流式或切会话清零
    mutating func trackHotHandStreamingShot(input: ComposerStatusBarPetStepInput) {
        if hotHandCooldown > 0 {
            hotHandCooldown = max(0, hotHandCooldown - input.dt)
        }
        let sessionChanged = (trackedSessionSwitchToken != nil && trackedSessionSwitchToken != input.sessionSwitchToken)
            || (!input.conversationId.isEmpty && trackedConversationId != nil && trackedConversationId != input.conversationId)
        guard isDribbleProfileActive,
              !input.reduceMotion,
              !sessionChanged,
              input.activityState == .streaming else {
            hotHandStreamingTimer = 0
            return
        }
        guard activeShot == nil, !isInteractingPose, !isJumpingGap else { return }
        hotHandStreamingTimer += input.dt
        if hotHandStreamingTimer >= 25.0 && hotHandCooldown <= 0 {
            hotHandStreamingTimer = 0
            hotHandCooldown = 18.0
            startBasketballShot(ShotStartConfig(
                isLongRange: false,
                spawnConfetti: false,
                swishBubble: L10n.tr("手感火热！热手跳投 🔥", en: "Heating up! Jumper swish 🔥"),
                barWidth: input.barWidth,
                splitGap: input.splitGap
            ))
        }
    }

    mutating func cancelBasketballShotIfNeeded() {
        guard activeShot != nil || pose == .shooting else { return }
        activeShot = nil
        if pose == .shooting {
            pose = .sit
            y = 0
            vy = 0
            flipAngle = 0
        }
    }

    /// 按安全玻璃翼、避裂口与靠墙自动转身原则确定篮筐目标点并开启 4 幕投篮
    mutating func startBasketballShot(_ cfg: ShotStartConfig) {
        cancelCelebrationIfNeeded()
        fingerSpinTimer = 0
        isJumpingGap = false
        activeTreat = nil
        eatTimer = 0
        idleTimer = 0
        stretchTimer = 0

        let (hoopX, actualLong) = resolveSafeHoopTarget(
            barWidth: cfg.barWidth,
            splitGap: cfg.splitGap,
            wantLongRange: cfg.isLongRange
        )
        direction = hoopX >= x ? 1 : -1
        let releaseWorldX = x + direction * 5.0
        pose = .shooting
        speedCurrent = 0
        y = 0
        vy = 0
        squashX = 1.12
        squashY = 0.88
        happyTimer = max(happyTimer, 1.8)
        activeShot = ComposerStatusBarBasketballShot(
            isLongRange: actualLong,
            spawnConfettiOnSwish: cfg.spawnConfetti,
            isCompletionCelebration: cfg.isCompletionCelebration,
            swishBubbleText: cfg.swishBubble,
            totalDuration: ComposerStatusBarBasketballShot.defaultDuration,
            hoopX: hoopX,
            shooterStartX: x,
            releaseX: releaseWorldX,
            ballWorldX: releaseWorldX,
            ballWorldY: 7.0
        )
    }

    /// 计算篮筐安全世界坐标 X 与实际射程：自动避开左右边缘和 splitGap 裂口、靠墙转身、窄翼自动缩短至 34~48pt
    func resolveSafeHoopTarget(
        barWidth: Double,
        splitGap: ComposerStatusBarSplitGap?,
        wantLongRange: Bool
    ) -> (hoopX: Double, isLongRange: Bool) {
        let safeMin = 28.0
        let safeMax = max(safeMin + 24.0, barWidth - 28.0)
        var wingMin = safeMin
        var wingMax = safeMax

        if let gap = splitGap {
            let leftWingMax = max(safeMin + 12.0, Double(gap.gapMinXInBar) - 18.0)
            let rightWingMin = min(safeMax - 12.0, Double(gap.gapMaxXInBar) + 18.0)
            if x <= Double(gap.gapMinXInBar) {
                wingMax = leftWingMax
            } else if x >= Double(gap.gapMaxXInBar) {
                wingMin = rightWingMin
            } else {
                let leftW = leftWingMax - safeMin
                let rightW = safeMax - rightWingMin
                if leftW >= rightW { wingMax = leftWingMax } else { wingMin = rightWingMin }
            }
        }

        let wingWidth = wingMax - wingMin
        let isNarrowWing = wingWidth < 90.0
        let desiredDist: Double = isNarrowWing
            ? min(48.0, max(34.0, wingWidth * 0.68))
            : (wantLongRange ? 80.0 : 60.0)
        let effectiveLong = wantLongRange && !isNarrowWing && wingWidth >= 100.0

        let rightSpace = wingMax - x
        let leftSpace = x - wingMin
        let chooseRight: Bool
        if direction > 0 {
            chooseRight = rightSpace >= desiredDist * 0.85 || rightSpace >= leftSpace
        } else {
            chooseRight = !(leftSpace >= desiredDist * 0.85 || leftSpace >= rightSpace)
        }

        let rawTarget = chooseRight ? (x + desiredDist) : (x - desiredDist)
        let clampedHoop = min(wingMax, max(wingMin, rawTarget))
        return (clampedHoop, effectiveLong)
    }

    /// 推演第 1～4 幕连贯投篮物理与篮筐 Swish 动画（返回 true 表示本帧已由投篮状态独占消费）
    mutating func stepBasketballShot(dt: Double, activity: LiveActivityState) -> Bool {
        guard var shot = activeShot else { return false }
        direction = shot.hoopX >= shot.shooterStartX ? 1 : -1
        shot.elapsed += dt
        let t = shot.elapsed

        // 第 1 幕 0.00~0.28s 弹出 & 第 4 幕 1.55~1.95s 淡出缩回
        if t < 0.24 {
            let p = t / 0.24
            shot.hoopAppearProgress = min(1.12, sin(p * .pi * 0.62) * 1.12)
        } else if t > shot.totalDuration - 0.38 {
            let p = max(0, (shot.totalDuration - t) / 0.38)
            shot.hoopAppearProgress = p
        } else {
            shot.hoopAppearProgress = 1.0
        }

        stepShooterBodyDuringShot(t: t, shot: &shot)
        stepShotBasketballFlight(t: t, dt: dt, shot: &shot)

        if shot.swishTimer > 0 {
            shot.swishTimer = max(0, shot.swishTimer - dt)
        }
        if t >= shot.totalDuration {
            activeShot = nil
            pose = activity == .idle ? .sit : (activity == .streaming ? .run : .walk)
            y = 0
            vy = 0
            basketballXOffset = 7.5
            basketballY = 0
            squashX = 1.08
            squashY = 0.92
            return true
        }
        activeShot = shot
        return true
    }

    private mutating func stepShooterBodyDuringShot(t: Double, shot: inout ComposerStatusBarBasketballShot) {
        if t < 0.28 {
            y = 0
            shot.shotPitch = 0.08
            shot.isFollowThroughPose = false
            basketballXOffset = 5.2
            basketballY = 7.0
        } else if t < 0.56 {
            let jumpP = (t - 0.28) / 0.28
            y = sin(jumpP * .pi) * 9.0
            let leanBack = shot.isLongRange ? -0.26 : -0.16
            shot.shotPitch = leanBack * sin(jumpP * .pi)
            partHairSwingAngle = -direction * 0.28 * sin(jumpP * .pi)
            if t >= 0.42 && !shot.isFollowThroughPose {
                shot.releaseX = x + direction * 5.0
                shot.releaseY = min(28.0, y + 15.0)
                shot.isFollowThroughPose = true
            }
            if t < 0.42 {
                basketballXOffset = 5.0
                basketballY = 14.5
            }
        } else {
            if y > 0 {
                y = 0
                squashX = 1.18
                squashY = 0.82
                spawnLandingDust(at: x)
            }
            shot.shotPitch = 0
            // 落地保持 0.35s+ 压腕耍帅动作直到 1.25s
            shot.isFollowThroughPose = t < 1.25
        }
    }

    private mutating func stepShotBasketballFlight(
        t: Double,
        dt: Double,
        shot: inout ComposerStatusBarBasketballShot
    ) {
        guard t >= 0.42 else {
            shot.ballWorldX = x + direction * basketballXOffset
            shot.ballWorldY = y + basketballY
            return
        }
        if t < 0.92 {
            let p = (t - 0.42) / 0.50
            shot.ballWorldX = shot.releaseX + (shot.hoopX - shot.releaseX) * p
            let arcHeight = shot.isLongRange ? 15.0 : 11.5
            let rawY = shot.releaseY + (shot.hoopRimY - shot.releaseY) * p + 4.0 * arcHeight * p * (1.0 - p)
            shot.ballWorldY = min(40.0, rawY)
            basketballSpinAngle -= dt * 16.0
            if shot.trailPoints.last.map({ abs($0.x - shot.ballWorldX) > 7.0 }) ?? true {
                shot.trailPoints.append(CGPoint(x: shot.ballWorldX, y: shot.ballWorldY))
                if shot.trailPoints.count > 6 { shot.trailPoints.removeFirst() }
            }
            return
        }
        if !shot.swishTriggered {
            shot.swishTriggered = true
            shot.swishTimer = 0.48
            triggerSwishEffects(shot: shot)
        }
        stepPostSwishBallBounce(t: t, dt: dt, shot: &shot)
    }

    private mutating func triggerSwishEffects(shot: ComposerStatusBarBasketballShot) {
        ripples.append(ComposerStatusBarPetRipple(x: shot.hoopX, radius: 2, maxRadius: 14, life: 0.4, maxLife: 0.4))
        floaters.append(
            ComposerStatusBarPetFloater(
                kind: .sparkle, x: shot.hoopX - 6, y: shot.hoopRimY + 6, vx: -6, vy: 14, life: 0.9, maxLife: 0.9
            )
        )
        floaters.append(
            ComposerStatusBarPetFloater(
                kind: .note, x: shot.hoopX + 6, y: shot.hoopRimY + 6, vx: 6, vy: 15, life: 0.9, maxLife: 0.9
            )
        )
        let originX = x
        x = shot.hoopX
        spawnCelebrationBurst(count: shot.spawnConfettiOnSwish ? 6 : 3, confetti: shot.spawnConfettiOnSwish)
        x = originX
        if let bubble = shot.swishBubbleText {
            showSpeechBubble(bubble, duration: 1.8)
        }
    }

    private mutating func stepPostSwishBallBounce(
        t: Double,
        dt: Double,
        shot: inout ComposerStatusBarBasketballShot
    ) {
        let footTargetX = x + direction * 7.5
        let elapsedAfterSwish = t - 0.92
        if elapsedAfterSwish < 0.16 {
            let p = elapsedAfterSwish / 0.16
            shot.ballWorldX = shot.hoopX
            shot.ballWorldY = max(0, shot.hoopRimY * (1.0 - p))
        } else {
            let rollP = min(1.0, (elapsedAfterSwish - 0.16) / 0.56)
            shot.ballWorldX = shot.hoopX + (footTargetX - shot.hoopX) * rollP
            if rollP < 0.55 {
                let b1 = rollP / 0.55
                shot.ballWorldY = sin(b1 * .pi) * 6.5
            } else {
                let b2 = (rollP - 0.55) / 0.45
                shot.ballWorldY = sin(b2 * .pi) * 2.5
            }
            basketballSpinAngle += dt * 10.0
        }
        basketballXOffset = (shot.ballWorldX - x) * direction
        basketballY = shot.ballWorldY
    }
}
