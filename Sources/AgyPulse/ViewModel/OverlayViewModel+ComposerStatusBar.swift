import AgyPulseCore
import AppKit
import SwiftUI

/// 输入框顶部状态条聚合展示与当前定制模式状态
public struct ComposerStatusBarViewState: Equatable, Sendable {
    public var displayModel: ComposerStatusBarDisplayModel
    public var modeTitle: String
    public var isCustomized: Bool
    public var errorHint: String?
    public var configRevision: Int

    public static let initial = ComposerStatusBarViewState(
        displayModel: ComposerStatusBarEvaluator.evaluate(
            snapshot: TelemetrySnapshot(
                conversationId: "",
                conversationTitle: "",
                recentConversations: [],
                stats: .empty(),
                quotas: [],
                timestampMs: 0
            ),
            preferences: .defaultPreferences,
            availableWidth: 756
        ),
        modeTitle: L10n.tr("内置默认", en: "Built-in Default"),
        isCustomized: false,
        errorHint: nil,
        configRevision: 0
    )
}

/// OverlayViewModel 的窗口追踪回调、动态配置热重载与输入框状态条装配扩展
extension OverlayViewModel {
    /// 当前输入框顶部状态条是否应展示外部投影（空白新会话页隐藏投影，已有对话页保留原版悬浮投影）
    public var showsComposerStatusBarExternalShadow: Bool {
        ComposerStatusBarLayoutCalculator.shouldShowExternalShadow(
            hostRouteSignal: trackedWindow.hostRouteSignal,
            stats: snapshot.stats
        )
    }

    func startComposerStatusBarConfigCoordinator() {
        let coordinator = ComposerStatusBarConfigCoordinator()
        coordinator.onNeedsDisplayRefresh = { [weak self] in
            self?.refreshComposerStatusBarDisplayModel()
        }
        coordinator.start()
        statusBarConfigCoordinator = coordinator
        refreshComposerStatusBarDisplayModel()
    }

    func stopComposerStatusBarConfigCoordinator() {
        statusBarConfigCoordinator?.stop()
        statusBarConfigCoordinator = nil
    }

    func configureWindowTrackerCallbacks() {
        windowTracker.anchorRectCocoaProvider = { [weak self] hostFrame in
            guard let self else { return .zero }
            let center = CGPoint(x: hostFrame.midX, y: hostFrame.midY)
            let visibleScreen = NSScreen.screens.first(where: { $0.frame.contains(center) })?.visibleFrame
                ?? NSScreen.main?.visibleFrame
            let prefs = self.dropletPreferences
            let panelSize = DockAnchorCalculator.panelEnvelopeSize(forHudScale: prefs.hudScale, hudHeight: prefs.hudHeight)
            return DockAnchorCalculator.solvePanelAndAnchorLayout(
                hostFrame: hostFrame,
                anchorSize: DockAnchorCalculator.miniDotSize,
                panelSize: panelSize,
                anchor: self.anchorPosition,
                visibleScreenFrame: visibleScreen
            ).anchorFrame
        }
        windowTracker.selfCompanionWindowIDProvider = { [weak self] in
            self?.panelController?.panel.windowNumber
        }
        windowTracker.additionalCompanionWindowIDsProvider = { [weak self] in
            guard let self else { return [] }
            var ids: Set<Int> = []
            for ctrl in self.panelControllers.values where ctrl.panel.windowNumber > 0 {
                ids.insert(ctrl.panel.windowNumber)
            }
            for barCtrl in self.composerStatusBarControllers.values {
                for num in barCtrl.companionWindowNumbers where num > 0 {
                    ids.insert(num)
                }
            }
            return ids
        }
        windowTracker.companionWindowIDsForHostProvider = { [weak self] hostID in
            guard let self else { return [] }
            var ids: [Int] = []
            if let dropletNum = self.panelControllers[hostID]?.panel.windowNumber, dropletNum > 0 {
                ids.append(dropletNum)
            }
            if let barCtrl = self.composerStatusBarControllers[hostID] {
                ids.append(contentsOf: barCtrl.companionWindowNumbers)
            }
            return ids
        }
        windowTracker.isDraggingAnchorProvider = { [weak self] in
            self?.panelControllers.values.contains(where: { $0.stateMachine.isDragging }) ?? false
        }
        windowTracker.onStateChange = { [weak self] nextWindowState in
            self?.handleTrackedWindowUpdate(nextWindowState)
        }
    }

    func makeComposerStatusBarController(forHostWindowID hostWindowID: Int) -> ComposerStatusBarController {
        let bridge = ComposerStatusBarPetInteractionBridge()
        bridge.onInteractionEvent = { [weak self] event in
            self?.recordPetInteraction(event)
        }
        statusBarPetBridgesByHost[hostWindowID] = bridge

        let surface = UnifiedBarSurface(model: self, id: hostWindowID)
        let controller = ComposerStatusBarController(
            petInteractionBridge: bridge,
            fixedHostWindowID: hostWindowID
        ) { [weak self] in
            if let self {
                ComposerStatusBarView(viewModel: self, hostWindowID: hostWindowID, surface: surface)
            } else {
                EmptyView()
            }
        }
        surface.controller = controller
        controller.surface = surface
        bindStatusBarActionCallbacks(to: controller, hostWindowID: hostWindowID)
        bindStatusBarGeometryCallbacks(to: controller, hostWindowID: hostWindowID)
        bindStatusBarPathDropCallbacks(to: controller, hostWindowID: hostWindowID)
        controller.setBackdropAppearance(isDark: resolvedComposerStatusBarDarkBackdrop)
        return controller
    }

    private func bindStatusBarActionCallbacks(
        to controller: ComposerStatusBarController,
        hostWindowID: Int
    ) {
        bindStatusBarDrawerCallbacks(to: controller, hostWindowID: hostWindowID)
        controller.onToggleDetailsPanel = { [weak self] in
            self?.toggleDetailsFromStatusBar(forHostWindowID: hostWindowID)
        }
        controller.onHideStatusBar = { [weak self] in
            guard let self else { return }
            let scope = self.interactiveStatusBarScope(for: .antigravity)
            self.setShowComposerStatusBar(false, for: scope)
        }
        controller.currentShowDropletProvider = { [weak self] in
            self?.dropletPreferences.showDroplet ?? true
        }
        controller.onToggleDroplet = { [weak self] in
            self?.toggleShowDroplet()
        }
        controller.onOpenSettings = { [weak self] in
            if let handler = self?.onOpenStatusBarSettingsForHost {
                handler(.antigravity)
            } else {
                AppCoordinator.shared.openSettings(section: .statusBar)
            }
        }
        bindStatusBarOverrideAndScaleCallbacks(to: controller)
        bindStatusBarPetCallbacks(to: controller)
    }

    private func bindStatusBarOverrideAndScaleCallbacks(to controller: ComposerStatusBarController) {
        controller.hasHostCustomOverrideProvider = { [weak self] in
            self?.hasStatusBarCustomOverride(for: .antigravity) ?? false
        }
        controller.onToggleHostCustomOverride = { [weak self] enabled in
            guard let self else { return }
            if enabled {
                self.enableStatusBarCustomOverride(for: .antigravity)
            } else {
                self.clearStatusBarCustomOverride(for: .antigravity)
            }
        }
        controller.onOpenCustomConfig = { [weak self] in
            self?.openComposerStatusBarConfig()
        }
        controller.onCopyAIPrompt = { [weak self] in
            self?.copyComposerStatusBarAIPrompt()
        }
        controller.onRefreshTelemetry = { [weak self] in
            guard let self else { return }
            self.windowTracker.requestImmediateRouteRefreshIfNeeded(bypassCooldown: true)
            Task { await self.refreshTelemetry(force: true, forceRefreshQuota: true) }
        }
        controller.currentStatusBarScaleProvider = { [weak self] in
            self?.resolvedStatusBarPreferences(for: .antigravity).statusBarScale
                ?? DropletDisplayPreferences.defaultStatusBarScale
        }
        controller.onSelectStatusBarScale = { [weak self] scale, persist in
            guard let self else { return }
            self.setStatusBarScale(scale, persist: persist, for: self.interactiveStatusBarScope(for: .antigravity))
        }
        controller.currentGlassIntensityProvider = { [weak self] in
            self?.resolvedStatusBarPreferences(for: .antigravity).glassIntensity ?? .clear
        }
    }

    private func bindStatusBarPetCallbacks(to controller: ComposerStatusBarController) {
        controller.currentPetCompanionProvider = { [weak self] in
            self?.resolvedStatusBarPreferences(for: .antigravity).statusBarPetCompanion ?? .defaultStyle
        }
        controller.currentPetDailyStatsProvider = { [weak self] in
            self?.petDailyStats ?? .empty(for: ComposerStatusBarPetDailyStats.currentDateKey())
        }
        controller.onTogglePetEnabled = { [weak self] enabled in
            guard let self else { return }
            self.setStatusBarPetEnabled(enabled, for: self.interactiveStatusBarScope(for: .antigravity))
        }
        controller.currentPetSwarmEnabledProvider = { [weak self] in
            self?.resolvedStatusBarPreferences(for: .antigravity).statusBarPetSwarmEnabled ?? true
        }
        controller.onTogglePetSwarmEnabled = { [weak self] enabled in
            guard let self else { return }
            self.setStatusBarPetSwarmEnabled(enabled, for: self.interactiveStatusBarScope(for: .antigravity))
        }
        controller.onSelectPetCompanion = { [weak self] companion in
            guard let self else { return }
            self.setStatusBarPetCompanion(companion, for: self.interactiveStatusBarScope(for: .antigravity))
        }
        controller.customPetsProvider = { [weak self] in
            self?.customPets ?? []
        }
        controller.currentCustomPetIdProvider = { [weak self] in
            self?.activeCustomPet(for: .antigravity)?.id
        }
        controller.onSelectCustomPet = { [weak self] petId in
            guard let self else { return }
            self.selectCustomPet(id: petId, for: self.interactiveStatusBarScope(for: .antigravity))
        }
        controller.currentPetScaleProvider = { [weak self] in
            self?.resolvedStatusBarPreferences(for: .antigravity).statusBarPetScale
                ?? DropletDisplayPreferences.defaultStatusBarPetScale
        }
        controller.onSelectPetScale = { [weak self] scale, persist in
            guard let self else { return }
            self.setStatusBarPetScale(scale, persist: persist, for: self.interactiveStatusBarScope(for: .antigravity))
        }
        controller.currentAobaiPullModeProvider = { [weak self] in
            self?.resolvedStatusBarPreferences(for: .antigravity).aobaiSleighPullMode ?? .defaultMode
        }
        controller.onSelectAobaiPullMode = { [weak self] mode in
            guard let self else { return }
            self.setAobaiSleighPullMode(mode, for: self.interactiveStatusBarScope(for: .antigravity))
        }
    }

    private func bindStatusBarGeometryCallbacks(
        to controller: ComposerStatusBarController,
        hostWindowID: Int
    ) {
        controller.onAvailableWidthChanged = { [weak self] width in
            guard let self else { return }
            let current = self.statusBarAvailableWidth(forHostWindowID: hostWindowID)
            guard abs(current - width) > 1.0 else { return }
            self.composerStatusBarAvailableWidthsByHost[hostWindowID] = width
            if hostWindowID == self.trackedWindow.hostWindowID {
                self.composerStatusBarAvailableWidth = width
            }
            self.refreshComposerStatusBarDisplayModel(forHostWindowID: hostWindowID)
        }
        controller.onComposerFrameChanged = { [weak self] frame in
            self?.handleComposerFrameChanged(frame, forHostWindowID: hostWindowID)
        }
        controller.onSplitGapChanged = { [weak self] gap in
            guard let self else { return }
            if self.composerStatusBarSplitGapsByHost[hostWindowID] != gap {
                self.composerStatusBarSplitGapsByHost[hostWindowID] = gap
            }
            if hostWindowID == self.trackedWindow.hostWindowID, self.composerStatusBarSplitGap != gap {
                self.composerStatusBarSplitGap = gap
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
            self?.windowTracker.refreshGeometryFromWindowStack()
        }
        controller.onHostInteractionDetected = { [weak self] in
            self?.windowTracker.scheduleRouteRefreshAfterInteraction()
        }
        controller.isPointOccludedProvider = { [weak self] point in
            self?.windowTracker.isScreenPointOccludedBeforeHost(point, hostWindowID: hostWindowID) ?? false
        }
        controller.isRectOccludedBeforeHostProvider = { [weak self] rect, minRatio, safetyPadding in
            self?.windowTracker.isScreenRectOccludedBeforeHost(
                rect, hostWindowID: hostWindowID, minOverlapRatio: minRatio, safetyPaddingPt: safetyPadding
            ) ?? false
        }
    }

    /// 快捷切换对应宿主窗口的详情大面板展开/收起（供水滴及状态条右键菜单使用）
    public func toggleDetailsFromStatusBar(forHostWindowID hostWindowID: Int? = nil) {
        if isUnified { toggleUnifiedDetails(hostWindowID); return }
        dismissAllStatusBarDrawers()
        setManuallyHidden(false)
        let targetHostID = hostWindowID ?? activeInteractiveHostWindowID ?? trackedWindow.hostWindowID
        if let targetHostID {
            activeInteractiveHostWindowID = targetHostID
            collapseOtherDropletPanels(exceptHostID: targetHostID)
        }
        let targetController = targetHostID.flatMap { panelControllers[$0] } ?? panelController
        if let targetController {
            let expandOnHoverExit = !dropletPreferences.showDroplet
            targetController.mutateState { machine in
                if machine.isExpanded {
                    machine.collapse()
                } else {
                    machine.expandDetails(collapseOnHoverExit: expandOnHoverExit)
                }
            }
            return
        }
        if stateMachine.isExpanded {
            collapsePanel()
        } else {
            expandDetails(collapseOnHoverExit: !dropletPreferences.showDroplet)
        }
    }

    /// 生成（若不存在）并打开 `~/.config/agypulse/statusline.json` 进行定制编辑
    public func openComposerStatusBarConfig() {
        if let configURL = try? ComposerStatusBarConfigBootstrap.ensureConfigAndGuideExist() {
            statusBarConfigCoordinator?.reloadNow()
            NSWorkspace.shared.open(configURL)
        }
    }

    /// 生成（若不存在）并打开 `~/.config/agypulse/statusline.ts` 同时启用脚本模式
    public func generateComposerStatusBarScriptTemplate() {
        if let scriptURL = try? ComposerStatusBarConfigBootstrap.ensureSampleScriptAndEnable() {
            statusBarConfigCoordinator?.reloadNow()
            NSWorkspace.shared.open(scriptURL)
        }
    }

    /// 按需补齐说明指南并将 AI 定制提示词复制到系统剪贴板
    public func copyComposerStatusBarAIPrompt() {
        _ = try? ComposerStatusBarConfigBootstrap.ensureConfigAndGuideExist()
        statusBarConfigCoordinator?.reloadNow()
        copyStringToPasteboard(ComposerStatusBarTemplates.copyableAIPrompt(), toastLabel: "Toast · AI Prompt")
    }

    /// 将自定义状态条安全停用（或移入废纸篓备份损坏配置）并切回内置默认样式
    public func resetComposerStatusBarToBuiltInDefault() {
        try? ComposerStatusBarConfigBootstrap.disableCustomConfig()
        statusBarConfigCoordinator?.reloadNow()
    }

    /// 立即从磁盘重新读取状态条配置与脚本，并刷新实时状态和设置预览
    public func reloadComposerStatusBarConfig() {
        statusBarConfigCoordinator?.reloadNow()
        refreshComposerStatusBarDisplayModel()
    }

    /// 水滴头顶浮层卡片（会话回顾卡 / 迷你时间轴卡）当前的窄屏自适应宽度与形态规格
    public var taskHintLayoutSpec: DropletTaskHintLayoutSpec {
        settledTaskHintLayoutSpec
    }

    /// 窄屏卡片存在与正文重叠风险且鼠标靠近时自动淡出让行
    public var shouldGhostTaskHint: Bool {
        taskHintLayoutSpec.mayOverlapContent && isPointerNearTaskHint
    }

    /// 将 SwiftUI 测得的水滴头顶浮层卡片矩形转换为 AppKit 局部矩形并同步给鼠标靠近避让检测
    func updateMeasuredTaskHintSwiftUIRect(_ swiftUIRect: CGRect?, containerHeight: CGFloat) {
        let converted = swiftUIRect.flatMap { rect -> CGRect? in
            guard rect.width > 0, rect.height > 0 else { return nil }
            return ScreenCoordinateConverter.swiftUIToAppKitRect(rect, containerHeight: containerHeight)
        }
        let targetController = panelController
        targetController?.setTaskHintFrameInPanel(converted)
    }
}
