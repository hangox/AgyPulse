import CoreGraphics
import Foundation

/// 屋顶萌宠视图刷新率分档（真静止/打盹 10fps，常规步态 30fps，高动态动作 60fps）
public enum ComposerStatusBarPetCadence: Equatable, Sendable {
    case lowPower
    case standard
    case high
}

/// 屋顶 3D 萌宠伴侣纯数学状态机（可脱离 UI 在 AgyPulseCoreTests 中完整验证）
public struct ComposerStatusBarPetState: Equatable, Sendable {
    /// 待机超过 18 秒后先伸懒腰再进入打盹状态
    public static let idleToSleepThresholdSec: Double = 18.0
    public static let stretchDurationSec: Double = 1.1

    public var x: Double
    public var y: Double
    public var vy: Double = 0
    public var direction: Double
    public var pose: ComposerStatusBarPetPose
    public var gaitPhase: Double
    public var flipAngle: Double = 0
    public var dragSwing: Double = 0
    public var idleTimer: Double
    public var pauseTimer: Double
    public var stretchTimer: Double
    public var turnTimer: Double
    public var blinkTimer: Double
    public var isBlinking: Bool
    public var happyTimer: Double
    public var eatTimer: Double = 0
    public var tapComboCount: Int = 0
    public var tapComboResetTimer: Double = 0
    public var hoverLookTimer: Double = 0
    public var strokeDistance: Double = 0
    public var strokeReactionCooldown: Double = 0
    public var squashX: Double
    public var squashY: Double
    public var speedCurrent: Double
    public var isJumpingGap: Bool
    public var jumpStartX: Double
    public var jumpTargetX: Double
    public var jumpProgress: Double
    public var jumpDuration: Double
    public var jumpArcHeight: Double = 18.5
    public var safeFallTargetX: Double?
    public var activeTreat: ComposerStatusBarPetTreat?
    public var speechBubble: ComposerStatusBarPetSpeechBubble?
    public var celebrationTimer: Double = 0
    public var celebrationDuration: Double = 0
    public var celebrationTier: ComposerStatusBarPetCelebrationTier = .light
    public var celebrationStyleActive: ComposerStatusBarPetCelebrationStyle = .tieredCeremony
    public var celebrationCooldown: Double = 0
    public var celebrationParticles: [ComposerStatusBarPetCelebrationParticle] = []
    public var activeWorkDuration: Double = 0
    public var hadHeavyWorkInRun: Bool = false
    public var wasActiveInSession: Bool = false
    public var trackedSessionSwitchToken: Int?
    public var trackedConversationId: String?
    public var celebrationSprintOriginX: Double = 0
    public var activeCustomPet: CustomPetDefinition?
    public var activeCompanion: ComposerStatusBarPetCompanion = .husky
    public var gaitProfile: ComposerStatusBarPetGaitProfile = .quadruped
    public var aobaiPullMode: AobaiSleighPullMode = .defaultMode
    public var sleighHoverOffset: Double = 0
    public var sleighPitch: Double = 0
    public var isSleighLowFlying: Bool = false
    public var sleighLanternAngle: Double = 0
    public var sleighLanternVelocity: Double = 0
    var sleighTrailTimer: Double = 0
    var sleighPreviousVx: Double = 0
    var sleighQuoteIndex: Int = 0
    var activePetScale: Double = 1.0
    public var talismanFreezeTimer: Double = 0
    public var talismanFlutterAngle: Double = 0
    public var talismanDetachedOffsetY: Double = 0
    public var lostBandageTimer: Double = 0
    var previousHopCycle: Int = 0
    public var drawerBounce = ComposerStatusBarPetDrawerBounceState()
    public var basketballY: Double = 0
    public var basketballXOffset: Double = 8.0
    public var basketballSpinAngle: Double = 0
    public var basketballScale: Double = 1.0
    public var fingerSpinTimer: Double = 0
    public var partHairSwingAngle: Double = 0
    public var activeShot: ComposerStatusBarBasketballShot?
    public var hotHandStreamingTimer: Double = 0
    public var hotHandCooldown: Double = 0
    var lastBarWidthForShot: Double = 640
    var lastSplitGapForShot: ComposerStatusBarSplitGap?
    var previousDribbleCycle: Int = 0
    var noteSpawnTimer: Double = 0
    public var footprints: [ComposerStatusBarPetFootprint] = []
    public var landingDust: [ComposerStatusBarPetDust] = []
    public var ripples: [ComposerStatusBarPetRipple] = []
    public var floaters: [ComposerStatusBarPetFloater] = []

    var floaterSpawnTimer: Double = 0
    var footprintTimer: Double = 0
    var pawTimer: Double = 0
    var pauseCooldown: Double = 5.5

    public init(initialX: Double = 120) {
        self.x = initialX
        self.y = 0
        self.direction = 1
        self.pose = .sit
        self.gaitPhase = 0
        self.idleTimer = 0
        self.pauseTimer = 0
        self.stretchTimer = 0
        self.turnTimer = 0
        self.blinkTimer = 2.6
        self.isBlinking = false
        self.happyTimer = 0
        self.squashX = 1
        self.squashY = 1
        self.speedCurrent = 0
        self.isJumpingGap = false
        self.jumpStartX = 0
        self.jumpTargetX = 0
        self.jumpProgress = 0
        self.jumpDuration = 0.42
    }

    public var isInteractingPose: Bool {
        pose.isInteractivePose
    }

    /// 处于静止坐姿或打盹态且无互动/庆祝粒子/气泡时，视图层可降至 12fps 节能
    public var prefersLowPowerCadence: Bool {
        (pose == .sleep || pose == .sit)
            && !isJumpingGap
            && !drawerBounce.isActive
            && happyTimer <= 0
            && hoverLookTimer <= 0
            && celebrationTimer <= 0
            && talismanFreezeTimer <= 0
            && lostBandageTimer <= 0
            && talismanDetachedOffsetY <= 0
            && fingerSpinTimer <= 0
            && activeShot == nil
            && pose != .frozen
            && pose != .shooting
            && activeTreat == nil
            && speechBubble == nil
            && !isInteractingPose
            && !isSleighLowFlying
            && abs(sleighLanternAngle) <= 0.03
            && abs(sleighLanternVelocity) <= 0.12
            && celebrationParticles.isEmpty
            && floaters.isEmpty
            && landingDust.isEmpty
            && footprints.isEmpty
    }

    /// 是否需要 60fps 高刷新率（高速冲刺、投篮、后空翻、拖拽、掉落、庆祝、低空飞行或明显形变/转身中）
    public var prefersHighRefreshCadence: Bool {
        pose == .run
            || pose == .shooting
            || pose == .backflip
            || pose == .dragged
            || pose == .falling
            || pose == .celebrate
            || isJumpingGap
            || drawerBounce.isActive
            || isSleighLowFlying
            || abs(sleighLanternVelocity) > 0.35
            || activeShot != nil
            || abs(squashX - 1.0) > 0.03
            || abs(squashY - 1.0) > 0.03
            || turnTimer > 0
    }

    /// 根据当前行为与形变动态选择三档刷新率（10fps / 30fps / 60fps）
    public var preferredCadence: ComposerStatusBarPetCadence {
        if prefersLowPowerCadence {
            return .lowPower
        }
        if prefersHighRefreshCadence {
            return .high
        }
        return .standard
    }

    /// 触发一次「摸摸头」开心回弹与冒心心动作
    public mutating func triggerHappyReaction() {
        happyTimer = 1.45
        squashX = 1.14
        squashY = 0.86
        floaters.append(
            ComposerStatusBarPetFloater(
                kind: .heart, x: x + direction * 6, y: 22,
                vx: direction * 3, vy: 18, life: 1.05, maxLife: 1.05
            )
        )
    }

    /// 返回与当前宠物坐标、行进方向严格对齐的底缘流光中心 X（pt）
    public func syncedBeamCenterX(for activityState: LiveActivityState) -> Double {
        switch activityState {
        case .streaming:
            return x - direction * 10.0
        case .thinking:
            return x - direction * 4.0
        case .idle, .tool, .compacting:
            return x
        }
    }

    /// 返回与当前宠物动作（敲击/压缩节拍、跨栏腾空高度）联动的流光透明度乘数
    public func syncedBeamAlphaMultiplier(for activityState: LiveActivityState) -> Double {
        var alpha = 1.0
        if activityState == .tool || activityState == .compacting {
            alpha = 0.82 + 0.18 * abs(sin(gaitPhase * 0.5))
        }
        let totalY = y + drawerBounce.offsetY
        if totalY > 0 {
            alpha *= max(0.45, 1.0 - totalY / 34.0)
        }
        return min(1.0, max(0.0, alpha))
    }

    /// 按状态机规则步进一帧（优先响应鼠标拖拽/自由落体/后空翻/吃零食，其次处理裂口跨栏与状态机）
    public mutating func step(_ input: ComposerStatusBarPetStepInput) {
        let dt = min(0.05, max(0.001, input.dt.isFinite ? input.dt : 0.016))
        let width = max(60.0, input.barWidth)
        let (minX, maxX) = syncStepContextAndBounds(input: input, width: width, dt: dt)

        trackHotHandStreamingShot(input: input)
        trackSessionAndCelebrationTrigger(input: input)
        stepBlinkAndTimers(dt: dt)
        stepInteractionTimers(dt: dt)
        stepBipedalSecondaryPhysics(dt: dt)
        stepBasketballSecondaryPhysics(dt: dt, activity: input.activityState)
        stepSleighSecondaryPhysics(dt: dt, input: input)
        stepParticles(dt: dt)
        stepCelebrationParticles(dt: dt)
        stepDrawerBounce(dt: dt, activity: input.activityState, reduceMotion: input.reduceMotion)

        if stepPriorityInteraction(dt: dt, minX: minX, maxX: maxX, input: input) { return }
        if stepActiveCelebration(dt: dt, minX: minX, maxX: maxX, input: input) { return }
        if input.reduceMotion {
            applyReduceMotionStep(minX: minX, maxX: maxX, activity: input.activityState)
            return
        }
        if isJumpingGap {
            stepActiveGapJump(dt: dt, activity: input.activityState)
            return
        }
        if drawerBounce.isActive && drawerBounce.ownsJumpPose {
            return
        }
        if let gap = input.splitGap, checkInsideOpeningGap(gap: gap, minX: minX, maxX: maxX) {
            return
        }

        switch input.activityState {
        case .idle: stepIdle(dt: dt, sleepDelaySec: input.customPet?.behavior.sleepDelaySec)
        case .tool: stepTool(dt: dt)
        case .compacting: stepCompacting(dt: dt)
        case .thinking, .streaming: stepLocomotion(dt: dt, minX: minX, maxX: maxX, input: input)
        }
    }

    private mutating func syncStepContextAndBounds(
        input: ComposerStatusBarPetStepInput,
        width: Double,
        dt: Double
    ) -> (Double, Double) {
        activeCompanion = input.companion
        activeCustomPet = input.customPet
        activePetScale = input.petScale
        aobaiPullMode = input.aobaiPullMode
        gaitProfile = input.customPet?.behavior.gaitProfile ?? input.companion.defaultGaitProfile
        lastBarWidthForShot = width
        lastSplitGapForShot = input.splitGap

        let bounds = resolveHorizontalBounds(barWidth: width)
        x = min(bounds.maxX, max(bounds.minX, x))
        squashX += (1.0 - squashX) * min(1.0, dt * 14.0)
        squashY += (1.0 - squashY) * min(1.0, dt * 14.0)
        return bounds
    }
}
