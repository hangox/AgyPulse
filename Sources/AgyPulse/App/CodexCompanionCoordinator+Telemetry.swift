import AgyPulseCore
import AppKit
import SwiftUI

/// CodexCompanionCoordinator 的控制器装配、FSEvents/轮询遥测、显示模型刷新与独立亮度反色扩展
extension CodexCompanionCoordinator {
    func ensureStatusBarController(for hostWindowID: Int) -> ComposerStatusBarController {
        if let existing = statusBarControllers[hostWindowID] {
            return existing
        }
        let bridge = ComposerStatusBarPetInteractionBridge()
        bridge.onInteractionEvent = { [weak self] event in
            self?.viewModel?.recordPetInteraction(event)
        }
        petBridgesByHost[hostWindowID] = bridge

        let controller = ComposerStatusBarController(
            petInteractionBridge: bridge,
            fixedHostWindowID: hostWindowID,
            hostProvider: hostProvider
        ) { [weak self] in
            if let self, let viewModel = self.viewModel {
                CodexComposerStatusBarView(
                    coordinator: self,
                    viewModel: viewModel,
                    hostWindowID: hostWindowID
                )
            } else {
                EmptyView()
            }
        }
        bindControllerCallbacks(controller, hostWindowID: hostWindowID)
        controller.setBackdropAppearance(isDark: resolvedDarkBackdrop)
        statusBarControllers[hostWindowID] = controller
        return controller
    }

    private func bindControllerCallbacks(_ controller: ComposerStatusBarController, hostWindowID: Int) {
        controller.onToggleDrawer = { [weak self] in
            self?.toggleDrawer(forHostWindowID: hostWindowID)
        }
        controller.onDrawerDismissRequested = { [weak self] _ in
            self?.dismissDrawer(forHostWindowID: hostWindowID)
        }
        controller.onDrawerMetricsChanged = { [weak self] height, needsScroll in
            guard let self else { return }
            let next = ComposerStatusBarDrawerResolvedMetrics(
                expandedHeight: height,
                needsScrollFallback: needsScroll
            )
            if self.drawerMetricsByHost[hostWindowID] != next {
                self.drawerMetricsByHost[hostWindowID] = next
            }
        }
        controller.onHideStatusBar = { [weak self] in
            self?.viewModel?.setShowComposerStatusBar(false, for: .host(.codex))
        }
        controller.onOpenSettings = { [weak self] in
            if let handler = self?.viewModel?.onOpenStatusBarSettingsForHost {
                handler(.codex)
            } else {
                AppCoordinator.shared.openSettings(section: .statusBar)
            }
        }
        controller.hasHostCustomOverrideProvider = { [weak self] in
            self?.viewModel?.hasStatusBarCustomOverride(for: .codex) ?? false
        }
        controller.onToggleHostCustomOverride = { [weak self] enabled in
            guard let vm = self?.viewModel else { return }
            if enabled {
                vm.enableStatusBarCustomOverride(for: .codex)
            } else {
                vm.clearStatusBarCustomOverride(for: .codex)
            }
        }
        controller.onOpenCustomConfig = { [weak self] in
            self?.viewModel?.openComposerStatusBarConfig()
        }
        controller.onCopyAIPrompt = { [weak self] in
            self?.viewModel?.copyComposerStatusBarAIPrompt()
        }
        controller.onRefreshTelemetry = { [weak self] in
            guard let self else { return }
            Task { await self.refreshTelemetry(force: true, forceDailyUsage: true) }
        }
        bindPreferenceAndPetCallbacks(controller)
        bindGeometryCallbacks(controller, hostWindowID: hostWindowID)
    }

    private func bindGeometryCallbacks(_ controller: ComposerStatusBarController, hostWindowID: Int) {
        controller.onAvailableWidthChanged = { [weak self] width in
            guard let self else { return }
            let current = self.availableWidth(forHostWindowID: hostWindowID)
            guard abs(current - width) > 1.0 else { return }
            self.availableWidthsByHost[hostWindowID] = width
            self.refreshDisplayModel(forHostWindowID: hostWindowID)
        }
        controller.onSplitGapChanged = { [weak self] gap in
            guard let self else { return }
            if self.splitGapsByHost[hostWindowID] != gap {
                self.splitGapsByHost[hostWindowID] = gap
            }
        }
        controller.splitWingWidthsProvider = { [weak self] totalWidth, gap in
            guard let self else {
                return (gap.leftWingMaxWidth, gap.rightWingMaxWidth(totalBarWidth: totalWidth))
            }
            let plan = ComposerStatusBarSplitPlanner.planSplit(
                displayModel: self.statusBarViewState(forHostWindowID: hostWindowID).displayModel,
                barWidth: totalWidth,
                gap: gap
            )
            return (plan.leftWingWidth, plan.rightWingWidth)
        }
        controller.onHostWindowRefreshRequested = { [weak self] in
            self?.windowTracker.refreshWindowStateFromActiveChannel()
        }
        controller.onBarScreenFrameChanged = { [weak self] in
            self?.scheduleBackdropLuminanceSample(force: true)
        }
        bindLiveHintsAndOcclusionCallbacks(controller, hostWindowID: hostWindowID)
    }

    private func bindLiveHintsAndOcclusionCallbacks(_ controller: ComposerStatusBarController, hostWindowID: Int) {
        controller.isPointOccludedProvider = { [weak self] point in
            self?.windowTracker.isScreenPointOccludedBeforeHost(point, hostWindowID: hostWindowID) ?? false
        }
        controller.isRectOccludedBeforeHostProvider = { [weak self] rect, minRatio, safetyPadding in
            self?.windowTracker.isScreenRectOccludedBeforeHost(
                rect, hostWindowID: hostWindowID, minOverlapRatio: minRatio, safetyPaddingPt: safetyPadding
            ) ?? false
        }
        controller.onCodexLiveHintsChanged = { [weak self] hints in
            guard let self else { return }
            guard self.liveHintsByHost[hostWindowID] != hints else { return }
            self.liveHintsByHost[hostWindowID] = hints
            Task { await self.refreshTelemetry(force: true) }
        }
        controller.onComposerFrameChanged = { [weak self] frame in
            guard let self else { return }
            if let frame {
                self.composerFramesByHost[hostWindowID] = frame
            } else {
                self.composerFramesByHost.removeValue(forKey: hostWindowID)
            }
        }
    }
}

// MARK: - 遥测驱动与显示模型刷新

extension CodexCompanionCoordinator {
    func syncTelemetryRuntimeState() {
        if shouldRunTelemetry {
            startFileWatcherIfNeeded()
            startPollingLoopIfNeeded()
        } else {
            stopTelemetryRuntime()
        }
    }

    func stopTelemetryRuntime() {
        pollingTask?.cancel()
        pollingTask = nil
        activeRefreshTask?.cancel()
        activeRefreshTask = nil
        fileRefreshTask?.cancel()
        fileRefreshTask = nil
        fileWatcher?.stop()
        fileWatcher = nil
    }

    private func startFileWatcherIfNeeded() {
        guard fileWatcher == nil else { return }
        let watcher = CodexStateFileWatcher(codexDir: telemetryService.codexDir) { [weak self] kinds in
            Task { @MainActor [weak self] in
                guard let self, self.shouldRunTelemetry else { return }
                if kinds.contains(.metadata) {
                    self.refreshHostThemeAsync()
                }
                self.scheduleFileRefresh(immediate: kinds.contains(.metadata))
            }
        }
        watcher.start()
        fileWatcher = watcher
    }

    /// 保留节流窗口内的尾次写入，不等下一轮保底轮询。
    private func scheduleFileRefresh(immediate: Bool) {
        if immediate { fileRefreshTask?.cancel() }
        guard immediate || fileRefreshTask == nil else { return }
        let delay = immediate ? 0 : max(0, lastFetchUptime + 0.7 - ProcessInfo.processInfo.systemUptime)
        fileRefreshTask = Task { @MainActor [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled, let self else { return }
            self.fileRefreshTask = nil
            guard self.shouldRunTelemetry else { return }
            await self.refreshTelemetry(force: immediate)
        }
    }

    private func startPollingLoopIfNeeded() {
        guard pollingTask == nil else { return }
        pollingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            if !self.trackedWindow.isAntigravityActive {
                try? await Task.sleep(until: self.backgroundReadyAt, clock: .continuous)
            }
            while !Task.isCancelled && self.shouldRunTelemetry {
                await self.refreshTelemetry(force: false)
                let anyWorking = self.snapshotsByHost.values.contains { $0.stats.liveActivity.state != .idle }
                let intervalNs = OverlayRestPolicy.telemetryInterval(
                    working: anyWorking, foreground: self.trackedWindow.isAntigravityActive,
                    active: Self.activePollIntervalNs, idle: Self.idlePollIntervalNs
                )
                try? await Task.sleep(nanoseconds: intervalNs)
            }
        }
    }

    func refreshTelemetry(force: Bool, forceDailyUsage: Bool = false) async {
        if !force && !shouldRunTelemetry { return }
        if !forceDailyUsage, !trackedWindow.isAntigravityActive, ContinuousClock.now < backgroundReadyAt { return }
        if !force, ProcessInfo.processInfo.systemUptime - lastFetchUptime < 0.6 { return }
        if force { pendingForceRefresh = true }
        if forceDailyUsage { pendingForceDailyRefresh = true }
        if let existing = activeRefreshTask {
            await existing.value
            if !(force && pendingForceRefresh) { return }
        }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.activeRefreshTask = nil }
            repeat {
                self.pendingForceRefresh = false
                let forceDaily = self.pendingForceDailyRefresh
                self.pendingForceDailyRefresh = false
                await self.performSingleTelemetryFetch(forceDailyUsage: forceDaily)
            } while self.pendingForceRefresh && !Task.isCancelled
        }
        activeRefreshTask = task
        await task.value
    }

    private func performSingleTelemetryFetch(forceDailyUsage: Bool) async {
        let visibleHosts = CompanionHostProjection.resolveEffectiveVisibleHosts(from: trackedWindow)
        guard !visibleHosts.isEmpty else { return }

        lastFetchUptime = ProcessInfo.processInfo.systemUptime
        var anyChanged = false
        for (index, host) in visibleHosts.enumerated() {
            let hostID = host.windowID
            let hints = liveHintsByHost[hostID]
            let fetched = await telemetryService.fetchSnapshot(
                windowTitle: host.title,
                liveHints: hints,
                forceRefreshDailyUsage: forceDailyUsage && index == 0,
                waitForDailyUsage: false
            )
            guard !Task.isCancelled,
                CompanionHostProjection.resolveEffectiveVisibleHosts(from: trackedWindow).contains(where: { $0.windowID == hostID })
            else { return }
            let previous = snapshotsByHost[hostID]
            if previous?.hasSameDisplayContent(as: fetched) != true {
                snapshotsByHost[hostID] = fetched
                anyChanged = true
            }
            let nextSessionKey = fetched.conversationId.isEmpty ? "__blank__" : fetched.conversationId
            if let prevKey = lastObservedSessionKeyByHost[hostID], prevKey != nextSessionKey {
                sessionSwitchToken &+= 1
            }
            lastObservedSessionKeyByHost[hostID] = nextSessionKey
        }

        let nowUptime = ProcessInfo.processInfo.systemUptime
        if anyChanged || lastDisplayRefreshUptime == 0 || (nowUptime - lastDisplayRefreshUptime) >= 20.0 {
            lastDisplayRefreshUptime = nowUptime
            refreshAllDisplayModels()
        }
    }

    func refreshAllDisplayModels() {
        let targetIDs = statusBarControllers.keys.sorted()
        for hostID in targetIDs {
            refreshDisplayModel(forHostWindowID: hostID)
        }
    }

    func refreshDrawerUpdateBannerLayout() {
        for hostID in statusBarControllers.keys {
            refreshDisplayModel(forHostWindowID: hostID)
        }
    }

    func refreshDisplayModel(forHostWindowID hostID: Int) {
        guard let viewModel else { return }
        let prefs = viewModel.resolvedDropletPreferencesForStatusBar(host: .codex)
        let targetSnapshot = snapshot(forHostWindowID: hostID)
        let nextState = evaluateDisplayViewState(
            snapshot: targetSnapshot,
            preferences: prefs,
            availableWidth: availableWidth(forHostWindowID: hostID),
            viewModel: viewModel
        )
        let nextDrawer = ComposerStatusBarDrawerEvaluator.evaluate(
            snapshot: targetSnapshot,
            preferences: prefs,
            metricsPolicy: hostProvider.core.metricsPolicy
        )
        if drawerModelsByHost[hostID] != nextDrawer {
            drawerModelsByHost[hostID] = nextDrawer
        }
        if statusBarStatesByHost[hostID] != nextState {
            statusBarStatesByHost[hostID] = nextState
            statusBarControllers[hostID]?.refreshSplitInteractiveRectsIfNeeded()
        }
        applyControllerLayoutMetrics(
            hostID: hostID,
            displayModel: nextState.displayModel,
            hasDiagnostics: nextDrawer.hasDiagnostics,
            viewModel: viewModel
        )
    }

    private func evaluateDisplayViewState(
        snapshot: TelemetrySnapshot,
        preferences: DropletDisplayPreferences,
        availableWidth: CGFloat,
        viewModel: OverlayViewModel
    ) -> ComposerStatusBarViewState {
        if let coordinator = viewModel.statusBarConfigCoordinator {
            let model = coordinator.evaluate(
                snapshot: snapshot,
                preferences: preferences,
                availableWidth: availableWidth,
                isDark: resolvedDarkBackdrop,
                isActiveOnScreen: shouldRunTelemetry,
                metricsPolicy: hostProvider.core.metricsPolicy
            )
            let summary = coordinator.activeModeSummary
            return ComposerStatusBarViewState(
                displayModel: model,
                modeTitle: summary.title,
                isCustomized: summary.isCustomized,
                errorHint: summary.errorHint,
                configRevision: coordinator.configRevision
            )
        }
        let model = ComposerStatusBarEvaluator.evaluate(
            snapshot: snapshot,
            preferences: preferences,
            availableWidth: availableWidth,
            metricsPolicy: hostProvider.core.metricsPolicy
        )
        return ComposerStatusBarViewState(
            displayModel: model,
            modeTitle: L10n.tr("内置默认", en: "Built-in Default"),
            isCustomized: false,
            errorHint: nil,
            configRevision: 0
        )
    }

    private func applyControllerLayoutMetrics(
        hostID: Int,
        displayModel: ComposerStatusBarDisplayModel,
        hasDiagnostics: Bool,
        viewModel: OverlayViewModel
    ) {
        let barPrefs = viewModel.resolvedStatusBarPreferences(for: .codex)
        let isPetEnabled = barPrefs.statusBarPetCompanion.isEnabled || viewModel.activeCustomPet(for: .codex) != nil
        let effectivePetScale = DropletDisplayPreferences.resolvedEffectivePetScale(
            statusBarScale: barPrefs.statusBarScale,
            petScale: barPrefs.statusBarPetScale
        )
        let petRoofH: CGFloat = isPetEnabled
            ? ComposerStatusBarLayoutCalculator.petRoofHeight(forScale: Double(effectivePetScale))
            : 0
        let extraTop: CGFloat = isPetEnabled
            ? ComposerStatusBarLayoutCalculator.petRoofExtraBleed(forScale: Double(effectivePetScale))
            : 0
        statusBarControllers[hostID]?.updateDrawerLayoutParameters(
            hasDiagnostics: hasDiagnostics,
            hasUpdateBanner: AppUpdateManager.shared.inlineUpdatePrompt != nil,
            uiScale: displayModel.style.uiScale,
            petRoofHeight: petRoofH
        )
        statusBarControllers[hostID]?.updateContentVisibility(rows: displayModel.rows, hasPet: isPetEnabled)
        statusBarControllers[hostID]?.updatePreferredMetrics(
            barHeight: displayModel.computedBarHeight,
            maxBarWidth: displayModel.style.maxWidth,
            extraTopBleed: extraTop
        )
    }
}
