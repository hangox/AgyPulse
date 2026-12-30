import AgyPulseCore
import SwiftUI

/// 状态条一体式展开抽屉经宿主/屏幕安全钳制后的实时高度规格
public struct ComposerStatusBarDrawerResolvedMetrics: Equatable, Sendable {
    public var expandedHeight: CGFloat
    public var needsScrollFallback: Bool

    public init(expandedHeight: CGFloat, needsScrollFallback: Bool) {
        self.expandedHeight = expandedHeight
        self.needsScrollFallback = needsScrollFallback
    }
}

/// OverlayViewModel 的状态条一体式抽屉状态控制、多窗池协同与高度求解扩展
extension OverlayViewModel {
    func bindStatusBarDrawerCallbacks(
        to controller: ComposerStatusBarController,
        hostWindowID: Int
    ) {
        controller.onToggleDrawer = { [weak self] in
            self?.toggleStatusBarDrawer(forHostWindowID: hostWindowID)
        }
        controller.onDrawerDismissRequested = { [weak self] _ in
            self?.dismissStatusBarDrawer(forHostWindowID: hostWindowID)
        }
        controller.onDrawerMetricsChanged = { [weak self] height, needsScroll in
            self?.updateStatusBarDrawerMetrics(
                forHostWindowID: hostWindowID,
                expandedHeight: height,
                needsScrollFallback: needsScroll
            )
        }
    }

    /// 单击输入框顶部状态条左键原地切换一体式液态玻璃抽屉展开/收起
    public func toggleStatusBarDrawer(forHostWindowID hostWindowID: Int? = nil) {
        if isUnified { toggleUnifiedDetails(hostWindowID); return }
        setManuallyHidden(false)
        guard let targetHostID = hostWindowID ?? trackedWindow.hostWindowID else { return }
        if expandedDrawerHostWindowID == targetHostID {
            dismissStatusBarDrawer(forHostWindowID: targetHostID)
            return
        }
        dismissAllStatusBarDrawers()
        collapseOtherDropletPanels(exceptHostID: -1)
        if stateMachine.isExpanded {
            collapsePanel()
        }
        if trackedWindow.hostRouteSignal == .blankNewConversation
            || snapshot(forHostWindowID: targetHostID).conversationId.isEmpty {
            windowTracker.requestImmediateRouteRefreshIfNeeded(bypassCooldown: true)
        }
        activeInteractiveHostWindowID = targetHostID
        composerStatusBarControllers[targetHostID]?.setDrawerExpanded(true)
        expandedDrawerHostWindowID = targetHostID
        refreshComposerStatusBarDisplayModel(forHostWindowID: targetHostID)
        triggerDailyUsageRefreshOnDrawerOpenIfNeeded()
    }

    func triggerDailyUsageRefreshOnDrawerOpenIfNeeded() {
        let tracker = telemetryService.dailyUsageTracker
        guard tracker.currentSnapshot().updatedAtSec <= 0 || tracker.isFullScanStale() else {
            return
        }
        Task.detached(priority: .userInitiated) { [weak self] in
            let nextDaily = tracker.refreshFullScan()
            await MainActor.run { [weak self] in
                self?.applyDailyUsageUpdate(nextDaily)
            }
        }
    }

    func installBackgroundDailyUsageHandler() {
        telemetryService.setBackgroundDailyUsageRefreshedHandler { [weak self] nextDaily in
            Task { @MainActor [weak self] in
                self?.applyDailyUsageUpdate(nextDaily)
            }
        }
    }

    func installBackgroundLazyLoadHandlers() {
        telemetryService.setBackgroundQuotaLoadingStateHandler { [weak self] isLoading in
            Task { @MainActor [weak self] in
                self?.applyQuotaLoadingState(isLoading)
            }
        }
        telemetryService.setBackgroundSessionTreeRefreshedHandler { [weak self] rootConvID, treeUsage in
            Task { @MainActor [weak self] in
                self?.applySessionTreeUsageUpdate(rootConversationId: rootConvID, treeUsage: treeUsage)
            }
        }
    }

    private func applyQuotaLoadingState(_ isLoading: Bool) {
        var didChange = false
        let mainLoading = isLoading && snapshot.quotas.isEmpty
        if snapshot.loadingState.isQuotaLoading != mainLoading {
            snapshot.loadingState.isQuotaLoading = mainLoading
            didChange = true
        }
        for hostID in snapshotsByHostWindowID.keys {
            let hostLoading = isLoading && (snapshotsByHostWindowID[hostID]?.quotas.isEmpty ?? true)
            if snapshotsByHostWindowID[hostID]?.loadingState.isQuotaLoading != hostLoading {
                snapshotsByHostWindowID[hostID]?.loadingState.isQuotaLoading = hostLoading
                didChange = true
            }
        }
        guard didChange else { return }
        lastStatusBarDisplayRefreshUptime = ProcessInfo.processInfo.systemUptime
        refreshComposerStatusBarDisplayModel()
    }

    private func applySessionTreeUsageUpdate(rootConversationId: String, treeUsage: SessionTreeUsageSnapshot) {
        var didChange = false
        if snapshot.conversationId == rootConversationId,
           snapshot.sessionTreeUsage != treeUsage || snapshot.loadingState.isSessionTreeLoading {
            snapshot.sessionTreeUsage = treeUsage
            snapshot.loadingState.isSessionTreeLoading = false
            didChange = true
        }
        for hostID in snapshotsByHostWindowID.keys where snapshotsByHostWindowID[hostID]?.conversationId == rootConversationId {
            if snapshotsByHostWindowID[hostID]?.sessionTreeUsage != treeUsage
                || snapshotsByHostWindowID[hostID]?.loadingState.isSessionTreeLoading == true {
                snapshotsByHostWindowID[hostID]?.sessionTreeUsage = treeUsage
                snapshotsByHostWindowID[hostID]?.loadingState.isSessionTreeLoading = false
                didChange = true
            }
        }
        guard didChange else { return }
        lastStatusBarDisplayRefreshUptime = ProcessInfo.processInfo.systemUptime
        refreshComposerStatusBarDisplayModel()
    }

    func applyDailyUsageUpdate(_ nextDaily: DailyUsageSnapshot) {
        var didChange = false
        if snapshot.dailyUsage != nextDaily || snapshot.loadingState.isDailyUsageLoading {
            snapshot.dailyUsage = nextDaily
            snapshot.loadingState.isDailyUsageLoading = false
            didChange = true
        }
        for hostID in snapshotsByHostWindowID.keys {
            if snapshotsByHostWindowID[hostID]?.dailyUsage != nextDaily
                || snapshotsByHostWindowID[hostID]?.loadingState.isDailyUsageLoading == true {
                snapshotsByHostWindowID[hostID]?.dailyUsage = nextDaily
                snapshotsByHostWindowID[hostID]?.loadingState.isDailyUsageLoading = false
                didChange = true
            }
        }
        guard didChange else { return }
        lastStatusBarDisplayRefreshUptime = ProcessInfo.processInfo.systemUptime
        refreshComposerStatusBarDisplayModel()
    }

    /// 收起指定宿主窗口的状态条展开抽屉
    public func dismissStatusBarDrawer(forHostWindowID hostWindowID: Int) {
        if expandedDrawerHostWindowID == hostWindowID {
            expandedDrawerHostWindowID = nil
        }
        composerStatusBarControllers[hostWindowID]?.setDrawerExpanded(false)
    }

    /// 收起全池所有宿主窗口的状态条展开抽屉
    public func dismissAllStatusBarDrawers() {
        expandedDrawerHostWindowID = nil
        for controller in composerStatusBarControllers.values {
            controller.setDrawerExpanded(false)
        }
    }

    func updateStatusBarDrawerMetrics(
        forHostWindowID hostWindowID: Int,
        expandedHeight: CGFloat,
        needsScrollFallback: Bool
    ) {
        let next = ComposerStatusBarDrawerResolvedMetrics(
            expandedHeight: expandedHeight,
            needsScrollFallback: needsScrollFallback
        )
        if composerStatusBarDrawerMetricsByHost[hostWindowID] != next {
            composerStatusBarDrawerMetricsByHost[hostWindowID] = next
        }
    }

    func statusBarDrawerModel(forHostWindowID hostWindowID: Int?) -> ComposerStatusBarDrawerModel {
        if let hostWindowID, let cached = composerStatusBarDrawerModelsByHost[hostWindowID] {
            return cached
        }
        return ComposerStatusBarDrawerEvaluator.evaluate(
            snapshot: snapshot(forHostWindowID: hostWindowID),
            preferences: resolvedDropletPreferencesForStatusBar(host: .antigravity)
        )
    }

    func isStatusBarDrawerExpanded(forHostWindowID hostWindowID: Int?) -> Bool {
        guard let expandedID = expandedDrawerHostWindowID else { return false }
        let targetID = hostWindowID ?? trackedWindow.hostWindowID
        return targetID != nil && targetID == expandedID
    }

    func statusBarDrawerMetrics(
        forHostWindowID hostWindowID: Int?,
        hasDiagnostics: Bool,
        hasUpdateBanner: Bool = false,
        barHeight: CGFloat,
        uiScale: CGFloat
    ) -> ComposerStatusBarDrawerResolvedMetrics {
        if let hostWindowID, let cached = composerStatusBarDrawerMetricsByHost[hostWindowID] {
            return cached
        }
        let fallbackHeight = ComposerStatusBarDrawerLayoutPlanner.idealTotalHeight(
            hasDiagnostics: hasDiagnostics,
            hasUpdateBanner: hasUpdateBanner,
            barHeight: barHeight,
            uiScale: uiScale
        )
        return ComposerStatusBarDrawerResolvedMetrics(
            expandedHeight: fallbackHeight,
            needsScrollFallback: false
        )
    }

    func refreshStatusBarDrawerUpdateBannerLayout() {
        let hasUpdateBanner = AppUpdateManager.shared.inlineUpdatePrompt != nil
        let barPrefs = resolvedDropletPreferencesForStatusBar(host: .antigravity)
        let effectivePetScale = DropletDisplayPreferences.resolvedEffectivePetScale(
            statusBarScale: barPrefs.statusBarScale,
            petScale: barPrefs.statusBarPetScale
        )
        let isPetEnabled = barPrefs.statusBarPetCompanion.isEnabled
            || activeCustomPet(for: .antigravity) != nil
        let petRoofHeight: CGFloat = isPetEnabled
            ? ComposerStatusBarLayoutCalculator.petRoofHeight(forScale: Double(effectivePetScale))
            : 0
        for (hostID, controller) in composerStatusBarControllers {
            let hasDiagnostics = statusBarDrawerModel(forHostWindowID: hostID).hasDiagnostics
            let uiScale = composerStatusBarStatesByHost[hostID]?.displayModel.style.uiScale
                ?? CGFloat(barPrefs.statusBarScale)
            controller.updateDrawerLayoutParameters(
                hasDiagnostics: hasDiagnostics,
                hasUpdateBanner: hasUpdateBanner,
                uiScale: uiScale,
                petRoofHeight: petRoofHeight
            )
        }
    }

    func syncSingleHostStatusBarAndDrawer(
        hostID: Int,
        petRoofHeight: CGFloat,
        extraTop: CGFloat
    ) {
        let nextState = evaluateStatusBarViewState(forHostWindowID: hostID)
        let current = snapshot(forHostWindowID: hostID)
        let cached = composerStatusBarDrawerModelsByHost[hostID]
        let nextDrawerModel: ComposerStatusBarDrawerModel
        // 收起时只在占位数据就绪时更新，展开首帧始终按当前宿主重新计算内容和高度。
        if let cached, !(isUnified && (unified.pinnedID == hostID || composerStatusBarControllers[hostID]?.surface.compact == true)),
           !isStatusBarDrawerExpanded(forHostWindowID: hostID),
           !cached.context.isLoading || current.loadingState.isSessionLoading,
           !cached.quota5h.isLoading || current.loadingState.isQuotaLoading {
            nextDrawerModel = cached
        } else {
            nextDrawerModel = ComposerStatusBarDrawerEvaluator.evaluate(
                snapshot: current,
                preferences: resolvedDropletPreferencesForStatusBar(host: .antigravity)
            )
            if cached != nextDrawerModel {
                composerStatusBarDrawerModelsByHost[hostID] = nextDrawerModel
            }
        }
        if composerStatusBarStatesByHost[hostID] != nextState {
            composerStatusBarStatesByHost[hostID] = nextState
            composerStatusBarControllers[hostID]?.refreshSplitInteractiveRectsIfNeeded()
        }
        if hostID == trackedWindow.hostWindowID, composerStatusBarState != nextState {
            composerStatusBarState = nextState
        }
        composerStatusBarControllers[hostID]?.updateDrawerLayoutParameters(
            hasDiagnostics: nextDrawerModel.hasDiagnostics,
            hasUpdateBanner: AppUpdateManager.shared.inlineUpdatePrompt != nil,
            uiScale: nextState.displayModel.style.uiScale,
            petRoofHeight: petRoofHeight
        )
        composerStatusBarControllers[hostID]?.updateContentVisibility(rows: nextState.displayModel.rows, hasPet: petRoofHeight > 0)
        composerStatusBarControllers[hostID]?.updatePreferredMetrics(
            barHeight: nextState.displayModel.computedBarHeight,
            maxBarWidth: nextState.displayModel.style.maxWidth,
            extraTopBleed: extraTop
        )
    }

    // MARK: - 多设备今日消耗同步设置与手动触发

    public func setDailyUsageSyncEnabled(_ enabled: Bool) {
        var next = dailyUsageSyncPreferences
        next.isEnabled = enabled
        applyDailyUsageSyncPreferences(next, triggerSync: true)
    }

    public func setDailyUsageSyncDeviceName(_ rawName: String) {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        var next = dailyUsageSyncPreferences
        next.deviceDisplayName = trimmed.isEmpty ? DailyUsageSyncPreferences.defaultDeviceDisplayName() : trimmed
        applyDailyUsageSyncPreferences(next, triggerSync: next.isEnabled)
    }

    public func triggerManualDailyUsageSync() {
        let tracker = telemetryService.dailyUsageTracker
        Task.detached(priority: .userInitiated) { [weak self] in
            let nextDaily = tracker.syncNow()
            await MainActor.run { [weak self] in
                self?.applyDailyUsageUpdate(nextDaily)
            }
        }
    }

    public func openDailyUsageSyncDirectory() {
        let dirURL = dailyUsageSyncPreferences.resolvedSyncDirectoryURL()
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dirURL)
    }

    private func applyDailyUsageSyncPreferences(
        _ next: DailyUsageSyncPreferences,
        triggerSync: Bool
    ) {
        dailyUsageSyncPreferences = next
        dailyUsageSyncStore.save(next)
        telemetryService.dailyUsageTracker.updateSyncPreferences(next)
        if triggerSync {
            triggerManualDailyUsageSync()
        } else {
            applyDailyUsageUpdate(telemetryService.dailyUsageTracker.currentSnapshot())
        }
    }
}
