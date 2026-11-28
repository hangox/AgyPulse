import AgyPulseCore
import AppKit
import SwiftUI

/// 共用的系统权限/登录项状态胶囊徽标
struct SettingsStatusBadgeView: View {
    let title: String
    let isGranted: Bool

    var body: some View {
        let tintColor: Color = isGranted ? .green : .orange

        HStack(spacing: 5) {
            Circle()
                .fill(tintColor)
                .frame(width: 6, height: 6)
            Text(title)
                .font(.caption.weight(.medium))
        }
        .foregroundStyle(tintColor)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            Capsule(style: .continuous)
                .fill(tintColor.opacity(0.14))
        )
    }
}

/// 「通用」设置分栏：窗口跟随、停靠位置、开机启动、软件更新与恢复默认
struct SettingsGeneralPaneView: View {
    let viewModel: OverlayViewModel
    let launchAtLoginManager: LaunchAtLoginManager
    var updateManager: AppUpdateManager = .shared

    var body: some View {
        Form {
            windowFollowSection
            launchAtLoginSection
            softwareUpdateSection
            restoreDefaultsSection
        }
        .formStyle(.grouped)
        .onAppear {
            updateManager.refreshSnapshot()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            updateManager.refreshSnapshot()
        }
    }
}

private extension SettingsGeneralPaneView {
    var windowFollowSection: some View {
        Section("窗口跟随") {
            Toggle(isOn: overrideAlwaysShowBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("全局常显")
                    Text("始终置顶在所有窗口之上，不被其他应用遮挡")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            LabeledContent {
                Button("重置位置") {
                    viewModel.resetAnchorToDefault()
                }
                .controlSize(.small)
            } label: {
                Text("停靠位置")
                Text("当前停靠在\(viewModel.anchorPosition.corner.displayTitle)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    var launchAtLoginSection: some View {
        Section {
            Toggle("开机自动启动 AgyPulse", isOn: launchAtLoginBinding)
                .disabled(!launchAtLoginManager.isRunningInsideAppBundle)

            if launchAtLoginManager.state == .requiresApproval {
                LabeledContent {
                    Button("打开登录项设置…") {
                        launchAtLoginManager.openLoginItemsSettings()
                    }
                    .controlSize(.small)
                } label: {
                    Text("系统登录项批准")
                    Text("请在系统设置中允许 AgyPulse 在后台运行")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("启动项")
        } footer: {
            if let notice = launchAtLoginManager.lastNoticeMessage, !notice.isEmpty {
                Text(notice)
            }
        }
    }

    var softwareUpdateSection: some View {
        Section {
            LabeledContent {
                updateActionControl
            } label: {
                Text("当前版本 \(AgyPulseCoreInfo.currentVersion.fullDisplayText)")
                    .monospacedDigit()
                Text(updateStatusSubtitle)
                    .font(.caption)
                    .foregroundStyle(updateManager.status.hasPendingUpdate ? SemanticTokens.accent : .secondary)
            }

            Toggle("自动检查更新", isOn: autoCheckUpdatesBinding)
                .disabled(!updateManager.isUpdateSupported)

            Picker("检查频率", selection: checkFrequencyBinding) {
                ForEach(AppUpdateCheckFrequency.allCases) { frequency in
                    Text(frequency.displayTitle).tag(frequency)
                }
            }
            .pickerStyle(.menu)
            .disabled(!updateManager.isUpdateSupported || !updateManager.automaticallyChecksForUpdates)

            Toggle("后台自动下载更新", isOn: autoDownloadUpdatesBinding)
                .disabled(!updateManager.isUpdateSupported || !updateManager.automaticallyChecksForUpdates)
        } header: {
            Text("软件更新")
        } footer: {
            Text(softwareUpdateFooterText)
        }
    }

    @ViewBuilder
    var updateActionControl: some View {
        if updateManager.status.isBusy {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text(updateManager.status == .checking ? "检查中…" : "下载中…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else if let pending = updateManager.status.availableUpdate {
            Button(updateManager.status.bannerActionTitle == "重启更新" ? "重启更新…" : "更新至 \(pending.displayVersion)…") {
                updateManager.checkForUpdatesManually()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        } else {
            Button("检查更新…") {
                updateManager.checkForUpdatesManually()
            }
            .controlSize(.small)
            .disabled(!updateManager.isUpdateSupported || !updateManager.canCheckForUpdates)
        }
    }

    var updateStatusSubtitle: String {
        switch updateManager.status {
        case .idle:
            return AppUpdatePolicyEvaluator.formatLastCheckedDescription(lastCheckedAt: updateManager.lastCheckedAt)
        case .unavailableInDevMode(let reason):
            return reason
        case .checking:
            return "正在连接正式版更新源…"
        case .upToDate(let checkedAt):
            return "已是最新版本 · \(AppUpdatePolicyEvaluator.formatLastCheckedDescription(lastCheckedAt: checkedAt))"
        case .updateAvailable(let info):
            return "发现新版本 \(info.displayVersion)，点击右侧按钮查看更新说明并安装"
        case .downloading(let info):
            return "正在后台下载 \(info.displayVersion) 更新包…"
        case .readyToInstall(let info):
            return "\(info.displayVersion) 已下载完成，重启应用即可完成替换"
        case .failed(let message):
            return message
        }
    }

    var softwareUpdateFooterText: String {
        if !updateManager.isUpdateSupported {
            return "使用 bun scripts/build-app.ts 打包并从 AgyPulse.app 启动后可启用自动更新。"
        }
        if updateManager.automaticallyChecksForUpdates && updateManager.checkFrequency.checksOnEveryLaunch {
            return "每次启动后自动检查正式版更新（持续运行期间每天兜底检查一次），下载包经 EdDSA 与 Apple 公证双重校验后安全替换。"
        }
        return "仅接收正式版（Stable）更新，下载包经 EdDSA 与 Apple 公证双重校验后安全替换。"
    }

    var restoreDefaultsSection: some View {
        Section {
            LabeledContent {
                Button("重新打开…") {
                    AppCoordinator.shared.openOnboarding()
                }
                .controlSize(.small)
            } label: {
                Text("首次使用引导")
                Text("重新检查系统权限并配置默认停靠与液态玻璃形态")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            LabeledContent {
                Button("恢复默认") {
                    viewModel.resetDropletPreferencesToDefault()
                }
                .controlSize(.small)
            } label: {
                Text("恢复默认外观设置")
                Text("将水滴、外环、玻璃质感、透明度与缩放比例还原为默认")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    var overrideAlwaysShowBinding: Binding<Bool> {
        Binding(
            get: { viewModel.trackedWindow.isOverrideAlwaysShow },
            set: { viewModel.setOverrideAlwaysShow($0) }
        )
    }

    var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { launchAtLoginManager.isEnabled },
            set: { launchAtLoginManager.setLaunchAtLogin(enabled: $0) }
        )
    }

    var autoCheckUpdatesBinding: Binding<Bool> {
        Binding(
            get: { updateManager.automaticallyChecksForUpdates },
            set: { updateManager.setAutomaticallyChecksForUpdates($0) }
        )
    }

    var checkFrequencyBinding: Binding<AppUpdateCheckFrequency> {
        Binding(
            get: { updateManager.checkFrequency },
            set: { updateManager.setCheckFrequency($0) }
        )
    }

    var autoDownloadUpdatesBinding: Binding<Bool> {
        Binding(
            get: { updateManager.automaticallyDownloadsUpdates },
            set: { updateManager.setAutomaticallyDownloadsUpdates($0) }
        )
    }
}

/// 「权限与数据」设置分栏：系统权限实时状态、授权入口与本地会话目录
struct SettingsPermissionsPaneView: View {
    let viewModel: OverlayViewModel
    let launchAtLoginManager: LaunchAtLoginManager
    @State private var permissionManager = AccessibilityPermissionManager.shared

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    if permissionManager.isScreenCaptureTrusted {
                        SettingsStatusBadgeView(title: "已授权", isGranted: true)
                    } else {
                        Button("前往授权…") {
                            AppCoordinator.shared.openPermissionGuide(for: .screenCapture)
                        }
                        .controlSize(.small)
                    }
                } label: {
                    Text("水滴背景自动反色")
                    Text("根据悬浮球下方画面明暗自动调整对比度")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                LabeledContent {
                    if permissionManager.isAccessibilityTrusted {
                        SettingsStatusBadgeView(title: "已授权", isGranted: true)
                    } else {
                        Button("前往授权…") {
                            AppCoordinator.shared.openPermissionGuide(for: .accessibility)
                        }
                        .controlSize(.small)
                    }
                } label: {
                    Text("窗口跟随与会话同步")
                    Text("精准跟随窗口位置、0.1s 切会话同步，并启用输入框顶部状态条")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("系统权限")
            } footer: {
                Text("所有权限仅用于本机窗口跟随与界面显示，不上传任何数据。")
            }

            Section("本地数据") {
                LabeledContent {
                    Button("在访达中打开") {
                        viewModel.openAntigravityDataDirectory()
                    }
                    .controlSize(.small)
                } label: {
                    Text("Antigravity 会话目录")
                    Text("以只读方式读取本地会话记录")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            permissionManager.beginMonitoring()
            refreshPermissions()
        }
        .onDisappear {
            permissionManager.endMonitoring()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            refreshPermissions()
        }
    }

    private func refreshPermissions() {
        permissionManager.refreshAllStatuses()
        launchAtLoginManager.refreshStatus()
    }
}
