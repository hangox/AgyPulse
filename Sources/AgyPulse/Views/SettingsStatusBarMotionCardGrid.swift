import AgyPulseCore
import SwiftUI

/// 状态条底缘流光 4 卡横向铺开图文选择器（开启流光开关后展开，替代关闭卡片混排）
struct SettingsStatusBarMotionCardGrid: View {
    let selectedStyle: ComposerStatusBarMotionStyle
    let isDarkHost: Bool
    let onSelect: (ComposerStatusBarMotionStyle) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(ComposerStatusBarMotionStyle.enabledCases) { style in
                motionCard(for: style)
            }
        }
        .padding(.vertical, 4)
    }

    private func motionCard(for style: ComposerStatusBarMotionStyle) -> some View {
        let isSelected = selectedStyle == style
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let accent = SemanticTokens.accent
        let strokeColor = isSelected ? accent : Color.primary.opacity(0.08)
        let fillColor = isSelected ? SemanticTokens.accentTint : Color.primary.opacity(0.03)

        return Button {
            onSelect(style)
        } label: {
            VStack(spacing: 6) {
                motionThumbnail(for: style)
                Text(shortTitle(for: style))
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? accent : .primary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(6)
            .background(shape.fill(fillColor))
            .overlay(shape.strokeBorder(strokeColor, lineWidth: isSelected ? 1.5 : 0.75))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
    }

    private func motionThumbnail(for style: ComposerStatusBarMotionStyle) -> some View {
        let outerShape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        let bg = isDarkHost ? Color(red: 0.082, green: 0.094, blue: 0.122) : Color(red: 0.949, green: 0.961, blue: 0.980)
        let border = isDarkHost ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.14) : Color.black.opacity(0.08)
        let barBg = isDarkHost ? Color(red: 0.125, green: 0.149, blue: 0.200).opacity(0.86) : Color.white.opacity(0.88)
        let barStroke = isDarkHost ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.22) : Color.black.opacity(0.10)
        let glowColor = SemanticTokens.successSpec.color(isDark: isDarkHost)

        return ZStack {
            bg
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(barBg)
                motionGlowLayers(for: style, glowColor: glowColor)
            }
            .frame(height: 18)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(barStroke, lineWidth: 0.6))
            .padding(.horizontal, 8)
        }
        .frame(height: 44)
        .clipShape(outerShape)
        .overlay(outerShape.strokeBorder(border, lineWidth: 0.6))
    }

    @ViewBuilder
    private func motionGlowLayers(for style: ComposerStatusBarMotionStyle, glowColor: Color) -> some View {
        if style == .softDiffusion || style == .diffusionReflect {
            Ellipse()
                .fill(RadialGradient(
                    colors: [glowColor.opacity(isDarkHost ? 0.42 : 0.34), glowColor.opacity(0)],
                    center: .center, startRadius: 1, endRadius: 22
                ))
                .frame(width: 44, height: 18)
                .offset(y: 7)
        } else if style == .subtleDiffusion {
            Ellipse()
                .fill(RadialGradient(
                    colors: [glowColor.opacity(isDarkHost ? 0.24 : 0.20), glowColor.opacity(0)],
                    center: .center, startRadius: 1, endRadius: 14
                ))
                .frame(width: 30, height: 10)
                .offset(y: 7)
        }
        if style == .diffusionReflect {
            Capsule()
                .fill(LinearGradient(
                    colors: [glowColor.opacity(0), glowColor.opacity(0.45), glowColor.opacity(0)],
                    startPoint: .leading, endPoint: .trailing
                ))
                .frame(width: 30, height: 1)
                .offset(y: -8)
        }
        Capsule()
            .fill(LinearGradient(
                colors: [glowColor.opacity(0), glowColor.opacity(0.95), glowColor.opacity(0)],
                startPoint: .leading, endPoint: .trailing
            ))
            .frame(width: 34, height: 1.8)
            .offset(y: 8)
    }

    private func shortTitle(for style: ComposerStatusBarMotionStyle) -> String {
        switch style {
        case .plainLine:
            return L10n.tr("纯底线", en: "Hairline")
        case .softDiffusion:
            return L10n.tr("柔光扩散", en: "Soft Glow")
        case .diffusionReflect:
            return L10n.tr("扩散+反射", en: "Glow+Refl")
        case .subtleDiffusion:
            return L10n.tr("极简微光", en: "Subtle")
        case .off:
            return L10n.tr("关闭", en: "Off")
        }
    }
}
