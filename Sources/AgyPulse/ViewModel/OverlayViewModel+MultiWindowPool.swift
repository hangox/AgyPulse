import AgyPulseCore
import AppKit
import SwiftUI

/// OverlayViewModel 的水滴小球池与输入框状态栏池同步、每窗独立会话路由及交互隔离扩展
extension OverlayViewModel {
    private static let unfocusedSnapshotThrottleNs: UInt64 = 3_500_000_000

    /// 统一同步多窗水滴池与输入框状态栏池（创建新增可见窗、更新投影状态、即时销毁关闭/离屏窗）
    func syncCompanionPools(with tracked: TrackedWindowState) {
        syncDropletPanelPool(with: tracked)
        syncComposerStatusBarPool(with: tracked)
        pruneStaleHostCaches(for: tracked)
    }

    func syncDropletPanelPool(with tracked: TrackedWindowState) {
        let plan = CompanionWindowPoolPlanner.planPool(
            tracked: tracked,
            existingPoolHostIDs: Set(panelControllers.keys),
            isFeatureEnabled: true
        )
        for hostID in plan.windowIDsToTearDown {
            panelControllers.removeValue(forKey: hostID)?.tearDownMonitors()
            if activeInteractiveHostWindowID == hostID {
                activeInteractiveHostWindowID = tracked.hostWindowID
            }
        }
        for item in plan.items {
            let controller = ensureDropletPanelController(for: item.hostWindowID)
            controller.onOpenSettings = onOpenSettingsRequested
            controller.onRequestAccessibilityPermission = onAccessibilityGuideRequested
            controller.applyTrackedWindowState(
                item.projectedTrackedState,
                isManuallyHidden: isManuallyHidden,
                isDropletEnabled: dropletPreferences.showDroplet
            )
            controller.setBackdropAppearance(isDark: resolvedDarkBackdrop)
            controller.syncAnchorPosition(anchorPosition)
        }
    }

    func syncComposerStatusBarPool(with tracked: TrackedWindowState) {
        let barPrefs = resolvedStatusBarPreferences(for: .antigravity)
        let statusBarFeatureActive = barPrefs.showComposerStatusBar && !isManuallyHidden
        let plan = CompanionWindowPoolPlanner.planPool(
            tracked: tracked,
            existingPoolHostIDs: Set(composerStatusBarControllers.keys),
            isFeatureEnabled: statusBarFeatureActive
        )
        for hostID in plan.windowIDsToTearDown {
            composerStatusBarControllers.removeValue(forKey: hostID)?.tearDown(destroyPanel: true)
            statusBarPetBridgesByHost.removeValue(forKey: hostID)
            composerStatusBarStatesByHost.removeValue(forKey: hostID)
            composerStatusBarAvailableWidthsByHost.removeValue(forKey: hostID)
            composerStatusBarSplitGapsByHost.removeValue(forKey: hostID); removeStatusBarDropHoverState(forHostWindowID: hostID)
            composerStatusBarDrawerModelsByHost.removeValue(forKey: hostID)
            composerStatusBarDrawerMetricsByHost.removeValue(forKey: hostID)
            if expandedDrawerHostWindowID == hostID {
                expandedDrawerHostWindowID = nil
            }
            composerFramesByHost.removeValue(forKey: hostID)
            lastStatusBarHostFramesByHost.removeValue(forKey: hostID)
        }
        guard statusBarFeatureActive else {
            composerFramesByHost.removeAll()
            lastStatusBarHostFramesByHost.removeAll()
            return
        }

        let hostPID = windowTracker.currentHostPID
        for item in plan.items {
            let controller = ensureComposerStatusBarController(for: item.hostWindowID)
            let nextFrame = item.projectedTrackedState.hostFrameCocoa
            let prevFrame = lastStatusBarHostFramesByHost[item.hostWindowID]
            let unfocusedFrameChanged = !item.isFocusedHost
                && hasSignificantHostFrameDelta(previous: prevFrame, current: nextFrame)
            lastStatusBarHostFramesByHost[item.hostWindowID] = nextFrame

            controller.setBackdropAppearance(isDark: resolvedComposerStatusBarDarkBackdrop)
            controller.applyTrackedWindowState(
                item.projectedTrackedState,
                hostPID: hostPID,
                isEnabled: barPrefs.showComposerStatusBar,
                isManuallyHidden: isManuallyHidden
            )
            if unfocusedFrameChanged {
                controller.notifyUnfocusedHostGeometryChanged()
            }
            refreshComposerStatusBarDisplayModel(forHostWindowID: item.hostWindowID)
        }
    }

    private func hasSignificantHostFrameDelta(previous: CGRect?, current: CGRect?) -> Bool {
        switch (previous, current) {
        case let (lhs?, rhs?):
            return abs(lhs.minX - rhs.minX) > 1.0
                || abs(lhs.minY - rhs.minY) > 1.0
                || abs(lhs.width - rhs.width) > 1.0
                || abs(lhs.height - rhs.height) > 1.0
        default:
            return false
        }
    }

    func ensureDropletPanelController(for hostWindowID: Int) -> FloatingPanelController {
        if let existing = panelControllers[hostWindowID] {
            return existing
        }
        let controller = makePanelController(forHostWindowID: hostWindowID)
        bindDropletMenuCallbacks(to: controller, hostWindowID: hostWindowID)
        panelControllers[hostWindowID] = controller
        return controller
    }

    func ensureComposerStatusBarController(for hostWindowID: Int) -> ComposerStatusBarController {
        if let existing = composerStatusBarControllers[hostWindowID] {
            return existing
        }
        let controller = makeComposerStatusBarController(forHostWindowID: hostWindowID)
        composerStatusBarControllers[hostWindowID] = controller
        return controller
    }

    func broadcastAnchorPositionToPool(_ nextAnchor: DockAnchorPosition, excludingHostID: Int? = nil) {
        for (hostID, controller) in panelControllers where hostID != excludingHostID {
            controller.syncAnchorPosition(nextAnchor)
        }
    }

    func collapseOtherDropletPanels(exceptHostID: Int) {
        for (hostID, controller) in panelControllers where hostID != exceptHostID {
            if controller.stateMachine.isExpanded {
                controller.mutateState { $0.collapse() }
            }
        }
    }

    func isInteractiveHost(forHostWindowID hostWindowID: Int?) -> Bool {
        guard let hostWindowID else { return true }
        let targetID = activeInteractiveHostWindowID ?? trackedWindow.hostWindowID
        return targetID == nil || targetID == hostWindowID
    }

    func snapshot(forHostWindowID hostWindowID: Int?) -> TelemetrySnapshot {
        guard let hostWindowID else { return snapshot }
        if let cached = snapshotsByHostWindowID[hostWindowID] {
            return cached
        }
        // 副窗口缓存未命中时剥离主窗 swarmSession，严禁把主窗组队列车串到非队友副窗口
        if hostWindowID != trackedWindow.hostWindowID {
            var isolated = snapshot
            isolated.swarmSession = nil
            return isolated
        }
        return snapshot
    }

    func statusBarViewState(forHostWindowID hostWindowID: Int?) -> ComposerStatusBarViewState {
        guard let hostWindowID else { return composerStatusBarState }
        return composerStatusBarStatesByHost[hostWindowID] ?? composerStatusBarState
    }

    func statusBarAvailableWidth(forHostWindowID hostWindowID: Int?) -> CGFloat {
        guard let hostWindowID else { return composerStatusBarAvailableWidth }
        return composerStatusBarAvailableWidthsByHost[hostWindowID] ?? composerStatusBarAvailableWidth
    }

    func statusBarSplitGap(forHostWindowID hostWindowID: Int?) -> ComposerStatusBarSplitGap? {
        guard let hostWindowID else { return composerStatusBarSplitGap }
        return composerStatusBarSplitGapsByHost[hostWindowID]
    }

    func statusBarExternalShadow(forHostWindowID hostWindowID: Int?) -> Bool {
        guard let hostWindowID, hostWindowID != trackedWindow.hostWindowID else {
            return showsComposerStatusBarExternalShadow
        }
        let hostSnap = snapshot(forHostWindowID: hostWindowID)
        return ComposerStatusBarLayoutCalculator.shouldShowExternalShadow(
            hostRouteSignal: nil,
            stats: hostSnap.stats
        )
    }

    func statusBarPetBridge(forHostWindowID hostWindowID: Int?) -> ComposerStatusBarPetInteractionBridge {
        guard let hostWindowID else { return petInteractionBridge }
        return statusBarPetBridgesByHost[hostWindowID] ?? petInteractionBridge
    }

    /// 节流按窗口标题为非主聚焦可见窗口关联各自独立会话快照
    func refreshUnfocusedHostSnapshotsIfNeeded(for tracked: TrackedWindowState) {
        guard shouldRunTelemetry else { return }
        let otherHosts = tracked.visibleHostWindows.filter { host in
            host.windowID != tracked.hostWindowID && !(host.title ?? "").isEmpty
        }
        guard !otherHosts.isEmpty else { return }

        let nowNs = DispatchTime.now().uptimeNanoseconds
        let missingCache = otherHosts.contains { snapshotsByHostWindowID[$0.windowID] == nil }
        if !missingCache,
           nowNs >= lastUnfocusedSnapshotRefreshNs,
           (nowNs - lastUnfocusedSnapshotRefreshNs) < Self.unfocusedSnapshotThrottleNs {
            return
        }
        lastUnfocusedSnapshotRefreshNs = nowNs

        for host in otherHosts {
            let hostID = host.windowID
            let title = host.title
            Task { @MainActor [weak self] in
                guard let self, self.shouldRunTelemetry else { return }
                let fetched = await self.telemetryService.fetchSnapshot(
                    conversationId: "auto",
                    windowTitle: title,
                    routeSignal: nil,
                    stepLimit: ConversationSQLiteReader.defaultStepLimit,
                    waitForRemoteQuota: false,
                    forceRefreshRecentList: false,
                    forceRefreshQuota: false
                )
                guard self.trackedWindow.visibleHostWindows.contains(where: { $0.windowID == hostID }) else {
                    return
                }
                if self.snapshotsByHostWindowID[hostID]?.hasSameDisplayContent(as: fetched) == true {
                    return
                }
                self.snapshotsByHostWindowID[hostID] = fetched
                self.refreshComposerStatusBarDisplayModel(forHostWindowID: hostID)
            }
        }
    }

    private func pruneStaleHostCaches(for tracked: TrackedWindowState) {
        let activeIDs = Set(CompanionHostProjection.resolveEffectiveVisibleHosts(from: tracked).map(\.windowID))
        guard snapshotsByHostWindowID.keys.contains(where: { !activeIDs.contains($0) }) else { return }
        snapshotsByHostWindowID = snapshotsByHostWindowID.filter { activeIDs.contains($0.key) }
    }

    /// 刷新指定窗口或全池所有窗口的输入框状态条展示模型
    func refreshComposerStatusBarDisplayModel(forHostWindowID targetHostWindowID: Int? = nil) {
        let targetIDs: [Int]
        if let targetHostWindowID {
            targetIDs = [targetHostWindowID]
        } else {
            var allIDs = Set(composerStatusBarControllers.keys)
            if let primaryID = trackedWindow.hostWindowID {
                allIDs.insert(primaryID)
            }
            targetIDs = allIDs.sorted()
        }

        let barPrefs = resolvedStatusBarPreferences(for: .antigravity)
        let isPetEnabled = barPrefs.statusBarPetCompanion.isEnabled || activeCustomPet(for: .antigravity) != nil
        let effectivePetScale = DropletDisplayPreferences.resolvedEffectivePetScale(
            statusBarScale: barPrefs.statusBarScale,
            petScale: barPrefs.statusBarPetScale
        )
        let petRoofH: CGFloat = isPetEnabled
            ? ComposerStatusBarLayoutCalculator.petRoofHeight(forScale: Double(effectivePetScale))
            : 0
        let extraTop = isPetEnabled
            ? ComposerStatusBarLayoutCalculator.petRoofExtraBleed(forScale: Double(effectivePetScale))
            : 0

        if targetIDs.isEmpty {
            let fallbackState = evaluateStatusBarViewState(forHostWindowID: nil)
            if composerStatusBarState != fallbackState {
                composerStatusBarState = fallbackState
            }
            return
        }

        for hostID in targetIDs {
            syncSingleHostStatusBarAndDrawer(
                hostID: hostID,
                petRoofHeight: petRoofH,
                extraTop: extraTop
            )
        }
    }

    /// 在 Finder 中打开本地 `~/.gemini/antigravity` 数据目录
    public func openAntigravityDataDirectory() {
        NSWorkspace.shared.open(telemetryService.sqliteReader.antigravityDir)
    }

    /// 重置停靠锚点回默认右下角 (20, 20)
    public func resetAnchorToDefault() {
        let nextAnchor = anchorStore.resetToDefault()
        anchorPosition = nextAnchor
        for controller in panelControllers.values {
            controller.syncAnchorPosition(nextAnchor)
        }
        scheduleTaskHintLayoutRefresh(immediate: false)
    }

    /// 一键复制当前会话统计摘要并弹出 1.6s Toast
    public func copySessionSummaryToPasteboard() {
        let text = TelemetryCopyFormatter.formatClipboardSummary(from: snapshot)
        copyStringToPasteboard(text, toastLabel: "Toast · Copied")
    }

    /// 复制任意文本（如步骤命令行或文件路径）至系统剪贴板
    public func copyStringToPasteboard(_ text: String, toastLabel: String? = nil) {
        guard !text.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        if let toastLabel { presentToast(toastLabel) }
    }

    /// 将 SwiftUI 命名空间内测得的左上角矩形转换为 AppKit 左下角矩形并同步给对应宿主穿透容器
    public func updateMeasuredSwiftUIHitRects(
        interactiveSwiftUIRects: [CGRect],
        anchorSwiftUIRect: CGRect?,
        containerHeight: CGFloat,
        forHostWindowID hostWindowID: Int? = nil
    ) {
        let convertedRects = interactiveSwiftUIRects
            .filter { $0.width > 0 && $0.height > 0 }
            .map { ScreenCoordinateConverter.swiftUIToAppKitRect($0, containerHeight: containerHeight) }
        let convertedAnchor = anchorSwiftUIRect.map {
            ScreenCoordinateConverter.swiftUIToAppKitRect($0, containerHeight: containerHeight)
        }
        let targetController = hostWindowID.flatMap { panelControllers[$0] } ?? panelController
        targetController?.setCustomInteractiveRects(convertedRects, anchorRect: convertedAnchor)
    }

    func makePanelController(forHostWindowID hostWindowID: Int) -> FloatingPanelController {
        let initialPanelState = (stateMachine.isExpanded && isInteractiveHost(forHostWindowID: hostWindowID))
            ? stateMachine
            : OverlayStateMachine()
        let controller = FloatingPanelController(
            anchorStore: anchorStore,
            initialState: initialPanelState,
            fixedHostWindowID: hostWindowID
        ) { [weak self] panelCtrl in
            if let self {
                OverlayRootView(viewModel: self, hostWindowID: hostWindowID, panelController: panelCtrl)
            } else {
                EmptyView()
            }
        }
        controller.onStateOrAnchorChanged = { [weak self] nextState, nextAnchor in
            self?.syncFromPanelController(
                fromHostWindowID: hostWindowID,
                nextState: nextState,
                nextAnchor: nextAnchor
            )
        }
        controller.onHostWindowRefreshRequested = { [weak self] in
            self?.windowTracker.refreshWindowStateFromActiveChannel()
        }
        controller.onFollowAnimationSettled = { [weak self] in
            self?.scheduleBackdropLuminanceSample(force: true)
        }
        controller.onHoveredResizeZoneChanged = { [weak self] zone in
            self?.hoveredResizeZone = zone
        }
        controller.onPointerNearTaskHintChanged = { [weak self] isNear in
            guard let self, self.isPointerNearTaskHint != isNear else { return }
            self.isPointerNearTaskHint = isNear
        }
        return controller
    }

    func evaluateStatusBarViewState(forHostWindowID hostWindowID: Int?) -> ComposerStatusBarViewState {
        let targetSnapshot = snapshot(forHostWindowID: hostWindowID)
        let targetWidth = statusBarAvailableWidth(forHostWindowID: hostWindowID)
        let evalPrefs = resolvedDropletPreferencesForStatusBar(host: .antigravity)
        if let coordinator = statusBarConfigCoordinator {
            let model = coordinator.evaluate(
                snapshot: targetSnapshot,
                preferences: evalPrefs,
                availableWidth: targetWidth,
                isDark: resolvedComposerStatusBarDarkBackdrop,
                isActiveOnScreen: shouldRunTelemetry && evalPrefs.showComposerStatusBar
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
            snapshot: targetSnapshot,
            preferences: evalPrefs,
            availableWidth: targetWidth
        )
        return ComposerStatusBarViewState(
            displayModel: model,
            modeTitle: L10n.tr("内置默认", en: "Built-in Default"),
            isCustomized: false,
            errorHint: nil,
            configRevision: 0
        )
    }
}
