import AgyPulseCore
import SwiftUI

/// 「状态条」设置分栏：顶部实时预览舞台 + 显示开关与状态动画样式 + 自定义配置与 AI 定制操作
struct SettingsStatusBarPaneView: View {
    fileprivate struct PreviewRefreshKey: Equatable {
        let configRevision: Int
        let languageRevision: Int
        let dataSource: ComposerStatusBarPreviewDataSource
        let previewActivityState: LiveActivityState
        let widthPreset: ComposerStatusBarPreviewWidthPreset
        let isDarkHost: Bool
        let manualReloadToken: Int
        let contextCapMode: ContextRingCapMode
        let showQuotaDecimals: Bool
        let liveTimestampMs: Int64?
        let livePreselectedModel: String?
    }

    let viewModel: OverlayViewModel

    @State private var previewDarkHost: Bool
    @State private var dataSource: ComposerStatusBarPreviewDataSource = .sample
    @State private var previewActivityState: LiveActivityState = .streaming
    @State private var widthPreset: ComposerStatusBarPreviewWidthPreset = .wide
    @State private var previewResult: ComposerStatusBarPreviewResult
    @State private var manualReloadToken = 0
    @State private var didCopyPrompt = false
    @State private var copyFeedbackTask: Task<Void, Never>?
    @State private var permissionManager = AccessibilityPermissionManager.shared

    init(viewModel: OverlayViewModel) {
        self.viewModel = viewModel
        let initialDark = viewModel.resolvedComposerStatusBarDarkBackdrop
        self._previewDarkHost = State(initialValue: initialDark)
        let sample = ComposerStatusBarPreviewFixtures.makeSampleSnapshot()
        let initialPreview = viewModel.evaluateComposerStatusBarPreviewSync(
            snapshot: sample,
            availableWidth: ComposerStatusBarPreviewWidthPreset.wide.width,
            isDark: initialDark
        )
        self._previewResult = State(initialValue: initialPreview)
    }

    var body: some View {
        Form {
            previewSection
            displaySection
            customConfigSection
        }
        .formStyle(.grouped)
        .onAppear {
            permissionManager.beginMonitoring()
            permissionManager.refreshAllStatuses()
            viewModel.reloadComposerStatusBarConfig()
        }
        .onDisappear {
            permissionManager.endMonitoring()
            copyFeedbackTask?.cancel()
            copyFeedbackTask = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            permissionManager.refreshAllStatuses()
        }
        .task(id: refreshKey) {
            await runPreviewRefresh()
        }
    }
}

private extension SettingsStatusBarPaneView {
    var refreshKey: PreviewRefreshKey {
        PreviewRefreshKey(
            configRevision: viewModel.composerStatusBarState.configRevision,
            languageRevision: viewModel.languageRevision,
            dataSource: dataSource,
            previewActivityState: previewActivityState,
            widthPreset: widthPreset,
            isDarkHost: previewDarkHost,
            manualReloadToken: manualReloadToken,
            contextCapMode: viewModel.dropletPreferences.contextCapMode,
            showQuotaDecimals: viewModel.dropletPreferences.showQuotaDecimals,
            liveTimestampMs: dataSource == .live ? viewModel.snapshot.timestampMs : nil,
            livePreselectedModel: dataSource == .live ? viewModel.snapshot.preselectedModelLabel : nil
        )
    }

    var activePreviewSnapshot: TelemetrySnapshot {
        switch dataSource {
        case .sample:
            return ComposerStatusBarPreviewFixtures.makeSampleSnapshot(activityState: previewActivityState)
        case .live:
            return viewModel.snapshot
        }
    }

    var isLiveSessionEmpty: Bool {
        dataSource == .live && viewModel.snapshot.stats.totalSteps == 0 && viewModel.snapshot.quotas.isEmpty
    }

    var previewSection: some View {
        Section {
            SettingsStatusBarPreviewView(
                previewResult: previewResult,
                isBarEnabled: viewModel.dropletPreferences.showComposerStatusBar,
                selectedWidth: widthPreset,
                glassIntensity: viewModel.dropletPreferences.glassIntensity,
                motionStyle: viewModel.dropletPreferences.statusBarMotionStyle,
                previewDarkHost: $previewDarkHost,
                showsExternalShadow: dataSource == .sample || viewModel.showsComposerStatusBarExternalShadow
            )

            Picker(L10n.tr("预览数据", en: "Data Source"), selection: $dataSource) {
                ForEach(ComposerStatusBarPreviewDataSource.allCases) { source in
                    Text(source.displayTitle).tag(source)
                }
            }
            .pickerStyle(.segmented)

            if dataSource == .sample {
                Picker(L10n.tr("预览状态", en: "Activity State"), selection: $previewActivityState) {
                    Text(L10n.tr("待机", en: "Idle")).tag(LiveActivityState.idle)
                    Text(L10n.tr("思考", en: "Thinking")).tag(LiveActivityState.thinking)
                    Text(L10n.tr("流式", en: "Streaming")).tag(LiveActivityState.streaming)
                    Text(L10n.tr("压缩", en: "Compacting")).tag(LiveActivityState.compacting)
                }
                .pickerStyle(.segmented)
            }

            Picker(L10n.tr("模拟宽度", en: "Width Preset"), selection: $widthPreset) {
                ForEach(ComposerStatusBarPreviewWidthPreset.allCases) { preset in
                    Text(preset.displayTitle).tag(preset)
                }
            }
            .pickerStyle(.segmented)

            if isLiveSessionEmpty {
                Text(
                    L10n.tr(
                        "当前未检测到活跃会话，实时预览显示待机占位；切回「示例数据」可查看完整压缩耗时与多配额效果。",
                        en: "No active session detected; showing idle placeholder. Switch to Sample Data for full preview."
                    )
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } footer: {
            Text(
                L10n.tr(
                    "悬停桌面状态条可查看完整指标；状态条的液态玻璃质感自动跟随「展开面板」设置。",
                    en: "Hover the desktop status bar for full metrics; Liquid Glass follows Expanded Panel settings."
                )
            )
        }
    }

    var displaySection: some View {
        let motionStyle = viewModel.dropletPreferences.statusBarMotionStyle
        return Section(L10n.tr("显示控制", en: "Display Controls")) {
            if !permissionManager.isAccessibilityTrusted {
                LabeledContent {
                    Button(L10n.tr("前往授权…", en: "Grant…")) {
                        AppCoordinator.shared.openPermissionGuide(for: .accessibility)
                    }
                    .controlSize(.small)
                } label: {
                    Label {
                        Text(L10n.tr("未授予「辅助功能」权限", en: "Accessibility Permission Required"))
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(SemanticTokens.warning)
                    }
                    Text(
                        L10n.tr(
                            "桌面输入框状态条当前不会显示；授权后立即自动生效，无需重启",
                            en: "Composer status bar stays hidden until granted; takes effect immediately without restart"
                        )
                    )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Toggle(isOn: showComposerStatusBarBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("显示输入框顶部状态条", en: "Show Composer Status Bar"))
                    Text(
                        L10n.tr(
                            "贴靠 Antigravity 输入框正上方 \(Int(ComposerStatusBarLayoutCalculator.verticalGap))pt，"
                                + "随输入高度实时跟随并自动避让局部菜单与内部弹窗",
                            en: "Docks \(Int(ComposerStatusBarLayoutCalculator.verticalGap))pt above the Antigravity "
                                + "composer, tracking height and avoiding popups"
                        )
                    )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Toggle(isOn: showQuotaDecimalsBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("配额显示小数", en: "Show Quota Decimals"))
                    Text(
                        L10n.tr(
                            "在状态条与展开面板保留 1 位小数（如 64.1%），关闭后显示整数",
                            en: "Shows 1 decimal place (e.g. 64.1%) in status bar and panel; integers when off"
                        )
                    )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Picker(selection: statusBarMotionStyleBinding) {
                ForEach(ComposerStatusBarMotionStyle.allCases) { style in
                    Text(style.displayTitle).tag(style)
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("状态动画样式", en: "Status Motion Style"))
                    Text(motionStyle.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    var customConfigSection: some View {
        let isCustomized = previewResult.isCustomized || viewModel.composerStatusBarState.isCustomized
        return Section {
            LabeledContent {
                HStack(spacing: 8) {
                    modeStatusPill
                    Button(L10n.tr("重载", en: "Reload")) {
                        viewModel.reloadComposerStatusBarConfig()
                        manualReloadToken &+= 1
                    }
                    .controlSize(.small)
                }
            } label: {
                Text(L10n.tr("当前模式", en: "Current Mode"))
                Text("~/.config/agypulse/statusline.json")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            LabeledContent {
                HStack(spacing: 6) {
                    Button(L10n.tr("打开配置", en: "Open Config")) {
                        viewModel.openComposerStatusBarConfig()
                        manualReloadToken &+= 1
                    }
                    Button(L10n.tr("脚本模板", en: "Script Template")) {
                        viewModel.generateComposerStatusBarScriptTemplate()
                        manualReloadToken &+= 1
                    }
                    Button(
                        didCopyPrompt
                            ? L10n.tr("已复制", en: "Copied")
                            : L10n.tr("复制 AI 提示词", en: "Copy AI Prompt")
                    ) {
                        handleCopyAIPrompt()
                    }
                    if isCustomized {
                        Button(L10n.tr("恢复默认", en: "Reset")) {
                            viewModel.resetComposerStatusBarToBuiltInDefault()
                            manualReloadToken &+= 1
                        }
                    }
                }
                .controlSize(.small)
            } label: {
                Text(L10n.tr("配置与模板", en: "Config & Templates"))
                Text(L10n.tr("可一键复制指南提示词让 AI 定制样式", en: "Copy the guide prompt for AI to customize styles"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(L10n.tr("自定义样式与 AI 定制", en: "Custom Styles & AI Prompt"))
        } footer: {
            Text(
                L10n.tr(
                    "支持声明式 JSON（1~3 行、免脚本）和外部 command 脚本（Bun / Node / Python / Shell），修改保存后立即热重载。",
                    en: "Supports declarative JSON (1–3 lines) and external command scripts "
                        + "(Bun / Node / Python / Shell) with instant hot-reload."
                )
            )
        }
    }

    var modeStatusPill: some View {
        let hasError = previewResult.errorHint != nil
        let isCustomized = previewResult.isCustomized
        let tint: Color = hasError ? .orange : (isCustomized ? .blue : .green)

        return HStack(spacing: 5) {
            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)
            Text(previewResult.modeTitle)
                .font(.caption.weight(.medium))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            Capsule(style: .continuous)
                .fill(tint.opacity(0.14))
        )
    }

    var showComposerStatusBarBinding: Binding<Bool> {
        Binding(
            get: { viewModel.dropletPreferences.showComposerStatusBar },
            set: { viewModel.setShowComposerStatusBar($0) }
        )
    }

    var showQuotaDecimalsBinding: Binding<Bool> {
        Binding(
            get: { viewModel.dropletPreferences.showQuotaDecimals },
            set: { viewModel.setShowQuotaDecimals($0) }
        )
    }

    var statusBarMotionStyleBinding: Binding<ComposerStatusBarMotionStyle> {
        Binding(
            get: { viewModel.dropletPreferences.statusBarMotionStyle },
            set: { viewModel.setStatusBarMotionStyle($0) }
        )
    }

    func handleCopyAIPrompt() {
        viewModel.copyComposerStatusBarAIPrompt()
        didCopyPrompt = true
        copyFeedbackTask?.cancel()
        copyFeedbackTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            didCopyPrompt = false
        }
    }

    func runPreviewRefresh() async {
        let snapshot = activePreviewSnapshot
        previewResult = viewModel.evaluateComposerStatusBarPreviewSync(
            snapshot: snapshot,
            availableWidth: widthPreset.width,
            isDark: previewDarkHost
        )
        if previewResult.isRunningScript {
            let nextResult = await viewModel.evaluateComposerStatusBarPreviewAsync(
                snapshot: snapshot,
                availableWidth: widthPreset.width,
                isDark: previewDarkHost
            )
            guard !Task.isCancelled else { return }
            previewResult = nextResult
        }
    }
}
