import Foundation

/// 输入框顶部状态条运行态动画样式（默认采用原版纯底线，支持渐进柔光扩散与玻璃内反射）
public enum ComposerStatusBarMotionStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    /// 默认：底缘 1.5pt 渐变细光束（无扩散与玻璃内反射）
    case plainLine
    /// 变体 1A：底缘柔光扩散（1.4pt 底芯 + 向上晕染半椭圆软光池）
    case softDiffusion
    /// 变体 1B：柔光扩散 + 玻璃内反射（1A + 18° 腹腔折光 + 顶缘全内反射亮丝）
    case diffusionReflect
    /// 变体 1C：极简微扩散（收敛高度与亮度，专注静谧编码）
    case subtleDiffusion
    /// 关闭状态动画（仅保留静态语义文字与颜色，零动态流光与呼吸）
    case off

    /// 默认首选样式（用户拍板：保持原版 1.5pt 纯底线为默认）
    public static let defaultStyle: Self = .plainLine

    public var id: String { rawValue }

    /// 是否启用流光动画
    public var isEnabled: Bool { self != .off }

    /// 供图文卡片选择器展示的所有启用流光档位（不含关闭项，由独立开关控制）
    public static let enabledCases: [Self] = allCases.filter(\.isEnabled)

    /// 设置页选项显示名称
    public var displayTitle: String {
        switch self {
        case .plainLine:
            return L10n.tr("原版纯底线", en: "Classic Hairline")
        case .softDiffusion:
            return L10n.tr("底缘柔光扩散", en: "Soft Bottom Glow")
        case .diffusionReflect:
            return L10n.tr("柔光扩散 + 玻璃反射", en: "Glow + Glass Reflection")
        case .subtleDiffusion:
            return L10n.tr("极简微扩散", en: "Subtle Micro Glow")
        case .off:
            return L10n.tr("关闭", en: "Off")
        }
    }

    /// 面向用户的档位特征描述
    public var subtitle: String {
        switch self {
        case .plainLine:
            return L10n.tr("底缘 1.5pt 渐变细光束，经典克制", en: "Classic 1.5pt gradient beam along the bottom edge")
        case .softDiffusion:
            return L10n.tr("底芯叠加向上半椭圆软光池，温润透光", en: "Soft upward elliptical glow layered over the bottom beam")
        case .diffusionReflect:
            return L10n.tr(
                "底缘扩散叠加 18° 腹腔折光与顶缘全内反射",
                en: "Bottom diffusion with 18° refraction and top edge reflection"
            )
        case .subtleDiffusion:
            return L10n.tr("低高度收敛光晕，安静编码零干扰", en: "Low-profile ambient halo for distraction-free coding")
        case .off:
            return L10n.tr("仅保留静态语义颜色，无动态流光与呼吸", en: "Static semantic colors only, with no motion or pulsing")
        }
    }
}

/// 不同运行态对应的底缘光束运动模式
public enum ComposerStatusBarBeamMotionKind: Equatable, Sendable {
    case staticIdle
    case bounce
    case flowRight
    case flowRightWide
}

/// 状态条底缘光束的单帧纯数学描述（单位 pt）
public struct ComposerStatusBarBeamFrame: Equatable, Sendable {
    public let isVisible: Bool
    public let isStaticFallback: Bool
    public let centerX: Double
    public let beamWidth: Double
    public let envelopeAlpha: Double

    /// 隐藏空帧（用于 .idle 或 .off 状态）
    public static let hidden = ComposerStatusBarBeamFrame(
        isVisible: false,
        isStaticFallback: false,
        centerX: 0,
        beamWidth: 0,
        envelopeAlpha: 0
    )

    public init(
        isVisible: Bool,
        isStaticFallback: Bool,
        centerX: Double,
        beamWidth: Double,
        envelopeAlpha: Double
    ) {
        self.isVisible = isVisible
        self.isStaticFallback = isStaticFallback
        self.centerX = centerX
        self.beamWidth = beamWidth
        self.envelopeAlpha = envelopeAlpha
    }
}

/// 6pt 状态活动点及其同心外晕的单帧呼吸状态
public struct ComposerStatusBarDotBreathFrame: Equatable, Sendable {
    public let dotOpacity: Double
    public let haloScale: Double
    public let haloOpacity: Double

    /// 待机或减弱动态效果下的静止基准帧
    public static let resting = ComposerStatusBarDotBreathFrame(
        dotOpacity: 1.0,
        haloScale: 1.0,
        haloOpacity: 0.0
    )

    public init(dotOpacity: Double, haloScale: Double, haloOpacity: Double) {
        self.dotOpacity = dotOpacity
        self.haloScale = haloScale
        self.haloOpacity = haloOpacity
    }
}

/// 状态条运行态光学动画的纯函数求值器（慢速舒缓基准，支持无障碍降级与单元测试）
public enum ComposerStatusBarMotionEvaluator: Sendable {
    /// 各运行态对应的底缘流光完整周期（秒）；待机为 0（0Hz 静止）
    public static func beamPeriodSec(for state: LiveActivityState) -> Double {
        switch state {
        case .idle:
            return 0
        case .thinking, .tool:
            return 4.8
        case .streaming:
            return 3.8
        case .compacting:
            return 3.2
        }
    }

    /// 各运行态对应的 6pt 活动圆点呼吸周期（秒）；待机返回 nil
    public static func dotBreathPeriodSec(for state: LiveActivityState) -> Double? {
        switch state {
        case .idle:
            return nil
        case .thinking, .tool:
            return 2.8
        case .streaming:
            return 1.8
        case .compacting:
            return 2.0
        }
    }

    /// 各运行态对应的光束行进轨迹语义
    public static func beamMotionKind(for state: LiveActivityState) -> ComposerStatusBarBeamMotionKind {
        switch state {
        case .idle:
            return .staticIdle
        case .thinking, .tool:
            return .bounce
        case .streaming:
            return .flowRight
        case .compacting:
            return .flowRightWide
        }
    }

    /// 求值任意时刻下的状态条底缘光束几何与进出边界包络
    public static func evaluateBeam(
        activityState: LiveActivityState,
        width: Double,
        elapsedSec: Double,
        reduceMotion: Bool
    ) -> ComposerStatusBarBeamFrame {
        let period = beamPeriodSec(for: activityState)
        guard activityState != .idle, period > 0, width > 4 else {
            return .hidden
        }

        if reduceMotion {
            return ComposerStatusBarBeamFrame(
                isVisible: true,
                isStaticFallback: true,
                centerX: width * 0.5,
                beamWidth: max(0.0, width - 20.0),
                envelopeAlpha: 1.0
            )
        }

        let safeElapsed = max(0.0, elapsedSec.isFinite ? elapsedSec : 0.0)
        let phase = safeElapsed.truncatingRemainder(dividingBy: period) / period
        let kind = beamMotionKind(for: activityState)
        let widthFactor = kind == .flowRightWide ? 0.42 : 0.30
        let beamW = min(340.0, max(110.0, width * widthFactor))

        if kind == .bounce {
            let pad = 10.0
            let usable = max(40.0, width - pad * 2.0)
            let travelSpan = max(20.0, usable - beamW * 0.90)
            let wave = 0.5 * (1.0 - cos(2.0 * .pi * phase))
            let centerX = pad + beamW * 0.45 + wave * travelSpan
            return ComposerStatusBarBeamFrame(
                isVisible: true,
                isStaticFallback: false,
                centerX: centerX,
                beamWidth: beamW,
                envelopeAlpha: 1.0
            )
        }

        let startX = -beamW * 0.45
        let endX = width + beamW * 0.45
        let centerX = startX + phase * (endX - startX)
        let envelope: Double
        if phase < 0.14 {
            envelope = sin((phase / 0.14) * .pi * 0.5)
        } else if phase > 0.86 {
            envelope = sin(((1.0 - phase) / 0.14) * .pi * 0.5)
        } else {
            envelope = 1.0
        }

        return ComposerStatusBarBeamFrame(
            isVisible: true,
            isStaticFallback: false,
            centerX: centerX,
            beamWidth: beamW,
            envelopeAlpha: min(max(envelope, 0.0), 1.0)
        )
    }

    /// 求值任意时刻下的 6pt 状态圆点呼吸透明度与外晕扩散状态
    public static func evaluateDotBreath(
        activityState: LiveActivityState,
        elapsedSec: Double,
        reduceMotion: Bool
    ) -> ComposerStatusBarDotBreathFrame {
        guard !reduceMotion,
              let period = dotBreathPeriodSec(for: activityState),
              period > 0 else {
            return .resting
        }

        let safeElapsed = max(0.0, elapsedSec.isFinite ? elapsedSec : 0.0)
        let phase = safeElapsed.truncatingRemainder(dividingBy: period) / period
        let minOpacity: Double
        switch activityState {
        case .idle:
            return .resting
        case .thinking, .tool:
            minOpacity = 0.54
        case .streaming:
            minOpacity = 0.60
        case .compacting:
            minOpacity = 0.58
        }

        let breathWave = 0.5 * (1.0 - cos(2.0 * .pi * phase))
        let dotOpacity = minOpacity + (1.0 - minOpacity) * breathWave

        let easeOut = 1.0 - pow(1.0 - phase, 2.0)
        let haloScale = 0.75 + (1.90 - 0.75) * easeOut
        let haloOpacity: Double
        if phase < 0.08 {
            haloOpacity = 0.48 * (phase / 0.08)
        } else {
            haloOpacity = 0.48 * max(0.0, 1.0 - (phase - 0.08) / 0.92)
        }

        return ComposerStatusBarDotBreathFrame(
            dotOpacity: min(max(dotOpacity, 0.0), 1.0),
            haloScale: haloScale,
            haloOpacity: min(max(haloOpacity, 0.0), 0.48)
        )
    }
}
