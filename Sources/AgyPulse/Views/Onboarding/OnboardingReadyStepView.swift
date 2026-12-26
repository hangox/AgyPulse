import AgyPulseCore
import SwiftUI

/// 第 4 步：开机自启与 3 行无编号快速上手提示
struct OnboardingReadyStepView: View {
    let viewModel: OverlayViewModel
    let launchAtLoginManager: LaunchAtLoginManager

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.tr("准备就绪", en: "All Set"))
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.primary)

                Text(
                    L10n.tr(
                        "确认启动方式，立即在 Antigravity 中开启无打扰伴随。",
                        en: "Confirm launch options and start distraction-free monitoring in Antigravity."
                    )
                )
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            startupSection
            claudeWeeklyCycleSection
            tipsSection

            Spacer(minLength: 4)
        }
        .padding(.horizontal, 28)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .onAppear {
            launchAtLoginManager.refreshStatus()
        }
    }
}

private extension OnboardingReadyStepView {
    var startupSection: some View {
        OnboardingGroupedSection {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("开机自动启动反反重力条", en: "Launch AgyPulse at Login"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)

                    Text(
                        launchAtLoginManager.isRunningInsideAppBundle
                            ? L10n.tr(
                                "随 macOS 登录后台启动，不占 Dock 栏",
                                en: "Starts in background at login without a Dock icon"
                            )
                            : L10n.tr(
                                "需通过打包后的 AgyPulse.app 运行方可配置开机自启",
                                en: "Run the packaged AgyPulse.app bundle to configure login launch"
                            )
                    )
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Toggle("", isOn: launchAtLoginBinding)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(!launchAtLoginManager.isRunningInsideAppBundle)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    var claudeWeeklyCycleSection: some View {
        let hasAgyCLI = viewModel.detectedAgyCLIPath != nil
        return OnboardingGroupedSection {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(L10n.tr("自动激活 Claude 周周期", en: "Auto-Activate Claude Weekly Cycle"))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.primary)
                        Text(L10n.tr("默认开启", en: "Recommended"))
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(SemanticTokens.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule(style: .continuous).fill(SemanticTokens.accentTint))
                    }

                    Text(
                        L10n.tr(
                            "Antigravity 的 Claude 模型不用时不会开启 7 天周周期。"
                                + "勾选后在未激活时自动通过 agy 发一条极简探测并清理临时会话。",
                            en: "Antigravity won't start Claude's 7-day cycle until used. "
                                + "When enabled, AgyPulse sends a minimal agy probe and cleans up the temp chat."
                        )
                    )
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                    if !hasAgyCLI {
                        Text(L10n.tr("当前未检测到 agy CLI，安装后将自动生效", en: "agy CLI not detected; activates once installed"))
                            .font(.system(size: 10.5))
                            .foregroundStyle(SemanticTokens.warning)
                    }
                }

                Spacer(minLength: 8)

                Toggle("", isOn: claudeWeeklyCycleBinding)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .padding(.top, 2)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    var tipsSection: some View {
        OnboardingGroupedSection {
            tipRow(
                symbolName: "menubar.rectangle",
                title: L10n.tr("顶部菜单栏控台", en: "Menu Bar Console"),
                subtitle: L10n.tr(
                    "点击菜单栏图标随时开关浮窗，或按 ⌘, 打开设置",
                    en: "Click the menu bar icon to toggle overlay, or press ⌘, for Settings"
                )
            )

            tipRow(
                symbolName: "drop.fill",
                title: L10n.tr("悬停或单击 3D 水滴", en: "Hover or Click 3D Droplet"),
                subtitle: L10n.tr(
                    "直接展开液态玻璃大面板，右键水滴可快速钉住或切外观",
                    en: "Expand the Liquid Glass panel, or right-click to pin or switch theme"
                )
            )

            tipRow(
                symbolName: "arrow.up.left.and.arrow.down.right",
                title: L10n.tr("自由拖动吸附四角", en: "Snap to Any Corner"),
                subtitle: L10n.tr(
                    "将水滴拖至窗口任意角落，拖动宿主松手后 120Hz 弹簧贴合",
                    en: "Drag droplet to any corner; snaps at 120Hz spring when host moves"
                )
            )
        }
    }

    func tipRow(symbolName: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(SemanticTokens.accentTint)
                Image(systemName: symbolName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(SemanticTokens.accent)
            }
            .frame(width: 26, height: 26)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { launchAtLoginManager.isEnabled },
            set: { launchAtLoginManager.setLaunchAtLogin(enabled: $0) }
        )
    }

    var claudeWeeklyCycleBinding: Binding<Bool> {
        Binding(
            get: { viewModel.claudeWeeklyCyclePreferences.isEnabled },
            set: { viewModel.setClaudeWeeklyCycleEnabled($0) }
        )
    }
}
