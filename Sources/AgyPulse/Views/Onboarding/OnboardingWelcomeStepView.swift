import AgyPulseCore
import AppKit
import SwiftUI

/// 第 1 步：欢迎与本地只读环境自检（居中 App Icon + 原生分组自检列表）
struct OnboardingWelcomeStepView: View {
    let viewModel: OverlayViewModel
    @State private var permissionManager = AccessibilityPermissionManager.shared

    var body: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 4)

            heroHeader

            OnboardingGroupedSection {
                WelcomeCheckRowView(
                    symbolName: "externaldrive.fill",
                    title: L10n.tr("Antigravity 会话目录", en: "Antigravity Session Folder"),
                    subtitle: L10n.tr(
                        "只读接入 ~/.gemini/antigravity（免授权）",
                        en: "Read-only access to ~/.gemini/antigravity (no permission needed)"
                    ),
                    statusText: viewModel.hasAntigravityDataDirectory
                        ? L10n.tr("已检测到", en: "Detected")
                        : L10n.tr("未发现目录", en: "Not Found"),
                    tintColor: viewModel.hasAntigravityDataDirectory ? SemanticTokens.success : SemanticTokens.warning
                )

                let hasAgyCLI = viewModel.detectedAgyCLIPath != nil
                WelcomeCheckRowView(
                    symbolName: "terminal.fill",
                    title: "Antigravity CLI (agy)",
                    subtitle: hasAgyCLI
                        ? L10n.tr(
                            "用于切会话智能回顾与 Claude 周周期自动激活",
                            en: "Powers smart session recap & Claude weekly cycle activation"
                        )
                        : L10n.tr(
                            "未找到 agy，切会话回顾将自动使用纯本地摘要",
                            en: "agy not found; session recap will use local summary"
                        ),
                    statusText: hasAgyCLI ? L10n.tr("已就绪", en: "Ready") : L10n.tr("本地降级", en: "Local Only"),
                    tintColor: hasAgyCLI ? SemanticTokens.success : SemanticTokens.warning
                )

                let missingCount = missingPermissionCount
                WelcomeCheckRowView(
                    symbolName: "checkmark.shield.fill",
                    title: L10n.tr("系统隐私权限", en: "System Privacy Permissions"),
                    subtitle: L10n.tr("窗口精准跟随与水滴背景自动反色", en: "Precise window tracking & adaptive droplet contrast"),
                    statusText: missingCount == 0
                        ? L10n.tr("全部就绪", en: "All Ready")
                        : L10n.tr("待开启 \(missingCount) 项", en: "\(missingCount) Needed"),
                    tintColor: missingCount == 0 ? SemanticTokens.success : SemanticTokens.warning
                )
            }

            Text(
                L10n.tr(
                    "所有会话读取与渲染均在本地完成，不上传任何数据。",
                    en: "All reading and rendering run locally. Nothing is ever uploaded."
                )
            )
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)

            Spacer(minLength: 4)
        }
        .padding(.horizontal, 32)
        .onAppear {
            permissionManager.refreshAllStatuses()
        }
    }
}

private extension OnboardingWelcomeStepView {
    var missingPermissionCount: Int {
        (permissionManager.isAccessibilityTrusted ? 0 : 1)
            + (permissionManager.isScreenCaptureTrusted ? 0 : 1)
    }

    var heroHeader: some View {
        VStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                .shadow(color: Color.black.opacity(0.14), radius: 8, x: 0, y: 3)

            Text(L10n.tr("欢迎使用反反重力条", en: "Welcome to AgyPulse"))
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.primary)

            Text(L10n.tr("Antigravity 2.0 原生液态玻璃伴随仪", en: "Native Liquid Glass Companion for Antigravity 2.0"))
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
        }
    }
}

private struct WelcomeCheckRowView: View {
    let symbolName: String
    let title: String
    let subtitle: String
    let statusText: String
    let tintColor: Color

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(tintColor.opacity(0.14))
                Image(systemName: symbolName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tintColor)
            }
            .frame(width: 26, height: 26)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            HStack(spacing: 5) {
                Circle()
                    .fill(tintColor)
                    .frame(width: 6, height: 6)
                Text(statusText)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(tintColor)
            }
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}
