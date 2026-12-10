import CoreGraphics
import Foundation

/// 窗口右上角 2.5D 萌宠纯逻辑物理与多动作状态机引擎
public struct CornerPetRigEngine: Equatable, Sendable {
    public static let huntingPupilScale: Double = 1.48
    public static let petStrokeTriggerThreshold: Double = 0.24
    public static let pettedHoldDurationSec: Double = 2.4
    public static let celebratingHoldDurationSec: Double = 1.5
    public static let celebrationHappySquintDurationSec: Double = 0.9
    public static let blinkIntervalSec: Double = 3.8
    public static let blinkDurationSec: Double = 0.19

    public private(set) var snapshot: CornerPetRenderSnapshot = .initial
    public internal(set) var isSleeping: Bool = false

    var leftEyeSpring = Spring2DAnimator(
        response: 0.14,
        dampingRatio: 0.78,
        stopPositionEpsilon: 0.0002,
        stopVelocityEpsilon: 0.002
    )
    var rightEyeSpring = Spring2DAnimator(
        response: 0.14,
        dampingRatio: 0.78,
        stopPositionEpsilon: 0.0002,
        stopVelocityEpsilon: 0.002
    )
    var breathingPhase: Double = 0
    var codingTapPhase: Double = 0
    var greetWavePhase: Double = 0
    var sleepWindPhase: Double = 0
    var blinkTimerSec: Double = 0
    var blinkProgressSec: Double?
    var nextBlinkIntervalSec: Double = 3.4
    var blinkCycleCount: Int = 0
    var isPendingDoubleBlink: Bool = false
    var petStrokeAccumulator: Double = 0
    var lastPettingPoint: CGPoint?
    var pettedRemainingSec: Double = 0
    var petParticleCooldownSec: Double = 0
    var celebratingRemainingSec: Double = 0
    var celebrationPhase: Double = 0
    var alertPhase: Double = 0
    var previousAIState: CornerPetAIState = .idle
    var currentPupilScale: Double = 1.0
    var currentPeekSinkNormalizedY: Double = 0.0
    var currentEyelidClosure: Double = 0.0
    var currentEyelidStyle: CornerPetEyelidStyle = .naturalBlink
    var currentIsHappySquint: Bool = false
    var currentHeadTiltRadians: Double = 0.0
    var currentHeadLookOffset: CGPoint = .zero
    var currentParticleIntensity: Double = 0.0
    var particlePulseCount: Int = 0

    // MARK: - v2 多动作巡游与久置睡眠状态

    var idleInactiveDurationSec: Double = 0
    var isAutoSleeping: Bool = false
    var activePatrolElapsedSec: Double?
    var activeInterruptElapsedSec: Double?
    var interruptStartProgress: Double = 0
    var lastPatrolTravelProgress: Double = 0
    var hasEmittedRoofEchoInCurrentPatrol: Bool = false
    var roofPetEchoPulseCount: Int = 0
    var pendingStartCompletedPatrol: Bool = false
    var pendingInterruptCompletedPatrol: Bool = false

    // MARK: - v3 拆层微表情与透明视频运行态

    var currentEarLeftTiltRadians: Double = 0
    var currentEarRightTiltRadians: Double = 0
    var currentPawLeftLiftNormalizedY: Double = 0
    var currentPawRightLiftNormalizedY: Double = 0
    var currentEyeSparkleOpacity: Double = 0
    var currentEyeDrowsyOpacity: Double = 0
    var currentMouthFocusOpacity: Double = 0
    var currentMouthYawnOpacity: Double = 0
    var yawnToSleepRemainingSec: Double = 0
    var activeVideoClipState: CornerPetActiveVideoClip = .none
    var videoPlaybackTokenCounter: Int = 0

    // MARK: - 打字键盘节奏监听反馈态

    var typingActivityEnergy: Double = 0
    var typingPawLeftPulse: Double = 0
    var typingPawRightPulse: Double = 0
    var typingNextLeftPaw: Bool = true
    var typingReturnPulse: Double = 0
    var typingEarWigglePhase: Double = 0
    var typingEarPulse: Double = 0
    var typingBeatSign: Double = 1.0

    // MARK: - 墙沿探出与害羞缩回避让态

    var currentWallRetractProgress: Double = 0.0
    var currentTopExtraPeekRatio: Double = 0.0
    var shyAvoidanceHoldSec: Double = 0.0

    public init() {}

    /// 当前是否正处于原地庆祝演出中
    public var isCompletedPatrolActive: Bool {
        activePatrolElapsedSec != nil || pendingStartCompletedPatrol
    }

    /// 庆祝演出是否处于前 0.9 秒微笑弯月眼窗口
    var isCelebrationHappySquintActive: Bool {
        if let elapsed = activePatrolElapsedSec {
            return elapsed <= Self.celebrationHappySquintDurationSec
        }
        if celebratingRemainingSec > 0 {
            let elapsed = max(0, Self.celebratingHoldDurationSec - celebratingRemainingSec)
            return elapsed <= Self.celebrationHappySquintDurationSec
        }
        return false
    }

    /// 显式切换或设置打盹睡眠状态
    public mutating func setSleeping(_ sleeping: Bool) {
        let wasAlreadySleeping = isSleeping || isAutoSleeping
        isSleeping = sleeping
        isAutoSleeping = false
        idleInactiveDurationSec = 0
        if sleeping {
            pettedRemainingSec = 0
            celebratingRemainingSec = 0
            petStrokeAccumulator = 0
            lastPettingPoint = nil
            activePatrolElapsedSec = nil
            activeInterruptElapsedSec = nil
            pendingStartCompletedPatrol = false
            if !wasAlreadySleeping {
                triggerYawnToSleepIfNeeded()
            }
        } else {
            cancelYawnToSleepTransition()
        }
    }

    /// 切换睡着/唤醒状态
    public mutating func toggleSleep() {
        setSleeping(!isSleeping)
    }

    /// 主动触发一次摸头开心呼噜状态（供点击或右键菜单调用）
    public mutating func triggerPetting() {
        wakeUpFromIdleIfNeeded()
        pettedRemainingSec = Self.pettedHoldDurationSec
        petStrokeAccumulator = 0
        emitParticlePulse()
    }

    /// 主动触发一次完成态跃出巡游与招手互动（4~6s 自动收回，可随时被打断）
    public mutating func triggerCompletedPatrol() {
        wakeUpFromIdleIfNeeded()
        pendingInterruptCompletedPatrol = false
        activeInterruptElapsedSec = nil
        pendingStartCompletedPatrol = true
        celebratingRemainingSec = Self.celebratingHoldDurationSec
        celebrationPhase = 0
        emitParticlePulse()
    }

    /// 主动触发一次庆祝脉冲（与 `triggerCompletedPatrol` 保持兼容语义）
    public mutating func triggerCelebration() {
        triggerCompletedPatrol()
    }

    /// 当用户敲键盘或点击宿主工作区时，立刻温柔打断巡游并平滑退回右上角半探头
    public mutating func interruptCompletedPatrol() {
        idleInactiveDurationSec = 0
        isAutoSleeping = false
        guard activePatrolElapsedSec != nil || pendingStartCompletedPatrol else { return }
        pendingStartCompletedPatrol = false
        activePatrolElapsedSec = nil
        celebratingRemainingSec = 0
        hasEmittedRoofEchoInCurrentPatrol = false
        if lastPatrolTravelProgress > 0.005 {
            pendingInterruptCompletedPatrol = true
        } else {
            lastPatrolTravelProgress = 0
        }
    }

    /// 重置久置睡眠计时器并唤醒自动休眠
    public mutating func resetIdleTimer() {
        idleInactiveDurationSec = 0
        isAutoSleeping = false
        cancelYawnToSleepTransition()
    }

    /// 推进单帧物理模拟与状态机，返回最新渲染快照
    @discardableResult
    public mutating func step(input: CornerPetTickInput) -> CornerPetRenderSnapshot {
        let dt = min(max(input.dt, 0.0), 1.0 / 20.0)
        let isMultiState = input.spec.multiState != nil
        syncAITransition(aiState: input.aiState, isMultiState: isMultiState)
        updateTimersAndGestures(dt: dt, input: input, isMultiState: isMultiState)
        let patrolFrame = stepMultiStatePatrol(dt: dt, input: input)
        updateShyAvoidanceTimer(dt: dt, input: input, patrolPhase: patrolFrame.phase)

        let state = resolveBehaviorState(input: input, patrolPhase: patrolFrame.phase)
        stepTypingDynamics(dt: dt, input: input, state: state, patrolPhase: patrolFrame.phase)
        updateEyeSprings(dt: dt, input: input, state: state, isMultiState: isMultiState)
        updateVisualCurves(dt: dt, input: input, state: state, patrolPhase: patrolFrame.phase, isMultiState: isMultiState)
        let videoState = stepLayeredRigAndVideo(dt: dt, input: input, state: state, patrolFrame: patrolFrame)
        let spriteResolution = resolveSpritePresentation(input: input, state: state, patrolFrame: patrolFrame)

        snapshot = buildRenderSnapshot(
            input: input,
            state: state,
            patrolFrame: patrolFrame,
            spriteResolution: spriteResolution,
            videoState: videoState
        )
        return snapshot
    }

    private func buildRenderSnapshot(
        input: CornerPetTickInput,
        state: CornerPetBehaviorState,
        patrolFrame: PatrolFrameResult,
        spriteResolution: SpritePresentation,
        videoState: (clip: CornerPetActiveVideoClip, token: Int)
    ) -> CornerPetRenderSnapshot {
        let isMultiState = input.spec.multiState != nil
        let activeEyes = input.spec.activeEyes(isSideEdgeDock: input.isSideEdgeDock)
        return CornerPetRenderSnapshot(
            behaviorState: state,
            leftPupilOffsetNormalized: Self.clampOffset(
                leftEyeSpring.position,
                eye: activeEyes.left,
                maxOffsetRatio: activeEyes.maxOffsetRatio
            ),
            rightPupilOffsetNormalized: Self.clampOffset(
                rightEyeSpring.position,
                eye: activeEyes.right,
                maxOffsetRatio: activeEyes.maxOffsetRatio
            ),
            pupilScale: currentPupilScale,
            eyelidClosure: currentEyelidClosure,
            isHappySquint: currentIsHappySquint,
            breathingScaleX: 1.0 - sin(breathingPhase) * input.spec.breathingAmplitude * 0.35,
            breathingScaleY: 1.0 + sin(breathingPhase) * input.spec.breathingAmplitude,
            peekSinkNormalizedY: currentPeekSinkNormalizedY,
            bounceOffsetNormalizedY: isMultiState ? 0.0 : resolveLegacyBounceOffsetY(state: state),
            headTiltRadians: currentHeadTiltRadians,
            particlePulseCount: isMultiState ? 0 : particlePulseCount,
            particleIntensity: isMultiState ? 0.0 : currentParticleIntensity,
            showHappyOverlay: currentIsHappySquint,
            showSleepOverlay: state == .sleeping,
            activeSpriteKey: spriteResolution.key,
            activeLedgeAnchorNormalizedY: spriteResolution.ledgeAnchorNormalizedY,
            activeDisplayWidthScale: spriteResolution.displayWidthScale,
            horizontalFlip: patrolFrame.horizontalFlip,
            patrolPhase: patrolFrame.phase,
            patrolTravelProgress: patrolFrame.travelProgress,
            headLookOffsetNormalized: currentHeadLookOffset,
            roofPetEchoPulseCount: roofPetEchoPulseCount,
            earLeftTiltRadians: currentEarLeftTiltRadians,
            earRightTiltRadians: currentEarRightTiltRadians,
            pawLeftLiftNormalizedY: currentPawLeftLiftNormalizedY,
            pawRightLiftNormalizedY: currentPawRightLiftNormalizedY,
            eyeSparkleOpacity: currentEyeSparkleOpacity,
            eyeDrowsyOpacity: currentEyeDrowsyOpacity,
            mouthFocusOpacity: currentMouthFocusOpacity,
            mouthYawnOpacity: currentMouthYawnOpacity,
            activeVideoClip: videoState.clip,
            videoPlaybackToken: videoState.token,
            wallRetractProgress: currentWallRetractProgress,
            topEdgeExtraPeekRatio: currentTopExtraPeekRatio,
            eyelidStyle: currentEyelidStyle
        )
    }
}

// MARK: - 纯函数与常量支持

extension CornerPetRigEngine {
    /// 纯函数：将相对指针目标位置钳位在眼眶椭圆 `maxOffsetRatio` 范围内
    public static func targetPupilOffset(
        pointerNormalized: CGPoint?,
        eye: CornerPetEyeSpec,
        maxOffsetRatio: Double
    ) -> CGPoint {
        guard let ptr = pointerNormalized else { return .zero }
        let maxRx = max(0, eye.radiusX * maxOffsetRatio)
        let maxRy = max(0, eye.radiusY * maxOffsetRatio)
        guard maxRx > 0, maxRy > 0 else { return .zero }

        let dx = ptr.x - eye.centerX
        let dy = ptr.y - eye.centerY
        let dist = hypot(dx, dy)
        guard dist > 1e-6 else { return .zero }

        let reach = min(1.0, dist / 0.85)
        let raw = CGPoint(x: (dx / dist) * maxRx * reach, y: (dy / dist) * maxRy * reach)
        return clampOffset(raw, eye: eye, maxOffsetRatio: maxOffsetRatio)
    }

    /// 纯函数：确保任何偏移向量严格落在眼眶椭圆 `maxOffsetRatio` 边界内
    public static func clampOffset(
        _ offset: CGPoint,
        eye: CornerPetEyeSpec,
        maxOffsetRatio: Double
    ) -> CGPoint {
        let maxRx = max(0, eye.radiusX * maxOffsetRatio)
        let maxRy = max(0, eye.radiusY * maxOffsetRatio)
        guard maxRx > 0, maxRy > 0 else { return .zero }
        let norm = hypot(offset.x / maxRx, offset.y / maxRy)
        guard norm > 1.0 else { return offset }
        return CGPoint(x: offset.x / norm, y: offset.y / norm)
    }

    /// 纯函数：将歪头画布中的水平/垂直方向向量逆旋转补偿，使带倾斜角度的眼眶容器瞳孔严格指向屏幕方向
    public static func compensateTiltedGazeOffset(
        _ offset: CGPoint,
        tiltRadians: Double
    ) -> CGPoint {
        guard abs(tiltRadians) > 1e-6 else { return offset }
        let cosT = cos(tiltRadians)
        let sinT = sin(tiltRadians)
        return CGPoint(
            x: offset.x * cosT + offset.y * sinT,
            y: -offset.x * sinT + offset.y * cosT
        )
    }

    /// 判断指针是否进入舞台周边的捕猎专注热区
    public static func isPointerInHuntingZone(_ pointer: CGPoint?) -> Bool {
        guard let ptr = pointer else { return false }
        return abs(ptr.x - 0.5) <= 1.35 && abs(ptr.y - 0.45) <= 1.35
    }
}
