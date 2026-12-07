import CoreGraphics
import Foundation

/// CornerPetRigEngine 的实时键盘打字节奏互动扩展（零按键字符采集）
extension CornerPetRigEngine {
    /// 记录一次全局键盘敲击节拍（无论自动或手动打盹均立刻唤醒，并驱动左右爪交替拍击与回车点头）
    public mutating func recordTypingKeystroke(isReturnKey: Bool = false) {
        wakeUpFromIdleIfNeeded()
        if typingNextLeftPaw {
            typingPawLeftPulse = 1.0
        } else {
            typingPawRightPulse = 1.0
        }
        typingNextLeftPaw.toggle()
        typingBeatSign = -typingBeatSign
        typingEarPulse = 1.0
        typingActivityEnergy = min(1.0, typingActivityEnergy + 0.38)
        if isReturnKey {
            typingReturnPulse = 1.0
        }
    }

    mutating func stepTypingDynamics(
        dt: TimeInterval,
        input: CornerPetTickInput,
        state: CornerPetBehaviorState,
        patrolPhase: CornerPetPatrolPhase
    ) {
        guard input.typingReactionEnabled,
              !isSleeping,
              state != .sleeping,
              patrolPhase == .none else {
            resetTypingPulses()
            return
        }

        typingPawLeftPulse = max(0, typingPawLeftPulse - dt * 5.2)
        typingPawRightPulse = max(0, typingPawRightPulse - dt * 5.2)
        typingEarPulse = max(0, typingEarPulse - dt * 7.0)
        typingActivityEnergy = max(0, typingActivityEnergy - dt * 1.35)
        typingReturnPulse = max(0, typingReturnPulse - dt * 2.0)
        typingEarWigglePhase = (typingEarWigglePhase + dt * 24.0)
            .truncatingRemainder(dividingBy: 2.0 * .pi)
    }

    mutating func resetTypingPulses() {
        typingActivityEnergy = 0
        typingPawLeftPulse = 0
        typingPawRightPulse = 0
        typingEarPulse = 0
        typingReturnPulse = 0
    }

    var isTypingActive: Bool {
        typingActivityEnergy > 0.08
    }

    var typingEarOffset: (left: Double, right: Double) {
        guard isTypingActive else { return (0, 0) }
        let wiggle = sin(typingEarWigglePhase) * 0.14 * typingActivityEnergy
            + typingEarPulse * 0.07 * typingBeatSign
        return (wiggle, -wiggle)
    }

    var typingPawLiftOffset: (left: Double, right: Double) {
        (-typingPawLeftPulse * 0.036, -typingPawRightPulse * 0.036)
    }

    var typingHeadTiltOffset: Double {
        let typingSway = isTypingActive ? (typingBeatSign * 0.026 * typingActivityEnergy) : 0.0
        return typingSway + typingReturnPulse * 0.11
    }
}
