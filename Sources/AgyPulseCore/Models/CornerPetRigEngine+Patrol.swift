import CoreGraphics
import Foundation

/// CornerPetRigEngine 的多动作状态映射、完成态巡游剧本扩展
extension CornerPetRigEngine {
    /// 低频伴随时只采一次鼠标，分步积分以保持眨眼、动作和休眠计时的速度。
    public mutating func stepFrame(input: CornerPetTickInput) -> CornerPetRenderSnapshot {
        let count = max(1, Int(ceil(min(0.15, max(0, input.dt)) / 0.05)))
        var stepInput = input
        stepInput.dt /= Double(count)
        for _ in 1..<count { _ = step(input: stepInput) }
        return step(input: stepInput)
    }

    /// 停表期间只在真正到达自动入睡时刻唤醒一次。
    public func remainingTimeToSleep(threshold: Double) -> TimeInterval? {
        guard !isSleeping, !isAutoSleeping else { return nil }
        return max(0, max(10, threshold) - idleInactiveDurationSec)
    }

    /// 仅补记静置时间，避免把停表期间的大步长传给弹簧和视频。
    public mutating func advanceQuietTime(_ elapsed: TimeInterval) {
        guard !isSleeping, !isAutoSleeping, activePatrolElapsedSec == nil,
              activeInterruptElapsedSec == nil, pettedRemainingSec <= 0 else { return }
        idleInactiveDurationSec += max(0, elapsed)
    }

    struct PatrolFrameResult {
        var phase: CornerPetPatrolPhase = .none
        var spriteKey: CornerPetSpriteKey?
        var travelProgress: Double = 0.0
        var horizontalFlip: Bool = false
    }

    struct SpritePresentation {
        var key: CornerPetSpriteKey
        var ledgeAnchorNormalizedY: Double
        var displayWidthScale: Double
    }

    mutating func wakeUpFromIdleIfNeeded() {
        isSleeping = false
        isAutoSleeping = false
        idleInactiveDurationSec = 0
        cancelYawnToSleepTransition()
    }

    mutating func emitParticlePulse() {
        particlePulseCount += 1
        currentParticleIntensity = 1.0
    }

    mutating func syncAITransition(aiState: CornerPetAIState, isMultiState: Bool) {
        if aiState != .idle {
            idleInactiveDurationSec = 0
            isAutoSleeping = false
        }
        if aiState == .completed && previousAIState != .completed && !isSleeping {
            if isMultiState {
                triggerCompletedPatrol()
            } else {
                celebratingRemainingSec = Self.celebratingHoldDurationSec
                celebrationPhase = 0
                emitParticlePulse()
            }
        } else if isMultiState, isBusyAIState(aiState), isCompletedPatrolActive {
            interruptCompletedPatrol()
        }
        previousAIState = aiState
    }

    mutating func updateTimersAndGestures(dt: TimeInterval, input: CornerPetTickInput, isMultiState: Bool) {
        if pettedRemainingSec > 0 { pettedRemainingSec = max(0, pettedRemainingSec - dt) }
        if petParticleCooldownSec > 0 { petParticleCooldownSec = max(0, petParticleCooldownSec - dt) }
        if celebratingRemainingSec > 0 { celebratingRemainingSec = max(0, celebratingRemainingSec - dt) }

        updateAutoIdleSleepTimer(dt: dt, input: input, isMultiState: isMultiState)
        updatePettingGesture(dt: dt, input: input, isMultiState: isMultiState)
    }

    mutating func stepMultiStatePatrol(dt: TimeInterval, input: CornerPetTickInput) -> PatrolFrameResult {
        guard let multi = input.spec.multiState else {
            resetPatrolTimers()
            return PatrolFrameResult()
        }
        let seq = multi.completedSequence

        if let interruptResult = stepInterruptRetract(dt: dt, seq: seq) {
            return interruptResult
        }
        if pendingStartCompletedPatrol {
            pendingStartCompletedPatrol = false
            activePatrolElapsedSec = 0
            hasEmittedRoofEchoInCurrentPatrol = false
        }
        guard let elapsed = activePatrolElapsedSec else {
            lastPatrolTravelProgress = 0
            return PatrolFrameResult()
        }
        return advanceInPlaceCelebration(nextElapsed: elapsed + dt, seq: seq)
    }

    func resolveBehaviorState(input: CornerPetTickInput, patrolPhase: CornerPetPatrolPhase) -> CornerPetBehaviorState {
        if input.avoidWindowCornerControls
            && shyAvoidanceHoldSec > 0
            && pettedRemainingSec <= 0
            && !isPatrolMovingOrGreeting(patrolPhase) {
            return .peeking
        }
        if isSleeping || isAutoSleeping { return .sleeping }
        if isPatrolMovingOrGreeting(patrolPhase) { return .celebrating }
        if pettedRemainingSec > 0 { return .petted }
        if input.spec.multiState == nil && celebratingRemainingSec > 0 { return .celebrating }
        if input.aiState == .alert { return .alert }
        if input.spec.multiState == nil,
           Self.isPointerInHuntingZone(input.pointerNormalizedInStage),
           !input.isPointerInsideAlphaBody {
            return .hunting
        }
        if input.eyeTrackingEnabled && input.pointerNormalizedInStage != nil { return .tracking }
        return .idle
    }

    /// 静态基准避让区判定（进入避让后外扩迟滞包络，避免下沉/侧缩几何漂移触发 0.42s 反复震荡）
    static func isPointerInAvoidanceEnvelope(
        staticNormalizedPoint ptr: CGPoint?,
        spec: CornerPetRigSpec,
        isSideEdgeDock: Bool,
        isCurrentlyPeeking: Bool,
        hysteresisMargin: Double = 0.06
    ) -> Bool {
        guard let ptr else { return false }
        let margin = isCurrentlyPeeking ? max(0.0, hysteresisMargin) : 0.0
        guard ptr.x >= (0.10 - margin), ptr.x <= (0.90 + margin),
              ptr.y >= (0.12 - margin), ptr.y <= (0.94 + margin) else {
            return false
        }
        if isCurrentlyPeeking {
            return true
        }
        let activePettingZone = spec.activePettingZone(isSideEdgeDock: isSideEdgeDock)
        return !activePettingZone.contains(normalizedPoint: ptr)
    }

    mutating func updateShyAvoidanceTimer(
        dt: TimeInterval,
        input: CornerPetTickInput,
        patrolPhase: CornerPetPatrolPhase
    ) {
        let envAvoid = Self.isPointerInAvoidanceEnvelope(
            staticNormalizedPoint: input.staticPointerNormalizedInStage,
            spec: input.spec,
            isSideEdgeDock: input.isSideEdgeDock,
            isCurrentlyPeeking: shyAvoidanceHoldSec > 0
        )
        let wantsShy = input.avoidWindowCornerControls
            && (input.isPointerNearPetAvoidanceZone || input.isPointerNearWindowCornerControls || envAvoid)
            && pettedRemainingSec <= 0
            && !isPatrolMovingOrGreeting(patrolPhase)
        if wantsShy {
            shyAvoidanceHoldSec = 0.42
        } else if shyAvoidanceHoldSec > 0 {
            shyAvoidanceHoldSec = max(0, shyAvoidanceHoldSec - dt)
        }
    }

    func resolveSpritePresentation(
        input: CornerPetTickInput,
        state: CornerPetBehaviorState,
        patrolFrame: PatrolFrameResult
    ) -> SpritePresentation {
        guard let multi = input.spec.multiState else {
            return SpritePresentation(
                key: .peekIdle,
                ledgeAnchorNormalizedY: input.spec.pawAnchorNormalizedY,
                displayWidthScale: 1.0
            )
        }
        let key = resolveMultiStateSpriteKey(input: input, state: state, patrolFrame: patrolFrame)
        let frameSpec = multi.frameSpec(for: key)
        return SpritePresentation(
            key: key,
            ledgeAnchorNormalizedY: frameSpec?.ledgeAnchorNormalizedY ?? input.spec.pawAnchorNormalizedY,
            displayWidthScale: frameSpec?.displayWidthScale ?? 1.0
        )
    }
}

private extension CornerPetRigEngine {
    func isBusyAIState(_ aiState: CornerPetAIState) -> Bool {
        aiState == .thinking || aiState == .coding || aiState == .running || aiState == .alert
    }

    func isPatrolMovingOrGreeting(_ phase: CornerPetPatrolPhase) -> Bool {
        phase == .leapOut || phase == .trotOut || phase == .greetDown || phase == .returnTrot
    }

    mutating func resetPatrolTimers() {
        pendingStartCompletedPatrol = false
        pendingInterruptCompletedPatrol = false
        activePatrolElapsedSec = nil
        activeInterruptElapsedSec = nil
        lastPatrolTravelProgress = 0
    }

    mutating func updateAutoIdleSleepTimer(dt: TimeInterval, input: CornerPetTickInput, isMultiState: Bool) {
        let canAccumulateIdle = isMultiState
            && input.aiState == .idle
            && !isSleeping
            && activePatrolElapsedSec == nil
            && activeInterruptElapsedSec == nil
            && pettedRemainingSec <= 0
        if canAccumulateIdle {
            idleInactiveDurationSec += dt
            let threshold = max(10.0, input.spec.multiState?.idleSleepAfterSec ?? 180.0)
            if idleInactiveDurationSec >= threshold, !isAutoSleeping {
                isAutoSleeping = true
                triggerYawnToSleepIfNeeded()
            }
        } else if input.aiState != .idle {
            idleInactiveDurationSec = 0
            isAutoSleeping = false
            cancelYawnToSleepTransition()
        }
    }

    mutating func updatePettingGesture(dt: TimeInterval, input: CornerPetTickInput, isMultiState: Bool) {
        let activePettingZone = input.spec.activePettingZone(isSideEdgeDock: input.isSideEdgeDock)
        guard let ptr = input.pointerNormalizedInStage,
              input.isPointerInsideAlphaBody,
              activePettingZone.contains(normalizedPoint: ptr) else {
            lastPettingPoint = nil
            petStrokeAccumulator = max(0, petStrokeAccumulator - dt * 0.45)
            return
        }
        if let last = lastPettingPoint {
            let delta = min(hypot(ptr.x - last.x, ptr.y - last.y), 0.35)
            petStrokeAccumulator += delta
            if pettedRemainingSec > 0 && delta > 0.015 {
                pettedRemainingSec = Self.pettedHoldDurationSec
                if !isMultiState, petParticleCooldownSec <= 0 {
                    petParticleCooldownSec = 0.70
                    emitParticlePulse()
                }
            } else if petStrokeAccumulator >= Self.petStrokeTriggerThreshold {
                wakeUpFromIdleIfNeeded()
                pettedRemainingSec = Self.pettedHoldDurationSec
                petStrokeAccumulator = 0
                petParticleCooldownSec = 0.70
                if !isMultiState { emitParticlePulse() }
            }
        }
        lastPettingPoint = ptr
    }

    mutating func stepInterruptRetract(dt: TimeInterval, seq: CornerPetCompletedSequenceSpec) -> PatrolFrameResult? {
        if pendingInterruptCompletedPatrol {
            pendingInterruptCompletedPatrol = false
            activeInterruptElapsedSec = 0
            interruptStartProgress = lastPatrolTravelProgress
        }
        guard let intElapsed = activeInterruptElapsedSec else { return nil }
        let nextElapsed = intElapsed + dt
        let duration = max(0.18, seq.interruptRetractDurationSec)
        if nextElapsed >= duration {
            activeInterruptElapsedSec = nil
            lastPatrolTravelProgress = 0
            return PatrolFrameResult(phase: .none, spriteKey: .peekIdle, travelProgress: 0, horizontalFlip: false)
        }
        activeInterruptElapsedSec = nextElapsed
        let easedOut = 1.0 - pow(1.0 - nextElapsed / duration, 3.0)
        let progress = interruptStartProgress * (1.0 - easedOut)
        lastPatrolTravelProgress = progress
        return PatrolFrameResult(phase: .interruptRetract, spriteKey: .peekIdle, travelProgress: progress, horizontalFlip: false)
    }

    mutating func advanceInPlaceCelebration(
        nextElapsed: Double,
        seq: CornerPetCompletedSequenceSpec
    ) -> PatrolFrameResult {
        let totalEnd = CornerPetRigEngine.celebratingHoldDurationSec
        if nextElapsed >= totalEnd {
            activePatrolElapsedSec = nil
            hasEmittedRoofEchoInCurrentPatrol = false
            lastPatrolTravelProgress = 0
            return PatrolFrameResult(phase: .none, spriteKey: .peekIdle, travelProgress: 0, horizontalFlip: false)
        }
        activePatrolElapsedSec = nextElapsed
        lastPatrolTravelProgress = 0
        if !hasEmittedRoofEchoInCurrentPatrol && nextElapsed >= min(seq.roofPetEchoDelaySec, 0.22) {
            hasEmittedRoofEchoInCurrentPatrol = true
            roofPetEchoPulseCount += 1
        }
        // 全方位统一原地 1.5s 120Hz 轻欢呼：保持 .peekIdle 拆层不切单帧/视频，零横跑位移
        return PatrolFrameResult(phase: .greetDown, spriteKey: .peekIdle, travelProgress: 0, horizontalFlip: false)
    }

    func resolveMultiStateSpriteKey(
        input: CornerPetTickInput,
        state: CornerPetBehaviorState,
        patrolFrame: PatrolFrameResult
    ) -> CornerPetSpriteKey {
        if patrolFrame.phase != .none || state == .sleeping { return .peekIdle }
        if input.aiState == .alert || state == .alert { return .peekAlertEars }
        if input.aiState == .thinking { return .peekThinking }
        if input.aiState == .coding || input.aiState == .running { return .peekCodingTap }
        return .peekIdle
    }
}
