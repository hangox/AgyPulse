import AgyPulseCore
import Foundation

/// OverlayViewModel 的静态会话切换回顾（Recap）调度、空闲后台预生成与设置持久化扩展
public extension OverlayViewModel {
    /// 切换 Recap 总开关
    func setRecapEnabled(_ enabled: Bool) {
        guard recapPreferences.isEnabled != enabled else { return }
        if !enabled { unified.recap.clear() }
        recapPreferences.isEnabled = enabled
        recapPreferencesStore.save(recapPreferences)
    }

    /// 切换 Recap 推理引擎（agy CLI / codex CLI / OpenAI 兼容接口 / 仅本地）
    func setRecapEngineMode(_ mode: SessionRecapEngineMode) {
        guard recapPreferences.engineMode != mode else { return }
        recapPreferences.engineMode = mode
        recapConnectionTestMessage = nil
        recapConnectionTestSucceeded = nil
        clearRecapFailureBackoffs()
        recapPreferencesStore.save(recapPreferences)
        if mode == .codexCLI {
            refreshRecapCodexModels(force: false)
        }
    }

    /// 更新自定义 agy CLI 路径
    func setRecapAgyCLIPath(_ path: String) {
        guard recapPreferences.agyCLIPath != path else { return }
        recapPreferences.agyCLIPath = path
        clearRecapFailureBackoffs()
        recapPreferencesStore.save(recapPreferences)
    }

    /// 更新 agy CLI 总结模型名称并清除对应模型的历史冷却/告警状态
    func setRecapAgyModel(_ model: String) {
        guard recapPreferences.agyModel != model else { return }
        recapPreferences.agyModel = model
        recapModelCatalog.agyAutoSwitchedNotice = nil
        recapModelCatalog.agyModelsError = nil
        SessionRecapModelCooldownStore.shared.clear(modelId: model)
        clearRecapFailureBackoffs()
        recapPreferencesStore.save(recapPreferences)
    }

    /// 更新 OpenAI 兼容接口 Base URL
    func setRecapOpenAIBaseURL(_ url: String) {
        guard recapPreferences.openAIBaseURL != url else { return }
        recapPreferences.openAIBaseURL = url
        recapPreferencesStore.save(recapPreferences)
    }

    /// 更新 OpenAI 兼容接口模型名称
    func setRecapOpenAIModel(_ model: String) {
        guard recapPreferences.openAIModel != model else { return }
        recapPreferences.openAIModel = model
        recapPreferencesStore.save(recapPreferences)
    }

    /// 更新并安全落盘 OpenAI API Key（0600 权限独立文件）
    func setRecapOpenAIAPIKey(_ apiKey: String) {
        guard recapOpenAIAPIKey != apiKey else { return }
        recapOpenAIAPIKey = apiKey
        recapSecretStore.saveOpenAIAPIKey(apiKey)
    }

    /// 切换是否在对话结束变空闲时后台静默预生成 Recap
    func setRecapPregenerateOnIdle(_ enabled: Bool) {
        guard recapPreferences.pregenerateOnIdle != enabled else { return }
        recapPreferences.pregenerateOnIdle = enabled
        recapPreferencesStore.save(recapPreferences)
    }

    /// 更新静态会话 Recap 气泡停留策略（直到发出新消息 / 固定秒数）
    func setRecapHoldOption(_ option: SessionRecapHoldOption) {
        let nextMode: SessionRecapDismissMode = option == .untilFirstMessage ? .untilFirstMessage : .fixedDuration
        let nextHoldSec = option.fixedSeconds ?? recapPreferences.holdDurationSec
        guard recapPreferences.dismissMode != nextMode
            || abs(recapPreferences.holdDurationSec - nextHoldSec) > 0.01 else {
            return
        }
        recapPreferences.dismissMode = nextMode
        recapPreferences.holdDurationSec = SessionRecapPreferences.clampHoldDuration(nextHoldSec)
        recapPreferencesStore.save(recapPreferences)
    }

    /// 更新静态会话 Recap 卡片停留时长（秒）并切至固定时长模式
    func setRecapHoldDuration(_ seconds: Double) {
        let clamped = SessionRecapPreferences.clampHoldDuration(seconds)
        guard recapPreferences.dismissMode != .fixedDuration
            || abs(recapPreferences.holdDurationSec - clamped) > 0.01 else {
            return
        }
        recapPreferences.dismissMode = .fixedDuration
        recapPreferences.holdDurationSec = clamped
        recapPreferencesStore.save(recapPreferences)
    }

    /// 清空所有落盘 Recap 缓存
    func clearRecapCache() {
        unified.recap.clear()
        recapCacheStore.clearAll()
        recapRuntimeState.lastSuccessUptimeBySession.removeAll()
        recapCachedCount = recapCacheStore.entryCount()
    }

    /// 主动关闭当前水滴头顶会话回顾卡（仅关闭本次展示，底层异步缓存可继续落盘且下次切会话仍正常触发）
    func dismissDisplayedRecapHint() {
        taskHintFeed.dismissSessionSwitchHint()
        syncTaskHintDisplay()
    }

    /// 在设置页测试当前 Recap 推理引擎连通性
    func testRecapConnection() {
        guard !isTestingRecapConnection else { return }
        isTestingRecapConnection = true
        recapConnectionTestMessage = nil
        recapConnectionTestSucceeded = nil
        clearRecapFailureBackoffs()
        let prefs = recapPreferences
        let key = recapOpenAIAPIKey
        let agyModels = recapModelCatalog.agyModels
        let codexModels = recapModelCatalog.codexModels
        let quotas = snapshot.quotas

        Task { @MainActor [weak self] in
            let result = await SessionRecapGenerator.testConnection(
                preferences: prefs,
                apiKey: key,
                availableAgyModels: agyModels,
                quotas: quotas,
                availableCodexModels: codexModels
            )
            guard let self else { return }
            self.isTestingRecapConnection = false
            switch result {
            case .success(let summary):
                self.recapConnectionTestSucceeded = true
                self.recapConnectionTestMessage = summary
                if prefs.engineMode == .openAICompatible, self.recapModelCatalog.openAIModels.isEmpty {
                    self.refreshRecapOpenAIModels(force: false)
                }
            case .failure(let error):
                self.recapConnectionTestSucceeded = false
                self.recapConnectionTestMessage = error.localizedDescription
            }
        }
    }
}

extension OverlayViewModel {
    /// 切到新会话时触发静态回顾卡片（空白/关闭同步 0ms；其余后台提取上下文不阻塞主线程）
    func handleSessionSwitchedForRecap(
        snapshot fetched: TelemetrySnapshot,
        sessionKey: String,
        token: Int
    ) {
        unified.recap.dismiss()
        unified.recap.manual = false
        recapExtractionTask?.cancel()
        recapExtractionTask = nil
        recapGenerationTask?.cancel()
        recapGenerationTask = nil
        recapIdlePregenTask?.cancel()
        recapIdlePregenTask = nil

        let nowUptime = ProcessInfo.processInfo.systemUptime
        let blankCompactTitle = resolveCompactSwitchTitle(snapshot: fetched)
        let convId = fetched.conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard recapPreferences.isEnabled, fetched.stats.exists, !convId.isEmpty else {
            taskHintFeed.triggerSessionSwitchHint(
                sessionKey: sessionKey,
                title: blankCompactTitle,
                token: token,
                nowSec: nowUptime
            )
            return
        }

        scheduleAsyncRecapExtraction(
            snapshot: fetched,
            sessionKey: sessionKey,
            token: token,
            blankCompactTitle: blankCompactTitle
        )
    }

    /// 监听对话从活跃运行态切回空闲（稳定 3.5s 后），静默在后台预生成并写入 Recap 缓存
    func observeActivityForRecapPregeneration(snapshot current: TelemetrySnapshot) {
        let convId = current.conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !convId.isEmpty, current.stats.exists else { return }

        let prevState = recapRuntimeState.lastObservedActivityStateBySession[convId]
        let nextState = current.stats.liveActivity.state
        recapRuntimeState.lastObservedActivityStateBySession[convId] = nextState
        if recapRuntimeState.lastObservedActivityStateBySession.count > 30 {
            recapRuntimeState.lastObservedActivityStateBySession = [convId: nextState]
        }

        guard recapPreferences.isEnabled,
              recapPreferences.pregenerateOnIdle,
              recapPreferences.engineMode != .localOnly,
              let prevState,
              prevState != .idle,
              nextState == .idle else {
            return
        }

        scheduleIdlePregeneration(for: convId)
    }
}

extension OverlayViewModel {
    struct SwitchRecapPresentationRequest {
        let sessionKey: String
        let token: Int
        let baselineStepIdx: Int
        let nowEpoch: Double
        let allowAsyncGeneration: Bool
    }
    func resolveCompactSwitchTitle(snapshot fetched: TelemetrySnapshot) -> String {
        guard fetched.conversationId.isEmpty else {
            return fetched.conversationTitle
        }
        if let modelLabel = fetched.preselectedModelLabel {
            let short = TelemetryCopyFormatter.shortModelTag(modelLabel)
            if !short.isEmpty, short != "-" {
                return L10n.tr("新会话 · 预选 \(short)", en: "New Session · \(short)")
            }
        }
        return L10n.tr("新会话", en: "New Session")
    }

    func presentInitialRecapOrFallback(
        context: SessionRecapContext,
        request: SwitchRecapPresentationRequest
    ) {
        let nowUptime = ProcessInfo.processInfo.systemUptime
        let holdSec = recapPreferences.effectiveHoldDurationSec
        let manual = isUnified && unified.recap.manual
        unified.recap.manual = false
        if !manual, recapPreferences.engineMode != .localOnly,
           let cached = recapCacheStore.lookup(conversationId: context.conversationId, lastStepIdx: context.lastStepIdx) {
            let payload = SessionRecapContextExtractor.makeNarrativePayload(
                from: context,
                summary: cached.summary,
                nowEpochSec: request.nowEpoch
            )
            receiveUnifiedRecap(payload, conversationId: context.conversationId)
            taskHintFeed.triggerSessionSwitchHint(
                sessionKey: request.sessionKey,
                title: context.title,
                token: request.token,
                nowSec: nowUptime,
                recapPayload: payload,
                holdSec: holdSec,
                baselineStepIdx: request.baselineStepIdx
            )
            return
        }

        let shouldGenerateAsync = manual ? recapPreferences.engineMode != .localOnly
            : request.allowAsyncGeneration && shouldLaunchAsyncRecap(
                conversationId: context.conversationId, lastStepIdx: context.lastStepIdx
            )
        let fallbackPayload = SessionRecapContextExtractor.makeLocalFallbackPayload(
            from: context,
            nowEpochSec: request.nowEpoch,
            isLoading: shouldGenerateAsync
        )
        receiveUnifiedRecap(fallbackPayload, conversationId: context.conversationId)
        taskHintFeed.triggerSessionSwitchHint(
            sessionKey: request.sessionKey,
            title: context.title,
            token: request.token,
            nowSec: nowUptime,
            recapPayload: fallbackPayload,
            holdSec: holdSec,
            baselineStepIdx: request.baselineStepIdx
        )
        if shouldGenerateAsync {
            launchAsyncRecapGeneration(context: context, sessionKey: request.sessionKey, manual: manual)
        }
    }

    private static let sessionSwitchRecapDebounceNs: UInt64 = 1_500_000_000
    private static let idlePregenerationDelayNs: UInt64 = 45_000_000_000

    func launchAsyncRecapGeneration(context: SessionRecapContext, sessionKey: String, manual: Bool = false) {
        let token = sessionSwitchToken
        let prefs = recapPreferences
        let key = recapOpenAIAPIKey
        let agyModels = recapModelCatalog.agyModels
        let codexModels = recapModelCatalog.codexModels
        let quotas = snapshot.quotas
        recapGenerationTask = Task { @MainActor [weak self] in
            defer { if !Task.isCancelled { self?.recapGenerationTask = nil } }
            // 切会话驻留 1.5s 防抖：快速连点翻找会话时只展示 0ms 本地兜底，不连续冷启动 CLI 子进程
            try? await Task.sleep(nanoseconds: Self.sessionSwitchRecapDebounceNs)
            guard !Task.isCancelled, let self, self.lastObservedSessionKey == sessionKey,
                  self.sessionSwitchToken == token, self.snapshot.conversationId == context.conversationId,
                  self.snapshot.stats.liveActivity.state == .idle,
                  manual || self.isUnified || self.taskHintFeed.needsRecapGeneration(
                      sessionKey: sessionKey, token: token, nowSec: ProcessInfo.processInfo.systemUptime
                  ) else { return }
            do {
                guard self.recapPreferences.isEnabled, self.recapPreferences.engineMode == prefs.engineMode,
                      manual || self.shouldLaunchAsyncRecap(conversationId: context.conversationId, lastStepIdx: context.lastStepIdx),
                      manual || self.recapCacheStore.lookup(conversationId: context.conversationId, lastStepIdx: context.lastStepIdx) == nil
                else { throw CancellationError() }
                let result = try await SessionRecapGenerator.generateWithDetails(
                    context: context,
                    preferences: prefs,
                    apiKey: key,
                    availableAgyModels: agyModels,
                    quotas: quotas,
                    availableCodexModels: codexModels
                )
                guard !Task.isCancelled else { return }
                self.persistAndUpgradeSwitchRecap(result, context: context, sessionKey: sessionKey)
            } catch {
                guard !Task.isCancelled else { return }
                let isBusySkipped = (error as? SessionRecapError) == .agyBusySkipped
                if !(error is CancellationError) && !isBusySkipped {
                    self.recordFailedRecapAttempt(
                        conversationId: context.conversationId,
                        lastStepIdx: context.lastStepIdx
                    )
                }
                let settled = SessionRecapContextExtractor.makeLocalFallbackPayload(
                    from: context,
                    nowEpochSec: Date().timeIntervalSince1970,
                    isLoading: false
                )
                self.applyUpgradedRecapPayload(settled, sessionKey: sessionKey, conversationId: context.conversationId)
            }
        }
    }

    private func persistAndUpgradeSwitchRecap(
        _ result: SessionRecapGenerationResult,
        context: SessionRecapContext,
        sessionKey: String
    ) {
        applyRuntimeAgyFallbackResult(result)
        recordSuccessfulRecap(conversationId: context.conversationId)
        let nowEpoch = Date().timeIntervalSince1970
        let entry = SessionRecapCacheEntry(
            conversationId: context.conversationId,
            lastStepIdx: context.lastStepIdx,
            summary: result.summary,
            engineLabel: result.engineLabel,
            updatedAtEpochSec: nowEpoch
        )
        recapCacheStore.save(entry)
        recapCachedCount = recapCacheStore.entryCount()

        let upgraded = SessionRecapContextExtractor.makeNarrativePayload(
            from: context,
            summary: result.summary,
            nowEpochSec: nowEpoch
        )
        applyUpgradedRecapPayload(upgraded, sessionKey: sessionKey, conversationId: context.conversationId)
    }

    func applyUpgradedRecapPayload(
        _ payload: DropletRecapPayload,
        sessionKey: String,
        conversationId: String? = nil
    ) {
        guard lastObservedSessionKey == sessionKey,
              snapshot.stats.liveActivity.state == .idle else {
            return
        }
        if let conversationId, !conversationId.isEmpty, snapshot.conversationId != conversationId {
            return
        }
        receiveUnifiedRecap(payload, conversationId: conversationId)
        taskHintFeed.updateSessionSwitchHintIfMatching(
            sessionKey: sessionKey,
            recapPayload: payload,
            holdSec: recapPreferences.effectiveHoldDurationSec,
            nowSec: ProcessInfo.processInfo.systemUptime
        )
        syncTaskHintDisplay()
    }

    func scheduleIdlePregeneration(for conversationId: String) {
        recapIdlePregenTask?.cancel()
        recapIdlePregenTask = Task { @MainActor [weak self] in
            defer { if !Task.isCancelled { self?.recapIdlePregenTask = nil } }
            try? await Task.sleep(nanoseconds: Self.idlePregenerationDelayNs)
            guard !Task.isCancelled, let self else { return }
            await self.performIdlePregeneration(for: conversationId)
        }
    }
}
