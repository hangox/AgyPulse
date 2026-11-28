import AgyPulseCore
import SwiftUI

/// 第 4 步：开机自启、显隐模式与 3 行无编号快速上手提示
struct OnboardingReadyStepView: View {
    let viewModel: OverlayViewModel
    let launchAtLoginManager: LaunchAtLoginManager

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("准备就绪")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.primary)

                Text("确认启动方式，立即在 Antigravity 中开启无打扰伴随。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            startupSection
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
                    Text("开机自动启动 AgyPulse")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)

                    Text(
                        launchAtLoginManager.isRunningInsideAppBundle
                            ? "随 macOS 登录后台启动，不占 Dock 栏"
                            : "需通过打包后的 AgyPulse.app 运行方可配置开机自启"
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

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("窗口显隐模式")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)

                    Text("智能跟随仅在 Antigravity 可见时现身")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Picker("", selection: overrideAlwaysShowBinding) {
                    Text("智能跟随").tag(false)
                    Text("全局常显").tag(true)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .frame(width: 156)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    var tipsSection: some View {
        OnboardingGroupedSection {
            tipRow(
                symbolName: "menubar.rectangle",
                title: "顶部菜单栏控台",
                subtitle: "点击菜单栏图标随时开关浮窗，或按 ⌘, 打开设置"
            )

            tipRow(
                symbolName: "drop.fill",
                title: "悬停或单击 3D 水滴",
                subtitle: "直接展开液态玻璃大面板，右键水滴可快速钉住或切外观"
            )

            tipRow(
                symbolName: "arrow.up.left.and.arrow.down.right",
                title: "自由拖动吸附四角",
                subtitle: "将水滴拖至窗口任意角落，拖动宿主松手后 120Hz 弹簧贴合"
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
        .padding(.vertical, 10)
    }

    var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { launchAtLoginManager.isEnabled },
            set: { launchAtLoginManager.setLaunchAtLogin(enabled: $0) }
        )
    }

    var overrideAlwaysShowBinding: Binding<Bool> {
        Binding(
            get: { viewModel.trackedWindow.isOverrideAlwaysShow },
            set: { viewModel.setOverrideAlwaysShow($0) }
        )
    }
}
