import AgyPulseCore
import SwiftUI

/// 液态玻璃质感 4 卡横向可视化选择器（与上方实时舞台的浅/深宿主背景联动）
struct SettingsGlassIntensityCardGrid: View {
    let selectedIntensity: LiquidGlassIntensity
    let isDarkHost: Bool
    let onSelect: (LiquidGlassIntensity) -> Void

    var body: some View {
        HStack(spacing: 10) {
            ForEach(LiquidGlassIntensity.allCases, id: \.self) { intensity in
                glassCard(for: intensity)
            }
        }
        .padding(.vertical, 4)
    }

    private func glassCard(for intensity: LiquidGlassIntensity) -> some View {
        let isSelected = selectedIntensity == intensity
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let accent = SemanticTokens.accent
        let strokeColor = isSelected ? accent : Color.primary.opacity(0.08)
        let fillColor = isSelected ? SemanticTokens.accentTint : Color.primary.opacity(0.03)

        return Button {
            onSelect(intensity)
        } label: {
            VStack(spacing: 6) {
                glassThumbnail(for: intensity)
                Text(intensity.shortTitle)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? accent : .primary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(7)
            .background(shape.fill(fillColor))
            .overlay(shape.strokeBorder(strokeColor, lineWidth: isSelected ? 1.5 : 0.75))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
    }

    private func glassThumbnail(for intensity: LiquidGlassIntensity) -> some View {
        let spec = SettingsGlassCardSpec.resolve(for: intensity)
        let outerShape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        let paneShape = RoundedRectangle(cornerRadius: 5.5, style: .continuous)
        let outerBorder = isDarkHost
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.12)
            : Color.black.opacity(0.08)
        let aaColor = SemanticTokens.textPrimarySpec.color(isDark: isDarkHost)

        return ZStack {
            thumbnailBackdropContent(isDark: isDarkHost)

            thumbnailBackdropContent(isDark: isDarkHost)
                .blur(radius: spec.blurRadius)
                .overlay(spec.surfaceColor(isDark: isDarkHost))
                .mask {
                    paneShape.padding(.horizontal, 9).padding(.vertical, 7)
                }

            paneShape
                .strokeBorder(spec.borderColor(isDark: isDarkHost), lineWidth: 0.75)
                .shadow(color: Color.black.opacity(isDarkHost ? 0.34 : 0.08), radius: 2.5, x: 0, y: 1)
                .padding(.horizontal, 9)
                .padding(.vertical, 7)

            Text("Aa")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(aaColor)
        }
        .frame(height: 48)
        .clipShape(outerShape)
        .overlay(outerShape.strokeBorder(outerBorder, lineWidth: 0.6))
    }

    private func thumbnailBackdropContent(isDark: Bool) -> some View {
        let baseColor = isDark
            ? Color(red: 0.078, green: 0.086, blue: 0.106) // #14161B 深色编辑器背景
            : Color(red: 0.945, green: 0.953, blue: 0.965)
        let textPrimary = SemanticTokens.textPrimarySpec.color(isDark: isDark).opacity(0.76)
        let textSecondary = SemanticTokens.textMutedSpec.color(isDark: isDark).opacity(0.88)
        let keywordColor = SemanticTokens.accentSpec.color(isDark: isDark).opacity(0.90)
        let barColor = isDark
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.20)
            : Color.black.opacity(0.16)

        return ZStack(alignment: .topLeading) {
            baseColor
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 0) {
                    Text("let ").foregroundStyle(keywordColor)
                    Text("pulse = 244").foregroundStyle(textPrimary)
                }
                Text("ctx: 42% · steady").foregroundStyle(textSecondary)
                Text("panel.alpha = 1.0").foregroundStyle(textPrimary)
                HStack(spacing: 4) {
                    Capsule().fill(keywordColor.opacity(0.70)).frame(width: 22, height: 3)
                    Capsule().fill(barColor).frame(width: 44, height: 3)
                }
                .padding(.top, 1)
            }
            .font(.system(size: 7.5, weight: .medium, design: .monospaced))
            .lineLimit(1)
            .padding(.horizontal, 5)
            .padding(.vertical, 5)
        }
    }
}
