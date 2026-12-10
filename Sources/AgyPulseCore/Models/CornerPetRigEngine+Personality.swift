import CoreGraphics
import Foundation

/// 单帧性格化眼睑计算结果
struct CornerPetPersonalityEyelidStep {
    let closure: Double
    let immediate: Bool
    let style: CornerPetEyelidStyle
    let isHappySquint: Bool
}

/// CornerPetRigEngine 的性格化微表情与动作风格扩展（支持 `.cheerful` / `.deadpan` / `.stunned` / `.dopey`）
extension CornerPetRigEngine {
    mutating func updateEyelidCurve(
        dt: TimeInterval,
        input: CornerPetTickInput,
        state: CornerPetBehaviorState,
        patrolPhase: CornerPetPatrolPhase
    ) {
        let drowsyBase = resolveDrowsyBaseClosure(input: input, state: state, patrolPhase: patrolPhase)
        let step = resolvePersonalityEyelid(dt: dt, input: input, state: state, drowsyBaseClosure: drowsyBase)
        currentEyelidStyle = step.style
        currentIsHappySquint = step.isHappySquint
        if step.immediate {
            currentEyelidClosure = step.closure
        } else {
            currentEyelidClosure = approach(currentEyelidClosure, target: step.closure, rate: 26.0, dt: dt)
        }
    }

    func resolvePersonalityEyeTracking(
        input: CornerPetTickInput,
        state: CornerPetBehaviorState,
        isMultiState: Bool
    ) -> (allowTracking: Bool, overridePointer: CGPoint?) {
        let personality = input.spec.resolvedPersonality
        if state == .petted {
            switch personality {
            case .deadpan:
                // 嫌弃翻白眼：锁定望向正上方远端使 reach=1.0，把白眼翻到底
                return (true, CGPoint(x: 0.56, y: -0.95))
            case .stunned:
                // 老板拍肩式惊恐地震：视线高频明显震颤
                let shockPt = CGPoint(
                    x: 0.5 + sin(alertPhase * 3.1) * 0.65,
                    y: 0.25 + cos(alertPhase * 2.7) * 0.50
                )
                return (true, shockPt)
            case .dopey:
                // 社恐摸头时眼神微垂望向嘴边吸手手
                return (true, CGPoint(x: 0.54, y: 0.58))
            case .cheerful:
                return (false, nil)
            }
        }
        if personality == .dopey,
           input.aiState == .thinking,
           state != .sleeping,
           input.pointerNormalizedInStage == nil {
            // 思考时眼神飘向上方放空嘬手
            return (true, CGPoint(x: 0.34, y: 0.08))
        }
        let hasLayeredRig = input.spec.layeredRig != nil
        let allowMultiStateTracking = hasLayeredRig
            ? activePatrolElapsedSec == nil
            : (activePatrolElapsedSec == nil && input.aiState == .idle)
        let allow = input.eyeTrackingEnabled
            && state != .sleeping
            && (!isMultiState || allowMultiStateTracking)
        return (allow, nil)
    }

    func resolvePersonalityPupilScale(
        personality: CornerPetPersonality,
        state: CornerPetBehaviorState,
        isMultiState: Bool
    ) -> Double {
        switch personality {
        case .dopey:
            return resolveDopeyPupilScale(state: state)
        case .stunned:
            return resolveStunnedPupilScale(state: state)
        case .cheerful, .deadpan:
            switch state {
            case .hunting: return Self.huntingPupilScale
            case .alert: return isMultiState ? 1.0 : 0.86
            default: return 1.0
            }
        }
    }

    private func resolveDopeyPupilScale(state: CornerPetBehaviorState) -> Double {
        switch state {
        case .alert: return 0.64
        case .hunting: return Self.huntingPupilScale
        case .petted: return 1.04
        default: return 1.0
        }
    }

    private func resolveStunnedPupilScale(state: CornerPetBehaviorState) -> Double {
        switch state {
        case .petted: return 0.62
        case .alert: return 0.66
        case .celebrating: return 0.78
        case .hunting: return Self.huntingPupilScale
        default: return 1.0
        }
    }

    mutating func resolvePersonalityEyelid(
        dt: TimeInterval,
        input: CornerPetTickInput,
        state: CornerPetBehaviorState,
        drowsyBaseClosure: Double
    ) -> CornerPetPersonalityEyelidStep {
        let personality = input.spec.resolvedPersonality
        let isCelebratingWindow = state == .celebrating && isCelebrationHappySquintActive
        if let overrideStep = resolveOverrideEyelidStep(
            personality: personality,
            state: state,
            isCelebratingWindow: isCelebratingWindow
        ) {
            blinkProgressSec = nil
            return overrideStep
        }
        let blink = stepNaturalBlinkClosure(dt: dt, baseClosure: drowsyBaseClosure)
        let blinkStyle: CornerPetEyelidStyle = (personality == .cheerful || personality == .dopey) ? .naturalBlink : .flatDeadpan
        return CornerPetPersonalityEyelidStep(
            closure: blink.target,
            immediate: blink.immediate,
            style: blinkStyle,
            isHappySquint: false
        )
    }

    private func resolveOverrideEyelidStep(
        personality: CornerPetPersonality,
        state: CornerPetBehaviorState,
        isCelebratingWindow: Bool
    ) -> CornerPetPersonalityEyelidStep? {
        switch personality {
        case .cheerful:
            if state == .sleeping {
                return CornerPetPersonalityEyelidStep(closure: 1.0, immediate: false, style: .naturalBlink, isHappySquint: false)
            }
            if state == .petted || isCelebratingWindow {
                return CornerPetPersonalityEyelidStep(closure: 1.0, immediate: false, style: .happyArc, isHappySquint: true)
            }
        case .deadpan:
            if state == .sleeping || isCelebratingWindow {
                return CornerPetPersonalityEyelidStep(closure: 1.0, immediate: false, style: .flatDeadpan, isHappySquint: false)
            }
            if state == .petted {
                return CornerPetPersonalityEyelidStep(closure: 0.50, immediate: false, style: .flatDeadpan, isHappySquint: false)
            }
        case .stunned:
            if state == .sleeping {
                return CornerPetPersonalityEyelidStep(closure: 1.0, immediate: false, style: .flatDeadpan, isHappySquint: false)
            }
            if state == .petted || isCelebratingWindow {
                return CornerPetPersonalityEyelidStep(closure: 0.0, immediate: false, style: .naturalBlink, isHappySquint: false)
            }
        case .dopey:
            return resolveDopeyOverrideEyelidStep(state: state, isCelebratingWindow: isCelebratingWindow)
        }
        return nil
    }

    private func resolveDopeyOverrideEyelidStep(
        state: CornerPetBehaviorState,
        isCelebratingWindow: Bool
    ) -> CornerPetPersonalityEyelidStep? {
        if state == .sleeping {
            return CornerPetPersonalityEyelidStep(closure: 1.0, immediate: false, style: .naturalBlink, isHappySquint: false)
        }
        if state == .petted {
            return CornerPetPersonalityEyelidStep(closure: 0.56, immediate: false, style: .flatDeadpan, isHappySquint: false)
        }
        if isCelebratingWindow {
            return CornerPetPersonalityEyelidStep(closure: 1.0, immediate: false, style: .happyArc, isHappySquint: true)
        }
        return nil
    }

    func resolvePersonalityHeadTiltOverride(
        personality: CornerPetPersonality,
        state: CornerPetBehaviorState,
        patrolPhase: CornerPetPatrolPhase
    ) -> Double? {
        let elapsed = activePatrolElapsedSec
            ?? max(0.0, Self.celebratingHoldDurationSec - celebratingRemainingSec)
        switch personality {
        case .cheerful:
            return nil
        case .deadpan:
            if patrolPhase == .greetDown || state == .celebrating {
                return elapsed <= 1.15 ? sin(min(1.0, elapsed / 1.15) * .pi) * 0.065 : 0.0
            }
            if state == .petted {
                return -0.045 + sin(breathingPhase * 1.4) * 0.022
            }
            return nil
        case .stunned:
            if patrolPhase == .greetDown || state == .celebrating {
                return elapsed < 0.45 ? sin(elapsed * 24.0) * 0.045 : 0.0
            }
            if state == .petted {
                return sin(alertPhase * 2.6) * 0.052
            }
            if state == .alert {
                return sin(alertPhase * 2.4) * 0.055
            }
            return nil
        case .dopey:
            return resolveDopeyHeadTiltOverride(state: state, patrolPhase: patrolPhase, elapsed: elapsed)
        }
    }

    private func resolveDopeyHeadTiltOverride(
        state: CornerPetBehaviorState,
        patrolPhase: CornerPetPatrolPhase,
        elapsed: Double
    ) -> Double? {
        if state == .sleeping {
            return 0.075 + sin(breathingPhase) * 0.012
        }
        if patrolPhase == .greetDown || state == .celebrating {
            return elapsed < 1.2 ? sin(elapsed * (.pi * 2.0 / 0.55)) * 0.07 : 0.0
        }
        if state == .petted {
            return 0.035 + sin(breathingPhase * 1.5) * 0.025
        }
        if state == .alert {
            return sin(alertPhase * 2.5) * 0.038
        }
        return nil
    }

    func resolvePersonalityTopExtraPeekOverride(
        personality: CornerPetPersonality,
        state: CornerPetBehaviorState
    ) -> Double? {
        guard state == .petted else { return nil }
        switch personality {
        case .deadpan: return -0.045
        case .stunned: return -0.03
        case .dopey: return -0.035
        case .cheerful: return nil
        }
    }

    func resolvePersonalitySideExposeOverride(
        personality: CornerPetPersonality,
        state: CornerPetBehaviorState,
        cal: CornerPetEdgeCalibration
    ) -> Double? {
        guard state == .petted else { return nil }
        switch personality {
        case .deadpan: return max(0.28, cal.sideExposedHeadRatio - 0.04)
        case .stunned: return min(1.0, cal.sideExposedHeadRatio + 0.04)
        case .dopey: return max(0.28, cal.sideExposedHeadRatio - 0.03)
        case .cheerful: return nil
        }
    }

    func resolvePersonalityEarTiltOverride(
        personality: CornerPetPersonality,
        state: CornerPetBehaviorState
    ) -> (left: Double, right: Double)? {
        if personality == .deadpan, state == .petted {
            let sway = sin(greetWavePhase * 0.85) * 0.08
            return (-0.24 + sway, 0.24 - sway)
        }
        if personality == .dopey {
            if state == .petted {
                let clampJitter = sin(breathingPhase * 2.0) * 0.04
                return (0.14 + clampJitter, -0.14 - clampJitter)
            }
            if state == .alert {
                return (-0.38, 0.38)
            }
        }
        return nil
    }

    func resolvePersonalityPawLiftOverride(
        input: CornerPetTickInput,
        state: CornerPetBehaviorState,
        patrolPhase: CornerPetPatrolPhase
    ) -> (left: Double, right: Double)? {
        let personality = input.spec.resolvedPersonality
        if personality == .dopey {
            return resolveDopeyPawLiftOverride(input: input, state: state, patrolPhase: patrolPhase)
        }
        guard personality == .stunned else { return nil }
        if state == .petted {
            let left = -0.024 - abs(sin(alertPhase * 1.5)) * 0.010
            let right = -0.024 - abs(cos(alertPhase * 1.5)) * 0.010
            return (left, right)
        }
        if patrolPhase == .greetDown || state == .celebrating {
            let elapsed = activePatrolElapsedSec
                ?? max(0.0, Self.celebratingHoldDurationSec - celebratingRemainingSec)
            if elapsed < 1.2 {
                let wave = sin(elapsed * (.pi * 2.0 / 0.40))
                return (-max(0.0, wave) * 0.028, -max(0.0, -wave) * 0.028)
            }
            return (0, 0)
        }
        return nil
    }

    private func resolveDopeyPawLiftOverride(
        input: CornerPetTickInput,
        state: CornerPetBehaviorState,
        patrolPhase: CornerPetPatrolPhase
    ) -> (left: Double, right: Double) {
        let elapsed = activePatrolElapsedSec
            ?? max(0.0, Self.celebratingHoldDurationSec - celebratingRemainingSec)
        var left = 0.0
        var right = 0.0

        if patrolPhase == .greetDown || state == .celebrating {
            if elapsed < 1.2 {
                left = -max(0.0, sin(elapsed * (.pi * 2.0 / 0.38))) * 0.034
            }
            right = -(0.5 + 0.5 * sin(elapsed * 5.0)) * 0.010
        } else if state == .petted {
            right = -(0.5 + 0.5 * sin(breathingPhase * 0.9)) * 0.018
        } else if state == .alert {
            left = -max(0.0, sin(alertPhase * 1.2)) * 0.026
        } else if input.aiState == .coding || input.aiState == .running {
            left = -max(0.0, sin(codingTapPhase * 1.6)) * 0.028
            right = -(0.5 + 0.5 * sin(codingTapPhase * 0.8)) * 0.008
        } else if input.aiState == .thinking {
            right = -(0.5 + 0.5 * sin(codingTapPhase * 1.8)) * 0.022
        } else {
            right = -(0.5 + 0.5 * sin(breathingPhase * 1.4)) * 0.012
        }

        if input.typingReactionEnabled, isTypingActive {
            let typing = typingPawLiftOffset
            left = min(left, typing.left)
            right = min(right, typing.right)
        }
        return (left, right)
    }
}
