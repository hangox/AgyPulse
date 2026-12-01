import AgyPulseCore
import AppKit
import ApplicationServices
import Foundation
import SwiftUI

/// 输入框顶部动态状态条独立伴随窗口控制器（内部输入/分隔条拖拽 60fps 实时跟随，宿主窗口移动/缩放时静默淡出停稳后淡入）
@MainActor
public final class ComposerStatusBarController {
    enum PollCadence: Equatable {
        case fast
        case foregroundIdle
        case backgroundIdle
    }

    static let fastPollInterval: TimeInterval = 1.0 / 30.0
    static let idlePollInterval: TimeInterval = 1.20
    static let backgroundIdlePollInterval: TimeInterval = 2.00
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
    public var onToggleDetailsPanel: (() -> Void)?
    public var onHideStatusBar: (() -> Void)?
    public var onOpenSettings: (() -> Void)?
    public var onRefreshTelemetry: (() -> Void)?
    public var onOpenCustomConfig: (() -> Void)?
    public var onCopyAIPrompt: (() -> Void)?
    public var onAvailableWidthChanged: ((CGFloat) -> Void)?
    public var onComposerFrameChanged: ((CGRect?) -> Void)?
    public var onSplitGapChanged: ((ComposerStatusBarSplitGap?) -> Void)?
    public var splitWingWidthsProvider: ((CGFloat, ComposerStatusBarSplitGap) -> (left: CGFloat, right: CGFloat))?
    public var onHostWindowRefreshRequested: (() -> Void)?
    public var onBarScreenFrameChanged: (() -> Void)?
    public var isPointOccludedProvider: ((CGPoint) -> Bool)?
    public var isRectOccludedBeforeHostProvider: ((CGRect, Double, CGFloat) -> Bool)?

    let containerView: PassthroughHostingContainerView
    let geometryProbe = ComposerGeometryProbe()
    let revealAnimator: PanelSpringFollowAnimator

    var lastTrackedState: TrackedWindowState = .initial
    var trackedHostPID: pid_t = 0
    var trackedHostWindowID: Int?
    var elevationMode: CompanionWindowElevationMode = .attachedNormal
    var isEnabled = true
    var isManuallyHidden = false

    var currentLayout: ComposerStatusBarLayout?
    var lastComposerFrameCocoa: CGRect?
    var lastReportedComposerFrameCocoa: CGRect?
    var lastSampledBarScreenFrame: CGRect?
    var stableHostFrameCocoa: CGRect?
    var lastReportedAvailableWidth: CGFloat = 0
    var lastReportedSplitGap: ComposerStatusBarSplitGap?
    var activeFloatingControlFrameCocoa: CGRect?
    var preferredBarHeight: CGFloat = ComposerStatusBarLayoutCalculator.barHeight
    var preferredMaxBarWidth: CGFloat = ComposerStatusBarLayoutCalculator.maxBarWidth

    var isHostWindowTransitioning = false
    var isHiddenByPopup = false
    var pendingRevealWithFade = false
    var isFadingOutForTransition = false
    var isAnimatingRevealFadeIn = false
    var revealTargetFrame: CGRect?
    var fadeTransitionGeneration: UInt64 = 0
    var hostSettleTask: Task<Void, Never>?
    var popupRecheckTask: Task<Void, Never>?
    var floatingControlClearDebounceTask: Task<Void, Never>?

    var pollTimer: Timer?
    var currentPollCadence: PollCadence?
    var hotTrackingUntilUptime: TimeInterval = 0
    var reprobeQueued = false
    var pendingForceRebind = false
    var pendingForcePopupCheck = false
    var pendingForceFloatingControlCheck = false
    var lastLayoutEventReprobeUptime: TimeInterval = 0
    var lastScrollBoostUptime: TimeInterval = 0
    var hoverAvoidanceState = ComposerHoverAvoidanceState()

    var axObserver: AXObserver?
    var observedPID: pid_t = 0
    var globalMouseMoveMonitor: Any?
    var localMouseMoveMonitor: Any?
    var globalMouseDownMonitor: Any?
    var globalMouseDraggedMonitor: Any?
    var globalMouseUpMonitor: Any?
    var localMouseUpMonitor: Any?
    var globalKeyMonitor: Any?
    var globalScrollWheelMonitor: Any?

    public init<Content: View>(@ViewBuilder rootContent: () -> Content) {
        let initialSize = CGSize(
            width: 700 + ComposerStatusBarLayoutCalculator.panelShadowBleed * 2,
            height: ComposerStatusBarLayoutCalculator.barHeight + ComposerStatusBarLayoutCalculator.panelShadowBleed * 2
        )
        let initialEnvelope = CGRect(origin: .zero, size: initialSize)
        let container = PassthroughHostingContainerView(frameRect: initialEnvelope, rootView: rootContent())
        let companionPanel = FloatingCompanionPanel(contentRect: initialEnvelope)
        companionPanel.contentView = container
        self.containerView = container
        self.panel = companionPanel
        self.revealAnimator = PanelSpringFollowAnimator(
            panel: companionPanel,
            response: AgyMotion.statusBarRevealSpringResponse,
            dampingRatio: AgyMotion.statusBarRevealSpringDampingRatio
        )

        container.onContextMenuRequested = { [weak self] in
            self?.buildContextMenu() ?? NSMenu()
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
              elevationMode == .attachedNormal, panel.isVisible,
              trackedHostWindowID == windowID, windowID > 0 else {
            return
        }
        panel.order(.above, relativeTo: windowID)
    }

    /// 同步最新期望高度（单行/多行）与最大宽度上限并在显著变更时立即重算落位
    public func updatePreferredMetrics(barHeight: CGFloat, maxBarWidth: CGFloat) {
        let clampedHeight = min(96, max(20, barHeight))
        let clampedWidth = min(1100, max(260, maxBarWidth))
        guard abs(preferredBarHeight - clampedHeight) > 0.5
                || abs(preferredMaxBarWidth - clampedWidth) > 0.5 else {
            return
        }
        preferredBarHeight = clampedHeight
        preferredMaxBarWidth = clampedWidth
        if !isHostWindowTransitioning {
            scheduleCoalescedReprobe(forceRebind: false)
        }
    }

    /// 接收窗口追踪器状态并协调状态条显隐、层级、AXObserver、事件监听与运动策略
    public func applyTrackedWindowState(
        _ tracked: TrackedWindowState,
        hostPID: pid_t,
        isEnabled: Bool,
        isManuallyHidden: Bool
    ) {
        let prevWindowID = lastTrackedState.hostWindowID
        lastTrackedState = tracked
        self.isEnabled = isEnabled
        self.isManuallyHidden = isManuallyHidden

        guard isEnabled, !isManuallyHidden, tracked.shouldShowOverlay, tracked.isAccessibilityTrusted,
              hostPID > 0, let hostFrameCocoa = tracked.hostFrameCocoa,
              let hostWindowID = tracked.hostWindowID else {
            tearDownActiveTrackingAndHide()
            return
        }

        let hostChanged = trackedHostPID != hostPID || prevWindowID != hostWindowID
        trackedHostPID = hostPID
        if hostChanged {
            currentLayout = nil
        }
        let targetMode = resolveTargetElevationMode(for: tracked, ignoreCachedLayout: hostChanged)
        syncPanelPresentationMode(hostWindowID: hostWindowID, elevationMode: targetMode)
        ensureAXObserverAttached(for: hostPID)
        installMonitorsIfNeeded()

        if hostChanged {
            resetTransitionForNewHost(hostFrameCocoa: hostFrameCocoa)
            refreshComposerPlacement(forceRebind: true, hostFrameOverride: hostFrameCocoa)
            ensurePollTimerRunning()
            return
        }

        let hostFrameChanged = stableHostFrameCocoa.map { hasSignificantChange($0, hostFrameCocoa) } ?? false
        let action = ComposerStatusBarMotionPolicy.decide(
            isHostFrameChanged: hostFrameChanged,
            isInHostTransition: isHostWindowTransitioning,
            isHostSettledReveal: false
        )
        switch action {
        case .hideDuringHostTransition:
            if hostFrameChanged {
                stableHostFrameCocoa = hostFrameCocoa
                beginHostWindowTransition(isMousePressed: Self.isLeftMouseButtonCurrentlyPressed)
            }
        case .revealAfterHostSettled, .trackRealtimeImmediately:
            stableHostFrameCocoa = hostFrameCocoa
            refreshComposerPlacement(forceRebind: false, hostFrameOverride: hostFrameCocoa)
        }
        ensurePollTimerRunning()
    }

    /// 停止全部定时器、监听器与 AXObserver 并隐藏状态条面板
    public func tearDown() {
        tearDownActiveTrackingAndHide()
    }

    /// 判断给定全局屏幕点是否命中状态条可交互本体区域（供主浮窗过滤同应用外部点击收起冲突）
    public func containsInteractiveScreenPoint(_ screenPoint: CGPoint) -> Bool {
        guard panel.isVisible, !isHostWindowTransitioning, !isHiddenByPopup, let layout = currentLayout else {
            return false
        }
        let pointInPanel = CGPoint(x: screenPoint.x - panel.frame.minX, y: screenPoint.y - panel.frame.minY)
        return layout.interactiveRectsInPanel.contains { $0.contains(pointInPanel) }
    }

    /// 供 ViewModel 在指标文本变化后刷新当前裂开态双翼的精准交互命中矩形
    public func refreshSplitInteractiveRectsIfNeeded() {
        guard currentLayout?.splitGap != nil, !isHostWindowTransitioning else { return }
        scheduleCoalescedReprobe(forceRebind: false)
    }
}

private enum ResolvedComposerOutcome {
    case resolved(layout: ComposerStatusBarLayout, composerFrame: CGRect)
    case obscuredByPopup
    case occludedByExternalWindow
    case unavailable
}

// MARK: - 实时布局跟随与 60fps 热采样调度

extension ComposerStatusBarController {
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

    func refreshComposerPlacement(
        forceRebind: Bool,
        hostFrameOverride: CGRect? = nil,
        forceFadeReveal: Bool = false
    ) {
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

        applyResolvedComposerLayout(
            resolveComposerLayout(hostWindowID: hostWindowID, liveHostFrame: liveHostFrame, forceRebind: forceRebind),
            hostWindowID: hostWindowID,
            forceFadeReveal: forceFadeReveal
        )
    }

    private func applyResolvedComposerLayout(
        _ outcome: ResolvedComposerOutcome,
        hostWindowID: Int,
        forceFadeReveal: Bool
    ) {
        switch outcome {
        case let .resolved(layout, composerFrame):
            if let prev = lastComposerFrameCocoa, hasSignificantChange(prev, composerFrame) {
                boostHotTracking(duration: Self.composerChangeBoostSec)
            }
            lastComposerFrameCocoa = composerFrame
            reportComposerFrameIfChanged(composerFrame)
            let wasPopupHidden = isHiddenByPopup
            isHiddenByPopup = false
            syncPanelPresentationMode(
                hostWindowID: hostWindowID,
                elevationMode: lastTrackedState.companionElevationMode(isTargetOccluded: false)
            )
            let isPopupRestore = wasPopupHidden && !forceFadeReveal && !pendingRevealWithFade
            pendingRevealWithFade = false
            applyImmediatePlacement(to: layout, isPopupRestore: isPopupRestore)
        case .obscuredByPopup:
            pendingRevealWithFade = false
            fadeOutForPopupAvoidance()
        case .occludedByExternalWindow:
            hideForExternalWindowOcclusion()
        case .unavailable:
            isHiddenByPopup = false
            pendingRevealWithFade = false
            reportComposerFrameIfChanged(nil)
            hidePanelKeepingState()
        }
    }

    private func resolveComposerLayout(
        hostWindowID: Int, liveHostFrame: CGRect, forceRebind: Bool
    ) -> ResolvedComposerOutcome {
        let hostFrameQuartz = ScreenCoordinateConverter.cocoaToQuartz(
            rect: liveHostFrame, primaryScreenHeight: WindowGeometryProbe.primaryScreenHeight()
        )
        let forceProbe = forceRebind || pendingForceRebind
        pendingForceRebind = false
        let forcePopup = pendingForcePopupCheck
        pendingForcePopupCheck = false
        let forceFloating = pendingForceFloatingControlCheck
        pendingForceFloatingControlCheck = false
        let pointerContext = currentPointerProbeContext()
        guard let snapshot = geometryProbe.probe(
            pid: trackedHostPID, hostWindowID: hostWindowID, hostFrameQuartz: hostFrameQuartz,
            forceRebind: forceProbe, forcePopupCheck: forcePopup, forceFloatingControlCheck: forceFloating,
            isHostActive: lastTrackedState.isAntigravityActive, expectedBarHeight: preferredBarHeight,
            pointerQuartz: pointerContext.pointerQuartz, isPointerOnStatusBar: pointerContext.isPointerOnStatusBar
        ) else { return .unavailable }
        if snapshot.isObscuredByPopup {
            floatingControlClearDebounceTask?.cancel()
            floatingControlClearDebounceTask = nil
            activeFloatingControlFrameCocoa = nil
            return .obscuredByPopup
        }

        let effectiveFloatingControl = reconcileFloatingControlFrame(snapshot.floatingCenterControlFrameCocoa)
        let visibleScreen = screenContaining(hostFrame: liveHostFrame)?.visibleFrame
        guard let layout = ComposerStatusBarLayoutCalculator.solveLayout(
            composerFrameCocoa: snapshot.composerFrameCocoa, hostFrameCocoa: liveHostFrame,
            visibleScreenFrame: visibleScreen, barHeight: preferredBarHeight, maxBarWidth: preferredMaxBarWidth,
            floatingControlFrameCocoa: effectiveFloatingControl,
            splitWingWidthsProvider: splitWingWidthsProvider
        ) else { return .unavailable }
        return isLayoutOccludedByExternalWindow(layout) ? .occludedByExternalWindow
            : .resolved(layout: layout, composerFrame: snapshot.composerFrameCocoa)
    }

    private func evaluateMotionGate(
        hostWindowID: Int,
        fallbackHostFrame: CGRect,
        hostFrameOverride: CGRect?,
        forceFadeReveal: Bool
    ) -> CGRect? {
        let liveHostFrame = hostFrameOverride ?? readLiveHostFrameCocoa(windowID: hostWindowID) ?? fallbackHostFrame
        let hostFrameChanged: Bool
        if let stable = stableHostFrameCocoa {
            hostFrameChanged = hasSignificantChange(stable, liveHostFrame)
        } else {
            stableHostFrameCocoa = liveHostFrame
            hostFrameChanged = false
        }

        let action = ComposerStatusBarMotionPolicy.decide(
            isHostFrameChanged: hostFrameChanged, isInHostTransition: isHostWindowTransitioning, isHostSettledReveal: forceFadeReveal
        )
        switch action {
        case .hideDuringHostTransition:
            if hostFrameChanged {
                stableHostFrameCocoa = liveHostFrame
                beginHostWindowTransition(isMousePressed: Self.isLeftMouseButtonCurrentlyPressed)
                requestHostTrackerSyncAsync()
            }
            return nil
        case .revealAfterHostSettled, .trackRealtimeImmediately:
            stableHostFrameCocoa = liveHostFrame
            return liveHostFrame
        }
    }
}
