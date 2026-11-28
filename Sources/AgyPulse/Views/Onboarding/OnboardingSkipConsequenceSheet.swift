import AgyPulseCore
import SwiftUI

/// 跳过权限引导或未授辅助功能直接继续时的后果确认弹窗（含双态对比图与分项影响清单）
struct OnboardingSkipConsequenceSheet: View {
    let plan: OnboardingSkipWarningPlan
    let onPrimaryAction: () -> Void
    let onSecondaryAction: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection

            OnboardingSkipComparisonIllustrationView(
                isAccessibilityMissing: plan.isAccessibilityMissing,
                isScreenCaptureMissing: plan.isScreenCaptureMissing
            )

            OnboardingGroupedSection {
                ForEach(Array(plan.items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 {
                        Divider()
                            .padding(.leading, 46)
                    }
                    consequenceRow(item)
                }
            }

            Divider()
                .padding(.top, 2)

            footerButtons
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 16)
        .frame(width: 476)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private extension OnboardingSkipConsequenceSheet {
    var headerSection: some View {
        HStack(alignment: .top, spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(SemanticTokens.warningTint)
                Image(systemName: "exclamationmark.shield.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(SemanticTokens.warning)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 3) {
                Text(plan.title)
                    .font(.system(size: 15.5, weight: .bold))
                    .foregroundStyle(.primary)

                Text(plan.subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    func consequenceRow(_ item: OnboardingSkipConsequenceItem) -> some View {
        let tint = impactTint(for: item.impactLevel)

        return HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(tint.opacity(0.14))
                Image(systemName: item.symbolName)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(item.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(item.detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Text(item.badgeText)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(tint)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(
                    Capsule(style: .continuous)
                        .fill(tint.opacity(0.14))
                )
                .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    var footerButtons: some View {
        HStack {
            Button(plan.secondaryActionTitle, action: onSecondaryAction)
                .buttonStyle(.bordered)
                .controlSize(.regular)

            Spacer()

            Button(plan.primaryActionTitle, action: onPrimaryAction)
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .keyboardShortcut(.defaultAction)
        }
    }

    func impactTint(for level: OnboardingFeatureImpactLevel) -> Color {
        switch level {
        case .blocked:
            return SemanticTokens.danger
        case .degraded:
            return SemanticTokens.warning
        case .available:
            return SemanticTokens.success
        }
    }
}
