import AgyPulseCore
import SwiftUI

private struct LiquidGlassIntensityKey: EnvironmentKey {
    static let defaultValue: LiquidGlassIntensity = .clear
}

public extension EnvironmentValues {
    /// 展开大面板、3D 水滴与头顶时间轴微卡共用的液态玻璃通透程度（实时响应设置页切换）
    var liquidGlassIntensity: LiquidGlassIntensity {
        get { self[LiquidGlassIntensityKey.self] }
        set { self[LiquidGlassIntensityKey.self] = newValue }
    }
}

/// macOS 26/27 原生清透 Liquid Glass 与多档通透光学材质体系
public extension View {
    /// 3D 透明水滴专用的高透交互圆形玻璃容器（可随设置切换 .clear / .regular 原生磨砂）
    @ViewBuilder
    func liquidGlassClearCircle(interactive: Bool = true, useRegular: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            let baseGlass: Glass = useRegular ? .regular : .clear
            let resolvedGlass = interactive ? baseGlass.interactive() : baseGlass
            self.glassEffect(resolvedGlass, in: .circle)
        } else {
            self.background(useRegular ? .regularMaterial : .ultraThinMaterial, in: Circle())
        }
    }

    /// 展开大面板专用液态玻璃：默认 .clear 释放边缘折射，联动 3D 同源内厚边、镜面高光与 4 档通透度
    func liquidGlassPanel(
        cornerRadius: CGFloat = 26,
        isDarkBackdrop: Bool
    ) -> some View {
        modifier(
            LiquidGlassPanelModifier(
                cornerRadius: cornerRadius,
                isDarkBackdrop: isDarkBackdrop
            )
        )
    }

    /// 顶栏圆形光学玻璃按钮（置于主玻璃内部，规避二次嵌套 .glassEffect 变灰）
    func liquidGlassCircleControl(
        isDarkBackdrop: Bool = false,
        tint: Color? = nil
    ) -> some View {
        liquidGlassShapeControl(Circle(), isDarkBackdrop: isDarkBackdrop, tint: tint)
    }

    /// 胶囊光学玻璃控件（浮层 Toast 提示复用，规避嵌套玻璃退化）
    func liquidGlassCapsuleControl(
        isDarkBackdrop: Bool = false,
        tint: Color? = nil
    ) -> some View {
        liquidGlassShapeControl(
            Capsule(style: .continuous),
            isDarkBackdrop: isDarkBackdrop,
            tint: tint
        )
    }

    /// 统一圆形与胶囊光学玻璃控件外观（L2 深色曜石底 + 柔和冷灰白描边，消除重复）
    private func liquidGlassShapeControl<S: InsettableShape>(
        _ shape: S,
        isDarkBackdrop: Bool,
        tint: Color?
    ) -> some View {
        let baseFill = isDarkBackdrop
            ? SemanticTokens.bgSubtleSpec.dark.color.opacity(0.74)
            : Color.white.opacity(0.42)
        let tintFill = tint?.opacity(isDarkBackdrop ? 0.22 : 0.20) ?? Color.clear
        let strokeGrad = opticalControlStroke(isDarkBackdrop: isDarkBackdrop)

        return self
            .background(shape.fill(baseFill))
            .background(shape.fill(tintFill))
            .overlay(shape.strokeBorder(strokeGrad, lineWidth: 0.75))
            .shadow(
                color: tint?.opacity(isDarkBackdrop ? 0.24 : 0.22)
                    ?? Color.black.opacity(isDarkBackdrop ? 0.34 : 0.08),
                radius: tint != nil ? 4.5 : 3,
                x: 0,
                y: 1
            )
    }

    /// 大面板内部子模块专用的自适应通透蚀刻玻璃槽（随玻璃档位联动背景浓度，消除白雾糊屏）
    func liquidGlassWell(
        cornerRadius: CGFloat = 16,
        isDarkBackdrop: Bool,
        borderTint: Color? = nil
    ) -> some View {
        modifier(
            LiquidGlassWellModifier(
                cornerRadius: cornerRadius,
                isDarkBackdrop: isDarkBackdrop,
                borderTint: borderTint
            )
        )
    }
}

// MARK: - 4 档玻璃材质参数表（与 3D 水滴同源斜透光梯度）

private struct GlassIntensityVisualParams {
    let sheenStops: [Gradient.Stop]
    let wellFillColor: Color
    let useRegularGlass: Bool
    let fallbackMaterial: Material

    static func resolve(
        intensity: LiquidGlassIntensity,
        isDarkBackdrop: Bool
    ) -> GlassIntensityVisualParams {
        let palette = paletteSpec(for: intensity, isDark: isDarkBackdrop)
        return GlassIntensityVisualParams(
            sheenStops: [
                .init(color: palette.topColor, location: 0.0),
                .init(color: palette.midColor, location: 0.45),
                .init(color: palette.bottomColor, location: 1.0),
            ],
            wellFillColor: palette.wellColor,
            useRegularGlass: intensity == .regular,
            fallbackMaterial: fallbackMaterial(for: intensity)
        )
    }

    private struct PaletteSpec {
        let topColor: Color
        let midColor: Color
        let bottomColor: Color
        let wellColor: Color
    }

    private static func paletteSpec(
        for intensity: LiquidGlassIntensity,
        isDark: Bool
    ) -> PaletteSpec {
        isDark ? darkPalette(for: intensity) : lightPalette(for: intensity)
    }

    private static func lightPalette(for intensity: LiquidGlassIntensity) -> PaletteSpec {
        let coolEdge = Color(red: 0.180, green: 0.282, blue: 0.463)
        let darkBase = Color(red: 0.059, green: 0.090, blue: 0.165)
        switch intensity {
        case .ultraClear:
            return PaletteSpec(
                topColor: coolEdge.opacity(0.045),
                midColor: Color.white.opacity(0.005),
                bottomColor: Color.white.opacity(0.12),
                wellColor: darkBase.opacity(0.028)
            )
        case .clear:
            return PaletteSpec(
                topColor: coolEdge.opacity(0.075),
                midColor: Color.white.opacity(0.015),
                bottomColor: Color.white.opacity(0.22),
                wellColor: Color.white.opacity(0.11)
            )
        case .frosted:
            return PaletteSpec(
                topColor: Color.white.opacity(0.44),
                midColor: Color.white.opacity(0.26),
                bottomColor: Color.white.opacity(0.38),
                wellColor: Color.white.opacity(0.34)
            )
        case .regular:
            return PaletteSpec(
                topColor: coolEdge.opacity(0.04),
                midColor: Color.white.opacity(0.01),
                bottomColor: Color.white.opacity(0.08),
                wellColor: Color.white.opacity(0.22)
            )
        }
    }

    private static func darkPalette(for intensity: LiquidGlassIntensity) -> PaletteSpec {
        let obsidian = SemanticTokens.bgPopoverSpec.dark.color // L0 #141821
        let coolBottom = Color(red: 0.102, green: 0.133, blue: 0.200) // #1A2233
        let wellCard = SemanticTokens.bgCardSpec.dark.color    // L1 #1C2230
        switch intensity {
        case .ultraClear:
            return PaletteSpec(
                topColor: obsidian.opacity(0.38),
                midColor: obsidian.opacity(0.30),
                bottomColor: coolBottom.opacity(0.36),
                wellColor: wellCard.opacity(0.44)
            )
        case .clear:
            return PaletteSpec(
                topColor: obsidian.opacity(0.58),
                midColor: obsidian.opacity(0.50),
                bottomColor: coolBottom.opacity(0.56),
                wellColor: wellCard.opacity(0.56)
            )
        case .frosted:
            return PaletteSpec(
                topColor: obsidian.opacity(0.78),
                midColor: obsidian.opacity(0.70),
                bottomColor: coolBottom.opacity(0.74),
                wellColor: wellCard.opacity(0.68)
            )
        case .regular:
            return PaletteSpec(
                topColor: obsidian.opacity(0.28),
                midColor: obsidian.opacity(0.22),
                bottomColor: coolBottom.opacity(0.26),
                wellColor: wellCard.opacity(0.52)
            )
        }
    }

    private static func fallbackMaterial(for intensity: LiquidGlassIntensity) -> Material {
        switch intensity {
        case .ultraClear, .clear:
            return .ultraThinMaterial
        case .frosted:
            return .thinMaterial
        case .regular:
            return .regularMaterial
        }
    }
}

private struct LiquidGlassPanelModifier: ViewModifier {
    @Environment(\.liquidGlassIntensity) private var intensity
    let cornerRadius: CGFloat
    let isDarkBackdrop: Bool

    func body(content: Content) -> some View {
        let params = GlassIntensityVisualParams.resolve(
            intensity: intensity,
            isDarkBackdrop: isDarkBackdrop
        )
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        content
            .background {
                shape.fill(
                    LinearGradient(
                        stops: params.sheenStops,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            }
            .overlay {
                PanelSpecularCatchlightOverlay(
                    cornerRadius: cornerRadius,
                    isDarkBackdrop: isDarkBackdrop,
                    intensity: intensity
                )
            }
            .overlay {
                PanelInnerThicknessRim(
                    cornerRadius: cornerRadius,
                    isDarkBackdrop: isDarkBackdrop,
                    intensity: intensity
                )
            }
            .clipShape(shape)
            .applyConfiguredPanelGlass(
                cornerRadius: cornerRadius,
                useRegular: params.useRegularGlass,
                fallbackMaterial: params.fallbackMaterial
            )
            .overlay {
                PanelFresnelRimOverlay(cornerRadius: cornerRadius, isDarkBackdrop: isDarkBackdrop)
                    .allowsHitTesting(false)
            }
            .background {
                PanelExternalCutoutShadowLayer(
                    cornerRadius: cornerRadius,
                    isDarkBackdrop: isDarkBackdrop
                )
            }
    }
}

/// 蚀刻玻璃槽通用填色与折射边框样式（供标准整卡槽与切片化长列表槽共同复用，消除重复色板）
struct LiquidGlassWellStyle {
    let fillColor: Color
    let rimGradient: LinearGradient

    static func resolve(
        intensity: LiquidGlassIntensity,
        isDarkBackdrop: Bool,
        borderTint: Color? = nil
    ) -> LiquidGlassWellStyle {
        let params = GlassIntensityVisualParams.resolve(
            intensity: intensity,
            isDarkBackdrop: isDarkBackdrop
        )
        let rimGradient: LinearGradient
        if let borderTint {
            let tinted = borderTint.opacity(0.42)
            rimGradient = LinearGradient(
                colors: [tinted, tinted],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        } else {
            let coolEdge = SemanticTokens.darkCoolEdgeBase.color
            let coolMiddleStroke = Color(red: 0.118, green: 0.220, blue: 0.384, opacity: 0.10)
            rimGradient = LinearGradient(
                stops: isDarkBackdrop
                    ? [
                        .init(color: coolEdge.opacity(0.14), location: 0.0),
                        .init(color: coolEdge.opacity(0.06), location: 0.5),
                        .init(color: coolEdge.opacity(0.10), location: 1.0),
                    ]
                    : [
                        .init(color: Color.white.opacity(0.84), location: 0.0),
                        .init(color: coolMiddleStroke, location: 0.5),
                        .init(color: Color.white.opacity(0.52), location: 1.0),
                    ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        return LiquidGlassWellStyle(
            fillColor: params.wellFillColor,
            rimGradient: rimGradient
        )
    }
}

private struct LiquidGlassWellModifier: ViewModifier {
    @Environment(\.liquidGlassIntensity) private var intensity
    let cornerRadius: CGFloat
    let isDarkBackdrop: Bool
    let borderTint: Color?

    func body(content: Content) -> some View {
        let style = LiquidGlassWellStyle.resolve(
            intensity: intensity,
            isDarkBackdrop: isDarkBackdrop,
            borderTint: borderTint
        )
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        content
            .background(shape.fill(style.fillColor))
            .overlay {
                shape.strokeBorder(style.rimGradient, lineWidth: 0.65)
            }
    }
}

private extension View {
    @ViewBuilder
    func applyConfiguredPanelGlass(
        cornerRadius: CGFloat,
        useRegular: Bool,
        fallbackMaterial: Material
    ) -> some View {
        if #available(macOS 26.0, *) {
            let glass: Glass = useRegular ? .regular : .clear
            self.glassEffect(glass, in: .rect(cornerRadius: cornerRadius))
        } else {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            self.background(fallbackMaterial, in: shape)
        }
    }

    func opticalControlStroke(isDarkBackdrop: Bool) -> LinearGradient {
        let coolEdge = SemanticTokens.darkCoolEdgeBase.color
        return LinearGradient(
            stops: isDarkBackdrop
                ? [
                    .init(color: coolEdge.opacity(0.18), location: 0.0),
                    .init(color: coolEdge.opacity(0.08), location: 0.5),
                    .init(color: coolEdge.opacity(0.14), location: 1.0),
                ]
                : [
                    .init(color: Color.white.opacity(0.90), location: 0.0),
                    .init(color: Color.white.opacity(0.24), location: 0.5),
                    .init(color: Color.white.opacity(0.56), location: 1.0),
                ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}
