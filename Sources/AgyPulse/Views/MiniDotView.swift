import AgyPulseCore
import SwiftUI

/// 01D · 3D 透明水滴极简圆点态视图（42×42 正圆：7 层物理光学水滴 + 外环内壁扩散光晕 + 细进度弧 + 自动反色数字）
public struct MiniDotView: View {
    public let display: MiniDotRingDisplay
    public let isDarkBackdrop: Bool
    public let hairlineWidth: CGFloat
    public let ringGlowStyle: RingGlowStyle
    public let switchAnimationStyle: SessionSwitchAnimationStyle
    public let sessionSwitchToken: Int

    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.liquidGlassIntensity) private var intensity
    @State var motionEnabled = false
    @State var switchAnimStartDate: Date?
    @State var switchAnimClearTask: Task<Void, Never>?

    public init(
        display: MiniDotRingDisplay,
        isDarkBackdrop: Bool,
        hairlineWidth: CGFloat = CGFloat(DropletDisplayPreferences.defaultRingWidth),
        ringGlowStyle: RingGlowStyle = .soft,
        switchAnimationStyle: SessionSwitchAnimationStyle = .refractSweep,
        sessionSwitchToken: Int = 0
    ) {
        self.display = display
        self.isDarkBackdrop = isDarkBackdrop
        self.hairlineWidth = hairlineWidth
        self.ringGlowStyle = ringGlowStyle
        self.switchAnimationStyle = switchAnimationStyle
        self.sessionSwitchToken = sessionSwitchToken
    }

    /// 仅传入活动状态的兼容便捷构造器（预览与占位使用）
    public init(activityState: LiveActivityState) {
        self.display = MiniDotRingDisplay(
            contextRatio: 0,
            contextCapTokens: MiniDotRingEvaluator.practicalCapTokens,
            severity: .normal,
            primaryText: "–",
            unitText: nil,
            activityState: activityState,
            isAnimatedPulse: activityState != .idle
        )
        self.isDarkBackdrop = false
        self.hairlineWidth = CGFloat(DropletDisplayPreferences.defaultRingWidth)
        self.ringGlowStyle = .soft
        self.switchAnimationStyle = .refractSweep
        self.sessionSwitchToken = 0
    }

    var orbDiameter: CGFloat {
        DockAnchorCalculator.miniDotSize.width
    }

    var resolvedArcColorSpec: RGBAColorSpec {
        DropletVisualTokens.arcColorSpec(
            severity: display.severity,
            activityState: display.activityState,
            isDarkBackdrop: isDarkBackdrop
        )
    }

    var resolvedArcColor: Color {
        resolvedArcColorSpec.color
    }

    public var body: some View {
        ZStack {
            dropletLensBody
            outerHairlineRing
            DropletSwitchOuterFXView(
                isDarkBackdrop: isDarkBackdrop,
                orbDiameter: orbDiameter,
                switchAnimationStyle: switchAnimationStyle,
                switchAnimStartDate: switchAnimStartDate
            )
        }
        .frame(width: orbDiameter, height: orbDiameter)
        .background { backdropShadowAndCausticLayer }
        .background {
            OverlayMotionReader(enabled: $motionEnabled, requested: !reduceMotion)
                .allowsHitTesting(false)
        }
        .onChange(of: sessionSwitchToken) { _, nextToken in
            handleSessionSwitchTokenChange(nextToken: nextToken)
        }
        .onChange(of: motionEnabled) { _, enabled in
            if !enabled {
                switchAnimClearTask?.cancel()
                switchAnimClearTask = nil
                switchAnimStartDate = nil
            }
        }
    }
}

// MARK: - 3D 物理光学水滴分层渲染扩展

private extension MiniDotView {
    // MARK: 第 1 层：二维平面斜射投影、贴底暗影与透射焦散亮斑

    @ViewBuilder
    var backdropShadowAndCausticLayer: some View {
        let castColor = isDarkBackdrop
            ? Color.black.opacity(0.68)
            : Color(red: 0.059, green: 0.090, blue: 0.165).opacity(0.24)
        let contactColor = isDarkBackdrop
            ? Color.black.opacity(0.78)
            : Color(red: 0.059, green: 0.090, blue: 0.165).opacity(0.30)

        ZStack {
            // 1A. 斜射拉长投影（模拟左上 11 点钟光源斜射向右下）
            Ellipse()
                .fill(castColor)
                .frame(width: orbDiameter * 1.04, height: orbDiameter * 0.96)
                .offset(x: 4.5, y: 6.5)
                .blur(radius: 6.8)

            // 1B. 底缘紧贴暗影
            Circle()
                .fill(contactColor)
                .frame(width: orbDiameter, height: orbDiameter)
                .offset(x: 1.2, y: 1.8)
                .blur(radius: 1.8)

            // 1C. 凸透镜透射焦散亮斑（穿透水滴汇聚到右下投影池内）
            Ellipse()
                .fill(causticRadialGradient)
                .frame(width: orbDiameter * 0.56, height: orbDiameter * 0.40)
                .rotationEffect(.degrees(-26))
                .offset(x: 4.0, y: 5.8)
                .blur(radius: 4.0)
        }
        .frame(width: 96, height: 96)
        .mask {
            BackdropHoleCutoutShape(holeDiameter: orbDiameter)
                .fill(style: FillStyle(eoFill: true))
        }
        .allowsHitTesting(false)
    }

    var causticRadialGradient: RadialGradient {
        if isDarkBackdrop {
            let pulseBlue = SemanticTokens.accentSpec.dark.color
            return RadialGradient(
                colors: [
                    pulseBlue.opacity(0.12),
                    pulseBlue.opacity(0.04),
                    .clear,
                ],
                center: .center,
                startRadius: 0,
                endRadius: 12
            )
        }
        return RadialGradient(
            colors: [
                Color.white.opacity(0.86),
                Color.white.opacity(0.30),
                .clear,
            ],
            center: .center,
            startRadius: 0,
            endRadius: 12
        )
    }

    // MARK: 第 2 层：透明凸透镜水滴本体

    @ViewBuilder
    var dropletLensBody: some View {
        ZStack {
            Circle()
                .fill(dropletGradientFill)
            if intensity == .frosted {
                Circle()
                    .fill(
                        isDarkBackdrop
                            ? SemanticTokens.bgPopoverSpec.dark.color.opacity(0.42)
                            : Color.white.opacity(0.32)
                    )
            }
            innerThicknessRim
            inwardRimDiffusionLayer
            internalCausticCrescent
            catchlightsLayer
            // 关键：数字必须在 .liquidGlassClearCircle 内部，否则会被 macOS 27 SDFLayer 顶层遮盖
            DropletSwitchInnerMetricsView(
                display: display,
                isDarkBackdrop: isDarkBackdrop,
                orbDiameter: orbDiameter,
                switchAnimationStyle: switchAnimationStyle,
                switchAnimStartDate: switchAnimStartDate
            )
        }
        .frame(width: orbDiameter, height: orbDiameter)
        .clipShape(Circle())
        // 防呆铁律：严禁在 .liquidGlassClearCircle 或 MiniDotView 外层挂 .id(conversationId)，
        // 避免 macOS 27 SDFLayer 玻璃本体在切会话时重建造成闪白或闪黑。
        .liquidGlassClearCircle(interactive: true, useRegular: intensity == .regular)
        .overlay {
            Circle()
                .strokeBorder(fresnelEdgeStroke, lineWidth: isDarkBackdrop ? 0.85 : 0.75)
        }
    }

    var dropletGradientFill: LinearGradient {
        let factor = dropletFillAlphaFactor
        let deepObsidian = Color(red: 0.082, green: 0.106, blue: 0.149) // #151B26
        let oceanBlue = SemanticTokens.deepOceanGlassTint.color        // #1B4D89（约 18%～24% 掺色）
        let crystalMidBlue = Color(red: 0.141, green: 0.353, blue: 0.620) // #245A9E
        let lowerBlue = Color(red: 0.176, green: 0.412, blue: 0.706)   // #2D69B4
        let stops: [Gradient.Stop] = isDarkBackdrop
            ? [
                .init(color: deepObsidian.opacity(0.62 * factor), location: 0.0),
                .init(color: oceanBlue.opacity(0.34 * factor), location: 0.48),
                .init(color: crystalMidBlue.opacity(0.36 * factor), location: 0.84),
                .init(color: lowerBlue.opacity(0.44 * factor), location: 1.0),
            ]
            : [
                .init(color: Color(red: 0.180, green: 0.282, blue: 0.463, opacity: 0.06 * factor), location: 0.0),
                .init(color: Color.white.opacity(0.01 * factor), location: 0.40),
                .init(color: Color.white.opacity(0.18 * factor), location: 0.78),
                .init(color: Color.white.opacity(0.54 * factor), location: 1.0),
            ]
        return LinearGradient(stops: stops, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private var dropletFillAlphaFactor: Double {
        switch intensity {
        case .ultraClear:
            return 0.65
        case .clear, .frosted:
            return 1.0
        case .regular:
            return 0.45
        }
    }

    var innerThicknessRim: some View {
        let pulseBlue = SemanticTokens.accentSpec.dark.color
        return Circle()
            .strokeBorder(
                LinearGradient(
                    stops: isDarkBackdrop
                        ? [
                            .init(color: Color.black.opacity(0.50), location: 0.0),
                            .init(color: Color.clear, location: 0.50),
                            .init(color: pulseBlue.opacity(0.24), location: 1.0),
                        ]
                        : [
                            .init(color: Color(red: 0.118, green: 0.220, blue: 0.384, opacity: 0.10), location: 0.0),
                            .init(color: Color.white.opacity(0.01), location: 0.50),
                            .init(color: Color.white.opacity(0.62), location: 1.0),
                        ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 3.6
            )
            .blur(radius: 1.8)
    }

    var internalCausticCrescent: some View {
        let crescentColor = isDarkBackdrop
            ? SemanticTokens.accentSpec.dark.color.opacity(0.28)
            : Color.white.opacity(0.78)
        return Circle()
            .trim(from: 12.0 / 360.0, to: 92.0 / 360.0)
            .stroke(
                crescentColor,
                style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
            )
            .frame(width: orbDiameter * 0.86, height: orbDiameter * 0.86)
            .blur(radius: 1.9)
    }

    var catchlightsLayer: some View {
        ZStack {
            Ellipse()
                .fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isDarkBackdrop ? 0.34 : 0.95),
                            Color.white.opacity(isDarkBackdrop ? 0.10 : 0.42),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: orbDiameter * 0.25, height: orbDiameter * 0.115)
                .rotationEffect(.degrees(-38))
                .offset(x: -orbDiameter * 0.19, y: -orbDiameter * 0.28)
                .blur(radius: 0.6)

            Circle()
                .fill(Color.white.opacity(isDarkBackdrop ? 0.22 : 0.90))
                .frame(width: orbDiameter * 0.068, height: orbDiameter * 0.068)
                .offset(x: -orbDiameter * 0.31, y: -orbDiameter * 0.15)
                .blur(radius: 0.45)
        }
    }

    var fresnelEdgeStroke: LinearGradient {
        let coolEdge = SemanticTokens.darkCoolEdgeBase.color
        let pulseBlue = SemanticTokens.accentSpec.dark.color
        return LinearGradient(
            stops: isDarkBackdrop
                ? [
                    .init(color: coolEdge.opacity(0.26), location: 0.0),
                    .init(color: coolEdge.opacity(0.08), location: 0.50),
                    .init(color: pulseBlue.opacity(0.22), location: 1.0),
                ]
                : [
                    .init(color: Color.white.opacity(0.84), location: 0.0),
                    .init(color: Color.white.opacity(0.28), location: 0.50),
                    .init(color: Color.white.opacity(0.72), location: 1.0),
                ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

/// 将底层阴影从透明水滴中心精确挖空的 Even-Odd 遮罩形状，避免白底球心泛灰
private struct BackdropHoleCutoutShape: Shape {
    let holeDiameter: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        let holeRect = CGRect(
            x: rect.midX - holeDiameter / 2.0,
            y: rect.midY - holeDiameter / 2.0,
            width: holeDiameter,
            height: holeDiameter
        )
        path.addEllipse(in: holeRect)
        return path
    }
}

#if DEBUG
#Preview("3D 液态水滴 · 浅/深") {
    PreviewDualThemeStack(padding: 22) { isDark in
        HStack(spacing: 22) {
            MiniDotView(display: AgyPulsePreviewFixtures.sampleMiniDisplayIdle, isDarkBackdrop: isDark)
            MiniDotView(display: AgyPulsePreviewFixtures.sampleMiniDisplayStreaming, isDarkBackdrop: isDark)
            MiniDotView(display: AgyPulsePreviewFixtures.sampleMiniDisplayThinking, isDarkBackdrop: isDark)
            MiniDotView(display: AgyPulsePreviewFixtures.sampleMiniDisplayCompacting, isDarkBackdrop: isDark)
            MiniDotView(display: AgyPulsePreviewFixtures.sampleMiniDisplayCritical, isDarkBackdrop: isDark)
        }
    }
}
#endif
