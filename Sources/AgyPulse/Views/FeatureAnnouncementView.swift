import AgyPulseCore
import SwiftUI

/// 面向升级老用户的新功能上线提示视图（域 B：随系统深浅外观，默认勾选自动激活）
struct FeatureAnnouncementView: View {
    let viewModel: OverlayViewModel
    let onOpenSettings: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
                .frame(height: 30)

            VStack(alignment: .leading, spacing: 14) {
                heroHeader
                descriptionCard
                toggleCard
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 26)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            footerBar
        }
        .frame(
            width: FeatureAnnouncementWindowController.windowSize.width,
            height: FeatureAnnouncementWindowController.windowSize.height
        )
        .background(Color(nsColor: .windowBackgroundColor))
        .id(viewModel.languageRevision)
    }
}

private extension FeatureAnnouncementView {
    var heroHeader: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                SemanticTokens.accentSpec.light.color,
                                Color.indigo,
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 46, height: 46)
            .shadow(color: Color.black.opacity(0.14), radius: 6, x: 0, y: 2)

            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.tr("新功能上线", en: "What's New"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(SemanticTokens.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule(style: .continuous).fill(SemanticTokens.accentTint))

                Text(L10n.tr("Claude 周周期自动激活", en: "Claude Weekly Cycle Auto-Activation"))
                    .font(.system(size: 17.5, weight: .bold))
                    .foregroundStyle(.primary)
            }

            Spacer(minLength: 0)
        }
    }

    var descriptionCard: some View {
        OnboardingGroupedSection {
            VStack(alignment: .leading, spacing: 8) {
                Text(
                    L10n.tr(
                        "Antigravity 的 Claude 模型如果不主动使用，不会进入 7 天周刷新周期。",
                        en: "Antigravity does not start Claude's 7-day refresh cycle until you send a message."
                    )
                )
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

                Text(
                    L10n.tr(
                        "开启后，反反重力条会在检测到周周期未激活且额度满额时，"
                            + "自动在后台通过 agy 发送一条极简探测消息（仅 \"hi\"）开启周期，"
                            + "并立刻静默清理临时对话，几乎零消耗且不打扰当前工作。",
                        en: "When enabled, AgyPulse automatically sends a minimal \"hi\" probe via agy "
                            + "whenever the cycle is inactive at full quota, then deletes the temp chat immediately."
                    )
                )
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
    }

    var toggleCard: some View {
        let hasAgyCLI = viewModel.detectedAgyCLIPath != nil
        return OnboardingGroupedSection {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2.5) {
                    Text(L10n.tr("自动激活 Claude 周周期", en: "Auto-Activate Claude Weekly Cycle"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)

                    Text(
                        hasAgyCLI
                            ? L10n.tr(
                                "默认已开启 · 随时可在「设置 → 通用」中调整或关闭",
                                en: "Enabled by default · Adjust or disable anytime in Settings → General"
                            )
                            : L10n.tr(
                                "默认已开启 · 当前未检测到 agy CLI，安装后自动生效",
                                en: "Enabled by default · Will activate automatically once agy CLI is installed"
                            )
                    )
                    .font(.system(size: 11))
                    .foregroundStyle(hasAgyCLI ? Color.secondary : SemanticTokens.warning)
                    .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                Toggle("", isOn: claudeWeeklyCycleBinding)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
    }

    var footerBar: some View {
        HStack {
            Button(L10n.tr("前往设置…", en: "Open Settings…"), action: onOpenSettings)
                .buttonStyle(.bordered)
                .controlSize(.regular)

            Spacer()

            Button(L10n.tr("我知道了", en: "Got It"), action: onConfirm)
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 24)
        .frame(height: 54)
    }

    var claudeWeeklyCycleBinding: Binding<Bool> {
        Binding(
            get: { viewModel.claudeWeeklyCyclePreferences.isEnabled },
            set: { viewModel.setClaudeWeeklyCycleEnabled($0) }
        )
    }
}
