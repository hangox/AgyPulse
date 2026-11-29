import Foundation

/// 3D 透明水滴切会话微动效单帧插值状态（由 TimelineView 按连续光滑曲线实时求值，彻底零条件插拔）
public struct DropletSwitchMotionFrame: Equatable, Sendable {
    public let scale: Double
    public let textOffsetY: Double
    public let textOpacity: Double
    public let dialRingOpacity: Double
    public let rippleScale: Double
    public let rippleOpacity: Double
    public let resonanceGlowOpacity: Double
    public let sweepProgress: Double
    public let sweepOpacity: Double

    /// 静止常态帧（无微动效叠加）
    public static let identity = DropletSwitchMotionFrame(
        scale: 1.0,
        textOffsetY: 0.0,
        textOpacity: 1.0,
        dialRingOpacity: 0.0,
        rippleScale: 1.0,
        rippleOpacity: 0.0,
        resonanceGlowOpacity: 0.0,
        sweepProgress: -1.2,
        sweepOpacity: 0.0
    )

    public init(
        scale: Double = 1.0,
        textOffsetY: Double = 0.0,
        textOpacity: Double = 1.0,
        dialRingOpacity: Double = 0.0,
        rippleScale: Double = 1.0,
        rippleOpacity: Double = 0.0,
        resonanceGlowOpacity: Double = 0.0,
        sweepProgress: Double = -1.2,
        sweepOpacity: Double = 0.0
    ) {
        self.scale = scale
        self.textOffsetY = textOffsetY
        self.textOpacity = textOpacity
        self.dialRingOpacity = dialRingOpacity
        self.rippleScale = rippleScale
        self.rippleOpacity = rippleOpacity
        self.resonanceGlowOpacity = resonanceGlowOpacity
        self.sweepProgress = sweepProgress
        self.sweepOpacity = sweepOpacity
    }
}

/// 切会话微动效 C1 连续曲线求值器（禁止缩放玻璃本体；t = 0 严格连续无跳变，纯函数可单测）
public enum DropletSwitchMotionCurve {
    /// 各切换风格对应的完整动画总时长（秒）
    public static func totalDuration(for style: SessionSwitchAnimationStyle) -> Double {
        switch style {
        case .none:
            return 0.0
        case .dialSnap:
            return 0.48
        case .liquidRipple:
            return 0.54
        case .refractSweep:
            return 0.48
        }
    }

    /// 按经过秒数求值当前帧动效参数；越界（< 0 或 >= totalDuration）严格返回 .identity
    public static func evaluate(
        style: SessionSwitchAnimationStyle,
        elapsedSec: Double
    ) -> DropletSwitchMotionFrame {
        let total = totalDuration(for: style)
        guard elapsedSec >= 0, elapsedSec < total else {
            return .identity
        }

        switch style {
        case .none:
            return .identity
        case .dialSnap:
            return evaluateDialSnap(elapsedSec: elapsedSec)
        case .liquidRipple:
            return evaluateLiquidRipple(elapsedSec: elapsedSec)
        case .refractSweep:
            return evaluateRefractSweep(elapsedSec: elapsedSec)
        }
    }
}

private extension DropletSwitchMotionCurve {
    static func evaluateDialSnap(elapsedSec: Double) -> DropletSwitchMotionFrame {
        // t = 0 时严格保证 textOffsetY == 0, textOpacity == 1, dialRingOpacity == 0，杜绝首帧硬跳
        let textOffsetY: Double
        let textOpacity: Double
        if elapsedSec < 0.34 {
            let p = elapsedSec / 0.34
            let wave = sin(.pi * p)
            textOffsetY = 2.6 * wave * (1.0 - 0.35 * p)
            textOpacity = 1.0 - 0.14 * wave
        } else {
            textOffsetY = 0.0
            textOpacity = 1.0
        }

        let dialRingOpacity: Double
        if elapsedSec < 0.14 {
            let u = elapsedSec / 0.14
            dialRingOpacity = sin(0.5 * .pi * u)
        } else {
            let v = min(max((elapsedSec - 0.14) / 0.34, 0.0), 1.0)
            let cosVal = max(0.0, cos(0.5 * .pi * v))
            dialRingOpacity = pow(cosVal, 1.6)
        }

        return DropletSwitchMotionFrame(
            scale: 1.0,
            textOffsetY: textOffsetY,
            textOpacity: textOpacity,
            dialRingOpacity: dialRingOpacity
        )
    }

    static func evaluateLiquidRipple(elapsedSec: Double) -> DropletSwitchMotionFrame {
        let resonanceGlowOpacity: Double
        if elapsedSec < 0.36 {
            let p = elapsedSec / 0.36
            resonanceGlowOpacity = max(0.0, sin(.pi * p))
        } else {
            resonanceGlowOpacity = 0.0
        }

        let pTotal = elapsedSec / 0.54
        let invTotal = max(0.0, 1.0 - pTotal)
        let rippleScale = 1.0 + 0.46 * (1.0 - invTotal * invTotal * invTotal)

        let rippleOpacity: Double
        if elapsedSec < 0.06 {
            let u = elapsedSec / 0.06
            rippleOpacity = sin(0.5 * .pi * u)
        } else {
            let v = min(max((elapsedSec - 0.06) / 0.48, 0.0), 1.0)
            let cosVal = max(0.0, cos(0.5 * .pi * v))
            rippleOpacity = pow(cosVal, 1.4)
        }

        return DropletSwitchMotionFrame(
            scale: 1.0,
            rippleScale: rippleScale,
            rippleOpacity: rippleOpacity,
            resonanceGlowOpacity: resonanceGlowOpacity
        )
    }

    static func evaluateRefractSweep(elapsedSec: Double) -> DropletSwitchMotionFrame {
        let p = elapsedSec / 0.48
        let sweepProgress = -1.15 + 2.30 * (0.5 - 0.5 * cos(.pi * p))
        let sweepOpacity = max(0.0, sin(.pi * p))

        return DropletSwitchMotionFrame(
            scale: 1.0,
            sweepProgress: sweepProgress,
            sweepOpacity: sweepOpacity
        )
    }
}
