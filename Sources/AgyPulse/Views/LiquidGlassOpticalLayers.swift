import AgyPulseCore
import SwiftUI

/// 大面板内壁柔和折射厚度边（对应 MiniDotView 的 innerThicknessRim，增强玻璃立体壁厚感）
struct PanelInnerThicknessRim: View {
    let cornerRadius: CGFloat
    let isDarkBackdrop: Bool
    let intensity: LiquidGlassIntensity

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let pulseBlue = SemanticTokens.accentSpec.dark.color
        let stops: [Gradient.Stop] = isDarkBackdrop
            ? [
                .init(color: Color.black.opacity(0.38), location: 0.0),
                .init(color: Color.clear, location: 0.50),
                .init(color: pulseBlue.opacity(0.14), location: 1.0),
            ]
            : [
                .init(color: Color(red: 0.118, green: 0.220, blue: 0.384, opacity: 0.12), location: 0.0),
                .init(color: Color.clear, location: 0.50),
                .init(color: Color.white.opacity(0.66), location: 1.0),
            ]

        shape
            .strokeBorder(
                LinearGradient(stops: stops, startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 4.5
            )
            .blur(radius: 2.2)
            .opacity(rimOpacity)
            // 静态模糊内壁单独缓存为离屏纹理，避免内部 ScrollView 每帧拖动重复触发高斯模糊合成
            .drawingGroup(opaque: false)
            .allowsHitTesting(false)
    }

    private var rimOpacity: Double {
        switch intensity {
        case .ultraClear, .clear:
            return 1.0
        case .frosted:
            return 0.70
        case .regular:
            return 0.45
        }
    }
}

/// 大面板顶部左上斜向镜面高光带与右下透射焦散辉光（对应 MiniDotView 的 catchlightsLayer 与 internalCausticCrescent）
struct PanelSpecularCatchlightOverlay: View {
    let cornerRadius: CGFloat
    let isDarkBackdrop: Bool
    let intensity: LiquidGlassIntensity

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let coolEdge = SemanticTokens.darkCoolEdgeBase.color
        let pulseBlue = SemanticTokens.accentSpec.dark.color
        let topStops: [Gradient.Stop] = isDarkBackdrop
            ? [
                .init(color: coolEdge.opacity(0.07), location: 0.0),
                .init(color: Color.white.opacity(0.02), location: 0.45),
                .init(color: Color.clear, location: 1.0),
            ]
            : [
                .init(color: Color.white.opacity(0.36), location: 0.0),
                .init(color: Color.white.opacity(0.12), location: 0.45),
                .init(color: Color.clear, location: 1.0),
            ]

        ZStack {
            VStack(spacing: 0) {
                LinearGradient(
                    stops: topStops,
                    startPoint: .topLeading,
                    endPoint: .bottom
                )
                .frame(height: 44)
                Spacer(minLength: 0)
            }

            // 右下角内沿极淡透射聚光弧，与 3D 水滴右下焦散新月同源呼应
            RadialGradient(
                colors: isDarkBackdrop
                    ? [
                        pulseBlue.opacity(0.06),
                        pulseBlue.opacity(0.02),
                        .clear,
                    ]
                    : [
                        Color.white.opacity(0.28),
                        Color.white.opacity(0.08),
                        .clear,
                    ],
                center: .bottomTrailing,
                startRadius: 4,
                endRadius: 120
            )
        }
        .clipShape(shape)
        .opacity(overlayOpacity)
        .allowsHitTesting(false)
    }

    private var overlayOpacity: Double {
        switch intensity {
        case .ultraClear:
            return 1.0
        case .clear:
            return 0.85
        case .frosted:
            return 0.45
        case .regular:
            return 0.25
        }
    }
}

/// 面板边缘自适应 Fresnel 复合高光折射描边（白底加微冷青折射暗缘，黑底收敛低眩光）
struct PanelFresnelRimOverlay: View {
    let cornerRadius: CGFloat
    let isDarkBackdrop: Bool

    var body: some View {
        let coolEdge = SemanticTokens.darkCoolEdgeBase.color
        let pulseBlue = SemanticTokens.accentSpec.dark.color
        let stops: [Gradient.Stop] = isDarkBackdrop
            ? [
                .init(color: coolEdge.opacity(0.22), location: 0.0),
                .init(color: coolEdge.opacity(0.08), location: 0.50),
                .init(color: pulseBlue.opacity(0.16), location: 1.0),
            ]
            : [
                .init(color: Color.white.opacity(0.92), location: 0.0),
                .init(color: Color(red: 0.118, green: 0.220, blue: 0.384, opacity: 0.13), location: 0.48),
                .init(color: Color.white.opacity(0.80), location: 1.0),
            ]
        let rim = LinearGradient(stops: stops, startPoint: .topLeading, endPoint: .bottomTrailing)
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let outerLineWidth: CGFloat = isDarkBackdrop ? 0.9 : 0.9

        ZStack {
            shape.strokeBorder(rim, lineWidth: outerLineWidth)
            shape.inset(by: 1.0)
                .strokeBorder(
                    isDarkBackdrop ? coolEdge.opacity(0.05) : Color.white.opacity(0.34),
                    lineWidth: 1.5
                )
                .blur(radius: 1.0)
        }
        // 静态 Fresnel 折射边独立光栅化缓存，不跟随滚动每帧重算
        .drawingGroup(opaque: false)
    }
}

/// 沿 11 点钟光源斜射并精准挖空玻璃中心的外部投影（消除白底边缘露出的 1px 硬灰框）
struct PanelExternalCutoutShadowLayer: View {
    let cornerRadius: CGFloat
    let isDarkBackdrop: Bool

    var body: some View {
        let shadowColor = isDarkBackdrop
            ? Color.black.opacity(0.42)
            : Color(red: 0.059, green: 0.090, blue: 0.165).opacity(0.09)

        GeometryReader { geo in
            let width = geo.size.width
            let height = geo.size.height
            let bleed = DockAnchorCalculator.panelShadowBleed * 2
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(shadowColor)
                .frame(width: width, height: height)
                .offset(x: 2, y: 5)
                .blur(radius: 10)
                .frame(width: width + bleed, height: height + bleed)
                .mask {
                    RoundedRectHoleCutoutShape(
                        innerSize: CGSize(width: width, height: height),
                        cornerRadius: cornerRadius
                    )
                    .fill(style: FillStyle(eoFill: true))
                }
                // 缓存包含 bleed 外扩区域的挖空外部阴影，防止滚动期间反复跑 radius=10 高斯模糊与 Even-Odd 遮罩
                .drawingGroup(opaque: false)
                .position(x: width / 2.0, y: height / 2.0)
        }
        .allowsHitTesting(false)
    }
}

/// 将外部悬浮阴影从透明面板内部精确挖空的 Even-Odd 遮罩，确保玻璃体中心零染灰
struct RoundedRectHoleCutoutShape: Shape {
    let innerSize: CGSize
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        let holeRect = CGRect(
            x: rect.midX - innerSize.width / 2.0,
            y: rect.midY - innerSize.height / 2.0,
            width: innerSize.width,
            height: innerSize.height
        )
        path.addRoundedRect(
            in: holeRect,
            cornerSize: CGSize(width: cornerRadius, height: cornerRadius),
            style: .continuous
        )
        return path
    }
}

/// 紧凑悬浮卡片共用光学样式（任务微条与输入框顶部状态条统一复用）
enum CompactGlassCardStyle {
    static func fillColor(intensity: LiquidGlassIntensity, isDarkBackdrop: Bool) -> Color {
        let obsidian = SemanticTokens.bgPopoverSpec.dark.color
        switch (intensity, isDarkBackdrop) {
        case (.ultraClear, false):
            return Color.white.opacity(0.10)
        case (.ultraClear, true):
            return obsidian.opacity(0.42)
        case (.clear, false):
            return Color.white.opacity(0.26)
        case (.clear, true):
            return obsidian.opacity(0.62)
        case (.frosted, false):
            return Color.white.opacity(0.56)
        case (.frosted, true):
            return obsidian.opacity(0.78)
        case (.regular, false):
            return Color.white.opacity(0.12)
        case (.regular, true):
            return obsidian.opacity(0.34)
        }
    }

    static func fresnelBorderGradient(
        isDarkBackdrop: Bool,
        isHovered: Bool = false
    ) -> LinearGradient {
        let coolEdge = SemanticTokens.darkCoolEdgeBase.color
        let darkLeadOpacity = isHovered ? 0.24 : 0.18
        let darkTrailOpacity = isHovered ? 0.20 : 0.14
        return LinearGradient(
            stops: isDarkBackdrop
                ? [
                    .init(color: coolEdge.opacity(darkLeadOpacity), location: 0.0),
                    .init(color: coolEdge.opacity(0.08), location: 0.50),
                    .init(color: coolEdge.opacity(darkTrailOpacity), location: 1.0),
                ]
                : [
                    .init(color: Color.white.opacity(isHovered ? 0.96 : 0.90), location: 0.0),
                    .init(color: Color(red: 0.118, green: 0.220, blue: 0.384, opacity: 0.12), location: 0.50),
                    .init(color: Color.white.opacity(isHovered ? 0.86 : 0.76), location: 1.0),
                ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    /// 输入框顶部超宽细长状态条专用垂直描边（消除对角线渐变导致的底边中段发暗不均感）
    static func statusBarBorderGradient(
        isDarkBackdrop: Bool,
        isHovered: Bool = false
    ) -> LinearGradient {
        let coolEdge = SemanticTokens.darkCoolEdgeBase.color
        let lightStroke = Color(
            red: 0.118,
            green: 0.220,
            blue: 0.384,
            opacity: isHovered ? 0.11 : 0.075
        )
        let lightBottomStroke = Color(
            red: 0.118,
            green: 0.220,
            blue: 0.384,
            opacity: isHovered ? 0.12 : 0.08
        )
        return LinearGradient(
            stops: isDarkBackdrop
                ? [
                    .init(color: coolEdge.opacity(isHovered ? 0.22 : 0.16), location: 0.0),
                    .init(color: coolEdge.opacity(isHovered ? 0.15 : 0.11), location: 0.50),
                    .init(color: coolEdge.opacity(isHovered ? 0.12 : 0.09), location: 1.0),
                ]
                : [
                    .init(color: Color.white.opacity(isHovered ? 0.72 : 0.62), location: 0.0),
                    .init(color: lightStroke, location: 0.35),
                    .init(color: lightBottomStroke, location: 1.0),
                ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

/// 紧凑悬浮卡片外侧 Even-Odd 挖空阴影（防止透明玻璃内部泛灰）
struct CompactCardExternalShadowLayer: View {
    enum Profile {
        case standard
        case statusBar
    }

    let cornerRadius: CGFloat
    let isDarkBackdrop: Bool
    var profile: Profile = .standard

    var body: some View {
        let shadowColor = resolvedShadowColor
        let offsetY: CGFloat = switch profile {
        case .standard: 2.5
        case .statusBar: isDarkBackdrop ? 1.5 : 1.2
        }
        let blurRadius: CGFloat = switch profile {
        case .standard: 5.5
        case .statusBar: isDarkBackdrop ? 4.0 : 3.5
        }

        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let bleed: CGFloat = 28
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(shadowColor)
                .frame(width: w, height: h)
                .offset(x: 0, y: offsetY)
                .blur(radius: blurRadius)
                .frame(width: w + bleed, height: h + bleed)
                .mask {
                    RoundedRectHoleCutoutShape(
                        innerSize: CGSize(width: w, height: h),
                        cornerRadius: cornerRadius
                    )
                    .fill(style: FillStyle(eoFill: true))
                }
                .position(x: w / 2.0, y: h / 2.0)
        }
        .allowsHitTesting(false)
    }

    private var resolvedShadowColor: Color {
        switch profile {
        case .standard:
            return isDarkBackdrop
                ? Color.black.opacity(0.38)
                : Color(red: 0.059, green: 0.090, blue: 0.165).opacity(0.12)
        case .statusBar:
            return isDarkBackdrop
                ? Color.black.opacity(0.22)
                : Color(red: 0.059, green: 0.090, blue: 0.165).opacity(0.05)
        }
    }
}

extension View {
    @ViewBuilder
    func applyCompactCardGlassEffect(cornerRadius: CGFloat, useRegular: Bool) -> some View {
        if #available(macOS 26.0, *) {
            let glass: Glass = useRegular ? .regular : .clear
            self.glassEffect(glass, in: .rect(cornerRadius: cornerRadius))
        } else {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            self.background(.ultraThinMaterial, in: shape)
        }
    }

    @ViewBuilder
    func applyGlassMorphID(_ id: String, in namespace: Namespace.ID) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffectID(id, in: namespace)
        } else {
            self
        }
    }
}
