import AgyPulseCore
import SwiftUI

/// SettingsRecapSectionView 的 Codex CLI 配置分区视图扩展
extension SettingsRecapSectionView {
    @ViewBuilder
    func codexEngineRows(for prefs: SessionRecapPreferences) -> some View {
        let detectedPath = SessionRecapCodexSupport.resolveCodexExecutablePath(configuredPath: prefs.codexCLIPath)
        codexDetectionAndPathRows(detectedPath: detectedPath)
        codexModelPickerRow(detectedPath: detectedPath)
    }

    @ViewBuilder
    private func codexDetectionAndPathRows(detectedPath: String?) -> some View {
        LabeledContent(L10n.tr("CLI 检测", en: "CLI Detection")) {
            if let detectedPath {
                Label(L10n.tr("已就绪", en: "Ready"), systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
                    .help(detectedPath)
            } else {
                Label(L10n.tr("未找到 codex", en: "codex Not Found"), systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }

        TextField(
            L10n.tr("CLI 路径（留空自动探测）", en: "CLI Path (auto-detect if blank)"),
            text: codexPathBinding,
            prompt: Text("~/.nvm/versions/node/.../bin/codex")
        )
            .textFieldStyle(.roundedBorder)
            .onSubmit {
                viewModel.refreshRecapCodexModels(force: true)
            }
    }

    private func codexModelPickerRow(detectedPath: String?) -> some View {
        let catalog = viewModel.recapModelCatalog
        let options = viewModel.resolvedRecapCodexModelOptions
        let recommendedModelId = SessionRecapCodexSupport.recommendedLowestCostModelId(in: options)
        let syncedMessage: String? = catalog.codexAutoSwitchedNotice
            ?? (!catalog.codexModels.isEmpty
                ? L10n.tr("已加载 \(catalog.codexModels.count) 个本地可用模型", en: "Loaded \(catalog.codexModels.count) local models")
                : nil)

        return LabeledContent {
            HStack(spacing: 6) {
                Picker("", selection: codexModelPickerBinding) {
                    ForEach(options) { option in
                        Text(agyModelDisplayTitle(option, recommendedModelId: recommendedModelId)).tag(option.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)

                modelRefreshButton(
                    isLoading: catalog.isLoadingCodexModels,
                    isDisabled: detectedPath == nil && catalog.isLoadingCodexModels,
                    helpText: L10n.tr("重新读取本机 ~/.codex/models_cache.json 模型列表", en: "Reload local ~/.codex/models_cache.json models")
                ) {
                    viewModel.refreshRecapCodexModels(force: true)
                }
            }
        } label: {
            modelFieldLabel(
                title: L10n.tr("CLI 模型", en: "CLI Model"),
                loadingText: L10n.tr("正在读取本地模型列表…", en: "Loading local models…"),
                isLoading: catalog.isLoadingCodexModels,
                errorMessage: catalog.codexModelsError,
                successMessage: syncedMessage
            )
        }
    }
}
