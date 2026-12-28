import AgyPulseCore
import AppKit
import SwiftUI

/// 第 2 步：系统权限引导（原生 Grouped 行 + 联动已有 AccessibilityGuideWindowController 拖拽伴随卡）
struct OnboardingPermissionsStepView: View {
    let isResumedFromRelaunch: Bool

    @State private var permissionManager = AccessibilityPermissionManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.tr("开启辅助功能", en: "Enable Accessibility"))
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.primary)

                Text(
                    isResumedFromRelaunch
                        ? L10n.tr(
                            "已恢复上次的引导进度，确认状态后点击「继续」即可。",
                            en: "Returned here after relaunch. Verify status and click Continue."
                        )
                        : L10n.tr(
                            "开启后可精准跟随窗口并显示输入框状态条。也可以跳过，稍后再开启。",
                            en: "Enable precise window tracking and the composer status bar, or skip this step for now."
                        )
                )
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            OnboardingGroupedSection {
                OnboardingPermissionRowView(
                    spec: OnboardingPermissionRowSpec(
                        symbolName: "accessibility",
                        badgeBackground: SemanticTokens.accent,
                        title: L10n.tr("窗口跟随与输入条", en: "Window Follow & Status Bar"),
                        tagText: L10n.tr("推荐", en: "Recommended"),
                        tagColor: SemanticTokens.accent,
                        description: accessibilityDescription,
                        isGranted: permissionManager.isAccessibilityTrusted
                    )
                ) {
                    AppCoordinator.shared.openAccessibilityGuide()
                }
            }

            Text(
                L10n.tr(
                    "点击「授权…」将打开系统设置，并在侧边自动贴靠可拖拽图标伴随卡，授权后即时自动刷新状态。",
                    en: "Clicking \"Grant…\" opens System Settings with a draggable icon card alongside. Status updates live."
                )
            )
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 4)
        }
        .padding(.horizontal, 28)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .onAppear {
            permissionManager.beginMonitoring()
        }
        .onDisappear {
            permissionManager.endMonitoring()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            permissionManager.refreshTrustStatus()
        }
    }

    private var accessibilityDescription: String {
        let pane = AccessibilityGrantEvaluator.systemPrivacyPaneTitle()
        return L10n.tr(
            "\(pane) · 60fps 贴边跟随、0.1s 切会话同步与输入框顶部状态条。未开启时输入框状态条将无法显示，窗口跟随降级为 250ms 轮询。",
            en: "\(pane) · 60fps edge tracking, 0.1s session sync, and composer status bar. "
                + "Without it, the status bar stays hidden and tracking falls back to 250ms polling."
        )
    }
}

private struct OnboardingPermissionRowSpec {
    let symbolName: String
    let badgeBackground: Color
    let title: String
    let tagText: String
    let tagColor: Color
    let description: String
    let isGranted: Bool
}

private struct OnboardingPermissionRowView: View {
    let spec: OnboardingPermissionRowSpec
    let onGrant: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(spec.badgeBackground)
                Image(systemName: spec.symbolName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(spec.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(spec.tagText)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(spec.tagColor)
                }

                Text(spec.description)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            if spec.isGranted {
                HStack(spacing: 5) {
                    Circle()
                        .fill(SemanticTokens.success)
                        .frame(width: 7, height: 7)
                    Text(L10n.tr("已开启", en: "Granted"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(SemanticTokens.success)
                }
                .fixedSize()
            } else {
                Button(L10n.tr("授权…", en: "Grant…"), action: onGrant)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
    }
}
