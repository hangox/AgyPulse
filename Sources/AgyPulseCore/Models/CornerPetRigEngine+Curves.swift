import CoreGraphics
import Foundation

/// CornerPetRigEngine 的眼神弹簧与物理曲线计算扩展
extension CornerPetRigEngine {
    mutating func updateEyeSprings(
        dt: TimeInterval,
        input: CornerPetTickInput,
        state: CornerPetBehaviorState,
        isMultiState: Bool
    ) {
        let hasLayeredRig = input.spec.layeredRig != nil
        let allowMultiStateTracking = hasLayeredRig
            ? activePatrolElapsedSec == nil
            : (activePatrolElapsedSec == nil && input.aiState == .idle)
        let allowTracking = input.eyeTrackingEnabled
            && state != .sleeping
            && state != .petted
            && (!isMultiState || allowMultiStateTracking)
        let typingFocusPtr: CGPoint? = (input.typingReactionEnabled && isTypingActive)
            ? CGPoint(x: 0.5 + sin(typingEarWigglePhase * 0.35) * 0.28, y: 0.96)
            : nil
        let thinkingPtr: CGPoint? = (hasLayeredRig && input.aiState == .thinking)
            ? CGPoint(x: 0.18, y: 0.72)
            : nil
        let preferTypingFocus = typingFocusPtr != nil && !input.isPointerRecentlyMoved
        let fallbackPtr = preferTypingFocus
            ? typingFocusPtr
            : (input.pointerNormalizedInStage ?? typingFocusPtr ?? thinkingPtr)
        let ptr = allowTracking ? fallbackPtr : nil
        let activeEyes = input.spec.activeEyes(isSideEdgeDock: input.isSideEdgeDock)
        leftEyeSpring.retarget(to: Self.targetPupilOffset(
            pointerNormalized: ptr,
            eye: activeEyes.left,
            maxOffsetRatio: activeEyes.maxOffsetRatio
        ))
        rightEyeSpring.retarget(to: Self.targetPupilOffset(
            pointerNormalized: ptr,
            eye: activeEyes.right,
            maxOffsetRatio: activeEyes.maxOffsetRatio
        ))
        leftEyeSpring.step(dt: dt)
        rightEyeSpring.step(dt: dt)
    }

    mutating func updateVisualCurves(
        dt: TimeInterval,
        input: CornerPetTickInput,
        state: CornerPetBehaviorState,
        patrolPhase: CornerPetPatrolPhase,
        isMultiState: Bool
    ) {
        let breathSpeed = state == .sleeping ? (2.0 * .pi / 4.8) : (2.0 * .pi / 3.6)
        breathingPhase = (breathingPhase + dt * breathSpeed).truncatingRemainder(dividingBy: 2.0 * .pi)
        codingTapPhase = (codingTapPhase + dt * (2.0 * .pi / 1.45)).truncatingRemainder(dividingBy: 2.0 * .pi)
        greetWavePhase = (greetWavePhase + dt * (2.0 * .pi / 1.15)).truncatingRemainder(dividingBy: 2.0 * .pi)
        celebrationPhase = (celebrationPhase + dt * 11.0).truncatingRemainder(dividingBy: 2.0 * .pi)
        alertPhase = (alertPhase + dt * 18.0).truncatingRemainder(dividingBy: 2.0 * .pi)
        if state == .sleeping {
            sleepWindPhase += dt
        }

        let targetPupilScale = resolveTargetPupilScale(state: state, isMultiState: isMultiState)
        currentPupilScale = approach(currentPupilScale, target: targetPupilScale, rate: 10.0, dt: dt)

        let cal = CornerPetEdgeCalibration.goldenDefault
        let targetSink: Double = state == .peeking
            ? max(input.spec.avoidancePeekOffsetNormalizedY, isMultiState ? cal.topShySinkRatio : 0.0)
            : 0.0
        currentPeekSinkNormalizedY = approach(currentPeekSinkNormalizedY, target: targetSink, rate: 14.0, dt: dt)
        updateTopExtraPeekCurve(dt: dt, input: input, state: state, patrolPhase: patrolPhase)
        updateWallRetractCurve(dt: dt, input: input, state: state, patrolPhase: patrolPhase)
        let hasDedicatedSleepSprite = isMultiState
            && (input.spec.multiState?.frameSpec(for: .peekSleep)?.image != input.spec.bodyImage)
        let drowsyBase = resolveDrowsyBaseClosure(input: input, state: state, patrolPhase: patrolPhase)
        let eyelidStep = resolveTargetEyelidClosure(
            dt: dt,
            state: state,
            isMultiState: isMultiState,
            hasDedicatedSleepSprite: hasDedicatedSleepSprite,
            drowsyBaseClosure: drowsyBase
        )
        if eyelidStep.immediate {
            currentEyelidClosure = eyelidStep.target
        } else {
            currentEyelidClosure = approach(
                currentEyelidClosure,
                target: eyelidStep.target,
                rate: 26.0,
                dt: dt
            )
        }
        currentHeadTiltRadians = approach(
            currentHeadTiltRadians,
            target: resolveTargetHeadTilt(input: input, state: state, patrolPhase: patrolPhase, isMultiState: isMultiState),
            rate: 9.0,
            dt: dt
        )

        let targetLook = resolveTargetHeadLook(input: input, state: state, isMultiState: isMultiState)
        currentHeadLookOffset = CGPoint(
            x: approach(currentHeadLookOffset.x, target: targetLook.x, rate: 8.5, dt: dt),
            y: approach(currentHeadLookOffset.y, target: targetLook.y, rate: 8.5, dt: dt)
        )
        currentParticleIntensity = max(0.0, currentParticleIntensity - dt * 0.75)
    }

    func resolveLegacyBounceOffsetY(state: CornerPetBehaviorState) -> Double {
        switch state {
        case .celebrating: -abs(sin(celebrationPhase)) * 0.055
        case .alert: -abs(sin(alertPhase)) * 0.020
        default: 0
        }
    }

    func approach(_ current: Double, target: Double, rate: Double, dt: TimeInterval) -> Double {
        current + (target - current) * (1.0 - exp(-rate * dt))
    }

    mutating func updateTopExtraPeekCurve(
        dt: TimeInterval,
        input: CornerPetTickInput,
        state: CornerPetBehaviorState,
        patrolPhase: CornerPetPatrolPhase
    ) {
        let cal = CornerPetEdgeCalibration.goldenDefault
        let targetExtra: Double
        if !input.isSideEdgeDock && state != .sleeping && state != .peeking {
            if patrolPhase == .greetDown {
                let elapsed = activePatrolElapsedSec ?? 0.0
                let env = sin(min(1.0, max(0.0, elapsed / Self.celebratingHoldDurationSec)) * .pi)
                targetExtra = env * 0.095
            } else if patrolPhase == .none {
                let returnPeek = input.typingReactionEnabled ? typingReturnPulse * 0.045 : 0.0
                if state == .petted {
                    targetExtra = cal.topPettedExtraRatio
                } else if input.aiState == .coding || input.aiState == .running {
                    targetExtra = min(0.14, cal.topEngagedExtraRatio + returnPeek)
                } else if input.typingReactionEnabled && isTypingActive {
                    targetExtra = 0.085 + returnPeek
                } else {
                    targetExtra = returnPeek
                }
            } else {
                targetExtra = 0.0
            }
        } else {
            targetExtra = 0.0
        }
        currentTopExtraPeekRatio = approach(currentTopExtraPeekRatio, target: targetExtra, rate: 11.0, dt: dt)
    }

    mutating func updateWallRetractCurve(
        dt: TimeInterval,
        input: CornerPetTickInput,
        state: CornerPetBehaviorState,
        patrolPhase: CornerPetPatrolPhase
    ) {
        let cal = CornerPetEdgeCalibration.goldenDefault
        let targetExpose: Double
        if !input.isSideEdgeDock || patrolPhase == .trotOut || patrolPhase == .returnTrot {
            targetExpose = 1.0
        } else if state == .petted || state == .alert || patrolPhase == .leapOut || patrolPhase == .greetDown {
            targetExpose = min(1.0, cal.sideExposedHeadRatio + cal.sidePettedExtraRatio)
        } else if input.avoidWindowCornerControls && shyAvoidanceHoldSec > 0 {
            targetExpose = max(0.16, cal.sideExposedHeadRatio * (1.0 - cal.sideShyHideRatio))
        } else if isTypingActive || input.aiState == .thinking || input.aiState == .coding || input.aiState == .running {
            let returnPeek = input.typingReactionEnabled ? typingReturnPulse * 0.05 : 0.0
            targetExpose = min(0.98, cal.sideExposedHeadRatio + cal.sideEngagedExtraRatio + returnPeek)
        } else {
            let returnPeek = input.typingReactionEnabled ? typingReturnPulse * 0.05 : 0.0
            targetExpose = min(0.98, cal.sideExposedHeadRatio + returnPeek)
        }
        let targetRetract = max(0.0, min(1.0, 1.0 - targetExpose))
        let retractRate = targetRetract > currentWallRetractProgress ? 16.0 : 9.5
        currentWallRetractProgress = approach(currentWallRetractProgress, target: targetRetract, rate: retractRate, dt: dt)
    }
}

private extension CornerPetRigEngine {
    func resolveTargetPupilScale(state: CornerPetBehaviorState, isMultiState: Bool) -> Double {
        switch state {
        case .hunting: Self.huntingPupilScale
        case .alert: isMultiState ? 1.0 : 0.86
        default: 1.0
        }
    }

    func resolveDrowsyBaseClosure(
        input: CornerPetTickInput,
        state: CornerPetBehaviorState,
        patrolPhase: CornerPetPatrolPhase
    ) -> Double {
        let sleepThreshold = max(10.0, input.spec.multiState?.idleSleepAfterSec ?? 180.0)
        let remainingToSleep = sleepThreshold - idleInactiveDurationSec
        let isNearDrowsy = patrolPhase == .none
            && state != .sleeping
            && input.aiState == .idle
            && remainingToSleep <= 20.0
            && remainingToSleep >= 0.0
        guard isNearDrowsy else { return 0.0 }
        let progress = min(1.0, max(0.0, (20.0 - remainingToSleep) / 20.0))
        return progress * 0.48
    }

    mutating func resolveTargetEyelidClosure(
        dt: TimeInterval,
        state: CornerPetBehaviorState,
        isMultiState: Bool,
        hasDedicatedSleepSprite: Bool,
        drowsyBaseClosure: Double
    ) -> (target: Double, immediate: Bool) {
        _ = hasDedicatedSleepSprite
        if state == .sleeping {
            blinkProgressSec = nil
            return (1.0, false)
        }
        if state == .petted {
            blinkProgressSec = nil
            return (1.0, false)
        }
        if state == .celebrating && isCelebrationHappySquintActive {
            blinkProgressSec = nil
            return (1.0, false)
        }

        return stepNaturalBlinkClosure(dt: dt, baseClosure: drowsyBaseClosure)
    }

    mutating func stepNaturalBlinkClosure(dt: TimeInterval, baseClosure: Double) -> (target: Double, immediate: Bool) {
        blinkTimerSec += dt
        if let progress = blinkProgressSec {
            let total = Self.blinkDurationSec
            let next = progress + dt
            if next >= total {
                blinkProgressSec = nil
                blinkCycleCount += 1
                if !isPendingDoubleBlink && blinkCycleCount.isMultiple(of: 4) {
                    isPendingDoubleBlink = true
                    nextBlinkIntervalSec = 0.16
                } else {
                    isPendingDoubleBlink = false
                    let jitter = Double((blinkCycleCount * 73 + 19) % 100) / 100.0
                    nextBlinkIntervalSec = 2.7 + jitter * 2.4
                }
                return (baseClosure, true)
            }
            blinkProgressSec = next
            let closeEnd = total * 0.34
            let holdEnd = total * 0.47
            if next <= closeEnd {
                let u = next / max(0.001, closeEnd)
                return (baseClosure + (1.0 - baseClosure) * (u * u), true)
            }
            if next <= holdEnd {
                return (1.0, true)
            }
            let inv = max(0.0, 1.0 - (next - holdEnd) / max(0.001, total - holdEnd))
            return (baseClosure + (1.0 - baseClosure) * (inv * inv), true)
        }
        if blinkTimerSec >= nextBlinkIntervalSec {
            blinkTimerSec = 0
            blinkProgressSec = 0
            return (max(0.02, baseClosure), true)
        }
        return (baseClosure, false)
    }

    func resolveTargetHeadTilt(
        input: CornerPetTickInput,
        state: CornerPetBehaviorState,
        patrolPhase: CornerPetPatrolPhase,
        isMultiState: Bool
    ) -> Double {
        if isMultiState {
            return resolveMultiStateHeadTilt(input: input, state: state, patrolPhase: patrolPhase)
        }
        switch state {
        case .petted: return 0.055 + sin(greetWavePhase) * 0.032
        case .celebrating: return resolveCelebrationDoubleNodTilt()
        case .alert: return -0.075
        case .hunting, .tracking:
            guard let ptr = input.pointerNormalizedInStage else { return 0 }
            return min(max(ptr.x - 0.5, -1.0), 1.0) * 0.045
        default: return 0
        }
    }

    func resolveMultiStateHeadTilt(
        input: CornerPetTickInput,
        state: CornerPetBehaviorState,
        patrolPhase: CornerPetPatrolPhase
    ) -> Double {
        if patrolPhase == .greetDown { return resolveCelebrationDoubleNodTilt() }
        if patrolPhase != .none { return 0 }
        let typingNod = input.typingReactionEnabled ? typingHeadTiltOffset : 0.0
        if state == .petted { return 0.055 + sin(greetWavePhase) * 0.032 }
        if state == .alert { return -0.065 + typingNod }
        if input.aiState == .thinking { return 0.10 + sin(breathingPhase) * 0.015 + typingNod }
        if input.aiState == .coding || input.aiState == .running { return sin(codingTapPhase) * 0.014 + typingNod }
        let isIdleTracking = state == .tracking || state == .idle
        if isIdleTracking, input.eyeTrackingEnabled, let ptr = input.pointerNormalizedInStage {
            return min(max((ptr.x - 0.5) * 0.45, -1.0), 1.0) * 0.024 + typingNod
        }
        return typingNod
    }

    private func resolveCelebrationDoubleNodTilt() -> Double {
        let elapsed = activePatrolElapsedSec
            ?? max(0.0, Self.celebratingHoldDurationSec - celebratingRemainingSec)
        guard elapsed <= 1.15 else { return 0.0 }
        return sin(2.0 * .pi * 2.0 * (elapsed / 1.15)) * 0.095
    }

    func resolveTargetHeadLook(
        input: CornerPetTickInput,
        state: CornerPetBehaviorState,
        isMultiState: Bool
    ) -> CGPoint {
        let allowState = input.spec.layeredRig != nil ? (state != .sleeping) : (input.aiState == .idle && state != .sleeping)
        let shouldFollow = isMultiState
            && activePatrolElapsedSec == nil
            && activeInterruptElapsedSec == nil
            && allowState
            && input.eyeTrackingEnabled
        guard shouldFollow, let ptr = input.pointerNormalizedInStage else { return .zero }
        let dx = min(max((ptr.x - 0.5) * 0.55, -1.0), 1.0)
        let dy = min(max((ptr.y - 0.4) * 0.55, -1.0), 1.0)
        return CGPoint(x: dx * 0.014, y: dy * 0.008)
    }
}
