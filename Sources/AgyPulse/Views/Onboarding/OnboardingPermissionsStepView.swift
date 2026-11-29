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
                Text(L10n.tr("开启系统权限", en: "Enable System Permissions"))
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.primary)

                Text(
                    isResumedFromRelaunch
                        ? L10n.tr(
                            "已从系统权限重启后自动回到本步，确认状态后点击「继续」即可。",
                            en: "Returned here after relaunch. Verify status and click Continue."
                        )
                        : L10n.tr(
                            "按需开启以解锁完整伴随精度；未授权也可直接跳过并安全降级使用。",
                            en: "Grant for full precision, or skip and continue with safe fallback."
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
                        isGranted: permissionManager.isAccessibilityTrusted,
                        isProminentButton: true
                    )
                ) {
                    AppCoordinator.shared.openPermissionGuide(for: .accessibility)
                }

                OnboardingPermissionRowView(
                    spec: OnboardingPermissionRowSpec(
                        symbolName: "rectangle.dashed.badge.record",
                        badgeBackground: Color(red: 0.03, green: 0.57, blue: 0.70),
                        title: L10n.tr("水滴背景自动反色", en: "Auto Adaptive Droplet Contrast"),
                        tagText: L10n.tr("可选", en: "Optional"),
                        tagColor: .secondary,
                        description: screenCaptureDescription,
                        isGranted: permissionManager.isScreenCaptureTrusted,
                        isProminentButton: false
                    )
                ) {
                    AppCoordinator.shared.openPermissionGuide(for: .screenCapture)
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
            permissionManager.refreshAllStatuses()
        }
        .onDisappear {
            permissionManager.endMonitoring()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            permissionManager.refreshAllStatuses()
        }
    }

    private var accessibilityDescription: String {
        let pane = AccessibilityGrantEvaluator.systemPrivacyPaneTitle(for: .accessibility)
        return L10n.tr(
            "\(pane) · 60fps 贴边跟随、0.1s 切会话同步与输入框顶部状态条。未开启时输入框状态条将无法显示，窗口跟随降级为 250ms 轮询。",
            en: "\(pane) · 60fps edge tracking, 0.1s session sync, and composer status bar. "
                + "Without it, the status bar stays hidden and tracking falls back to 250ms polling."
        )
    }

    private var screenCaptureDescription: String {
        let pane = AccessibilityGrantEvaluator.systemPrivacyPaneTitle(for: .screenCapture)
        return L10n.tr(
            "\(pane) · 仅采样水滴下方局部亮度以自动反色，不录屏不存图；若提示重启，重开自动续接。",
            en: "\(pane) · Samples only local brightness beneath the droplet—no recording or saving. Relaunch resumes here."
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
    let isProminentButton: Bool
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
            } else if spec.isProminentButton {
                Button(L10n.tr("授权…", en: "Grant…"), action: onGrant)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
            } else {
                Button(L10n.tr("授权…", en: "Grant…"), action: onGrant)
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
    }
}
