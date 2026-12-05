import AgyPulseCore
import Foundation

/// 设置页 Recap 可用模型列表及加载状态
public struct RecapModelCatalogState: Equatable, Sendable {
    public var agyModels: [RecapModelOption]
    public var isLoadingAgyModels: Bool = false
    public var agyModelsError: String?
    public var agyAutoSwitchedNotice: String?
    public var lastLoadedAgyPath: String?

    public var codexModels: [RecapModelOption] = []
    public var isLoadingCodexModels: Bool = false
    public var codexModelsError: String?
    public var codexAutoSwitchedNotice: String?
    public var lastLoadedCodexPath: String?

    public var openAIModels: [RecapModelOption] = []
    public var isLoadingOpenAIModels: Bool = false
    public var openAIModelsError: String?
    public var lastLoadedOpenAIFingerprint: String?

    public init(agyModels: [RecapModelOption] = []) {
        self.agyModels = agyModels
    }
}

/// 封装模型拉取异步任务，避免扩展 OverlayViewModel 主文件的存储属性数
struct RecapModelFetchTasks {
    var agyTask: Task<Void, Never>?
    var openAITask: Task<Void, Never>?

    mutating func cancelAll() {
        agyTask?.cancel()
        openAITask?.cancel()
        agyTask = nil
        openAITask = nil
    }
}

/// OverlayViewModel 的 Recap 可用模型发现、缓存同步与防抖刷新扩展
public extension OverlayViewModel {
    /// 用于设置页下拉菜单的 `agy` 模型列表（缓存优先，空缓存回退内置列表并保留当前未知值）
    var resolvedRecapAgyModelOptions: [RecapModelOption] {
        SessionRecapModelDiscovery.resolvedAgyModels(
            cached: recapModelCatalog.agyModels,
            selectedModelId: recapPreferences.agyModel
        )
    }

    /// 设置是否在模型下架或额度告急时自动顺延退备
    func setRecapAgyAutoFallbackEnabled(_ enabled: Bool) {
        guard recapPreferences.agyAutoFallbackEnabled != enabled else { return }
        recapPreferences.agyAutoFallbackEnabled = enabled
        recapConnectionTestMessage = nil
        recapConnectionTestSucceeded = nil
        recapPreferencesStore.save(recapPreferences)
        if !recapModelCatalog.agyModels.isEmpty {
            reconcileRetiredAgyModelIfNeeded(availableModels: recapModelCatalog.agyModels)
        }
    }

    /// 供设置页开关副标题展示的当前 `agy` 模型编排/顺延链路摘要
    var recapAgyFallbackPreviewText: String {
        let plan = SessionRecapModelOrchestrator.planExecution(
            preferredModelId: recapPreferences.agyModel,
            availableModels: recapModelCatalog.agyModels,
            quotas: snapshot.quotas,
            autoFallbackEnabled: recapPreferences.agyAutoFallbackEnabled,
            cooledDownModelIds: SessionRecapModelCooldownStore.shared.activeCooledDownModelIds()
        )
        return SessionRecapModelOrchestrator.formatFallbackChainPreview(
            plan: plan,
            availableModels: recapModelCatalog.agyModels
        )
    }

    /// 根据当前选择的 Recap 总结引擎自动触发模型列表刷新
    func scheduleRecapModelsAutoRefresh(debounceMs: UInt64 = 0) {
        switch recapPreferences.engineMode {
        case .antigravityCLI:
            refreshRecapAgyModels(force: false, debounceMs: debounceMs)
        case .codexCLI:
            refreshRecapCodexModels(force: false)
        case .openAICompatible:
            refreshRecapOpenAIModels(force: false, debounceMs: debounceMs)
        case .localOnly:
            break
        }
    }

    /// 刷新本机 `agy models` 可用模型列表（带路径去重与防抖）
    func refreshRecapAgyModels(force: Bool = false, debounceMs: UInt64 = 0) {
        guard let detectedPath = detectedAgyCLIPath else {
            recapModelFetchTasks.agyTask?.cancel()
            recapModelFetchTasks.agyTask = nil
            recapModelCatalog.isLoadingAgyModels = false
            recapModelCatalog.agyModelsError = nil
            recapModelCatalog.lastLoadedAgyPath = nil
            return
        }
        if !force,
           recapModelCatalog.lastLoadedAgyPath == detectedPath,
           !recapModelCatalog.agyModels.isEmpty {
            return
        }

        recapModelFetchTasks.agyTask?.cancel()
        let configuredPath = recapPreferences.agyCLIPath
        if debounceMs == 0 {
            recapModelCatalog.isLoadingAgyModels = true
            recapModelCatalog.agyModelsError = nil
        }

        recapModelFetchTasks.agyTask = Task { @MainActor [weak self] in
            if debounceMs > 0 {
                try? await Task.sleep(nanoseconds: debounceMs * 1_000_000)
                guard !Task.isCancelled, let self else { return }
                self.recapModelCatalog.isLoadingAgyModels = true
                self.recapModelCatalog.agyModelsError = nil
            }
            guard let self else { return }
            do {
                let models = try await SessionRecapModelDiscovery.fetchAgyModels(configuredPath: configuredPath)
                guard !Task.isCancelled else { return }
                self.recapModelCatalog.agyModels = models
                self.recapModelCatalog.lastLoadedAgyPath = detectedPath
                self.recapModelCatalog.agyModelsError = nil
                self.recapModelCatalog.isLoadingAgyModels = false
                self.recapModelCacheStore.saveAgyModels(models)
                self.reconcileRetiredAgyModelIfNeeded(availableModels: models)
            } catch {
                guard !Task.isCancelled else { return }
                self.recapModelCatalog.isLoadingAgyModels = false
                self.recapModelCatalog.agyModelsError = Self.conciseRecapModelError(error)
            }
            self.recapModelFetchTasks.agyTask = nil
        }
    }

    /// 刷新 OpenAI 兼容 `/models` 可用模型列表（自动清空旧接口串台结果并支持防抖）
    func refreshRecapOpenAIModels(force: Bool = false, debounceMs: UInt64 = 0) {
        let baseURL = recapPreferences.openAIBaseURL
        let apiKey = recapOpenAIAPIKey
        guard let modelsURL = SessionRecapModelDiscovery.normalizeOpenAIModelsURL(baseURL) else {
            recapModelFetchTasks.openAITask?.cancel()
            recapModelFetchTasks.openAITask = nil
            recapModelCatalog.isLoadingOpenAIModels = false
            recapModelCatalog.openAIModels = []
            recapModelCatalog.lastLoadedOpenAIFingerprint = nil
            recapModelCatalog.openAIModelsError = force
                ? L10n.tr("请先填写有效的 Base URL", en: "Please enter a valid Base URL")
                : nil
            return
        }

        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let fingerprint = "\(modelsURL.absoluteString)\n\(trimmedKey)"
        if !force,
           recapModelCatalog.lastLoadedOpenAIFingerprint == fingerprint,
           !recapModelCatalog.openAIModels.isEmpty {
            return
        }
        if recapModelCatalog.lastLoadedOpenAIFingerprint != fingerprint {
            recapModelCatalog.openAIModels = []
            recapModelCatalog.lastLoadedOpenAIFingerprint = nil
        }

        recapModelFetchTasks.openAITask?.cancel()
        if debounceMs == 0 {
            recapModelCatalog.isLoadingOpenAIModels = true
            recapModelCatalog.openAIModelsError = nil
        }
        recapModelFetchTasks.openAITask = makeOpenAIModelsFetchTask(
            baseURL: baseURL,
            apiKey: apiKey,
            fingerprint: fingerprint,
            debounceMs: debounceMs
        )
    }

    /// 应用本地模型服务预设（Ollama / LM Studio / MLX）并立刻拉取可用模型列表
    func applyLocalOpenAIPreset(_ preset: LocalOpenAIEndpointPreset) {
        recapPreferences.openAIBaseURL = preset.baseURL
        recapConnectionTestMessage = nil
        recapConnectionTestSucceeded = nil
        recapPreferencesStore.save(recapPreferences)
        refreshRecapOpenAIModels(force: true)
    }

    /// 自动探测本机运行中的 OpenAI 兼容本地服务（Ollama / LM Studio / MLX），命中后自动填充端点与可用模型
    func probeAndSelectLocalOpenAIService() {
        recapModelFetchTasks.openAITask?.cancel()
        recapModelCatalog.isLoadingOpenAIModels = true
        recapModelCatalog.openAIModelsError = nil
        recapConnectionTestMessage = nil
        recapConnectionTestSucceeded = nil

        recapModelFetchTasks.openAITask = Task { @MainActor [weak self] in
            let hit = await SessionRecapModelDiscovery.probeLocalOpenAIService()
            guard !Task.isCancelled, let self else { return }
            self.recapModelCatalog.isLoadingOpenAIModels = false
            self.recapModelFetchTasks.openAITask = nil
            guard let hit else {
                self.recapModelCatalog.openAIModelsError = L10n.tr(
                    "未检测到运行中的本地模型服务（Ollama / LM Studio / MLX）",
                    en: "No running local model service detected (Ollama / LM Studio / MLX)"
                )
                return
            }
            self.recapPreferences.openAIBaseURL = hit.preset.baseURL
            if !hit.models.contains(where: { $0.id == self.recapPreferences.openAIModel }),
               let firstModel = hit.models.first {
                self.recapPreferences.openAIModel = firstModel.id
            }
            self.recapPreferencesStore.save(self.recapPreferences)
            self.recapModelCatalog.openAIModels = hit.models
            self.recapModelCatalog.openAIModelsError = nil
            if let modelsURL = SessionRecapModelDiscovery.normalizeOpenAIModelsURL(hit.preset.baseURL) {
                let cleanKey = self.recapOpenAIAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
                self.recapModelCatalog.lastLoadedOpenAIFingerprint = "\(modelsURL.absoluteString)\n\(cleanKey)"
            }
        }
    }
}

private extension OverlayViewModel {
    func makeOpenAIModelsFetchTask(
        baseURL: String,
        apiKey: String,
        fingerprint: String,
        debounceMs: UInt64
    ) -> Task<Void, Never> {
        Task { @MainActor [weak self] in
            if debounceMs > 0 {
                try? await Task.sleep(nanoseconds: debounceMs * 1_000_000)
                guard !Task.isCancelled, let self else { return }
                self.recapModelCatalog.isLoadingOpenAIModels = true
                self.recapModelCatalog.openAIModelsError = nil
            }
            guard let self else { return }
            do {
                let models = try await SessionRecapModelDiscovery.fetchOpenAIModels(
                    baseURL: baseURL,
                    apiKey: apiKey
                )
                guard !Task.isCancelled else { return }
                self.recapModelCatalog.openAIModels = models
                self.recapModelCatalog.lastLoadedOpenAIFingerprint = fingerprint
                self.recapModelCatalog.openAIModelsError = nil
                self.recapModelCatalog.isLoadingOpenAIModels = false
            } catch {
                guard !Task.isCancelled else { return }
                self.recapModelCatalog.isLoadingOpenAIModels = false
                let detail = Self.conciseRecapModelError(error)
                self.recapModelCatalog.openAIModelsError = L10n.tr(
                    "未能获取模型列表（\(detail)），可直接手动输入",
                    en: "Failed to fetch models (\(detail)); enter manually"
                )
            }
            self.recapModelFetchTasks.openAITask = nil
        }
    }
}

extension OverlayViewModel {
    /// 当服务端最新模型列表不再包含当前所选模型时，按开关决定自动顺延自愈或显式告警
    func reconcileRetiredAgyModelIfNeeded(availableModels: [RecapModelOption]) {
        guard !availableModels.isEmpty else { return }
        let trimmed = recapPreferences.agyModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let current = trimmed.isEmpty ? SessionRecapPreferences.defaultAgyModel : trimmed
        let knownIds = Set(availableModels.map(\.id))

        if knownIds.contains(current) {
            recapModelCatalog.agyAutoSwitchedNotice = nil
            return
        }

        if recapPreferences.agyAutoFallbackEnabled {
            let plan = SessionRecapModelOrchestrator.planExecution(
                preferredModelId: current,
                availableModels: availableModels,
                quotas: snapshot.quotas,
                autoFallbackEnabled: true,
                cooledDownModelIds: SessionRecapModelCooldownStore.shared.activeCooledDownModelIds()
            )
            if let nextId = plan.candidates.first, nextId != current {
                let nextName = availableModels.first(where: { $0.id == nextId })?.displayName ?? nextId
                recapPreferences.agyModel = nextId
                recapPreferencesStore.save(recapPreferences)
                recapModelCatalog.agyModelsError = nil
                recapModelCatalog.agyAutoSwitchedNotice = L10n.tr(
                    "原模型 \(current) 已下架，已自动切换至 \(nextName)",
                    en: "Model \(current) retired; switched to \(nextName)"
                )
            }
        } else {
            recapModelCatalog.agyAutoSwitchedNotice = nil
            recapModelCatalog.agyModelsError = L10n.tr(
                "所选模型 \(current) 已不在可用列表，请切换模型或开启自动顺延",
                en: "Model \(current) unavailable; select another or enable fallback"
            )
        }
    }

    /// 运行时确认原模型已下架时，按当前引擎类型把偏好配置自愈切换至可用模型
    func applyRuntimeAgyFallbackResult(_ result: SessionRecapGenerationResult) {
        if recapPreferences.engineMode == .codexCLI {
            applyRuntimeCodexFallbackResult(result)
            return
        }
        guard recapPreferences.engineMode == .antigravityCLI,
              recapPreferences.agyAutoFallbackEnabled,
              let retiredId = result.retiredPrimaryModelId,
              result.usedModelId != retiredId else {
            return
        }
        let nextName = recapModelCatalog.agyModels.first(where: { $0.id == result.usedModelId })?.displayName
            ?? result.usedModelId
        recapPreferences.agyModel = result.usedModelId
        recapPreferencesStore.save(recapPreferences)
        recapModelCatalog.agyModelsError = nil
        recapModelCatalog.agyAutoSwitchedNotice = L10n.tr(
            "原模型 \(retiredId) 已下架，已自动切换至 \(nextName)",
            en: "Model \(retiredId) retired; switched to \(nextName)"
        )
    }
}

private extension OverlayViewModel {
    static func conciseRecapModelError(_ error: Error) -> String {
        if let recapError = error as? SessionRecapError {
            switch recapError {
            case .networkFailure(let detail):
                return detail
            case .agyExecutionFailed(let detail):
                return detail.isEmpty ? L10n.tr("CLI 执行失败", en: "CLI execution failed") : detail
            case .emptyResponse:
                return L10n.tr("未返回可用模型", en: "No available models returned")
            default:
                return recapError.localizedDescription
            }
        }
        return error.localizedDescription
    }
}
