import AgyPulseCore
import SwiftUI

/// 设置页「水滴悬浮球」内的静态会话回顾（Recap）专属配置分栏
struct SettingsRecapSectionView: View {
    let viewModel: OverlayViewModel

    var body: some View {
        let prefs = viewModel.recapPreferences
        Section {
            SettingsRecapPreviewStageView(preferences: viewModel.dropletPreferences)

            Toggle(isOn: enabledBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("切会话静态回顾气泡（Recap）")
                    Text("切到空闲历史会话时，自动归纳进展与下一步行动（360pt 液态卡）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if prefs.isEnabled {
                Picker("气泡停留时长", selection: holdOptionBinding) {
                    ForEach(SessionRecapHoldOption.allCases, id: \.self) { option in
                        Text(option.displayTitle).tag(option)
                    }
                }
                .pickerStyle(.menu)

                Picker("总结引擎", selection: engineModeBinding) {
                    ForEach(SessionRecapEngineMode.allCases, id: \.self) { mode in
                        Text(mode.displayTitle).tag(mode)
                    }
                }
                .pickerStyle(.menu)

                engineSpecificRows(for: prefs)
                cacheAndTestFooterRow(for: prefs)
            }
        } header: {
            Text("静态会话回顾（Recap）")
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

private extension SettingsRecapSectionView {
    @ViewBuilder
    func engineSpecificRows(for prefs: SessionRecapPreferences) -> some View {
        switch prefs.engineMode {
        case .antigravityCLI:
            agyEngineRows(for: prefs)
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
        LabeledContent("CLI 检测") {
            if let detectedPath {
                Label("已就绪", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
                    .help(detectedPath)
            } else {
                Label("未找到 agy", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }

        TextField("CLI 路径（留空自动探测）", text: agyPathBinding, prompt: Text("~/.local/bin/agy"))
            .textFieldStyle(.roundedBorder)
            .onSubmit {
                viewModel.refreshRecapAgyModels(force: true)
            }
    }

    func agyModelPickerRow(prefs: SessionRecapPreferences, detectedPath: String?) -> some View {
        let catalog = viewModel.recapModelCatalog
        let options = viewModel.resolvedRecapAgyModelOptions
        let syncedMessage: String? = catalog.agyAutoSwitchedNotice
            ?? ((catalog.lastLoadedAgyPath != nil && !catalog.agyModels.isEmpty)
                ? "已同步 \(catalog.agyModels.count) 个可用模型"
                : nil)
        let agyErrorText: String? = catalog.agyModelsError.map { msg in
            msg.contains("已不在可用列表") ? msg : "\(msg)（当前使用本地列表）"
        }

        return LabeledContent {
            HStack(spacing: 6) {
                Picker("", selection: agyModelPickerBinding) {
                    ForEach(options) { option in
                        Text(agyModelDisplayTitle(option)).tag(option.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)

                modelRefreshButton(
                    isLoading: catalog.isLoadingAgyModels,
                    isDisabled: detectedPath == nil,
                    helpText: detectedPath == nil ? "未检测到 agy CLI，暂无法刷新" : "重新获取 agy 可用模型列表"
                ) {
                    viewModel.refreshRecapAgyModels(force: true)
                }
            }
        } label: {
            modelFieldLabel(
                title: "CLI 模型",
                loadingText: "正在同步可用模型…",
                isLoading: catalog.isLoadingAgyModels,
                errorMessage: agyErrorText,
                successMessage: syncedMessage
            )
        }
    }

    func agyAutoFallbackToggleRow(prefs: SessionRecapPreferences) -> some View {
        Toggle(isOn: agyAutoFallbackBinding) {
            VStack(alignment: .leading, spacing: 2) {
                Text("模型不可用或额度告急时自动顺延")
                Text(
                    prefs.agyAutoFallbackEnabled
                        ? viewModel.recapAgyFallbackPreviewText
                        : "严格锁定上方所选模型；下架或额度耗尽时直接提示不可用"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            }
        }
    }

    @ViewBuilder
    func openAIEngineRows(for prefs: SessionRecapPreferences) -> some View {
        let catalog = viewModel.recapModelCatalog
        let hasValidURL = SessionRecapModelDiscovery.normalizeOpenAIModelsURL(prefs.openAIBaseURL) != nil
        let syncedMessage: String? = !catalog.openAIModels.isEmpty
            ? "已获取 \(catalog.openAIModels.count) 个模型，可选或直接输入"
            : nil

        TextField("Base URL", text: openAIBaseURLBinding, prompt: Text("https://api.example.com/v1"))
            .textFieldStyle(.roundedBorder)
            .onSubmit {
                viewModel.refreshRecapOpenAIModels(force: true)
            }

        SecureField("API Key", text: openAIAPIKeyBinding, prompt: Text("sk-..."))
            .textFieldStyle(.roundedBorder)
            .onSubmit {
                viewModel.refreshRecapOpenAIModels(force: true)
            }

        LabeledContent {
            HStack(spacing: 6) {
                TextField("", text: openAIModelBinding, prompt: Text(SessionRecapPreferences.defaultOpenAIModel))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)

                if !catalog.openAIModels.isEmpty {
                    openAIModelPickerMenu(options: catalog.openAIModels, currentModel: prefs.openAIModel)
                }

                modelRefreshButton(
                    isLoading: catalog.isLoadingOpenAIModels,
                    isDisabled: !hasValidURL,
                    helpText: hasValidURL ? "从兼容接口获取模型列表" : "请先填写有效的 Base URL"
                ) {
                    viewModel.refreshRecapOpenAIModels(force: true)
                }
            }
        } label: {
            modelFieldLabel(
                title: "模型名称",
                loadingText: "正在获取模型列表…",
                isLoading: catalog.isLoadingOpenAIModels,
                errorMessage: catalog.openAIModelsError,
                successMessage: syncedMessage
            )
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

    func openAIModelPickerMenu(options: [RecapModelOption], currentModel: String) -> some View {
        let trimmedCurrent = currentModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return Menu("选择") {
            ForEach(options) { option in
                Button {
                    viewModel.setRecapOpenAIModel(option.id)
                } label: {
                    if option.id == trimmedCurrent {
                        Label(option.displayName, systemImage: "checkmark")
                    } else {
                        Text(option.displayName)
                    }
                }
            }
        }
        .controlSize(.small)
        .fixedSize()
    }

    func agyModelDisplayTitle(_ option: RecapModelOption) -> String {
        if option.id == SessionRecapPreferences.defaultAgyModel {
            return "\(option.displayName)（推荐 · 独立额度）"
        }
        return option.displayName
    }

    var pregenerateToggleRow: some View {
        Toggle(isOn: pregenerateBinding) {
            VStack(alignment: .leading, spacing: 2) {
                Text("对话变空闲后后台静默预生成")
                Text("生成耗时隐藏在后台，下次切入该会话时 0ms 秒出")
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
                            Text("测试中…")
                        }
                    } else {
                        Text("测试连通")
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

                Text("已缓存 \(viewModel.recapCachedCount) 条")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button("清空缓存") {
                    viewModel.clearRecapCache()
                }
                .controlSize(.small)
                .disabled(viewModel.recapCachedCount == 0)
            }
        }
    }
}
