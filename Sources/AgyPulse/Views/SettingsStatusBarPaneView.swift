import AgyPulseCore
import SwiftUI

/// 「状态条」设置分栏：顶部实时预览舞台 + 显示开关与状态动画样式 + 自定义配置与 AI 定制操作
struct SettingsStatusBarPaneView: View {
    fileprivate struct PreviewRefreshKey: Equatable {
        let configRevision: Int
        let dataSource: ComposerStatusBarPreviewDataSource
        let previewActivityState: LiveActivityState
        let widthPreset: ComposerStatusBarPreviewWidthPreset
        let isDarkHost: Bool
        let manualReloadToken: Int
        let contextCapMode: ContextRingCapMode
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
            dataSource: dataSource,
            previewActivityState: previewActivityState,
            widthPreset: widthPreset,
            isDarkHost: previewDarkHost,
            manualReloadToken: manualReloadToken,
            contextCapMode: viewModel.dropletPreferences.contextCapMode,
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

            Picker("预览数据", selection: $dataSource) {
                ForEach(ComposerStatusBarPreviewDataSource.allCases) { source in
                    Text(source.displayTitle).tag(source)
                }
            }
            .pickerStyle(.segmented)

            if dataSource == .sample {
                Picker("预览状态", selection: $previewActivityState) {
                    Text("待机").tag(LiveActivityState.idle)
                    Text("思考").tag(LiveActivityState.thinking)
                    Text("流式").tag(LiveActivityState.streaming)
                    Text("压缩").tag(LiveActivityState.compacting)
                }
                .pickerStyle(.segmented)
            }

            Picker("模拟宽度", selection: $widthPreset) {
                ForEach(ComposerStatusBarPreviewWidthPreset.allCases) { preset in
                    Text(preset.displayTitle).tag(preset)
                }
            }
            .pickerStyle(.segmented)

            if isLiveSessionEmpty {
                Text("当前未检测到活跃会话，实时预览显示待机占位；切回「示例数据」可查看完整压缩耗时与多配额效果。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } footer: {
            Text("悬停桌面状态条可查看完整指标；状态条的液态玻璃质感自动跟随「展开面板」设置。")
        }
    }

    var displaySection: some View {
        let motionStyle = viewModel.dropletPreferences.statusBarMotionStyle
        return Section("显示控制") {
            if !permissionManager.isAccessibilityTrusted {
                LabeledContent {
                    Button("前往授权…") {
                        AppCoordinator.shared.openPermissionGuide(for: .accessibility)
                    }
                    .controlSize(.small)
                } label: {
                    Label {
                        Text("未授予「辅助功能」权限")
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(SemanticTokens.warning)
                    }
                    Text("桌面输入框状态条当前不会显示；授权后立即自动生效，无需重启")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Toggle(isOn: showComposerStatusBarBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("显示输入框顶部状态条")
                    Text(
                        "贴靠 Antigravity 输入框正上方 \(Int(ComposerStatusBarLayoutCalculator.verticalGap))pt，"
                            + "随输入高度实时跟随并自动避让局部菜单与内部弹窗"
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
                    Text("状态动画样式")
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
                    Button("重载") {
                        viewModel.reloadComposerStatusBarConfig()
                        manualReloadToken &+= 1
                    }
                    .controlSize(.small)
                }
            } label: {
                Text("当前模式")
                Text("~/.config/agypulse/statusline.json")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            LabeledContent {
                HStack(spacing: 6) {
                    Button("打开配置") {
                        viewModel.openComposerStatusBarConfig()
                        manualReloadToken &+= 1
                    }
                    Button("脚本模板") {
                        viewModel.generateComposerStatusBarScriptTemplate()
                        manualReloadToken &+= 1
                    }
                    Button(didCopyPrompt ? "已复制" : "复制 AI 提示词") {
                        handleCopyAIPrompt()
                    }
                    if isCustomized {
                        Button("恢复默认") {
                            viewModel.resetComposerStatusBarToBuiltInDefault()
                            manualReloadToken &+= 1
                        }
                    }
                }
                .controlSize(.small)
            } label: {
                Text("配置与模板")
                Text("可一键复制指南提示词让 AI 定制样式")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("自定义样式与 AI 定制")
        } footer: {
            Text("支持声明式 JSON（1~3 行、免脚本）和外部 command 脚本（Bun / Node / Python / Shell），修改保存后立即热重载。")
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
