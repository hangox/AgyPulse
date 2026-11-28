import AgyPulseCore
import SwiftUI

/// 水滴头顶静态会话切换回顾卡片视图（支持版式 A 叙事回顾与版式 C 本地问/答兜底双形态）
struct DropletRecapCardView: View {
    let payload: DropletRecapPayload
    let isDarkBackdrop: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4.5) {
            headerRow
            bodyContent
            footerRow
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private extension DropletRecapCardView {
    var primaryTextColor: Color {
        SemanticTokens.textPrimarySpec.color(isDark: isDarkBackdrop)
    }

    var secondaryTextColor: Color {
        SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop)
    }

    var mutedTextColor: Color {
        SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)
    }

    var isNarrativeMode: Bool {
        payload.narrativeText != nil
    }

    var headerRow: some View {
        HStack(spacing: 5.5) {
            badgePill
            Text(payload.title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(primaryTextColor)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(0)
            Spacer(minLength: 8)
            rightStatusView
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(2)
        }
    }

    var badgePill: some View {
        let fg: Color
        let bg: Color
        if isNarrativeMode {
            fg = SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)
            bg = SemanticTokens.accentTintSpec.color(isDark: isDarkBackdrop)
        } else if payload.isLoading {
            fg = SemanticTokens.compactingSpec.color(isDark: isDarkBackdrop)
            bg = SemanticTokens.compactingTintSpec.color(isDark: isDarkBackdrop)
        } else {
            fg = secondaryTextColor
            bg = isDarkBackdrop
                ? SemanticTokens.bgSubtleSpec.dark.color.opacity(0.86)
                : Color.black.opacity(0.065)
        }

        return Text(isNarrativeMode ? "回顾" : "切换")
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 1.5)
            .background(Capsule(style: .continuous).fill(bg))
            .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    var rightStatusView: some View {
        if payload.isLoading {
            HStack(spacing: 4) {
                RecapSyncPulseDot(color: SemanticTokens.accentSpec.color(isDark: isDarkBackdrop))
                Text("整理回顾中…")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(secondaryTextColor)
                    .lineLimit(1)
            }
        } else if !payload.rightMeta.isEmpty {
            Text(payload.rightMeta)
                .font(.system(size: 10, weight: .regular, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(mutedTextColor)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    var bodyContent: some View {
        if let narrative = payload.narrativeText, !narrative.isEmpty {
            Text(narrative)
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(primaryTextColor)
                .lineLimit(3)
                .lineSpacing(2.2)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(alignment: .leading, spacing: 3) {
                if let ask = payload.askText, !ask.isEmpty {
                    askLine(ask)
                }
                if let answer = payload.answerText, !answer.isEmpty {
                    answerLine(answer, badge: payload.answerBadge)
                }
            }
        }
    }

    func askLine(_ ask: String) -> some View {
        HStack(alignment: .center, spacing: 5.5) {
            smallRoleTag("问", fg: secondaryTextColor, bg: subtleTagBackground)
            Text(ask)
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(primaryTextColor)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    func answerLine(_ answer: String, badge: String?) -> some View {
        HStack(alignment: .center, spacing: 5.5) {
            smallRoleTag(
                "答",
                fg: SemanticTokens.compactingSpec.color(isDark: isDarkBackdrop),
                bg: SemanticTokens.compactingTintSpec.color(isDark: isDarkBackdrop)
            )
            if let badge, !badge.isEmpty {
                Text(badge)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(SemanticTokens.successSpec.color(isDark: isDarkBackdrop))
                    .padding(.horizontal, 4.5)
                    .padding(.vertical, 0.5)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(SemanticTokens.successTintSpec.color(isDark: isDarkBackdrop))
                    )
                    .fixedSize(horizontal: true, vertical: false)
            }
            Text(answer)
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(primaryTextColor)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    var subtleTagBackground: Color {
        isDarkBackdrop
            ? SemanticTokens.bgSubtleSpec.dark.color.opacity(0.90)
            : Color.black.opacity(0.065)
    }

    func smallRoleTag(_ label: String, fg: Color, bg: Color) -> some View {
        Text(label)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 4.5)
            .padding(.vertical, 0.5)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(bg))
            .fixedSize(horizontal: true, vertical: false)
    }

    var footerRow: some View {
        let prefix = payload.footerPrefix.isEmpty ? "" : "\(payload.footerPrefix) · "
        return HStack(spacing: 0) {
            Text(prefix)
                .font(.system(size: 10, weight: .regular, design: .monospaced))
                .foregroundStyle(mutedTextColor)
            Text(payload.contextText)
                .font(.system(size: 10, weight: contextWeight, design: .monospaced))
                .foregroundStyle(contextColor)
        }
        .monospacedDigit()
        .lineLimit(1)
        .truncationMode(.tail)
    }

    var contextWeight: Font.Weight {
        switch payload.contextSeverity {
        case .normal:
            return .regular
        case .elevated, .critical:
            return .semibold
        }
    }

    var contextColor: Color {
        switch payload.contextSeverity {
        case .normal:
            return mutedTextColor
        case .elevated:
            return SemanticTokens.warningSpec.color(isDark: isDarkBackdrop)
        case .critical:
            return SemanticTokens.dangerSpec.color(isDark: isDarkBackdrop)
        }
    }
}

private struct RecapSyncPulseDot: View {
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDimmed = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 5.5, height: 5.5)
            .opacity(reduceMotion ? 0.85 : (isDimmed ? 0.35 : 1.0))
            .scaleEffect(reduceMotion ? 1.0 : (isDimmed ? 0.72 : 1.0))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) {
                    isDimmed = true
                }
            }
    }
}
