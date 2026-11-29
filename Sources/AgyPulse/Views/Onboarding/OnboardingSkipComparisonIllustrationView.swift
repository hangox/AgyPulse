import AgyPulseCore
import SwiftUI

/// 「开启权限（推荐）」vs「跳过后效果」左右双态矢量对比示意卡片
struct OnboardingSkipComparisonIllustrationView: View {
    let isAccessibilityMissing: Bool
    let isScreenCaptureMissing: Bool

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 10) {
            ComparisonScenarioCard(
                isRecommended: true,
                isAccessibilityMissing: false,
                isScreenCaptureMissing: false,
                isDarkSystem: colorScheme == .dark
            )
            ComparisonScenarioCard(
                isRecommended: false,
                isAccessibilityMissing: isAccessibilityMissing,
                isScreenCaptureMissing: isScreenCaptureMissing,
                isDarkSystem: colorScheme == .dark
            )
        }
        .accessibilityElement(children: .contain)
    }
}

private struct ComparisonScenarioCard: View {
    let isRecommended: Bool
    let isAccessibilityMissing: Bool
    let isScreenCaptureMissing: Bool
    let isDarkSystem: Bool

    private var accentTint: Color {
        isRecommended ? SemanticTokens.success : SemanticTokens.warning
    }

    private var titleText: String {
        isRecommended
            ? L10n.tr("开启权限（推荐）", en: "With Permissions (Best)")
            : L10n.tr("跳过后效果", en: "If Skipped")
    }

    private var stageBackground: Color {
        isDarkSystem
            ? Color(red: 0.082, green: 0.094, blue: 0.122)
            : Color(red: 0.945, green: 0.957, blue: 0.976)
    }

    private var stageBorder: Color {
        if isRecommended {
            return SemanticTokens.success.opacity(isDarkSystem ? 0.28 : 0.24)
        }
        return SemanticTokens.warning.opacity(isDarkSystem ? 0.30 : 0.26)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            scenarioHeader
            miniHostWindowStage
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(stageBorder, lineWidth: 0.8)
        )
    }

    private var scenarioHeader: some View {
        HStack(spacing: 5) {
            Image(systemName: isRecommended ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(accentTint)
            Text(titleText)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
        }
    }

    private var miniHostWindowStage: some View {
        VStack(alignment: .leading, spacing: 6) {
            topStageRow
            Spacer(minLength: 2)
            composerFocusArea
        }
        .padding(8)
        .frame(height: 112)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(stageBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(isDarkSystem ? 0.10 : 0.07), lineWidth: 0.75)
        )
    }

    private var topStageRow: some View {
        HStack(alignment: .top, spacing: 6) {
            VStack(alignment: .leading, spacing: 4.5) {
                HStack(spacing: 3.5) {
                    Circle().fill(Color.primary.opacity(0.18)).frame(width: 4.5, height: 4.5)
                    Circle().fill(Color.primary.opacity(0.14)).frame(width: 4.5, height: 4.5)
                    Circle().fill(Color.primary.opacity(0.10)).frame(width: 4.5, height: 4.5)
                }
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.primary.opacity(isDarkSystem ? 0.14 : 0.10))
                    .frame(width: 82, height: 3.5)
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.primary.opacity(isDarkSystem ? 0.10 : 0.07))
                    .frame(width: 58, height: 3.5)
            }

            Spacer(minLength: 4)
            dropletCornerCluster
        }
    }

    private var dropletCornerCluster: some View {
        HStack(spacing: 4) {
            if isRecommended {
                badgePill(text: L10n.tr("状态条可用", en: "Bar Active"), tint: SemanticTokens.success)
            } else if !isAccessibilityMissing && isScreenCaptureMissing {
                badgePill(text: L10n.tr("不自动反色", en: "No Auto Tint"), tint: SemanticTokens.warning)
            } else {
                badgePill(text: L10n.tr("仅水滴可用", en: "Droplet Only"), tint: SemanticTokens.success)
            }

            miniDropletOrb
        }
    }

    private var miniDropletOrb: some View {
        let orbBlue = SemanticTokens.accentSpec.color(isDark: isDarkSystem)
        let ringColor = (!isRecommended && isScreenCaptureMissing)
            ? SemanticTokens.warning
            : SemanticTokens.success

        return ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            orbBlue.opacity(isDarkSystem ? 0.50 : 0.34),
                            SemanticTokens.deepOceanGlassTint.color.opacity(isDarkSystem ? 0.62 : 0.24),
                        ],
                        center: .topLeading,
                        startRadius: 1,
                        endRadius: 12
                    )
                )
            Circle()
                .strokeBorder(ringColor.opacity(0.88), lineWidth: 1.4)
            Text("190")
                .font(.system(size: 6.5, weight: .bold, design: .monospaced))
                .foregroundStyle(isDarkSystem ? SemanticTokens.textPrimarySpec.dark.color : orbBlue)
        }
        .frame(width: 21, height: 21)
    }

    private var composerFocusArea: some View {
        VStack(alignment: .leading, spacing: 3.5) {
            if isAccessibilityMissing {
                missingStatusBarSlot
            } else {
                activeStatusBarPreview
            }

            HStack(spacing: 4) {
                Text("Ask anything...")
                    .font(.system(size: 8))
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(isDarkSystem ? Color.white.opacity(0.05) : Color.white.opacity(0.85))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color.primary.opacity(isDarkSystem ? 0.14 : 0.10), lineWidth: 0.7)
            )
        }
    }

    private var activeStatusBarPreview: some View {
        let barFill = isDarkSystem
            ? SemanticTokens.bgCardSpec.dark.color.opacity(0.92)
            : Color.white.opacity(0.96)
        let lineHighlight = SemanticTokens.accentSpec.color(isDark: isDarkSystem)

        return VStack(spacing: 0) {
            HStack(spacing: 4) {
                Circle()
                    .fill(SemanticTokens.success)
                    .frame(width: 5, height: 5)
                Text(L10n.tr("21% · 剩余 91%", en: "21% · 91% left"))
                    .font(.system(size: 7.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text("190 t/s")
                    .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(lineHighlight)
                    .lineLimit(1)
            }
            .padding(.horizontal, 6)
            .frame(height: 18)

            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [.clear, lineHighlight.opacity(0.75), SemanticTokens.success.opacity(0.65), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(height: 1.5)
        }
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(barFill)
        )
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(lineHighlight.opacity(0.45), lineWidth: 0.8)
        )
    }

    private var missingStatusBarSlot: some View {
        HStack(spacing: 4) {
            Image(systemName: "eye.slash")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(SemanticTokens.danger)
            Text(L10n.tr("状态条不会显示", en: "Status bar hidden"))
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(SemanticTokens.danger)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .frame(height: 19)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(SemanticTokens.dangerTint.opacity(0.75))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(
                    SemanticTokens.danger.opacity(0.72),
                    style: StrokeStyle(lineWidth: 0.9, dash: [4, 3])
                )
        )
    }

    private func badgePill(text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 7.5, weight: .medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(Capsule(style: .continuous).fill(tint.opacity(0.14)))
    }
}
