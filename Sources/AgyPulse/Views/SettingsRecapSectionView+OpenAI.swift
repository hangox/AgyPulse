import AgyPulseCore
import SwiftUI

/// SettingsRecapSectionView 的 OpenAI 兼容 / 本地模型服务（Ollama / LM Studio / MLX）配置扩展
extension SettingsRecapSectionView {
    @ViewBuilder
    func openAIEngineRows(for prefs: SessionRecapPreferences) -> some View {
        let catalog = viewModel.recapModelCatalog
        let normalizedURL = SessionRecapModelDiscovery.normalizeOpenAIModelsURL(prefs.openAIBaseURL)
        let hasValidURL = normalizedURL != nil
        let isLocalEndpoint = normalizedURL.map { SessionRecapGenerator.isLocalOrPrivateNetworkEndpoint($0) } ?? false
        let syncedMessage: String? = !catalog.openAIModels.isEmpty
            ? L10n.tr(
                "已获取 \(catalog.openAIModels.count) 个模型，可选或直接输入",
                en: "Fetched \(catalog.openAIModels.count) models; pick or type"
            )
            : nil

        LabeledContent("Base URL") {
            HStack(spacing: 6) {
                TextField("", text: openAIBaseURLBinding, prompt: Text("http://127.0.0.1:11434/v1"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        viewModel.refreshRecapOpenAIModels(force: true)
                    }

                localEndpointPresetMenu
            }
        }

        SecureField(
            "API Key",
            text: openAIAPIKeyBinding,
            prompt: Text(
                isLocalEndpoint
                    ? L10n.tr("选填（本地服务可留空）", en: "Optional (blank for local)")
                    : "sk-..."
            )
        )
        .textFieldStyle(.roundedBorder)
        .onSubmit {
            viewModel.refreshRecapOpenAIModels(force: true)
        }

        openAIModelRow(prefs: prefs, catalog: catalog, hasValidURL: hasValidURL, syncedMessage: syncedMessage)
    }

    private var localEndpointPresetMenu: some View {
        Menu(L10n.tr("本地预设", en: "Local")) {
            ForEach(LocalOpenAIEndpointPreset.allPresets) { preset in
                Button(preset.name) {
                    viewModel.applyLocalOpenAIPreset(preset)
                }
            }
            Divider()
            Button(L10n.tr("自动探测本机服务", en: "Auto-Detect Local Service")) {
                viewModel.probeAndSelectLocalOpenAIService()
            }
        }
        .controlSize(.small)
        .fixedSize()
        .disabled(viewModel.recapModelCatalog.isLoadingOpenAIModels)
    }

    private func openAIModelRow(
        prefs: SessionRecapPreferences,
        catalog: RecapModelCatalogState,
        hasValidURL: Bool,
        syncedMessage: String?
    ) -> some View {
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
                    helpText: hasValidURL
                        ? L10n.tr("从兼容接口获取模型列表", en: "Fetch models from compatible endpoint")
                        : L10n.tr("请先填写有效的 Base URL", en: "Enter a valid Base URL first")
                ) {
                    viewModel.refreshRecapOpenAIModels(force: true)
                }
            }
        } label: {
            modelFieldLabel(
                title: L10n.tr("模型名称", en: "Model Name"),
                loadingText: L10n.tr("正在获取模型列表…", en: "Fetching models…"),
                isLoading: catalog.isLoadingOpenAIModels,
                errorMessage: catalog.openAIModelsError,
                successMessage: syncedMessage
            )
        }
    }

    private func openAIModelPickerMenu(options: [RecapModelOption], currentModel: String) -> some View {
        let trimmedCurrent = currentModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return Menu(L10n.tr("选择", en: "Select")) {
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
}
