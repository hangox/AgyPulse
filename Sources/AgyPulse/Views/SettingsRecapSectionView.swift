import AgyPulseCore
import SwiftUI

/// 设置页「水滴悬浮球」内的静态会话回顾（Recap）专属配置分栏
struct SettingsRecapSectionView: View {
    let viewModel: OverlayViewModel

    @AppStorage(UnifiedRecapState.autoDismissKey) private var unifiedAutoDismiss = true

    var body: some View {
        let prefs = viewModel.recapPreferences
        Section {
            SettingsRecapPreviewStageView(preferences: viewModel.dropletPreferences)

            Toggle(isOn: enabledBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("切会话静态回顾气泡（Recap）", en: "Session Switch Recap Card"))
                    Text(
                        L10n.tr(
                            viewModel.isUnified ? "切回空闲历史会话时，在状态条或胶囊上方自动弹出回顾。"
                                : "切到空闲历史会话时，自动归纳进展与下一步行动（360pt 液态卡）",
                            en: "Summarizes progress and next steps when switching to an idle session (360pt card)"
                        )
                    )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if prefs.isEnabled {
                if viewModel.isUnified {
                    Toggle(L10n.tr("回顾卡自动倒计时收起（10 秒，悬停暂停）", en: "Dismiss after 10s, pause on hover"),
                           isOn: $unifiedAutoDismiss)
                } else {
                    Picker(L10n.tr("气泡停留时长", en: "Card Hold Duration"), selection: holdOptionBinding) {
                        ForEach(SessionRecapHoldOption.allCases, id: \.self) { option in
                            Text(option.displayTitle).tag(option)
                        }
                    }
                    .pickerStyle(.menu)
                }

                Picker(L10n.tr("总结引擎", en: "Summary Engine"), selection: engineModeBinding) {
                    ForEach(SessionRecapEngineMode.allCases, id: \.self) { mode in
                        Text(mode.displayTitle).tag(mode)
                    }
                }
                .pickerStyle(.menu)

                engineSpecificRows(for: prefs)
                cacheAndTestFooterRow(for: prefs)
            }
        } header: {
            Text(L10n.tr("静态会话回顾（Recap）", en: "Session Recap"))
        } footer: {
            Text(sectionFooterText(for: prefs))
        }
        .onAppear {
            if prefs.isEnabled { viewModel.scheduleRecapModelsAutoRefresh(debounceMs: 0) }
        }
        .onChange(of: prefs.isEnabled) { _, enabled in
            if enabled { viewModel.scheduleRecapModelsAutoRefresh(debounceMs: 0) }
        }
        .onChange(of: prefs.engineMode) { _, _ in
            if prefs.isEnabled { viewModel.scheduleRecapModelsAutoRefresh(debounceMs: 0) }
        }
        .onChange(of: prefs.agyCLIPath) { _, _ in
            if prefs.isEnabled, prefs.engineMode == .antigravityCLI {
                viewModel.refreshRecapAgyModels(force: false, debounceMs: 600)
            }
        }
        .onChange(of: prefs.codexCLIPath) { _, _ in
            if prefs.isEnabled, prefs.engineMode == .codexCLI {
                viewModel.refreshRecapCodexModels(force: true)
            }
        }
        .onChange(of: prefs.openAIBaseURL) { _, _ in
            if prefs.isEnabled, prefs.engineMode == .openAICompatible {
                viewModel.refreshRecapOpenAIModels(force: false, debounceMs: 700)
            }
        }
        .onChange(of: viewModel.recapOpenAIAPIKey) { _, _ in
            if prefs.isEnabled, prefs.engineMode == .openAICompatible {
                viewModel.refreshRecapOpenAIModels(force: false, debounceMs: 700)
            }
        }
    }
}

extension SettingsRecapSectionView {
    @ViewBuilder
    func engineSpecificRows(for prefs: SessionRecapPreferences) -> some View {
        switch prefs.engineMode {
        case .antigravityCLI:
            agyEngineRows(for: prefs)
            pregenerateToggleRow
        case .codexCLI:
            codexEngineRows(for: prefs)
            pregenerateToggleRow
        case .openAICompatible:
            openAIEngineRows(for: prefs)
            pregenerateToggleRow
        case .localOnly:
            EmptyView()
        }
    }

    @ViewBuilder
    func agyEngineRows(for prefs: SessionRecapPreferences) -> some View {
        let detectedPath = SessionRecapGenerator.resolveAgyExecutablePath(configuredPath: prefs.agyCLIPath)
        agyDetectionAndPathRows(detectedPath: detectedPath)
        agyModelPickerRow(prefs: prefs, detectedPath: detectedPath)
        agyAutoFallbackToggleRow(prefs: prefs)
    }

    @ViewBuilder
    func agyDetectionAndPathRows(detectedPath: String?) -> some View {
        LabeledContent(L10n.tr("CLI 检测", en: "CLI Detection")) {
            if let detectedPath {
                Label(L10n.tr("已就绪", en: "Ready"), systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
                    .help(detectedPath)
            } else {
                Label(L10n.tr("未找到 agy", en: "agy Not Found"), systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }

        TextField(
            L10n.tr("CLI 路径（留空自动探测）", en: "CLI Path (auto-detect if blank)"),
            text: agyPathBinding,
            prompt: Text("~/.local/bin/agy")
        )
            .textFieldStyle(.roundedBorder)
            .onSubmit {
                viewModel.refreshRecapAgyModels(force: true)
            }
    }

    func agyModelPickerRow(prefs: SessionRecapPreferences, detectedPath: String?) -> some View {
        let catalog = viewModel.recapModelCatalog
        let options = viewModel.resolvedRecapAgyModelOptions
        let recommendedModelId = SessionRecapModelOrchestrator.recommendedLowestCostModelId(in: options)
        let syncedMessage: String? = catalog.agyAutoSwitchedNotice
            ?? ((catalog.lastLoadedAgyPath != nil && !catalog.agyModels.isEmpty)
                ? L10n.tr("已同步 \(catalog.agyModels.count) 个可用模型", en: "Synced \(catalog.agyModels.count) models")
                : nil)
        let agyErrorText: String? = catalog.agyModelsError.map { msg in
            let alreadyExplained = msg.contains("已不在可用列表") || msg.contains("no longer")
            return alreadyExplained ? msg : L10n.tr("\(msg)（当前使用本地列表）", en: "\(msg) (using local list)")
        }

        return LabeledContent {
            HStack(spacing: 6) {
                Picker("", selection: agyModelPickerBinding) {
                    ForEach(options) { option in
                        Text(agyModelDisplayTitle(option, recommendedModelId: recommendedModelId)).tag(option.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)

                modelRefreshButton(
                    isLoading: catalog.isLoadingAgyModels,
                    isDisabled: detectedPath == nil,
                    helpText: detectedPath == nil
                        ? L10n.tr("未检测到 agy CLI，暂无法刷新", en: "agy CLI not detected")
                        : L10n.tr("重新获取 agy 可用模型列表", en: "Refresh available agy models")
                ) {
                    viewModel.refreshRecapAgyModels(force: true)
                }
            }
        } label: {
            modelFieldLabel(
                title: L10n.tr("CLI 模型", en: "CLI Model"),
                loadingText: L10n.tr("正在同步可用模型…", en: "Syncing available models…"),
                isLoading: catalog.isLoadingAgyModels,
                errorMessage: agyErrorText,
                successMessage: syncedMessage
            )
        }
    }

    func agyAutoFallbackToggleRow(prefs: SessionRecapPreferences) -> some View {
        Toggle(isOn: agyAutoFallbackBinding) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.tr("模型不可用或额度告急时自动顺延", en: "Auto-fallback if model unavailable or low quota"))
                Text(
                    prefs.agyAutoFallbackEnabled
                        ? viewModel.recapAgyFallbackPreviewText
                        : L10n.tr(
                            "严格锁定上方所选模型；下架或额度耗尽时直接提示不可用",
                            en: "Strictly lock the selected model; show unavailable if retired or exhausted"
                        )
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            }
        }
    }

    func modelFieldLabel(
        title: String,
        loadingText: String,
        isLoading: Bool,
        errorMessage: String?,
        successMessage: String?
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if isLoading {
                Text(loadingText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if let errorMessage, !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            } else if let successMessage, !successMessage.isEmpty {
                Text(successMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    func modelRefreshButton(
        isLoading: Bool,
        isDisabled: Bool,
        helpText: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            if isLoading {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 16, height: 16)
            } else {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 16, height: 16)
            }
        }
        .buttonStyle(.borderless)
        .fixedSize()
        .disabled(isLoading || isDisabled)
        .help(helpText)
    }

    func agyModelDisplayTitle(_ option: RecapModelOption, recommendedModelId: String?) -> String {
        if option.id == recommendedModelId {
            return L10n.tr(
                "\(option.displayName)（推荐 · 最经济）",
                en: "\(option.displayName) (Recommended · Lowest Cost)"
            )
        }
        return option.displayName
    }

    var pregenerateToggleRow: some View {
        Toggle(isOn: pregenerateBinding) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.tr("对话变空闲后后台静默预生成", en: "Pre-generate silently when session becomes idle"))
                Text(
                    L10n.tr(
                        "生成耗时隐藏在后台，下次切入该会话时 0ms 秒出",
                        en: "Generates in background so next switch appears in 0ms"
                    )
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    func cacheAndTestFooterRow(for prefs: SessionRecapPreferences) -> some View {
        if prefs.engineMode != .localOnly {
            HStack(spacing: 10) {
                Button {
                    viewModel.testRecapConnection()
                } label: {
                    if viewModel.isTestingRecapConnection {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.small)
                            Text(L10n.tr("测试中…", en: "Testing…"))
                        }
                    } else {
                        Text(L10n.tr("测试连通", en: "Test Connection"))
                    }
                }
                .controlSize(.small)
                .disabled(viewModel.isTestingRecapConnection)

                if let msg = viewModel.recapConnectionTestMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(viewModel.recapConnectionTestSucceeded == true ? Color.green : Color.orange)
                        .lineLimit(2)
                }

                Spacer()

                Text(L10n.tr("已缓存 \(viewModel.recapCachedCount) 条", en: "\(viewModel.recapCachedCount) cached"))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button(L10n.tr("清空缓存", en: "Clear Cache")) {
                    viewModel.clearRecapCache()
                }
                .controlSize(.small)
                .disabled(viewModel.recapCachedCount == 0)
            }
        }
    }
}
