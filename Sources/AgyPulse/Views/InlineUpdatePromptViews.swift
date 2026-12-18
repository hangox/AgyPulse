import AgyPulseCore
import SwiftUI

/// 输入框状态条收起态最右侧的紧凑更新微标（`↑ 新` / `↑ New`，受宽度与水熔断自动避让控制）
struct ComposerStatusBarUpdateBadgeView: View {
    let prompt: AppUpdateInlinePromptSnapshot
    let isDarkBackdrop: Bool

    var body: some View {
        let accent = SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)
        let fillOpacity: Double = isDarkBackdrop ? 0.22 : 0.14

        HStack(spacing: 2) {
            Image(systemName: "arrow.up")
                .font(.system(size: 8.5, weight: .bold))
            Text(prompt.compactBadgeText)
                .font(.system(size: 9.5, weight: .semibold))
        }
        .foregroundStyle(accent)
        .padding(.horizontal, 5)
        .frame(height: 16)
        .background(
            Capsule(style: .continuous)
                .fill(accent.opacity(fillOpacity))
        )
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// 状态条展开抽屉底栏上方的 31.5pt 极薄内嵌更新条（零盒中盒，直接铺在抽屉玻璃壳体内）
struct ComposerStatusBarDrawerUpdateRow: View {
    let prompt: AppUpdateInlinePromptSnapshot
    let isDarkBackdrop: Bool
    let onInstall: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        InlineUpdatePromptRowContent(
            prompt: prompt,
            isDarkBackdrop: isDarkBackdrop,
            onInstall: onInstall,
            onDismiss: onDismiss
        )
        .padding(.horizontal, 14)
        .frame(height: ComposerStatusBarDrawerLayoutPlanner.updateBannerHeight - 0.5)
    }
}

/// 详情大面板（PopoverHUD）Hero 指标卡下方的轻薄单行更新提示横幅
struct HUDUpdatePromptBannerView: View {
    let prompt: AppUpdateInlinePromptSnapshot
    let isDarkBackdrop: Bool
    let onInstall: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        InlineUpdatePromptRowContent(
            prompt: prompt,
            isDarkBackdrop: isDarkBackdrop,
            onInstall: onInstall,
            onDismiss: onDismiss
        )
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .liquidGlassWell(cornerRadius: 12, isDarkBackdrop: isDarkBackdrop)
    }
}

/// 抽屉更新行与大面板更新横幅共享的横向内容行
private struct InlineUpdatePromptRowContent: View {
    let prompt: AppUpdateInlinePromptSnapshot
    let isDarkBackdrop: Bool
    let onInstall: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        let accent = SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)
        let primaryText = SemanticTokens.textPrimarySpec.color(isDark: isDarkBackdrop)
        let secondaryText = SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop)
        let pillFill = accent.opacity(isDarkBackdrop ? 0.22 : 0.14)

        HStack(spacing: 8) {
            Image(systemName: "arrow.up.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(accent)

            Text(prompt.headlineText)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(primaryText)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 6)

            Button(action: onInstall) {
                Text(prompt.actionTitle)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule(style: .continuous)
                            .fill(pillFill)
                    )
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: true, vertical: false)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(secondaryText)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.tr("本版本不再提示", en: "Hide for this version"))
            .help(L10n.tr("本版本不再提示", en: "Hide for this version"))
        }
    }
}
