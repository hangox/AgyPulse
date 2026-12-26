import AgyPulseCore
import Foundation

/// OverlayViewModel 的 Claude 周周期自动激活、状态评估与后台唤醒扩展
public extension OverlayViewModel {
    /// 设置是否开启 Claude 周周期自动激活（关闭时立即取消在途探测）
    func setClaudeWeeklyCycleEnabled(_ enabled: Bool) {
        guard claudeWeeklyCyclePreferences.isEnabled != enabled else { return }
        claudeWeeklyCyclePreferences.isEnabled = enabled
        claudeWeeklyCycleStore.save(claudeWeeklyCyclePreferences)
        if enabled {
            if !isClaudeWeeklyCyclePromptPending {
                evaluateClaudeWeeklyCycleIfNeeded(quotas: snapshot.quotas)
            }
        } else {
            cancelClaudeWeeklyCycleTask()
        }
    }

    /// 设置 Claude 周周期唤醒偏好模型 ID（空字符串表示自动选择最经济 Claude 模型）
    func setClaudeWeeklyCyclePreferredModel(_ modelId: String) {
        let trimmed = modelId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard claudeWeeklyCyclePreferences.preferredModelId != trimmed else { return }
        claudeWeeklyCyclePreferences.preferredModelId = trimmed
        claudeWeeklyCycleStore.save(claudeWeeklyCyclePreferences)
    }

    /// 控制老用户新功能提示期间是否暂缓自动激活（确认/关闭提示窗后解除并立即评估）
    func setClaudeWeeklyCyclePromptPending(_ pending: Bool) {
        guard isClaudeWeeklyCyclePromptPending != pending else { return }
        isClaudeWeeklyCyclePromptPending = pending
        if !pending && claudeWeeklyCyclePreferences.isEnabled {
            evaluateClaudeWeeklyCycleIfNeeded(quotas: snapshot.quotas)
        }
    }

    /// 当前供设置页展示的 Claude 周周期状态
    var claudeWeeklyCycleStatus: ClaudeWeeklyCycleStatus {
        ClaudeWeeklyCycleEvaluator.resolveStatus(
            preferences: claudeWeeklyCyclePreferences,
            quotas: snapshot.quotas,
            runtime: claudeWeeklyCycleRuntime
        )
    }

    /// 设置页唤醒模型下拉菜单可选的 Claude 模型列表（优先复用实时拉取缓存，空缓存兜底内置清单）
    var availableClaudeActivationModels: [RecapModelOption] {
        let source = recapModelCatalog.agyModels.isEmpty
            ? SessionRecapModelDiscovery.builtinAgyModels
            : recapModelCatalog.agyModels
        return ClaudeWeeklyCycleEvaluator.filterClaudeModels(from: source)
    }

    /// 手动触发一次 Claude 周周期激活探测（复位自动退避与尝试计数）
    func triggerManualClaudeWeeklyCycleActivation() {
        guard !claudeWeeklyCycleRuntime.isActivating else { return }
        claudeWeeklyCycleRuntime.resetAutoGuardForManualTrigger()
        startClaudeWeeklyCycleActivation(isManual: true)
    }
}

extension OverlayViewModel {
    /// 每次配额更新后以 O(n) 内存扫描判断是否需要唤醒 Claude 周周期（稳态零额外开销）
    func evaluateClaudeWeeklyCycleIfNeeded(quotas: [QuotaBucket]) {
        guard let bucket = ClaudeWeeklyCycleEvaluator.findClaudeWeeklyBucket(in: quotas) else {
            return
        }
        let now = Date()
        if !ClaudeWeeklyCycleEvaluator.isWeeklyBucketInactive(bucket, now: now) {
            if claudeWeeklyCycleRuntime.consecutiveFailures > 0
                || claudeWeeklyCycleRuntime.attemptsInCurrentInactiveWindow > 0
                || claudeWeeklyCycleRuntime.nextRetryAt != nil
                || claudeWeeklyCycleRuntime.lastErrorMessage != nil {
                claudeWeeklyCycleRuntime.markObservedActiveCycle()
            }
            return
        }
        guard ClaudeWeeklyCycleEvaluator.shouldTriggerAutoActivation(
            preferences: claudeWeeklyCyclePreferences,
            quotas: quotas,
            runtime: claudeWeeklyCycleRuntime,
            detectedAgyCLIPath: detectedAgyCLIPath,
            isPromptPending: isClaudeWeeklyCyclePromptPending,
            now: now
        ) else {
            return
        }
        startClaudeWeeklyCycleActivation(isManual: false)
    }

    /// 取消正在执行的 Claude 周周期激活任务并复位执行中标记
    func cancelClaudeWeeklyCycleTask() {
        claudeWeeklyCycleTask?.cancel()
        claudeWeeklyCycleTask = nil
        claudeWeeklyCycleRuntime.markActivationCancelledOrSkipped()
    }

    /// 停用伴随浮窗全部池实例与清理状态字典（从 OverlayViewModel 主文件迁出以控制文件行数）
    internal func tearDownCompanionPoolsOnStop() {
        for controller in panelControllers.values { controller.tearDownMonitors() }
        panelControllers.removeAll()
        for controller in composerStatusBarControllers.values { controller.tearDown(destroyPanel: true) }
        composerStatusBarControllers.removeAll()
        statusBarPetBridgesByHost.removeAll()
        composerStatusBarStatesByHost.removeAll()
        composerStatusBarAvailableWidthsByHost.removeAll()
        composerStatusBarSplitGapsByHost.removeAll()
        composerStatusBarDropHoverStatesByHost.removeAll()
        composerStatusBarDrawerModelsByHost.removeAll()
        composerStatusBarDrawerMetricsByHost.removeAll()
        expandedDrawerHostWindowID = nil
        composerFramesByHost.removeAll()
        snapshotsByHostWindowID.removeAll()
        activeInteractiveHostWindowID = nil
    }
}

private extension OverlayViewModel {
    func startClaudeWeeklyCycleActivation(isManual: Bool) {
        claudeWeeklyCycleTask?.cancel()
        let configuredPath = recapPreferences.agyCLIPath
        let preferredModel = claudeWeeklyCyclePreferences.preferredModelId
        let cachedModels = recapModelCatalog.agyModels
        let initialModelHint = ClaudeWeeklyCycleEvaluator.selectActivationModelCandidates(
            preferredModelId: preferredModel,
            availableModels: cachedModels
        ).first ?? ""
        claudeWeeklyCycleRuntime.markActivationStarted(modelId: initialModelHint)

        claudeWeeklyCycleTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.claudeWeeklyCycleTask = nil }

            let resolvedModels = await self.resolveModelsForClaudeActivation(
                cachedModels: cachedModels,
                configuredPath: configuredPath
            )
            guard !Task.isCancelled else {
                self.claudeWeeklyCycleRuntime.markActivationCancelledOrSkipped()
                return
            }

            if let refinedFirst = ClaudeWeeklyCycleEvaluator.selectActivationModelCandidates(
                preferredModelId: preferredModel,
                availableModels: resolvedModels
            ).first, !refinedFirst.isEmpty {
                self.claudeWeeklyCycleRuntime.activatingModelId = refinedFirst
            }

            do {
                let result = try await ClaudeWeeklyCycleActivator.activate(
                    configuredAgyPath: configuredPath,
                    preferredModelId: preferredModel,
                    availableModels: resolvedModels,
                    acquirePolicy: isManual ? .wait : .dropIfBusy
                )
                guard !Task.isCancelled else {
                    self.claudeWeeklyCycleRuntime.markActivationCancelledOrSkipped()
                    return
                }
                self.handleClaudeActivationSucceeded(result)
            } catch {
                self.handleClaudeActivationFailed(error)
            }
        }
    }

    func resolveModelsForClaudeActivation(
        cachedModels: [RecapModelOption],
        configuredPath: String
    ) async -> [RecapModelOption] {
        guard cachedModels.isEmpty, detectedAgyCLIPath != nil else {
            return cachedModels
        }
        if let fetched = try? await SessionRecapModelDiscovery.fetchAgyModels(configuredPath: configuredPath),
           !fetched.isEmpty {
            recapModelCatalog.agyModels = fetched
            recapModelCatalog.lastLoadedAgyPath = detectedAgyCLIPath
            recapModelCacheStore.saveAgyModels(fetched)
            return fetched
        }
        return cachedModels
    }

    func handleClaudeActivationSucceeded(_ result: ClaudeWeeklyCycleActivationResult) {
        let now = Date()
        claudeWeeklyCyclePreferences.lastActivatedAtEpochSec = now.timeIntervalSince1970
        claudeWeeklyCyclePreferences.lastActivatedModelId = result.usedModelId
        claudeWeeklyCycleStore.save(claudeWeeklyCyclePreferences)
        claudeWeeklyCycleRuntime.markActivationSucceeded(modelId: result.usedModelId, now: now)
        AgyPulseLog.panel.notice("Claude 周周期自动激活已发送探测（model=\(result.usedModelId, privacy: .public)）")

        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, let self else { return }
            let refreshed = await self.telemetryService.quotaClient.fetchQuotaSummary(forceRefresh: true)
            guard !refreshed.isEmpty else { return }
            let (_, rev) = await self.telemetryService.quotaClient.cachedQuotaSnapshotWithRevision()
            guard rev >= self.lastAppliedQuotaRevision else { return }
            self.lastAppliedQuotaRevision = rev
            self.applyRefreshedQuotasToAllHosts(refreshed)
        }
    }

    func handleClaudeActivationFailed(_ error: Error) {
        if error is CancellationError {
            claudeWeeklyCycleRuntime.markActivationCancelledOrSkipped()
            return
        }
        if let recapError = error as? SessionRecapError, case .agyBusySkipped = recapError {
            claudeWeeklyCycleRuntime.markActivationCancelledOrSkipped()
            return
        }
        let isMissingCLI: Bool = {
            if let recapError = error as? SessionRecapError, case .agyExecutableNotFound = recapError {
                return true
            }
            return false
        }()
        let message = error.localizedDescription
        claudeWeeklyCycleRuntime.markActivationFailed(
            message: message,
            isExecutableMissing: isMissingCLI,
            now: Date()
        )
        AgyPulseLog.panel.warning("Claude 周周期自动激活失败：\(message, privacy: .public)")
    }

    func applyRefreshedQuotasToAllHosts(_ refreshed: [QuotaBucket]) {
        var didChange = false
        if snapshot.quotas != refreshed || snapshot.loadingState.isQuotaLoading {
            snapshot.quotas = refreshed
            snapshot.loadingState.isQuotaLoading = false
            didChange = true
        }
        for hostID in snapshotsByHostWindowID.keys {
            if snapshotsByHostWindowID[hostID]?.quotas != refreshed
                || snapshotsByHostWindowID[hostID]?.loadingState.isQuotaLoading == true {
                snapshotsByHostWindowID[hostID]?.quotas = refreshed
                snapshotsByHostWindowID[hostID]?.loadingState.isQuotaLoading = false
                didChange = true
            }
        }
        if didChange {
            lastStatusBarDisplayRefreshUptime = ProcessInfo.processInfo.systemUptime
            refreshComposerStatusBarDisplayModel()
            recordAuditQuotaObservation(refreshed)
        }
        evaluateClaudeWeeklyCycleIfNeeded(quotas: refreshed)
    }
}
