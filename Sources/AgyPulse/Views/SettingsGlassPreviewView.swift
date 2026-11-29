import AgyPulseCore
import SwiftUI

/// 共用的玻璃档位物理模糊与曜石烟熏/浅雾参数（确保预览舞台与缩略图卡片表现一致）
struct SettingsGlassCardSpec {
    let blurRadius: CGFloat
    let lightSurfaceOpacity: Double
    let darkSurfaceOpacity: Double
    let borderOpacity: Double

    static func resolve(for intensity: LiquidGlassIntensity) -> SettingsGlassCardSpec {
        switch intensity {
        case .ultraClear:
            return SettingsGlassCardSpec(blurRadius: 1.2, lightSurfaceOpacity: 0.22, darkSurfaceOpacity: 0.36, borderOpacity: 0.18)
        case .clear:
            return SettingsGlassCardSpec(blurRadius: 4.5, lightSurfaceOpacity: 0.50, darkSurfaceOpacity: 0.56, borderOpacity: 0.15)
        case .frosted:
            return SettingsGlassCardSpec(blurRadius: 10.0, lightSurfaceOpacity: 0.74, darkSurfaceOpacity: 0.74, borderOpacity: 0.13)
        case .regular:
            return SettingsGlassCardSpec(blurRadius: 18.0, lightSurfaceOpacity: 0.91, darkSurfaceOpacity: 0.86, borderOpacity: 0.12)
        }
    }

    func surfaceColor(isDark: Bool) -> Color {
        if isDark {
            return SemanticTokens.bgPopoverSpec.dark.color.opacity(darkSurfaceOpacity)
        }
        return Color.white.opacity(lightSurfaceOpacity)
    }

    func borderColor(isDark: Bool) -> Color {
        isDark
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(borderOpacity)
            : Color.black.opacity(borderOpacity)
    }
}

/// 展开大面板液态玻璃、鼠标移开透明度与缩放比例的实时预览舞台（支持独立切换浅/深宿主背景）
struct SettingsPanelLivePreviewStage: View {
    let preferences: DropletDisplayPreferences
    @Binding var simulateLeaveHover: Bool
    @Binding var previewDarkHost: Bool

    private let cardSize = CGSize(width: 214, height: 104)
    private let cardCornerRadius: CGFloat = 12

    var body: some View {
        let isDark = previewDarkHost
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let border = isDark
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.12)
            : Color.black.opacity(0.08)

        ZStack {
            stageBackdropLayer(isDark: isDark)
            blurredGlassBackdropLayer(isDark: isDark)
            foregroundHudOverlayLayer(isDark: isDark)
        }
        .frame(height: 152)
        .clipShape(shape)
        .overlay(shape.strokeBorder(border, lineWidth: 0.75))
        .overlay(alignment: .topTrailing) {
            hostBackdropToggleChip(isDark: isDark)
                .padding(.top, 3)
                .padding(.trailing, 8)
        }
        .overlay(alignment: .bottomLeading) {
            hoverSimulationToggleChip(isDark: isDark)
                .padding(10)
        }
        .padding(.vertical, 4)
    }
}

private extension SettingsPanelLivePreviewStage {
    var effectiveAlpha: Double {
        simulateLeaveHover ? preferences.inactivePanelOpacity : 1.0
    }

    var normalizedPreviewScale: CGFloat {
        let span = DropletDisplayPreferences.maxHudScale - DropletDisplayPreferences.minHudScale
        let progress = (preferences.hudScale - DropletDisplayPreferences.minHudScale) / max(span, 0.01)
        return 0.86 + progress * 0.22
    }

    func stageBackdropLayer(isDark: Bool) -> some View {
        let canvasColor = isDark
            ? Color(red: 0.078, green: 0.086, blue: 0.106) // #14161B
            : Color(red: 0.960, green: 0.965, blue: 0.975)
        let tabBarColor = isDark
            ? SemanticTokens.bgCardSpec.dark.color.opacity(0.55)
            : Color.black.opacity(0.03)
        let dividerColor = isDark
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.10)
            : Color.black.opacity(0.06)

        return ZStack(alignment: .topLeading) {
            canvasColor

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text("PopoverHUDView.swift")
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(isDark ? Color.white.opacity(0.65) : Color.black.opacity(0.55))
                    Spacer()
                }
                .padding(.horizontal, 12)
                .frame(height: 22)
                .background(tabBarColor)

                Rectangle()
                    .fill(dividerColor)
                    .frame(height: 0.75)

                backdropCodeLines(isDark: isDark)
                    .padding(.horizontal, 12)
                    .padding(.top, 7)
            }
        }
        .allowsHitTesting(false)
    }

    private struct PreviewCodeLine {
        let keyword: String
        let body: String
        let isPrimary: Bool
    }

    func backdropCodeLines(isDark: Bool) -> some View {
        let primaryText = SemanticTokens.textPrimarySpec.color(isDark: isDark).opacity(0.72)
        let secondaryText = SemanticTokens.textMutedSpec.color(isDark: isDark).opacity(0.84)
        let keywordColor = SemanticTokens.accentSpec.color(isDark: isDark).opacity(0.90)
        let scaleLabel = DropletDisplayPreferences.formatScalePercent(preferences.hudScale)
        let lines: [PreviewCodeLine] = [
            PreviewCodeLine(keyword: "struct ", body: "PopoverHUDView: View {", isPrimary: true),
            PreviewCodeLine(keyword: "  let ", body: "intensity = \"\(preferences.glassIntensity.shortTitle)\"", isPrimary: true),
            PreviewCodeLine(keyword: "  let ", body: "scale = \(scaleLabel)  // panel zoom", isPrimary: false),
            PreviewCodeLine(keyword: "  var ", body: "body: some View { LiquidGlassSurface() }", isPrimary: true),
            PreviewCodeLine(keyword: "  private ", body: "func updateGlassBackdrop(_ dark: Bool)", isPrimary: false),
            PreviewCodeLine(keyword: "    return ", body: "SemanticTokens.surface(for: dark)", isPrimary: true),
            PreviewCodeLine(keyword: "  }", body: "  // macOS native window composition", isPrimary: false),
            PreviewCodeLine(keyword: "}", body: "  // end of PopoverHUDView", isPrimary: false),
        ]

        return VStack(alignment: .leading, spacing: 3) {
            ForEach(lines.indices, id: \.self) { index in
                let item = lines[index]
                HStack(spacing: 0) {
                    Text(item.keyword).foregroundStyle(keywordColor)
                    Text(item.body).foregroundStyle(item.isPrimary ? primaryText : secondaryText)
                }
            }
        }
        .font(.system(size: 9.5, weight: .regular, design: .monospaced))
        .lineLimit(1)
    }

    func blurredGlassBackdropLayer(isDark: Bool) -> some View {
        let spec = SettingsGlassCardSpec.resolve(for: preferences.glassIntensity)
        let cardShape = RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
        let shadowColor = isDark ? Color.black.opacity(0.42) : Color.black.opacity(0.14)

        return stageBackdropLayer(isDark: isDark)
            .blur(radius: spec.blurRadius)
            .overlay(spec.surfaceColor(isDark: isDark))
            .mask {
                HStack {
                    Spacer()
                    cardShape
                        .frame(width: cardSize.width, height: cardSize.height)
                        .scaleEffect(normalizedPreviewScale)
                        .padding(.trailing, 14)
                }
            }
            .shadow(color: shadowColor, radius: 10, x: 0, y: 4)
            .opacity(effectiveAlpha)
            .animation(.easeInOut(duration: 0.18), value: simulateLeaveHover)
            .animation(.easeInOut(duration: 0.16), value: preferences.glassIntensity)
            .animation(.easeInOut(duration: 0.18), value: previewDarkHost)
    }

    func foregroundHudOverlayLayer(isDark: Bool) -> some View {
        let spec = SettingsGlassCardSpec.resolve(for: preferences.glassIntensity)
        let cardShape = RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)

        return HStack {
            Spacer()
            miniHudCardContent(isDark: isDark)
                .frame(width: cardSize.width, height: cardSize.height)
                .overlay(cardShape.strokeBorder(spec.borderColor(isDark: isDark), lineWidth: 0.85))
                .scaleEffect(normalizedPreviewScale)
                .opacity(effectiveAlpha)
                .animation(.easeInOut(duration: 0.18), value: simulateLeaveHover)
                .animation(.easeInOut(duration: 0.16), value: preferences.glassIntensity)
                .animation(.easeInOut(duration: 0.18), value: previewDarkHost)
                .padding(.trailing, 14)
        }
        .allowsHitTesting(false)
    }

    func miniHudCardContent(isDark: Bool) -> some View {
        let secondaryText = SemanticTokens.textSecondarySpec.color(isDark: isDark)
        let accentColor = SemanticTokens.accentSpec.color(isDark: isDark)
        let successColor = SemanticTokens.successSpec.color(isDark: isDark)
        let trackColor = isDark
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.12)
            : Color.black.opacity(0.10)

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L10n.tr("AgyPulse · 实时伴随", en: "AgyPulse · Live Companion"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(secondaryText)
                Spacer()
                Text(DropletDisplayPreferences.formatScalePercent(preferences.hudScale))
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(secondaryText)
            }

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("244")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(accentColor)
                Text(L10n.tr("tok/s · 极速流式", en: "tok/s · Streaming"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(secondaryText)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(trackColor)
                    Capsule()
                        .fill(successColor)
                        .frame(width: geo.size.width * 0.42)
                }
            }
            .frame(height: 4)

            Text(L10n.tr("最近动作：正在验证单元测试", en: "Last action: Running unit tests"))
                .font(.system(size: 9.5))
                .foregroundStyle(secondaryText)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    func hostBackdropToggleChip(isDark: Bool) -> some View {
        let chipBg = isDark
            ? SemanticTokens.bgSubtleSpec.dark.color.opacity(0.86)
            : Color.white.opacity(0.86)
        let chipFg = SemanticTokens.textPrimarySpec.color(isDark: isDark)
        let chipBorder = isDark
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.16)
            : Color.black.opacity(0.10)

        return Button {
            previewDarkHost.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isDark ? "moon.fill" : "sun.max.fill")
                    .font(.system(size: 8.5, weight: .semibold))
                Text(isDark ? L10n.tr("深底宿主", en: "Dark Host") : L10n.tr("浅底宿主", en: "Light Host"))
                    .font(.system(size: 9.5, weight: .medium))
            }
            .foregroundStyle(chipFg)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule(style: .continuous).fill(chipBg))
            .overlay(Capsule(style: .continuous).strokeBorder(chipBorder, lineWidth: 0.6))
        }
        .buttonStyle(.plain)
        .help(
            L10n.tr(
                "切换预览中的 Antigravity 宿主深浅底色（与 macOS 系统外观独立）",
                en: "Toggle preview host light/dark backdrop (independent of macOS appearance)"
            )
        )
    }

    func hoverSimulationToggleChip(isDark: Bool) -> some View {
        let opacityText = DropletDisplayPreferences.formatOpacityPercent(preferences.inactivePanelOpacity)
        let labelText = simulateLeaveHover
            ? L10n.tr("模拟鼠标离开 · \(opacityText)", en: "Simulate Leave · \(opacityText)")
            : L10n.tr("模拟鼠标悬停 · 100%（点此切换）", en: "Simulate Hover · 100% (Click to toggle)")
        let chipBg = isDark
            ? SemanticTokens.bgCardSpec.dark.color.opacity(0.88)
            : Color.white.opacity(0.84)
        let chipFg = SemanticTokens.textPrimarySpec.color(isDark: isDark).opacity(0.90)
        let chipBorder = isDark
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.16)
            : Color.black.opacity(0.10)

        return Button {
            simulateLeaveHover.toggle()
        } label: {
            Text(labelText)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(chipFg)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule(style: .continuous).fill(chipBg))
                .overlay(Capsule(style: .continuous).strokeBorder(chipBorder, lineWidth: 0.75))
        }
        .buttonStyle(.plain)
    }
}
