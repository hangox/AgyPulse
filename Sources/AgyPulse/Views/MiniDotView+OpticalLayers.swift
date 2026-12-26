import AgyPulseCore
import SwiftUI

/// MiniDotView 第 2.5 层（沿进度弧向内壁单层平滑扩散光晕）与第 3 层纯线条外环（旋转动画下沉至局部子视图）
extension MiniDotView {
    // MARK: 第 2.5 层：单层平滑由外向内透光扩散光晕（无实体外环台阶，常驻节点零插拔）

    @ViewBuilder
    var inwardRimDiffusionLayer: some View {
        if let params = RimDiffusionParams.resolve(style: ringGlowStyle, isDarkBackdrop: isDarkBackdrop) {
            DropletAnimatedDiffusionRingView(
                display: display,
                motionEnabled: motionEnabled,
                arcColorSpec: resolvedArcColorSpec,
                orbDiameter: orbDiameter,
                params: params
            )
        }
    }

    // MARK: 第 3 层：仅在「纯线条」模式下绘制最外缘实体进度细环（常驻节点零插拔）

    @ViewBuilder
    var outerHairlineRing: some View {
        if ringGlowStyle == .none {
            DropletAnimatedHairlineRingView(
                display: display,
                motionEnabled: motionEnabled,
                arcColorSpec: resolvedArcColorSpec,
                isDarkBackdrop: isDarkBackdrop,
                hairlineWidth: hairlineWidth,
                orbDiameter: orbDiameter
            )
        }
    }
}

private struct DropletAnimatedDiffusionRingView: View {
    let display: MiniDotRingDisplay
    let motionEnabled: Bool
    let arcColorSpec: RGBAColorSpec
    let orbDiameter: CGFloat
    let params: RimDiffusionParams

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var motionOriginDate = Date()

    private var isCompacting: Bool {
        display.activityState == .compacting
    }

    private var needsContinuousSpin: Bool {
        motionEnabled && !reduceMotion && (isCompacting || (display.isAnimatedPulse && display.contextRatio <= 0.005))
    }

    private var arcTransitionAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86)
    }

    var body: some View {
        let span = RingMotionMath.staticSpan(for: display)
        let trimTo = span?.trimTo ?? 0
        let arcColor = arcColorSpec.color

        TimelineView(.animation(minimumInterval: 1.0 / 12.0, paused: !needsContinuousSpin)) { context in
            let frame = RingMotionMath.motionFrame(
                at: context.date,
                origin: motionOriginDate,
                display: display,
                reduceMotion: !needsContinuousSpin
            )
            let angleDeg = RingMotionMath.resolvedAngleDeg(for: display, spinDeg: frame.rotationDeg)

            Circle()
                .trim(from: 0, to: trimTo)
                .stroke(
                    arcColor,
                    style: StrokeStyle(lineWidth: params.wideLineWidth, lineCap: .round)
                )
                .opacity((span != nil ? params.overallOpacity : 0) * frame.breathAlphaMultiplier)
                // 仅针对弧长、显隐与语义色做温和弹性插值；绝不包裹外层 TimelineView 每帧驱动的 rotationEffect
                .animation(arcTransitionAnimation, value: trimTo)
                .animation(arcTransitionAnimation, value: arcColorSpec)
                .animation(arcTransitionAnimation, value: span != nil)
                .blur(radius: params.wideBlur)
                .frame(width: orbDiameter, height: orbDiameter)
                .mask {
                    RadialGradient(
                        stops: params.maskStops,
                        center: .center,
                        startRadius: 0,
                        endRadius: orbDiameter / 2.0
                    )
                }
                .rotationEffect(.degrees(angleDeg))
                .allowsHitTesting(false)
        }
        .onChange(of: needsContinuousSpin) { _, active in
            if active {
                motionOriginDate = Date()
            }
        }
        .onChange(of: isCompacting) { _, compacting in
            if compacting {
                motionOriginDate = Date()
            }
        }
    }
}

private struct DropletAnimatedHairlineRingView: View {
    let display: MiniDotRingDisplay
    let motionEnabled: Bool
    let arcColorSpec: RGBAColorSpec
    let isDarkBackdrop: Bool
    let hairlineWidth: CGFloat
    let orbDiameter: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var motionOriginDate = Date()

    private var isCompacting: Bool {
        display.activityState == .compacting
    }

    private var needsContinuousSpin: Bool {
        motionEnabled && !reduceMotion && (isCompacting || (display.isAnimatedPulse && display.contextRatio <= 0.005))
    }

    private var arcTransitionAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86)
    }

    var body: some View {
        let trackAlphaLight = hairlineWidth >= 0.75 ? 0.10 : 0.06
        let trackAlphaDark = hairlineWidth >= 0.75 ? 0.14 : 0.12
        let trackColor = isDarkBackdrop
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(trackAlphaDark)
            : Color(red: 0.059, green: 0.090, blue: 0.165).opacity(trackAlphaLight)
        let span = RingMotionMath.staticSpan(for: display)
        let trimTo = span?.trimTo ?? 0
        let arcColor = arcColorSpec.color
        let glowRadius = max(1.4, hairlineWidth * 1.6)

        TimelineView(.animation(minimumInterval: 1.0 / 12.0, paused: !needsContinuousSpin)) { context in
            let frame = RingMotionMath.motionFrame(
                at: context.date,
                origin: motionOriginDate,
                display: display,
                reduceMotion: !needsContinuousSpin
            )
            let angleDeg = RingMotionMath.resolvedAngleDeg(for: display, spinDeg: frame.rotationDeg)

            ZStack {
                Circle()
                    .stroke(trackColor, lineWidth: hairlineWidth)

                Circle()
                    .trim(from: 0, to: trimTo)
                    .stroke(arcColor, style: StrokeStyle(lineWidth: hairlineWidth, lineCap: .round))
                    .shadow(
                        color: arcColor.opacity(isDarkBackdrop ? 0.42 : 0.34),
                        radius: glowRadius,
                        x: 0,
                        y: 0
                    )
                    .opacity((span != nil ? 1.0 : 0.0) * frame.breathAlphaMultiplier)
                    // 仅针对弧长、显隐与语义色做温和弹性插值；绝不包裹外层 TimelineView 每帧驱动的 rotationEffect
                    .animation(arcTransitionAnimation, value: trimTo)
                    .animation(arcTransitionAnimation, value: arcColorSpec)
                    .animation(arcTransitionAnimation, value: span != nil)
                    .rotationEffect(.degrees(angleDeg))
            }
            .frame(width: orbDiameter + hairlineWidth, height: orbDiameter + hairlineWidth)
        }
        .onChange(of: needsContinuousSpin) { _, active in
            if active {
                motionOriginDate = Date()
            }
        }
        .onChange(of: isCompacting) { _, compacting in
            if compacting {
                motionOriginDate = Date()
            }
        }
    }
}

/// 统一旋转光弧角度、占空比及压缩态轻柔光晕呼吸求值器（零玻璃缩放，零重复计算）
private enum RingMotionMath {
    static func staticSpan(for display: MiniDotRingDisplay) -> (trimTo: Double, isSpinning: Bool)? {
        if display.activityState == .compacting {
            return (0.36, true)
        }
        if display.contextRatio > 0.005 {
            let clamped = min(max(display.contextRatio, 0.02), 0.995)
            return (clamped, false)
        }
        if display.isAnimatedPulse {
            return (0.32, true)
        }
        return nil
    }

    static func resolvedAngleDeg(for display: MiniDotRingDisplay, spinDeg: Double) -> Double {
        if display.activityState == .compacting {
            return -90 + spinDeg
        }
        if display.contextRatio > 0.005 {
            return -90
        }
        if display.isAnimatedPulse {
            return -90 + spinDeg
        }
        return -90
    }

    static func motionFrame(
        at date: Date,
        origin: Date,
        display: MiniDotRingDisplay,
        reduceMotion: Bool
    ) -> (rotationDeg: Double, breathAlphaMultiplier: Double) {
        let isCompacting = display.activityState == .compacting
        let shouldSpin = !reduceMotion && (isCompacting || (display.isAnimatedPulse && display.contextRatio <= 0.005))
        guard shouldSpin else {
            return (0, 1.0)
        }
        let elapsed = max(0, date.timeIntervalSince(origin))
        let rotationPeriod = isCompacting ? 1.6 : 1.4
        let rotationDeg = (elapsed.truncatingRemainder(dividingBy: rotationPeriod) / rotationPeriod) * 360.0
        guard isCompacting else {
            return (rotationDeg, 1.0)
        }
        // 以光晕透明度呼吸代替整球缩放，完全保护 macOS 27 SDFLayer 玻璃零重采样
        let phase = (elapsed / 2.2) * 2.0 * .pi
        let wave = 0.5 * (1.0 - cos(phase))
        return (rotationDeg, 1.0 - 0.24 * wave)
    }
}

/// 外环向球体内部平滑扩散光晕的参数表
private struct RimDiffusionParams {
    let wideLineWidth: CGFloat
    let wideBlur: CGFloat
    let overallOpacity: Double
    let maskStops: [Gradient.Stop]

    static func resolve(style: RingGlowStyle, isDarkBackdrop: Bool) -> RimDiffusionParams? {
        switch style {
        case .none:
            return nil
        case .soft:
            return RimDiffusionParams(
                wideLineWidth: 16,
                wideBlur: 3.6,
                overallOpacity: isDarkBackdrop ? 0.38 : 0.36,
                maskStops: [
                    .init(color: .clear, location: 0.0),
                    .init(color: .clear, location: 0.50),
                    .init(color: .white.opacity(0.14), location: 0.68),
                    .init(color: .white.opacity(0.42), location: 0.82),
                    .init(color: .white.opacity(0.76), location: 0.93),
                    .init(color: .white.opacity(0.95), location: 1.0),
                ]
            )
        case .vivid:
            return RimDiffusionParams(
                wideLineWidth: 20,
                wideBlur: 4.2,
                overallOpacity: isDarkBackdrop ? 0.54 : 0.52,
                maskStops: [
                    .init(color: .clear, location: 0.0),
                    .init(color: .clear, location: 0.40),
                    .init(color: .white.opacity(0.20), location: 0.60),
                    .init(color: .white.opacity(0.55), location: 0.78),
                    .init(color: .white.opacity(0.85), location: 0.92),
                    .init(color: .white, location: 1.0),
                ]
            )
        }
    }
}
