import AgyPulseCore
import Foundation

/// OverlayViewModel 的 Recap Codex CLI 路径探测、本地模型目录同步与自愈切换扩展
public extension OverlayViewModel {
    /// 检测当前配置或本机环境中的 `codex` CLI 可执行文件路径
    var detectedCodexCLIPath: String? {
        SessionRecapCodexSupport.resolveCodexExecutablePath(configuredPath: recapPreferences.codexCLIPath)
    }

    /// 供设置页下拉菜单展示的 Codex 模型清单（已按经济梯队排序并无损保留未知历史选择）
    var resolvedRecapCodexModelOptions: [RecapModelOption] {
        SessionRecapCodexSupport.resolvedCodexModels(
            cached: recapModelCatalog.codexModels,
            selectedModelId: recapPreferences.codexModel
        )
    }

    /// 更新自定义 Codex CLI 可执行文件路径
    func setRecapCodexCLIPath(_ path: String) {
        guard recapPreferences.codexCLIPath != path else { return }
        recapPreferences.codexCLIPath = path
        recapConnectionTestMessage = nil
        recapConnectionTestSucceeded = nil
        clearRecapFailureBackoffs()
        recapPreferencesStore.save(recapPreferences)
    }

    /// 更新 Codex CLI 使用的总结模型
    func setRecapCodexModel(_ model: String) {
        guard recapPreferences.codexModel != model else { return }
        recapPreferences.codexModel = model
        recapModelCatalog.codexAutoSwitchedNotice = nil
        recapModelCatalog.codexModelsError = nil
        clearRecapFailureBackoffs()
        recapPreferencesStore.save(recapPreferences)
    }

    /// 读取本机 `~/.codex/models_cache.json` 可用模型列表，并自动推荐并对齐最经济可用模型
    func refreshRecapCodexModels(force: Bool = false) {
        let detectedPath = detectedCodexCLIPath
        if !force,
           recapModelCatalog.lastLoadedCodexPath == detectedPath,
           !recapModelCatalog.codexModels.isEmpty {
            return
        }

        recapModelCatalog.isLoadingCodexModels = true
        let models = SessionRecapCodexSupport.loadLocalCodexModels()
        recapModelCatalog.isLoadingCodexModels = false
        recapModelCatalog.lastLoadedCodexPath = detectedPath

        if models.isEmpty {
            recapModelCatalog.codexModels = []
            recapModelCatalog.codexAutoSwitchedNotice = nil
            recapModelCatalog.codexModelsError = L10n.tr(
                "未读取到本地 Codex 模型缓存（使用内置列表）",
                en: "Local Codex model cache not found (using built-in list)"
            )
            return
        }

        recapModelCatalog.codexModels = models
        recapModelCatalog.codexModelsError = nil
        reconcileRetiredCodexModelIfNeeded(availableModels: models)
    }
}

extension OverlayViewModel {
    /// 若当前已选 Codex 模型不在实时目录中，自动切换至首位最经济可用模型
    func reconcileRetiredCodexModelIfNeeded(availableModels: [RecapModelOption]) {
        guard let lowestCost = availableModels.first else { return }
        let trimmed = recapPreferences.codexModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let current = trimmed.isEmpty ? SessionRecapPreferences.defaultCodexModel : trimmed

        if availableModels.contains(where: { $0.id == current }) {
            recapModelCatalog.codexAutoSwitchedNotice = nil
            return
        }

        recapPreferences.codexModel = lowestCost.id
        recapPreferencesStore.save(recapPreferences)
        recapModelCatalog.codexAutoSwitchedNotice = L10n.tr(
            "原模型 \(current) 不可用，已自动切换至 \(lowestCost.displayName)",
            en: "Model \(current) unavailable; switched to \(lowestCost.displayName)"
        )
    }

    /// 运行时确认 Codex 模型不可用且自动切换到可用模型后同步更新偏好设置
    func applyRuntimeCodexFallbackResult(_ result: SessionRecapGenerationResult) {
        guard let retiredId = result.retiredPrimaryModelId,
              result.usedModelId != retiredId else {
            return
        }
        let nextName = recapModelCatalog.codexModels.first(where: { $0.id == result.usedModelId })?.displayName
            ?? result.usedModelId
        recapPreferences.codexModel = result.usedModelId
        recapPreferencesStore.save(recapPreferences)
        recapModelCatalog.codexModelsError = nil
        recapModelCatalog.codexAutoSwitchedNotice = L10n.tr(
            "原模型 \(retiredId) 不可用，已自动切换至 \(nextName)",
            en: "Model \(retiredId) unavailable; switched to \(nextName)"
        )
    }
}
