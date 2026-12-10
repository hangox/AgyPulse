import AgyPulseCore
import SwiftUI

/// 「状态条」设置分栏：顶部实时预览舞台 + 显示开关/流光动画/屋顶萌宠 + 自定义配置操作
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
        let statusBarScale: Double
        let liveTimestampMs: Int64?
        let livePreselectedModel: String?
    }

    let viewModel: OverlayViewModel

    @State var previewDarkHost: Bool
    @State var dataSource: ComposerStatusBarPreviewDataSource = .sample
    @State var previewActivityState: LiveActivityState = .streaming
    @State var widthPreset: ComposerStatusBarPreviewWidthPreset = .wide
    @State var previewResult: ComposerStatusBarPreviewResult
    @State var manualReloadToken = 0
    @State var didCopyPrompt = false
    @State var copyFeedbackTask: Task<Void, Never>?
    @State var didCopyPetPrompt = false
    @State var petCopyFeedbackTask: Task<Void, Never>?
    @State var petEditorDraft: CustomPetEditorDraft?
    @State var permissionManager = AccessibilityPermissionManager.shared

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
            previewControlsSection
            displaySection
            petSection
            customConfigSection
        }
        .formStyle(.grouped)
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                pinnedPreviewStage
                Divider()
            }
            .background(.windowBackground)
        }
        .onAppear {
            permissionManager.beginMonitoring()
            permissionManager.refreshAllStatuses()
            viewModel.reloadComposerStatusBarConfig()
            viewModel.reloadCustomPets()
        }
        .onDisappear {
            permissionManager.endMonitoring()
            copyFeedbackTask?.cancel()
            copyFeedbackTask = nil
            petCopyFeedbackTask?.cancel()
            petCopyFeedbackTask = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            permissionManager.refreshAllStatuses()
        }
        .task(id: refreshKey) {
            await runPreviewRefresh()
        }
        .sheet(item: $petEditorDraft) { draft in
            SettingsCustomPetEditorSheet(
                initialDraft: draft,
                existingIds: Set(viewModel.customPets.map(\.id)),
                renderStyle: viewModel.dropletPreferences.statusBarPetRenderStyle,
                defaultCelebrationStyle: viewModel.dropletPreferences.statusBarPetCelebrationStyle,
                isDarkHost: previewDarkHost,
                onSave: { definition in
                    try viewModel.saveCustomPet(definition, selectImmediately: true)
                },
                onDelete: { petId in
                    try viewModel.deleteCustomPet(id: petId)
                }
            )
        }
    }
}

extension SettingsStatusBarPaneView {
    private var refreshKey: PreviewRefreshKey {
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
            statusBarScale: viewModel.dropletPreferences.statusBarScale,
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

    private var isLiveSessionEmpty: Bool {
        dataSource == .live && viewModel.snapshot.stats.totalSteps == 0 && viewModel.snapshot.quotas.isEmpty
    }

    private var pinnedPreviewStage: some View {
        SettingsStatusBarPreviewView(
            previewResult: previewResult,
            isBarEnabled: viewModel.dropletPreferences.showComposerStatusBar,
            selectedWidth: widthPreset,
            glassIntensity: viewModel.dropletPreferences.glassIntensity,
            motionStyle: viewModel.dropletPreferences.statusBarMotionStyle,
            petCompanion: viewModel.dropletPreferences.statusBarPetCompanion,
            customPet: viewModel.activeCustomPet,
            petRenderStyle: viewModel.dropletPreferences.statusBarPetRenderStyle,
            celebrationStyle: viewModel.dropletPreferences.statusBarPetCelebrationStyle,
            aobaiPullMode: viewModel.dropletPreferences.aobaiSleighPullMode,
            statusBarScale: viewModel.dropletPreferences.statusBarScale,
            petScale: viewModel.dropletPreferences.statusBarPetScale,
            streamTps: activePreviewSnapshot.stats.summary.latestStreamTps,
            swarmSession: dataSource == .live ? viewModel.snapshot.swarmSession : nil,
            swarmPetsEnabled: viewModel.dropletPreferences.statusBarPetSwarmEnabled,
            previewDarkHost: $previewDarkHost,
            showsExternalShadow: dataSource == .sample || viewModel.showsComposerStatusBarExternalShadow
        ) { event in
            viewModel.recordPetInteraction(event)
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    private var previewControlsSection: some View {
        Section {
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
