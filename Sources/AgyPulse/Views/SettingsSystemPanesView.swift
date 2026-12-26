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

/// 「通用」设置分栏：窗口跟随、停靠位置、开机启动、软件更新、隐私统计与恢复默认
struct SettingsGeneralPaneView: View {
    let viewModel: OverlayViewModel
    let launchAtLoginManager: LaunchAtLoginManager
    var updateManager: AppUpdateManager = .shared
    var analyticsReporter: InstallAnalyticsReporter = .shared
    var starPromptManager: StarPromptManager = .shared

    var body: some View {
        Form {
            languageSection
            windowFollowSection
            SettingsDailyUsageSyncSectionView(viewModel: viewModel)
            SettingsClaudeWeeklyCycleSectionView(viewModel: viewModel)
            launchAtLoginSection
            softwareUpdateSection
            analyticsSection
            openSourceSection
            restoreDefaultsSection
        }
        .formStyle(.grouped)
        .onAppear {
            updateManager.refreshSnapshot()
            analyticsReporter.clearResetNotice()
        }
        .onDisappear {
            analyticsReporter.clearResetNotice()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            updateManager.refreshSnapshot()
        }
    }
}

private extension SettingsGeneralPaneView {
    var languageSection: some View {
        Section {
            Picker(L10n.tr("显示语言", en: "Display Language"), selection: appLanguageBinding) {
                ForEach(AppLanguage.allCases) { language in
                    Text(language.displayTitle).tag(language)
                }
            }
            .pickerStyle(.menu)
        } header: {
            Text(L10n.tr("界面语言", en: "Language"))
        } footer: {
            Text(
                L10n.tr(
                    "默认跟随 macOS 系统语言，切换后立即生效无需重启。",
                    en: "Follows macOS system language by default. Changes apply immediately without restarting."
                )
            )
        }
    }

    var windowFollowSection: some View {
        Section(L10n.tr("窗口跟随", en: "Window Tracking")) {
            LabeledContent {
                Button(L10n.tr("重置位置", en: "Reset Position")) {
                    viewModel.resetAnchorToDefault()
                }
                .controlSize(.small)
            } label: {
                Text(L10n.tr("停靠位置", en: "Dock Corner"))
                Text(
                    L10n.tr(
                        "当前停靠在\(viewModel.anchorPosition.corner.displayTitle)",
                        en: "Currently docked at \(viewModel.anchorPosition.corner.displayTitle)"
                    )
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    var launchAtLoginSection: some View {
        Section {
            Toggle(L10n.tr("开机自动启动反反重力条", en: "Launch AgyPulse at Login"), isOn: launchAtLoginBinding)
                .disabled(!launchAtLoginManager.isRunningInsideAppBundle)

            if launchAtLoginManager.state == .requiresApproval {
                LabeledContent {
                    Button(L10n.tr("打开登录项设置…", en: "Open Login Items…")) {
                        launchAtLoginManager.openLoginItemsSettings()
                    }
                    .controlSize(.small)
                } label: {
                    Text(L10n.tr("系统登录项批准", en: "Login Item Approval"))
                    Text(
                        L10n.tr(
                            "请在系统设置中允许反反重力条在后台运行",
                            en: "Allow AgyPulse to run in background in System Settings"
                        )
                    )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text(L10n.tr("启动项", en: "Startup"))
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
                Text(
                    L10n.tr(
                        "当前版本 \(AgyPulseCoreInfo.currentVersion.fullDisplayText)",
                        en: "Version \(AgyPulseCoreInfo.currentVersion.fullDisplayText)"
                    )
                )
                    .monospacedDigit()
                Text(updateStatusSubtitle)
                    .font(.caption)
                    .foregroundStyle(updateManager.status.hasPendingUpdate ? SemanticTokens.accent : .secondary)
            }

            Toggle(L10n.tr("自动检查更新", en: "Automatically Check for Updates"), isOn: autoCheckUpdatesBinding)
                .disabled(!updateManager.isUpdateSupported)

            Picker(L10n.tr("检查频率", en: "Check Frequency"), selection: checkFrequencyBinding) {
                ForEach(AppUpdateCheckFrequency.allCases) { frequency in
                    Text(frequency.displayTitle).tag(frequency)
                }
            }
            .pickerStyle(.menu)
            .disabled(!updateManager.isUpdateSupported || !updateManager.automaticallyChecksForUpdates)

            Toggle(L10n.tr("后台自动下载更新", en: "Automatically Download Updates"), isOn: autoDownloadUpdatesBinding)
                .disabled(!updateManager.isUpdateSupported || !updateManager.automaticallyChecksForUpdates)
        } header: {
            Text(L10n.tr("软件更新", en: "Software Update"))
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
                Text(
                    updateManager.status == .checking
                        ? L10n.tr("检查中…", en: "Checking…")
                        : L10n.tr("下载中…", en: "Downloading…")
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else if let pending = updateManager.status.availableUpdate {
            let isReadyToInstall: Bool = {
                if case .readyToInstall = updateManager.status { return true }
                return false
            }()
            let buttonTitle = isReadyToInstall
                ? L10n.tr("重启更新…", en: "Restart to Update…")
                : L10n.tr("更新至 \(pending.displayVersion)…", en: "Update to \(pending.displayVersion)…")
            Button(buttonTitle) {
                updateManager.installPendingOrCheckForUpdates()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        } else {
            Button(L10n.tr("检查更新…", en: "Check for Updates…")) {
                updateManager.checkForUpdatesManually()
            }
            .controlSize(.small)
            .disabled(!updateManager.isUpdateSupported || !updateManager.canCheckForUpdates)
        }
    }

    var openSourceSection: some View {
        Section {
            LabeledContent {
                Button {
                    starPromptManager.openGitHubForStar()
                } label: {
                    Label(
                        L10n.tr("去点 Star", en: "Star on GitHub"),
                        systemImage: "star.fill"
                    )
                }
                .controlSize(.small)
            } label: {
                Text(L10n.tr("在 GitHub 上点亮 Star", en: "Star on GitHub"))
                Text(
                    L10n.tr(
                        "反反重力条完全开源免费，如果它帮到了你的开发工作，欢迎点颗星支持",
                        en: "AgyPulse is free and open source. If it helps your workflow, a GitHub Star means a lot."
                    )
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            LabeledContent {
                Button(L10n.tr("前往 Issues", en: "Open Issues")) {
                    starPromptManager.openGitHubIssues()
                }
                .controlSize(.small)
            } label: {
                Text(L10n.tr("问题反馈与建议", en: "Issues & Feedback"))
                Text(
                    L10n.tr(
                        "提交 Bug 报告、功能建议或参与开源共建",
                        en: "Report bugs, suggest features, or contribute on GitHub"
                    )
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(L10n.tr("开源与支持", en: "Open Source & Support"))
        }
    }

    var restoreDefaultsSection: some View {
        Section {
            LabeledContent {
                Button(L10n.tr("重新打开…", en: "Reopen…")) {
                    AppCoordinator.shared.openOnboarding()
                }
                .controlSize(.small)
            } label: {
                Text(L10n.tr("首次使用引导", en: "Setup Guide"))
                Text(
                    L10n.tr(
                        "重新检查系统权限并配置默认停靠与液态玻璃形态",
                        en: "Re-check permissions and configure default dock corner and glass style"
                    )
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            LabeledContent {
                Button(L10n.tr("恢复默认", en: "Reset")) {
                    viewModel.resetDropletPreferencesToDefault()
                }
                .controlSize(.small)
            } label: {
                Text(L10n.tr("恢复默认外观设置", en: "Reset Appearance"))
                Text(
                    L10n.tr(
                        "将水滴、外环、玻璃质感、透明度与缩放比例还原为默认",
                        en: "Restore droplet, ring, Liquid Glass, opacity, and scale to defaults"
                    )
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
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
                        SettingsStatusBadgeView(title: L10n.tr("已授权", en: "Granted"), isGranted: true)
                    } else {
                        Button(L10n.tr("前往授权…", en: "Grant…")) {
                            AppCoordinator.shared.openPermissionGuide(for: .screenCapture)
                        }
                        .controlSize(.small)
                    }
                } label: {
                    Text(L10n.tr("水滴背景自动反色", en: "Auto Adaptive Droplet Contrast"))
                    Text(
                        L10n.tr(
                            "根据悬浮球下方画面明暗自动调整对比度",
                            en: "Adapts contrast based on background brightness beneath the droplet"
                        )
                    )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                LabeledContent {
                    if permissionManager.isAccessibilityTrusted {
                        SettingsStatusBadgeView(title: L10n.tr("已授权", en: "Granted"), isGranted: true)
                    } else {
                        Button(L10n.tr("前往授权…", en: "Grant…")) {
                            AppCoordinator.shared.openPermissionGuide(for: .accessibility)
                        }
                        .controlSize(.small)
                    }
                } label: {
                    Text(L10n.tr("窗口跟随与会话同步", en: "Window Tracking & Session Sync"))
                    Text(
                        L10n.tr(
                            "精准跟随窗口位置、0.1s 切会话同步，并启用输入框顶部状态条",
                            en: "Tracks windows accurately, syncs sessions in 0.1s, and enables the composer status bar"
                        )
                    )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text(L10n.tr("系统权限", en: "System Permissions"))
            } footer: {
                Text(
                    L10n.tr(
                        "所有权限仅用于本机窗口跟随与界面显示，不上传任何数据。",
                        en: "All permissions are used strictly for local tracking and UI; no data is uploaded."
                    )
                )
            }

            Section(L10n.tr("本地数据", en: "Local Data")) {
                LabeledContent {
                    Button(L10n.tr("在访达中打开", en: "Open in Finder")) {
                        viewModel.openAntigravityDataDirectory()
                    }
                    .controlSize(.small)
                } label: {
                    Text(L10n.tr("Antigravity 会话目录", en: "Antigravity Session Folder"))
                    Text(L10n.tr("以只读方式读取本地会话记录", en: "Reads local session history in read-only mode"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            SettingsDiagnosticsSectionView(viewModel: viewModel)
            SettingsCrashDiagnosticsSectionView()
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
