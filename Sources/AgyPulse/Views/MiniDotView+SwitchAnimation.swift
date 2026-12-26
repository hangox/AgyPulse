import AgyPulseCore
import SwiftUI

/// MiniDotView 切换会话球内微光+数字与球外光环独立局部动画视图（玻璃本体零重建、零缩放、全常驻零插拔）
struct DropletSwitchInnerMetricsView: View {
    let display: MiniDotRingDisplay
    let isDarkBackdrop: Bool
    let orbDiameter: CGFloat
    let switchAnimationStyle: SessionSwitchAnimationStyle
    let switchAnimStartDate: Date?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isAnimatingSwitch: Bool {
        !reduceMotion && switchAnimationStyle != .none && switchAnimStartDate != nil
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isAnimatingSwitch)) { context in
            let frame = resolvedFrame(at: context.date)
            ZStack {
                innerEffectsLayer(frame: frame)
                centerMetricsView
                    .offset(y: frame.textOffsetY)
                    .opacity(frame.textOpacity)
            }
        }
    }

    private func resolvedFrame(at date: Date) -> DropletSwitchMotionFrame {
        guard !reduceMotion, switchAnimationStyle != .none, let startDate = switchAnimStartDate else {
            return .identity
        }
        return DropletSwitchMotionCurve.evaluate(
            style: switchAnimationStyle,
            elapsedSec: date.timeIntervalSince(startDate)
        )
    }

    @ViewBuilder
    private func innerEffectsLayer(frame: DropletSwitchMotionFrame) -> some View {
        let glowBase = SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)
        let sweepColors: [Color] = isDarkBackdrop
            ? [
                .clear,
                SemanticTokens.darkCoolEdgeBase.color.opacity(0.24),
                Color.white.opacity(0.16),
                .clear,
            ]
            : [
                .clear,
                Color.white.opacity(0.68),
                .clear,
            ]

        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            glowBase.opacity(isDarkBackdrop ? 0.18 : 0.22),
                            glowBase.opacity(isDarkBackdrop ? 0.05 : 0.06),
                            .clear,
                        ],
                        center: .center,
                        startRadius: 0,
                        endRadius: orbDiameter * 0.52
                    )
                )
                .opacity(frame.resonanceGlowOpacity)

            Rectangle()
                .fill(
                    LinearGradient(
                        colors: sweepColors,
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: 13, height: orbDiameter * 1.8)
                .rotationEffect(.degrees(45))
                .offset(x: frame.sweepProgress * orbDiameter * 0.68, y: frame.sweepProgress * orbDiameter * 0.68)
                .opacity(frame.sweepOpacity)
        }
        .allowsHitTesting(false)
    }

    private var centerMetricsView: some View {
        let textColor = isDarkBackdrop
            ? Color(red: 0.929, green: 0.953, blue: 0.988, opacity: 0.96)
            : Color(red: 0.059, green: 0.090, blue: 0.165).opacity(0.96)
        let primarySize: CGFloat = {
            if display.activityState == .compacting {
                return display.unitText == nil ? 10.5 : 11.5
            }
            return display.unitText == nil ? 14.5 : 12.5
        }()
        let effectivePrimarySize: CGFloat = {
            if RollingDigitPlanner.containsDigits(display.primaryText) && display.primaryText.count >= 4 {
                return primarySize * 0.86
            }
            return primarySize
        }()
        // 使用按位滚轮替换系统 .numericText()；切会话动效进行中停用滚轮，避免与拨盘位移动画叠加
        return VStack(spacing: 0.5) {
            RollingDigitText(
                text: display.primaryText,
                font: .system(size: effectivePrimarySize, weight: .semibold, design: .rounded),
                fontSize: effectivePrimarySize,
                color: textColor,
                isAnimated: !isAnimatingSwitch,
                minimumScaleFactor: 0.75
            )

            if let unit = display.unitText {
                Text(unit)
                    .font(.system(size: 7.0, weight: .medium, design: .rounded))
                    .foregroundStyle(textColor.opacity(isDarkBackdrop ? 0.78 : 0.74))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: orbDiameter - 8)
        .frame(height: 24, alignment: .center)
        .shadow(
            color: isDarkBackdrop ? Color.black.opacity(0.72) : Color.white.opacity(0.65),
            radius: isDarkBackdrop ? 1.8 : 1.5,
            x: 0,
            y: isDarkBackdrop ? 0.8 : 0.0
        )
        .shadow(
            color: isDarkBackdrop
                ? Color(red: 0.047, green: 0.071, blue: 0.114, opacity: 0.48)
                : Color.clear,
            radius: 3.2,
            x: 0,
            y: 0
        )
    }
}

/// 球外切会话水纹与方案 C 柔和晴海蓝发丝亮环（独立于 .liquidGlassClearCircle 外层）
struct DropletSwitchOuterFXView: View {
    let isDarkBackdrop: Bool
    let orbDiameter: CGFloat
    let switchAnimationStyle: SessionSwitchAnimationStyle
    let switchAnimStartDate: Date?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isAnimatingSwitch: Bool {
        !reduceMotion && switchAnimationStyle != .none && switchAnimStartDate != nil
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isAnimatingSwitch)) { context in
            let frame = resolvedFrame(at: context.date)
            let accent = SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)

            ZStack {
                // 方案 A · 球外晴海蓝单圈水纹扩散层
                Circle()
                    .stroke(accent.opacity(isDarkBackdrop ? 0.44 : 0.60), lineWidth: 1.5)
                    .frame(width: orbDiameter, height: orbDiameter)
                    .scaleEffect(frame.rippleScale)
                    .opacity(frame.rippleOpacity)

                // 方案 C · 外缘柔和发丝晴海蓝亮环层（1.4pt 低眩光，避免骤亮骤灭闪眼）
                Circle()
                    .strokeBorder(accent.opacity(isDarkBackdrop ? 0.38 : 0.50), lineWidth: 1.4)
                    .frame(width: orbDiameter, height: orbDiameter)
                    .opacity(frame.dialRingOpacity)
            }
            .allowsHitTesting(false)
        }
    }

    private func resolvedFrame(at date: Date) -> DropletSwitchMotionFrame {
        guard !reduceMotion, switchAnimationStyle != .none, let startDate = switchAnimStartDate else {
            return .identity
        }
        return DropletSwitchMotionCurve.evaluate(
            style: switchAnimationStyle,
            elapsedSec: date.timeIntervalSince(startDate)
        )
    }
}

extension MiniDotView {
    /// 响应 sessionSwitchToken 变更：记录微动效起点并调度结束后关闭局部 TimelineView 唤醒
    func handleSessionSwitchTokenChange(nextToken: Int) {
        switchAnimClearTask?.cancel()
        switchAnimClearTask = nil
        guard motionEnabled, !reduceMotion, switchAnimationStyle != .none, nextToken > 0 else {
            switchAnimStartDate = nil
            return
        }

        switchAnimStartDate = Date()
        let durationSec = DropletSwitchMotionCurve.totalDuration(for: switchAnimationStyle) + 0.05
        let sleepNs = UInt64(durationSec * 1_000_000_000)
        switchAnimClearTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: sleepNs)
            guard !Task.isCancelled else { return }
            switchAnimStartDate = nil
        }
    }
}
