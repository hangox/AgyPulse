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

    func refreshComposerStatusBarDisplayModel() {
        let nextState = evaluateStatusBarViewState()
        if composerStatusBarState != nextState {
            composerStatusBarState = nextState
            composerStatusBarController?.refreshSplitInteractiveRectsIfNeeded()
        }
        let isPetEnabled = dropletPreferences.statusBarPetCompanion.isEnabled || activeCustomPet != nil
        let effectivePetScale = DropletDisplayPreferences.resolvedEffectivePetScale(
            statusBarScale: dropletPreferences.statusBarScale,
            petScale: dropletPreferences.statusBarPetScale
        )
        let extraTop = isPetEnabled
            ? ComposerStatusBarLayoutCalculator.petRoofExtraBleed(forScale: Double(effectivePetScale))
            : 0
        composerStatusBarController?.updatePreferredMetrics(
            barHeight: nextState.displayModel.computedBarHeight,
            maxBarWidth: nextState.displayModel.style.maxWidth,
            extraTopBleed: extraTop
        )
    }

    private func evaluateStatusBarViewState() -> ComposerStatusBarViewState {
        if let coordinator = statusBarConfigCoordinator {
            let model = coordinator.evaluate(
                snapshot: snapshot,
                preferences: dropletPreferences,
                availableWidth: composerStatusBarAvailableWidth,
                isDark: resolvedComposerStatusBarDarkBackdrop,
                isActiveOnScreen: shouldRunTelemetry && dropletPreferences.showComposerStatusBar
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
            preferences: dropletPreferences,
            availableWidth: composerStatusBarAvailableWidth
        )
        return ComposerStatusBarViewState(
            displayModel: model,
            modeTitle: L10n.tr("内置默认", en: "Built-in Default"),
            isCustomized: false,
            errorHint: nil,
            configRevision: 0
        )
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
            Set(self?.composerStatusBarController?.companionWindowNumbers ?? [])
        }
        windowTracker.isDraggingAnchorProvider = { [weak self] in
            self?.stateMachine.isDragging ?? false
        }
        windowTracker.onStateChange = { [weak self] nextWindowState in
            self?.handleTrackedWindowUpdate(nextWindowState)
        }
    }

    func makeComposerStatusBarController() -> ComposerStatusBarController {
        petInteractionBridge.onInteractionEvent = { [weak self] event in
            self?.recordPetInteraction(event)
        }
        let controller = ComposerStatusBarController(petInteractionBridge: petInteractionBridge) { [weak self] in
            if let self {
                ComposerStatusBarView(viewModel: self)
            } else {
                EmptyView()
            }
        }
        bindStatusBarActionCallbacks(to: controller)
        bindStatusBarGeometryCallbacks(to: controller)
        controller.setBackdropAppearance(isDark: resolvedComposerStatusBarDarkBackdrop)
        return controller
    }

    private func bindStatusBarActionCallbacks(to controller: ComposerStatusBarController) {
        controller.onToggleDetailsPanel = { [weak self] in
            self?.toggleDetailsFromStatusBar()
        }
        controller.onHideStatusBar = { [weak self] in
            self?.setShowComposerStatusBar(false)
        }
        controller.currentShowDropletProvider = { [weak self] in
            self?.dropletPreferences.showDroplet ?? true
        }
        controller.onToggleDroplet = { [weak self] in
            self?.toggleShowDroplet()
        }
        controller.onOpenSettings = {
            AppCoordinator.shared.openSettings(section: .statusBar)
        }
        controller.onOpenCustomConfig = { [weak self] in
            self?.openComposerStatusBarConfig()
        }
        controller.onCopyAIPrompt = { [weak self] in
            self?.copyComposerStatusBarAIPrompt()
        }
        controller.onRefreshTelemetry = { [weak self] in
            guard let self else { return }
            Task { await self.refreshTelemetry(force: true, forceRefreshQuota: true) }
        }
        controller.currentStatusBarScaleProvider = { [weak self] in
            self?.dropletPreferences.statusBarScale ?? DropletDisplayPreferences.defaultStatusBarScale
        }
        controller.onSelectStatusBarScale = { [weak self] scale, persist in
            self?.setStatusBarScale(scale, persist: persist)
        }
        controller.currentGlassIntensityProvider = { [weak self] in
            self?.dropletPreferences.glassIntensity ?? .clear
        }
        bindStatusBarPetCallbacks(to: controller)
    }

    private func bindStatusBarPetCallbacks(to controller: ComposerStatusBarController) {
        controller.currentPetCompanionProvider = { [weak self] in
            self?.dropletPreferences.statusBarPetCompanion ?? .defaultStyle
        }
        controller.currentPetDailyStatsProvider = { [weak self] in
            self?.petDailyStats ?? .empty(for: ComposerStatusBarPetDailyStats.currentDateKey())
        }
        controller.onTogglePetEnabled = { [weak self] enabled in
            self?.setStatusBarPetEnabled(enabled)
        }
        controller.onSelectPetCompanion = { [weak self] companion in
            self?.setStatusBarPetCompanion(companion)
        }
        controller.customPetsProvider = { [weak self] in
            self?.customPets ?? []
        }
        controller.currentCustomPetIdProvider = { [weak self] in
            self?.activeCustomPet?.id
        }
        controller.onSelectCustomPet = { [weak self] petId in
            self?.selectCustomPet(id: petId)
        }
        controller.currentPetRenderStyleProvider = { [weak self] in
            self?.dropletPreferences.statusBarPetRenderStyle ?? .defaultStyle
        }
        controller.onSelectPetRenderStyle = { [weak self] style in
            self?.setStatusBarPetRenderStyle(style)
        }
        controller.currentPetScaleProvider = { [weak self] in
            self?.dropletPreferences.statusBarPetScale ?? DropletDisplayPreferences.defaultStatusBarPetScale
        }
        controller.onSelectPetScale = { [weak self] scale, persist in
            self?.setStatusBarPetScale(scale, persist: persist)
        }
    }

    private func bindStatusBarGeometryCallbacks(to controller: ComposerStatusBarController) {
        controller.onAvailableWidthChanged = { [weak self] width in
            guard let self, abs(self.composerStatusBarAvailableWidth - width) > 1.0 else {
                return
            }
            self.composerStatusBarAvailableWidth = width
            self.refreshComposerStatusBarDisplayModel()
        }
        controller.onComposerFrameChanged = { [weak self] frame in
            self?.handleComposerFrameChanged(frame)
        }
        controller.onSplitGapChanged = { [weak self] gap in
            guard let self, self.composerStatusBarSplitGap != gap else { return }
            self.composerStatusBarSplitGap = gap
        }
        controller.splitWingWidthsProvider = { [weak self] totalWidth, gap in
            guard let self else {
                return (gap.leftWingMaxWidth, gap.rightWingMaxWidth(totalBarWidth: totalWidth))
            }
            let plan = ComposerStatusBarSplitPlanner.planSplit(
                displayModel: self.composerStatusBarState.displayModel,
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
        controller.isPointOccludedProvider = { [weak self] point in
            self?.windowTracker.isScreenPointOccludedBeforeHost(point) ?? false
        }
        controller.isRectOccludedBeforeHostProvider = { [weak self] rect, minRatio, safetyPadding in
            self?.windowTracker.isScreenRectOccludedBeforeHost(rect, minOverlapRatio: minRatio, safetyPaddingPt: safetyPadding) ?? false
        }
    }

    /// 单击输入框顶部状态条快捷切换详情大面板展开/收起（水滴关闭时展开，移入后移出自动收起）
    public func toggleDetailsFromStatusBar() {
        setManuallyHidden(false)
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

    /// 同步计算状态条设置页预览结果（不受桌面显示状态开关门控）
    func evaluateComposerStatusBarPreviewSync(
        snapshot previewSnapshot: TelemetrySnapshot,
        availableWidth: CGFloat,
        isDark: Bool
    ) -> ComposerStatusBarPreviewResult {
        if let coordinator = statusBarConfigCoordinator {
            return coordinator.evaluatePreviewSync(
                snapshot: previewSnapshot,
                preferences: dropletPreferences,
                availableWidth: availableWidth,
                isDark: isDark
            )
        }
        let builtIn = ComposerStatusBarEvaluator.evaluate(
            snapshot: previewSnapshot,
            preferences: dropletPreferences,
            availableWidth: availableWidth
        )
        return ComposerStatusBarPreviewResult(
            displayModel: builtIn,
            modeTitle: L10n.tr("内置默认", en: "Built-in Default"),
            isCustomized: false,
            errorHint: nil,
            isRunningScript: false
        )
    }

    /// 异步计算状态条设置页预览结果（支持在设置页独立执行一次脚本）
    func evaluateComposerStatusBarPreviewAsync(
        snapshot previewSnapshot: TelemetrySnapshot,
        availableWidth: CGFloat,
        isDark: Bool
    ) async -> ComposerStatusBarPreviewResult {
        if let coordinator = statusBarConfigCoordinator {
            return await coordinator.evaluatePreviewAsync(
                snapshot: previewSnapshot, preferences: dropletPreferences, availableWidth: availableWidth, isDark: isDark
            )
        }
        return evaluateComposerStatusBarPreviewSync(
            snapshot: previewSnapshot, availableWidth: availableWidth, isDark: isDark
        )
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
        panelController?.setTaskHintFrameInPanel(converted)
    }
}
