import AgyPulseCore
import AppKit
import QuartzCore

/// 窗口右上角 2.5D 交互萌宠独立无焦点 NSPanel 控制器
///
/// - 使用 `FloatingCompanionPanel`（`.nonactivatingPanel`），绝不抢夺宿主窗口焦点
/// - 接入 `PanelSpringFollowAnimator` 实现 120Hz 松手阻尼弹簧贴边跟随
/// - 在窗口隐藏、被完全遮挡或系统息屏时彻底暂停渲染定时器（0 FPS）
@MainActor
public final class CornerPetPanelController {
    public let panel: FloatingCompanionPanel
    public let stageView: CornerPetStageView
    public let assetLoader: CornerPetAssetLoader
    /// 多窗面板池模式下绑定的宿主窗口 ID（单窗兼容模式可为 nil）
    public let fixedHostWindowID: Int?
    let hostProvider: any HostWindowProvider

    public var onPreferencesChanged: ((CornerPetPreferences) -> Void)?
    public var onPreferencesPreviewChanged: ((CornerPetPreferences) -> Void)?
    public var onHostWindowRefreshRequested: (() -> Void)?
    public var onRoofPetGreetEchoRequested: (() -> Void)?
    public var onOpenSettings: (() -> Void)?
    public var hasHostCustomOverrideProvider: (() -> Bool)?
    public var onToggleHostCustomOverride: ((Bool) -> Void)?
    public var isPointOccludedProvider: ((CGPoint) -> Bool)?
    public var isRectOccludedProvider: ((CGRect) -> Bool)?
    public var isFullyOccludedProvider: ((CGRect) -> Bool)?
    public var currentGlassIntensityProvider: (() -> LiquidGlassIntensity)?
    public var composerFrameProvider: (() -> CGRect?)?
    public var hostPIDProvider: (() -> pid_t)?
    public var liveHostFrameProvider: ((Int) -> CGRect?)?
    let scalePreviewController = ComposerStatusBarScalePreviewController()

    var preferences: CornerPetPreferences
    var engine = CornerPetRigEngine()
    var aiState: CornerPetAIState = .idle
    var currentLayout: CornerPetSolvedLayout?
    var lastTrackedState: TrackedWindowState = .initial
    var latestHostFrame: CGRect?
    var displayedHostFrame: CGRect?
    var trackedHostWindowID: Int?
    var elevationMode: CompanionWindowElevationMode = .attachedNormal
    var isManuallyHidden = false
    var isHostWindowTransitioning = false
    var hasDeferredHostFrame = false
    var isLeftMouseButtonPressed = OverlayPointerMonitor.isLeftPressed
    var commitNextTrackedUpdateImmediately = false
    var isMenuTrackingActive = false
    var isScreenAsleep = false
    var isCompletelyOccluded = false
    var isFullyOccluded = false
    var isBottomLeftObstructedByComposer = false
    var fallbackComposerProbe: ComposerProbePipeline?
    var fallbackComposerFrameCocoa: CGRect?
    var fallbackComposerRecheckTask: Task<Void, Never>?
    var lastFallbackComposerProbeUptime: TimeInterval = 0
    var isFocusedHost = true
    var isTypingInteractive = true
    var isPowerSavingPassive = false
    var hostTransitionGeneration: UInt64 = 0
    var lastDeliveredRoofEchoCount: Int = 0
    var lastPointerScreenLocation: CGPoint?
    var lastPointerMoveTimestamp: CFTimeInterval = 0
    var edgeTransitionStateMachine = CornerPetEdgeTransitionStateMachine()
    var edgeTransitionTargetLayout: CornerPetSolvedLayout?
    var edgeTransitionTargetHostFrame: CGRect?
    var dragRawSideNormalizedY: Double?

    let followAnimator: PanelSpringFollowAnimator
    var followDebounceTask: Task<Void, Never>?
    var debouncedTransitionHostFrame: CGRect?
    var mouseUpRecheckTask: Task<Void, Never>?
    var globalMouseMoveMonitor: Any?
    var localMouseMoveMonitor: Any?
    var globalMouseUpMonitor: Any?
    var localMouseUpMonitor: Any?
    var globalMouseDownMonitor: Any?
    var localMouseDownMonitor: Any?
    var globalKeyDownMonitor: Any?
    var localKeyDownMonitor: Any?
    var observers: [NSObjectProtocol] = []

    init(
        preferences: CornerPetPreferences = .defaultPreferences,
        assetLoader: CornerPetAssetLoader = .shared,
        fixedHostWindowID: Int? = nil,
        hostProvider: any HostWindowProvider = AntigravityWindowProvider.shared
    ) {
        self.preferences = preferences
        self.assetLoader = assetLoader
        self.fixedHostWindowID = fixedHostWindowID
        self.hostProvider = hostProvider
        let visual = assetLoader.loadVisual(for: preferences.selectedPet)
        let dummyHost = CGRect(x: 0, y: 0, width: 1000, height: 700)
        let initialSolved = CornerPetGeometryPlanner.solveLayout(
            hostFrameCocoa: dummyHost,
            spec: visual.spec,
            scale: preferences.effectiveScale,
            dockOptions: CornerPetDockLayoutOptions(preferences: preferences),
            visibleScreenFrame: nil
        )
        let initialFrame = CGRect(origin: .zero, size: initialSolved.stageSize)
        let stage = CornerPetStageView(frame: initialFrame, visual: visual)
        stage.setResolvedDockEdge(initialSolved.resolvedEdge)
        let companionPanel = FloatingCompanionPanel(contentRect: initialFrame)
        companionPanel.contentView = stage

        self.stageView = stage
        self.panel = companionPanel
        self.followAnimator = PanelSpringFollowAnimator(panel: companionPanel)

        companionPanel.onBeforeExternalGeometryCorrection = {
            let windows = WindowGeometryProbe.readOnScreenWindowsFrontToBack()
            return !WindowGeometryProbe.isSystemDesktopOverviewActive(in: windows)
        }
        bindAnimatorCallbacks()
        bindStageCallbacks()
        installInteractionMonitors()
        installWorkspaceSleepObservers()
        syncStageRenderingSuspension()
    }

    public var isVisibleOnScreen: Bool {
        panel.isVisible
    }

    /// 同步宿主追踪快照并驱动显隐、层级、遮挡停表与 120Hz 物理弹簧跟随
    public func applyTrackedWindowState(_ tracked: TrackedWindowState, observationOnly: Bool = false) {
        // 仅跳过遥测通知中的重复几何解算。真实窗口栈通知、左下角输入框避让与转场必须重算。
        if observationOnly, tracked == lastTrackedState, panel.isVisible, !isHostWindowTransitioning,
           !commitNextTrackedUpdateImmediately, currentLayout != nil, stageView.resolvedDockEdge != .bottomLeft {
            return
        }
        lastTrackedState = tracked
        latestHostFrame = tracked.hostFrameCocoa
        guard shouldShowPetPanel, let hostFrame = tracked.hostFrameCocoa else {
            hideAndResetPanel()
            return
        }

        let visual = assetLoader.loadVisual(for: preferences.selectedPet)
        let layout = solvePetLayout(for: hostFrame, spec: visual.spec)
        let occluded = resolvePetOcclusion(petFrameCocoa: layout.petFrameCocoa, tracked: tracked)
        let fullyOccluded = resolvePetFullOcclusion(
            petFrameCocoa: layout.petFrameCocoa,
            occludedByThreshold: occluded
        )
        let obstructedByComposer = resolveBottomLeftComposerObstruction(
            layout: layout,
            hostFrame: hostFrame,
            tracked: tracked
        )
        isCompletelyOccluded = occluded
        isFullyOccluded = fullyOccluded
        isBottomLeftObstructedByComposer = obstructedByComposer

        if fullyOccluded || obstructedByComposer {
            if isHostWindowTransitioning {
                trackedHostWindowID = tracked.hostWindowID
                let forceCommit = commitNextTrackedUpdateImmediately
                commitNextTrackedUpdateImmediately = false
                applyWindowFollowUpdate(hostFrame: hostFrame, layout: layout, forceCommitDeferred: forceCommit)
                syncStageRenderingSuspension()
                return
            }
            suspendPanelForObstruction(
                hostWindowID: tracked.hostWindowID,
                layout: obstructedByComposer ? layout : nil
            )
            return
        }

        let targetMode = tracked.companionElevationMode(isTargetOccluded: occluded)
        syncPanelPresentationMode(hostWindowID: tracked.hostWindowID, elevationMode: targetMode)

        let forceCommit = commitNextTrackedUpdateImmediately
        commitNextTrackedUpdateImmediately = false
        applyWindowFollowUpdate(hostFrame: hostFrame, layout: layout, forceCommitDeferred: forceCommit)
        syncStageRenderingSuspension()
    }

    /// 更新用户偏好（启用开关、品种、尺寸、避让开关、眼神追踪）并立即刷新
    public func updatePreferences(_ next: CornerPetPreferences) {
        let petChanged = preferences.selectedPet != next.selectedPet
        let sizeChanged = abs(preferences.effectiveScale - next.effectiveScale) > 0.0005
            || preferences.sizePreset != next.sizePreset
        let dockChanged = preferences.dockPosition != next.dockPosition
            || abs(preferences.effectiveNormalizedY(for: .leftEdge) - next.effectiveNormalizedY(for: .leftEdge)) > 0.0005
            || abs(preferences.effectiveNormalizedY(for: .rightEdge) - next.effectiveNormalizedY(for: .rightEdge)) > 0.0005
            || abs(preferences.effectiveSideEdgeNormalizedY - next.effectiveSideEdgeNormalizedY) > 0.0005
        preferences = next
        applyUpdatedPreferences(next, petChanged: petChanged, sizeChanged: sizeChanged, dockChanged: dockChanged)
        syncStageRenderingSuspension()
    }

    /// 更新 AI 实时状态（完成庆祝 / 警觉 / 运行中 / 待机）
    public func updateAIState(_ nextAIState: CornerPetAIState) {
        if aiState != nextAIState { stageView.wakeFromSleepHold() }
        aiState = nextAIState
    }

    /// 热重载当前所选萌宠的最新本地贴图与骨骼配置（用于自定义皮肤修改后即时刷新）
    public func reloadCurrentPetVisual() {
        let visual = assetLoader.loadVisual(for: preferences.selectedPet)
        stageView.updateVisual(visual)
        applyTrackedWindowState(lastTrackedState)
    }

    /// 同步手势临时隐藏状态（与主浮窗保持一致）
    public func setManuallyHidden(_ hidden: Bool) {
        guard isManuallyHidden != hidden else { return }
        isManuallyHidden = hidden
        applyTrackedWindowState(lastTrackedState)
    }

    /// 同步右键菜单弹窗深浅色外观
    public func setBackdropAppearance(isDark: Bool) {
        let targetName: NSAppearance.Name = isDark ? .darkAqua : .aqua
        guard panel.appearance?.name != targetName else { return }
        panel.appearance = NSAppearance(named: targetName)
    }

    /// 同步宿主聚焦态、打字互动权限与非聚焦窗口省电静置模式
    public func setHostFocusState(
        isFocused: Bool,
        isTypingInteractive: Bool,
        isPowerSavingPassive: Bool
    ) {
        if isFocused && !isFocusedHost { stageView.wakeFromSleepHold() }
        self.isFocusedHost = isFocused
        self.isTypingInteractive = isTypingInteractive
        self.isPowerSavingPassive = isPowerSavingPassive
        if !isFocused && engine.isCompletedPatrolActive {
            engine.interruptCompletedPatrol()
        }
        stageView.setPowerSavingPassiveMode(isPowerSavingPassive)
    }

    /// 响应宿主前置提层快路径请求
    public func applyPreemptiveElevation(hostWindowID: Int, mode: CompanionWindowElevationMode) {
        guard shouldShowPetPanel, !isHostWindowTransitioning, !isFullyOccluded, !isBottomLeftObstructedByComposer,
              panel.isVisible, trackedHostWindowID == hostWindowID else {
            return
        }
        syncPanelPresentationMode(hostWindowID: hostWindowID, elevationMode: mode)
    }

    /// 同层附着模式下纠偏至宿主窗口正上方
    public func reassertOrderAboveHost(windowID: Int) {
        guard shouldShowPetPanel, !isHostWindowTransitioning, !isFullyOccluded, !isBottomLeftObstructedByComposer,
              elevationMode == .attachedNormal, panel.isVisible, trackedHostWindowID == windowID,
              windowID > 0 else {
            return
        }
        panel.order(.above, relativeTo: windowID)
    }

    /// 释放全部监听、动画与 DisplayLink
    public func tearDown() {
        scalePreviewController.tearDown()
        followAnimator.stop()
        followDebounceTask?.cancel()
        followDebounceTask = nil
        debouncedTransitionHostFrame = nil
        mouseUpRecheckTask?.cancel()
        mouseUpRecheckTask = nil
        resetFallbackComposerProbeState()
        isHostWindowTransitioning = false
        hostTransitionGeneration &+= 1
        onPreferencesChanged = nil
        onPreferencesPreviewChanged = nil
        onHostWindowRefreshRequested = nil
        onRoofPetGreetEchoRequested = nil
        onOpenSettings = nil
        hasHostCustomOverrideProvider = nil
        onToggleHostCustomOverride = nil
        isPointOccludedProvider = nil
        isRectOccludedProvider = nil
        isFullyOccludedProvider = nil
        currentGlassIntensityProvider = nil
        composerFrameProvider = nil
        hostPIDProvider = nil
        liveHostFrameProvider = nil
        stageView.tearDown()
        removeInteractionMonitors()
        let wsCenter = NSWorkspace.shared.notificationCenter
        observers.forEach { wsCenter.removeObserver($0); NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        panel.onBeforeExternalGeometryCorrection = nil
        panel.close()
    }
}
