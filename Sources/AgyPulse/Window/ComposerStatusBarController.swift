import AgyPulseCore
import AppKit
import ApplicationServices
import Foundation
import SwiftUI

/// 输入框顶部动态状态条独立伴随窗口控制器（内部输入/分隔条拖拽 60fps 实时跟随，宿主窗口移动/缩放时静默淡出停稳后淡入）
@MainActor
public final class ComposerStatusBarController {
    typealias PollCadence = ComposerStatusBarPollCadence

    static let hotWindowDurationSec: TimeInterval = 0.8
    static let composerChangeBoostSec: TimeInterval = 0.6
    static let hostSettleDelayAfterMouseUpNs: UInt64 = 120_000_000
    static let hostSettleDelayNonMouseNs: UInt64 = 140_000_000
    static let hostFadeOutDurationSec: TimeInterval = AgyMotion.statusBarHostDismissFadeOutSec
    static let popupFadeOutDurationSec: TimeInterval = AgyMotion.statusBarPopupDismissFadeOutSec
    static let floatingControlClearDebounceNs: UInt64 = 140_000_000

    static var isLeftMouseButtonCurrentlyPressed: Bool {
        (NSEvent.pressedMouseButtons & 1) != 0
    }

    public let panel: FloatingCompanionPanel
    /// 多窗面板池模式下绑定的宿主窗口 ID（单窗兼容模式可为 nil）
    public let fixedHostWindowID: Int?
    /// 绑定的宿主应用 Bundle Identifier 与特征档案
    public let targetBundleIdentifier: String
    public let hostProfile: ComposerHostProfile
    /// 是否在右键菜单展示 Antigravity 专属的「详情大面板 / 水滴球」操作项
    public let showsAntigravityPanelActions: Bool
    /// 是否启用状态条无限制路径拖拽接收与剪贴板路径填入（仅 Antigravity 宿主启用）
    public let supportsComposerPathDrop: Bool
    /// 右键菜单「隐藏状态条」自定义标题（nil 时使用默认文案）
    public var hideStatusBarMenuTitle: String?
    public var onCodexLiveHintsChanged: ((CodexComposerLiveHints) -> Void)?
    public var onDropHoverStateChanged: ((ComposerDropHoverState) -> Void)?
    public var onToggleDrawer: (() -> Void)?
    public var onDrawerDismissRequested: ((ComposerStatusBarDrawerDismissReason) -> Void)?
    public var onDrawerMetricsChanged: ((CGFloat, Bool) -> Void)?
    public var onToggleDetailsPanel: (() -> Void)?
    public var onHideStatusBar: (() -> Void)?
    public var currentShowDropletProvider: (() -> Bool)?
    public var onToggleDroplet: (() -> Void)?
    public var onOpenSettings: (() -> Void)?
    public var hasHostCustomOverrideProvider: (() -> Bool)?
    public var onToggleHostCustomOverride: ((Bool) -> Void)?
    public var onRefreshTelemetry: (() -> Void)?
    public var onOpenCustomConfig: (() -> Void)?
    public var onCopyAIPrompt: (() -> Void)?
    public var currentStatusBarScaleProvider: (() -> Double)?
    public var onSelectStatusBarScale: ((Double, Bool) -> Void)?
    public var currentGlassIntensityProvider: (() -> LiquidGlassIntensity)?
    public var currentPetCompanionProvider: (() -> ComposerStatusBarPetCompanion)?
    public var currentPetDailyStatsProvider: (() -> ComposerStatusBarPetDailyStats)?
    public var onTogglePetEnabled: ((Bool) -> Void)?
    public var currentPetSwarmEnabledProvider: (() -> Bool)?
    public var onTogglePetSwarmEnabled: ((Bool) -> Void)?
    public var onSelectPetCompanion: ((ComposerStatusBarPetCompanion) -> Void)?
    public var customPetsProvider: (() -> [CustomPetDefinition])?
    public var currentCustomPetIdProvider: (() -> String?)?
    public var onSelectCustomPet: ((String) -> Void)?
    public var currentPetScaleProvider: (() -> Double)?
    public var onSelectPetScale: ((Double, Bool) -> Void)?
    public var currentAobaiPullModeProvider: (() -> AobaiSleighPullMode)?
    public var onSelectAobaiPullMode: ((AobaiSleighPullMode) -> Void)?
    public var onAvailableWidthChanged: ((CGFloat) -> Void)?
    public var onComposerFrameChanged: ((CGRect?) -> Void)?
    public var onSplitGapChanged: ((ComposerStatusBarSplitGap?) -> Void)?
    public var splitWingWidthsProvider: ((CGFloat, ComposerStatusBarSplitGap) -> (left: CGFloat, right: CGFloat))?
    public var onHostWindowRefreshRequested: (() -> Void)?
    public var onHostInteractionDetected: (() -> Void)?
    public var isPointOccludedProvider: ((CGPoint) -> Bool)?
    public var isRectOccludedBeforeHostProvider: ((CGRect, Double, CGFloat) -> Bool)?

    let containerView: PassthroughHostingContainerView
    let hostProvider: any HostWindowProvider
    let pipeline: ComposerProbePipeline
    var hostPressStarted = false
    let revealAnimator: PanelSpringFollowAnimator
    let petInteractionBridge: ComposerStatusBarPetInteractionBridge
    let scalePreviewController = ComposerStatusBarScalePreviewController()
    var dropReceiver: ComposerStatusBarDropReceiverController?

    /// 状态条主伴随窗、拖拽预览微胶囊与路径接收窗口号集合（供遮挡评估豁免自身）
    public var companionWindowNumbers: [Int] {
        var ids: [Int] = []
        if panel.windowNumber > 0 { ids.append(panel.windowNumber) }
        if let previewId = scalePreviewController.activeWindowNumber { ids.append(previewId) }
        if let number = dropReceiver?.panel.windowNumber, number > 0 { ids.append(number) }
        return ids
    }

    var lastTrackedState: TrackedWindowState = .initial
    var trackedHostPID: pid_t = 0
    var trackedHostWindowID: Int?
    var elevationMode: CompanionWindowElevationMode = .attachedNormal
    var requestedHostPID: pid_t = 0
    var hasDisplayContent = true
    var surface = UnifiedBarSurface()
    var isEnabled = true
    var isManuallyHidden = false

    var currentLayout: ComposerStatusBarLayout?
    var lastComposerFrameCocoa: CGRect?
    var lastReportedComposerFrameCocoa: CGRect?
    var stableHostFrameCocoa: CGRect?
    var lastReportedAvailableWidth: CGFloat = 0
    var lastReportedSplitGap: ComposerStatusBarSplitGap?
    var lastReportedCodexLiveHints: CodexComposerLiveHints?
    var activeFloatingControlFrameCocoa: CGRect?
    var preferredBarHeight: CGFloat = ComposerStatusBarLayoutCalculator.barHeight
    var preferredMaxBarWidth: CGFloat = ComposerStatusBarLayoutCalculator.maxBarWidth
    var preferredExtraTopBleed: CGFloat = 0
    let drawerCollapse = EnvelopeCollapse()
    var drawerState = ComposerStatusBarControllerDrawerState()

    var isHostWindowTransitioning = false
    var isHiddenByPopup = false
    var pendingRevealWithFade = false
    var isFadingOutForTransition = false
    var isAnimatingRevealFadeIn = false
    var isRelocatingForComposerJump = false
    var pendingRelocationLayout: ComposerStatusBarLayout?
    var revealTargetFrame: CGRect?
    var fadeTransitionGeneration: UInt64 = 0
    var hostSettleTask: Task<Void, Never>?
    var unfocusedPostResizeRecheckTask: Task<Void, Never>?
    var popupRecheckTask: Task<Void, Never>?
    var floatingControlClearDebounceTask: Task<Void, Never>?

    var pollTimer: Timer?
    var currentPollCadence: PollCadence?
    var hotTrackingUntilUptime: TimeInterval = 0
    var unavailableRecoveryUntilUptime: TimeInterval = 0
    var lastLayoutRecoveryArmUptime: TimeInterval = 0
    var reprobeQueued = false
    var pendingForceRebind = false
    var pendingForcePopupCheck = false
    var pendingPopupIntent = ComposerPopupIntent.routine
    var pendingForceFloatingControlCheck = false
    var occludedLayout: ComposerStatusBarLayout?
    var lastLayoutRequestUptime: TimeInterval = 0
    var lastGeometryReadUptime: TimeInterval = 0
    var lastLayoutEventReprobeUptime: TimeInterval = 0
    var lastScrollBoostUptime: TimeInterval = 0
    var typingProbe = ComposerTypingProbe()
    var lastMousePassthroughPoint: CGPoint?
    var lastMousePassthroughUptime: TimeInterval = 0
    var hoverAvoidanceState = ComposerHoverAvoidanceState()
    var dropFeedbackTask: Task<Void, Never>?

    let geometryBurst = AXGeometryBurst()
    var axObserver: AXObserver?
    var observedPID: pid_t = 0
    var globalMouseMoveMonitor: Any?
    var localMouseMoveMonitor: Any?
    var ownsLeftPress = false
    var globalMouseDownMonitor: Any?
    var globalMouseDraggedMonitor: Any?
    var globalMouseUpMonitor: Any?
    var localMouseUpMonitor: Any?
    var globalKeyMonitor: Any?
    var globalScrollWheelMonitor: Any?

    init<Content: View>(
        petInteractionBridge: ComposerStatusBarPetInteractionBridge = ComposerStatusBarPetInteractionBridge(),
        fixedHostWindowID: Int? = nil,
        hostProvider: any HostWindowProvider = AntigravityWindowProvider.shared,
        @ViewBuilder rootContent: () -> Content
    ) {
        let descriptor = hostProvider.core.descriptor
        self.hostProvider = hostProvider
        self.fixedHostWindowID = fixedHostWindowID
        self.targetBundleIdentifier = descriptor.bundleIdentifier
        self.hostProfile = descriptor.id
        self.showsAntigravityPanelActions = descriptor.supportsAntigravityPanelActions
        self.supportsComposerPathDrop = descriptor.supportsComposerPathDrop
        self.hideStatusBarMenuTitle = descriptor.hideStatusBarMenuTitle
        self.pipeline = ComposerProbePipeline(hostProvider)
        let initialSize = CGSize(
            width: 700 + ComposerStatusBarLayoutCalculator.panelShadowBleed * 2,
            height: ComposerStatusBarLayoutCalculator.barHeight + ComposerStatusBarLayoutCalculator.panelShadowBleed * 2
        )
        let initialEnvelope = CGRect(origin: .zero, size: initialSize)
        let container = PassthroughHostingContainerView(frameRect: initialEnvelope, rootView: rootContent())
        let companionPanel = FloatingCompanionPanel(contentRect: initialEnvelope)
        container.useManagedSizing()
        companionPanel.contentView = container
        self.containerView = container
        self.panel = companionPanel
        self.petInteractionBridge = petInteractionBridge
        self.revealAnimator = PanelSpringFollowAnimator(
            panel: companionPanel,
            response: AgyMotion.statusBarRevealSpringResponse,
            dampingRatio: AgyMotion.statusBarRevealSpringDampingRatio
        )

        petInteractionBridge.onPetHitSurfaceChanged = { [weak self] in
            self?.handlePetHitSurfaceChanged()
        }
        container.onContextMenuRequested = { [weak self] in
            self?.buildContextMenu() ?? NSMenu()
        }
        container.onContextMenuAtPointRequested = { [weak self] localPoint in
            self?.buildContextMenu(atPanelPoint: localPoint) ?? NSMenu()
        }
        companionPanel.onBeforeExternalGeometryCorrection = { [weak self] in
            let windows = WindowGeometryProbe.readOnScreenWindowsFrontToBack()
            if WindowGeometryProbe.isSystemDesktopOverviewActive(in: windows) {
                self?.hidePanelKeepingState()
                return false
            }
            return true
        }
        bindRevealAnimator()
        installPathDropHandlersIfSupported()
    }

    /// 同步外部背景明暗，使 .clear 液态玻璃与右键菜单跟随 Antigravity 宿主外观
    public func setBackdropAppearance(isDark: Bool) {
        let targetName: NSAppearance.Name = isDark ? .darkAqua : .aqua
        guard panel.appearance?.name != targetName else { return }
        panel.appearance = NSAppearance(named: targetName)
    }

    /// 供外层在同层附着 Z-Order 纠偏时将状态条一并贴回宿主窗口正上方
    public func reassertOrderAboveHost(windowID: Int) {
        guard isEnabled, !isManuallyHidden, !isHostWindowTransitioning, !isHiddenByPopup,
              !isRelocatingForComposerJump,
              elevationMode == .attachedNormal, panel.isVisible,
              trackedHostWindowID == windowID, windowID > 0 else {
            return
        }
        panel.order(.above, relativeTo: windowID)
        syncDropReceiver(reorder: true)
    }

    /// 同步最新期望高度（单行/多行）、最大宽度上限与屋顶宠物额外顶部出血并在显著变更时立即重算落位
    public func updatePreferredMetrics(
        barHeight: CGFloat,
        maxBarWidth: CGFloat,
        extraTopBleed: CGFloat = 0
    ) {
        let clampedHeight = min(144, max(20, barHeight))
        let clampedWidth = min(ComposerStatusBarStyleSpec.maxAllowedWidth, max(260, maxBarWidth))
        let clampedTop = max(0, extraTopBleed)
        guard abs(preferredBarHeight - clampedHeight) > 0.5
                || abs(preferredMaxBarWidth - clampedWidth) > 0.5
                || abs(preferredExtraTopBleed - clampedTop) > 0.5 else {
            return
        }
        preferredBarHeight = clampedHeight
        preferredMaxBarWidth = clampedWidth
        preferredExtraTopBleed = clampedTop
        if !isHostWindowTransitioning {
            scheduleCoalescedReprobe(forceRebind: false)
        }
    }

    /// 停止全部定时器、监听器与 AXObserver 并隐藏或彻底销毁状态条面板
    public func tearDown(destroyPanel: Bool = false) {
        tearDownActiveTrackingAndHide()
        if destroyPanel {
            if surface.model?.unified.pinnedSurface === surface { surface.model?.closeUnifiedPanel() }
            surface.controller = nil
            revealAnimator.stop()
            revealAnimator.onFrameOrigin = nil
            revealAnimator.onSettled = nil
            scalePreviewController.tearDown()
            dropReceiver?.panel.close()
            dropReceiver = nil
            clearExternalCallbacksOnTearDown()
            containerView.tearDown()
            panel.contentView = nil
            panel.close()
        }
    }
}

enum ResolvedComposerOutcome {
    case resolved(layout: ComposerStatusBarLayout, composerFrame: CGRect)
    case obscuredByPopup
    case occludedByExternalWindow
    case unavailable
}

// MARK: - 实时布局跟随、命中区与 60fps 热采样调度

extension ComposerStatusBarController {
    /// 判断给定全局屏幕点是否命中状态条可交互本体区域（供主浮窗过滤同应用外部点击收起冲突）
    public func containsInteractiveScreenPoint(_ screenPoint: CGPoint) -> Bool {
        guard panel.isVisible, !isHostWindowTransitioning, !isHiddenByPopup,
              !isRelocatingForComposerJump,
              panel.frame.contains(screenPoint), let layout = currentLayout else {
            return false
        }
        let pointInPanel = CGPoint(x: screenPoint.x - panel.frame.minX, y: screenPoint.y - panel.frame.minY)
        return combinedInteractiveRects(for: layout).contains { $0.contains(pointInPanel) }
    }

    /// 供 ViewModel 在指标文本变化后刷新当前裂开态双翼的精准交互命中矩形
    public func refreshSplitInteractiveRectsIfNeeded() {
        guard let layout = currentLayout, layout.splitGap != nil, !isHostWindowTransitioning else { return }
        let updated = ComposerStatusBarLayoutCalculator.updatingSplitHitRects(layout, widths: splitWingWidthsProvider)
        guard updated != layout else { return }
        currentLayout = updated
        containerView.interactiveRects = combinedInteractiveRects(for: updated)
        syncMousePassthrough(at: NSEvent.mouseLocation)
    }

    var currentPetHitRectInPanel: CGRect? {
        guard let layout = currentLayout else { return nil }
        let liftOffset: CGFloat = drawerState.isExpanded
            ? max(0, drawerState.resolvedExpandedHeight - layout.barRectInPanel.height)
            : 0
        let rect = petInteractionBridge.petHitRectInBar
        guard rect.width > 1, rect.height > 1 else { return nil }
        return CGRect(
            x: layout.barRectInPanel.minX + rect.minX,
            y: layout.barRectInPanel.maxY + liftOffset + (petInteractionBridge.roofHeight - rect.maxY),
            width: rect.width,
            height: rect.height
        )
    }

    func combinedInteractiveRects(for layout: ComposerStatusBarLayout) -> [CGRect] {
        if surface.enabled, let extra = surface.overlayRect { return layout.interactiveRectsInPanel + [extra] }
        let rect = petInteractionBridge.petHitRectInBar
        let validPetRect: CGRect? = (rect.width > 1 && rect.height > 1) ? rect : nil
        return ComposerStatusBarDrawerLayoutPlanner.resolveInteractiveRectsInPanel(
            layout: layout,
            isDrawerExpanded: drawerState.isExpanded,
            expandedTotalHeight: drawerState.resolvedExpandedHeight,
            petHitRectInBar: validPetRect,
            petRoofHeight: petInteractionBridge.roofHeight
        )
    }

    func handlePetHitSurfaceChanged() {
        guard panel.isVisible, !isFadingOutForTransition, !isHostWindowTransitioning, let layout = currentLayout else { return }
        containerView.interactiveRects = combinedInteractiveRects(for: layout)
        let point = NSEvent.mouseLocation
        if !panel.ignoresMouseEvents || panel.frame.contains(point) { syncMousePassthrough(at: point) }
    }

    func boostHotTracking(duration: TimeInterval) {
        let target = ProcessInfo.processInfo.systemUptime + duration
        if target > hotTrackingUntilUptime { hotTrackingUntilUptime = target }
        ensurePollTimerRunning()
    }

    func scheduleCoalescedReprobe(forceRebind: Bool) {
        if forceRebind { pendingForceRebind = true }
        guard !reprobeQueued else { return }
        reprobeQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.reprobeQueued = false
            guard !self.isHostWindowTransitioning else { return }
            let force = self.pendingForceRebind
            self.pendingForceRebind = false
            self.refreshComposerPlacement(forceRebind: force)
        }
    }
}

extension ComposerStatusBarController {
    func refreshComposerPlacement(
        forceRebind: Bool,
        hostFrameOverride: CGRect? = nil,
        forceFadeReveal: Bool = false
    ) {
        if handleUntrustedHost() { return }
        guard isEnabled, !isManuallyHidden, lastTrackedState.shouldShowOverlay,
              lastTrackedState.isAccessibilityTrusted, trackedHostPID > 0,
              let fallbackHostFrame = hostFrameOverride ?? lastTrackedState.hostFrameCocoa,
              let hostWindowID = lastTrackedState.hostWindowID else {
            tearDownActiveTrackingAndHide()
            return
        }

        guard let liveHostFrame = evaluateMotionGate(
            hostWindowID: hostWindowID, fallbackHostFrame: fallbackHostFrame,
            hostFrameOverride: hostFrameOverride, forceFadeReveal: forceFadeReveal
        ) else { return }

        requestComposerLayout(hostWindowID: hostWindowID, liveHostFrame: liveHostFrame,
                              forceRebind: forceRebind, reveal: forceFadeReveal)
    }
}
