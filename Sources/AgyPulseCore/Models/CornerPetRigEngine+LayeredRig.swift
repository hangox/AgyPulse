import CoreGraphics
import Foundation

/// CornerPetRigEngine 的 v3 120Hz 拆层微表情与 24fps 透明视频演出驱动扩展
extension CornerPetRigEngine {
    static let yawnToSleepDurationSec: Double = 3.05

    mutating func triggerYawnToSleepIfNeeded() {
        yawnToSleepRemainingSec = Self.yawnToSleepDurationSec
    }

    mutating func cancelYawnToSleepTransition() {
        yawnToSleepRemainingSec = 0
    }

    mutating func stepLayeredRigAndVideo(
        dt: TimeInterval,
        input: CornerPetTickInput,
        state: CornerPetBehaviorState,
        patrolFrame: PatrolFrameResult
    ) -> (clip: CornerPetActiveVideoClip, token: Int) {
        if yawnToSleepRemainingSec > 0 {
            if state == .sleeping {
                yawnToSleepRemainingSec = max(0, yawnToSleepRemainingSec - dt)
            } else {
                yawnToSleepRemainingSec = 0
            }
        }

        let targetEars = resolveTargetEarTilt(input: input, state: state, patrolPhase: patrolFrame.phase)
        currentEarLeftTiltRadians = approach(currentEarLeftTiltRadians, target: targetEars.left, rate: 14.0, dt: dt)
        currentEarRightTiltRadians = approach(currentEarRightTiltRadians, target: targetEars.right, rate: 14.0, dt: dt)

        let targetPaws = resolveTargetPawLift(input: input, state: state, patrolPhase: patrolFrame.phase)
        currentPawLeftLiftNormalizedY = approach(currentPawLeftLiftNormalizedY, target: targetPaws.left, rate: 30.0, dt: dt)
        currentPawRightLiftNormalizedY = approach(currentPawRightLiftNormalizedY, target: targetPaws.right, rate: 30.0, dt: dt)

        // 已全面下线扁平矢量表情贴片，统一保持 0.0，由纯物理眼睑与耳/头/爪表现状态
        currentEyeSparkleOpacity = 0.0
        currentMouthFocusOpacity = 0.0
        currentEyeDrowsyOpacity = 0.0
        currentMouthYawnOpacity = 0.0

        let nextClip = resolveDesiredVideoClip(input: input, state: state, patrolFrame: patrolFrame)
        if nextClip != activeVideoClipState {
            activeVideoClipState = nextClip
            if nextClip != .none {
                videoPlaybackTokenCounter += 1
            }
        }
        return (activeVideoClipState, videoPlaybackTokenCounter)
    }

    private func resolveTargetEarTilt(
        input: CornerPetTickInput,
        state: CornerPetBehaviorState,
        patrolPhase: CornerPetPatrolPhase
    ) -> (left: Double, right: Double) {
        if patrolPhase == .greetDown {
            let sway = sin(greetWavePhase * 1.4) * 0.07
            return (-0.14 + sway, 0.14 - sway)
        }
        guard patrolPhase == .none || patrolPhase == .interruptRetract else {
            return (0, 0)
        }
        let typingWiggle = input.typingReactionEnabled ? typingEarOffset : (left: 0.0, right: 0.0)
        let returnPerky = input.typingReactionEnabled ? typingReturnPulse * 0.12 : 0.0
        if state == .sleeping {
            let t = sleepWindPhase
            let gust = 0.35 + 0.65 * (0.5 + 0.5 * sin(t * 0.42 + 0.4 * sin(t * 0.17)))
            let leftFlutter = sin(t * 2.15) * 0.085 + sin(t * 4.7) * 0.028
            let rightFlutter = sin(t * 2.15 - 0.85) * 0.085 + sin(t * 4.9 - 1.1) * 0.028
            return (-0.14 + leftFlutter * gust, 0.14 + rightFlutter * gust)
        }
        if let earOverride = resolvePersonalityEarTiltOverride(
            personality: input.spec.resolvedPersonality,
            state: state
        ) {
            return earOverride
        }
        if state == .alert { return (-0.36, 0.36) }
        if state == .petted { return (-0.19, 0.19) }
        if input.aiState == .thinking {
            return (0.14 + typingWiggle.left + returnPerky, -0.08 + typingWiggle.right - returnPerky)
        }
        return (typingWiggle.left + returnPerky, typingWiggle.right - returnPerky)
    }

    private func resolveTargetPawLift(
        input: CornerPetTickInput,
        state: CornerPetBehaviorState,
        patrolPhase: CornerPetPatrolPhase
    ) -> (left: Double, right: Double) {
        guard state != .sleeping, patrolPhase == .none || patrolPhase == .greetDown else { return (0, 0) }
        if let pawOverride = resolvePersonalityPawLiftOverride(
            input: input,
            state: state,
            patrolPhase: patrolPhase
        ) {
            return pawOverride
        }
        var leftLift = 0.0
        var rightLift = 0.0
        if patrolPhase == .greetDown || state == .celebrating {
            let elapsed = activePatrolElapsedSec
                ?? max(0.0, CornerPetRigEngine.celebratingHoldDurationSec - celebratingRemainingSec)
            if elapsed < 1.2 {
                let wave = sin(elapsed * (.pi * 2.0 / 0.60))
                leftLift = -max(0.0, wave) * 0.026
                rightLift = -max(0.0, -wave) * 0.026
            }
            return (leftLift, rightLift)
        }
        if state == .alert {
            let pulse = sin(alertPhase)
            leftLift = -max(0.0, pulse) * 0.022
            rightLift = -max(0.0, -pulse) * 0.022
        } else if input.aiState == .coding || input.aiState == .running {
            let s = sin(codingTapPhase)
            leftLift = -max(0.0, s) * 0.016
            rightLift = -max(0.0, -s) * 0.016
        }
        if input.typingReactionEnabled {
            let typing = typingPawLiftOffset
            leftLift = min(leftLift, typing.left)
            rightLift = min(rightLift, typing.right)
        }
        return (leftLift, rightLift)
    }

    private func resolveDesiredVideoClip(
        input: CornerPetTickInput,
        state: CornerPetBehaviorState,
        patrolFrame: PatrolFrameResult
    ) -> CornerPetActiveVideoClip {
        _ = (input, state, patrolFrame)
        return .none
    }
}
