import AgyPulseCore
import AppKit
import Observation
import SwiftUI

/// ChatGPT (Codex) 桌面版独立多窗口输入框状态条协调器（零入侵 Antigravity 主链路，支持双宿主同屏并存）
@MainActor
@Observable
public final class CodexCompanionCoordinator {
    public static let shared = CodexCompanionCoordinator()
    public static let idlePollIntervalNs: UInt64 = 3_000_000_000
    public static let activePollIntervalNs: UInt64 = 750_000_000

    public internal(set) var trackedWindow: TrackedWindowState = .initial
    public internal(set) var resolvedDarkBackdrop: Bool
    public internal(set) var sessionSwitchToken: Int = 0
    public internal(set) var expandedDrawerHostWindowID: Int?
    public internal(set) var snapshotsByHost: [Int: TelemetrySnapshot] = [:]
    public internal(set) var statusBarStatesByHost: [Int: ComposerStatusBarViewState] = [:]
    public internal(set) var drawerModelsByHost: [Int: ComposerStatusBarDrawerModel] = [:]
    public internal(set) var drawerMetricsByHost: [Int: ComposerStatusBarDrawerResolvedMetrics] = [:]
    public internal(set) var availableWidthsByHost: [Int: CGFloat] = [:]
    public internal(set) var splitGapsByHost: [Int: ComposerStatusBarSplitGap] = [:]
    public internal(set) var composerFramesByHost: [Int: CGRect] = [:]

    let hostProvider: any HostWindowProvider
    @ObservationIgnored let windowTracker: AntigravityWindowTracker
    @ObservationIgnored let telemetryService: CodexTelemetryService
    @ObservationIgnored weak var viewModel: OverlayViewModel?
    @ObservationIgnored var statusBarControllers: [Int: ComposerStatusBarController] = [:]
    @ObservationIgnored var petBridgesByHost: [Int: ComposerStatusBarPetInteractionBridge] = [:]
    @ObservationIgnored var liveHintsByHost: [Int: CodexComposerLiveHints] = [:]
    @ObservationIgnored var lastHostFramesByHost: [Int: CGRect] = [:]
    @ObservationIgnored var lastObservedSessionKeyByHost: [Int: String] = [:]
    @ObservationIgnored var fileRefreshTask: Task<Void, Never>?
    @ObservationIgnored var fileWatcher: CodexStateFileWatcher?
    @ObservationIgnored let backgroundReadyAt = ContinuousClock.now + .seconds(2)
    @ObservationIgnored var lastFetchUptime: TimeInterval = 0
    @ObservationIgnored var pollingTask: Task<Void, Never>?
    @ObservationIgnored var activeRefreshTask: Task<Void, Never>?
    @ObservationIgnored var pendingForceRefresh = false
    @ObservationIgnored var pendingForceDailyRefresh = false
    @ObservationIgnored var themeObserver: NSObjectProtocol?
    @ObservationIgnored var latestHostTheme: AntigravityThemeSnapshot = .unavailable
    @ObservationIgnored var sampledBarLuminance: Double?
    @ObservationIgnored var lastSampleNs: UInt64 = 0
    @ObservationIgnored var lastSampleSignature: BackdropSampleSignature?
    @ObservationIgnored var sampleTask: Task<Void, Never>?
    @ObservationIgnored var lastDisplayRefreshUptime: TimeInterval = 0
    @ObservationIgnored var isObservingViewModel = false
    @ObservationIgnored private var isStarted = false

    init(
        hostProvider: CodexWindowProvider = .shared,
        telemetryService: CodexTelemetryService = CodexTelemetryService(),
        permissionManager: AccessibilityPermissionManager = .shared
    ) {
        self.hostProvider = hostProvider
        self.telemetryService = telemetryService
        self.windowTracker = AntigravityWindowTracker(
            hostProvider: hostProvider,
            permissionManager: permissionManager
        )
        self.resolvedDarkBackdrop = OverlayViewModel.currentSystemIsDark()
    }

    /// 绑定全局 OverlayViewModel 并按偏好开关启动 ChatGPT (Codex) 状态条协调
    public func start(with viewModel: OverlayViewModel) {
        self.viewModel = viewModel
        guard !isStarted else {
            syncFeatureActivationFromViewModel()
            return
        }
        isStarted = true
        installBackgroundDailyUsageHandler()
        installBackgroundQuotaHandler()
        installThemeObserver()
        configureWindowTrackerCallbacks()
        startObservingViewModelIfNeeded()
        syncFeatureActivationFromViewModel()
    }

    /// 彻底停止追踪、监听、采样与全部状态条窗口实例
    public func stop() {
        isStarted = false
        isObservingViewModel = false
        stopTelemetryRuntime()
        sampleTask?.cancel()
        sampleTask = nil
        if let themeObserver {
            DistributedNotificationCenter.default().removeObserver(themeObserver)
            self.themeObserver = nil
        }
        windowTracker.stopTracking()
        tearDownAllControllers()
        viewModel = nil
    }

    /// 辅助功能权限刚授予时即时重刷 ChatGPT 窗口状态
    public func handleAccessibilityTrustGranted() {
        guard isTrackingActive else { return }
        windowTracker.refreshWindowStateFromActiveChannel()
    }

    /// 屏幕录制权限刚授予时即时重新采样 ChatGPT 状态条底板亮度
    public func handleScreenCapturePermissionGranted() {
        guard isTrackingActive else { return }
        recomputeResolvedBackdrop()
        scheduleBackdropLuminanceSample(force: true)
    }

    var isStatusBarActive: Bool {
        guard let vm = viewModel else { return false }
        return !vm.isManuallyHidden
            && vm.dropletPreferences.enableCodexStatusBar
            && vm.resolvedStatusBarPreferences(for: .codex).showComposerStatusBar
    }

    var isCornerPetActive: Bool {
        guard let vm = viewModel else { return false }
        return !vm.isManuallyHidden
            && vm.dropletPreferences.enableCodexStatusBar
            && CornerPetCoordinator.shared.resolvedPreferences(for: .codex).isEnabled
    }

    var isTrackingActive: Bool {
        isStatusBarActive || isCornerPetActive
    }

    var shouldRunTelemetry: Bool {
        isTrackingActive && trackedWindow.shouldShowOverlay
    }

    func snapshot(forHostWindowID hostWindowID: Int?) -> TelemetrySnapshot {
        if let hostWindowID, let cached = snapshotsByHost[hostWindowID] {
            return cached
        }
        if let primaryID = trackedWindow.hostWindowID, let cached = snapshotsByHost[primaryID] {
            return cached
        }
        return makeInitialLoadingSnapshot()
    }

    func statusBarViewState(forHostWindowID hostWindowID: Int?) -> ComposerStatusBarViewState {
        if let hostWindowID, let cached = statusBarStatesByHost[hostWindowID] {
            return cached
        }
        if let primaryID = trackedWindow.hostWindowID, let cached = statusBarStatesByHost[primaryID] {
            return cached
        }
        return .initial
    }

    func drawerModel(forHostWindowID hostWindowID: Int?) -> ComposerStatusBarDrawerModel {
        if let hostWindowID, let cached = drawerModelsByHost[hostWindowID] {
            return cached
        }
        let prefs = viewModel?.resolvedDropletPreferencesForStatusBar(host: .codex) ?? .defaultPreferences
        return ComposerStatusBarDrawerEvaluator.evaluate(
            snapshot: snapshot(forHostWindowID: hostWindowID),
            preferences: prefs,
            metricsPolicy: hostProvider.core.metricsPolicy
        )
    }

    func drawerMetrics(
        forHostWindowID hostWindowID: Int?,
        hasDiagnostics: Bool,
        hasUpdateBanner: Bool = false,
        barHeight: CGFloat,
        uiScale: CGFloat
    ) -> ComposerStatusBarDrawerResolvedMetrics {
        if let hostWindowID, let cached = drawerMetricsByHost[hostWindowID] {
            return cached
        }
        let fallback = ComposerStatusBarDrawerLayoutPlanner.idealTotalHeight(
            hasDiagnostics: hasDiagnostics,
            hasUpdateBanner: hasUpdateBanner,
            barHeight: barHeight,
            uiScale: uiScale
        )
        return ComposerStatusBarDrawerResolvedMetrics(expandedHeight: fallback, needsScrollFallback: false)
    }

    func isDrawerExpanded(forHostWindowID hostWindowID: Int?) -> Bool {
        guard let expandedID = expandedDrawerHostWindowID else { return false }
        let targetID = hostWindowID ?? trackedWindow.hostWindowID
        return targetID != nil && targetID == expandedID
    }

    func availableWidth(forHostWindowID hostWindowID: Int?) -> CGFloat {
        hostWindowID.flatMap { availableWidthsByHost[$0] } ?? 720
    }

    func splitGap(forHostWindowID hostWindowID: Int?) -> ComposerStatusBarSplitGap? {
        hostWindowID.flatMap { splitGapsByHost[$0] }
    }

    func showsExternalShadow(forHostWindowID hostWindowID: Int?) -> Bool {
        let snap = snapshot(forHostWindowID: hostWindowID)
        return snap.stats.exists && snap.stats.totalSteps > 0
    }

    func petBridge(forHostWindowID hostWindowID: Int?) -> ComposerStatusBarPetInteractionBridge {
        if let hostWindowID, let existing = petBridgesByHost[hostWindowID] {
            return existing
        }
        return ComposerStatusBarPetInteractionBridge()
    }

    func toggleDrawer(forHostWindowID hostWindowID: Int?) {
        guard let targetID = hostWindowID ?? trackedWindow.hostWindowID else { return }
        if expandedDrawerHostWindowID == targetID {
            dismissDrawer(forHostWindowID: targetID)
            return
        }
        dismissAllDrawers()
        expandedDrawerHostWindowID = targetID
        refreshDisplayModel(forHostWindowID: targetID)
        statusBarControllers[targetID]?.setDrawerExpanded(true)
        Task { await self.refreshTelemetry(force: true, forceDailyUsage: true) }
    }

    func dismissDrawer(forHostWindowID hostWindowID: Int) {
        if expandedDrawerHostWindowID == hostWindowID {
            expandedDrawerHostWindowID = nil
        }
        statusBarControllers[hostWindowID]?.setDrawerExpanded(false)
    }

    func dismissAllDrawers() {
        expandedDrawerHostWindowID = nil
        for controller in statusBarControllers.values {
            controller.setDrawerExpanded(false)
        }
    }

    func makeInitialLoadingSnapshot() -> TelemetrySnapshot {
        let initialDaily = telemetryService.dailyUsageTracker.currentSnapshot()
        let loadingState = TelemetryLoadingState(
            isSessionLoading: true,
            isQuotaLoading: true,
            isDailyUsageLoading: !initialDaily.hasData && initialDaily.yesterdayBrief == nil,
            isSessionTreeLoading: false
        )
        return TelemetrySnapshot(
            conversationId: "",
            conversationTitle: L10n.tr("ChatGPT 会话", en: "ChatGPT Session"),
            recentConversations: [], stats: .empty(), quotas: [], timestampMs: 0,
            dailyUsage: initialDaily, loadingState: loadingState
        )
    }

    static func makeEmptySnapshot() -> TelemetrySnapshot {
        TelemetrySnapshot(
            conversationId: "",
            conversationTitle: L10n.tr("ChatGPT 会话", en: "ChatGPT Session"),
            recentConversations: [],
            stats: .empty(),
            quotas: [],
            timestampMs: 0
        )
    }
}

extension CodexCompanionCoordinator {
    func configureWindowTrackerCallbacks() {
        windowTracker.additionalCompanionWindowIDsProvider = { [weak self] in
            guard let self else { return [] }
            var ids: Set<Int> = []
            for ctrl in self.statusBarControllers.values {
                for num in ctrl.companionWindowNumbers where num > 0 {
                    ids.insert(num)
                }
            }
            return ids
        }
        windowTracker.companionWindowIDsForHostProvider = { [weak self] hostID in
            self?.statusBarControllers[hostID]?.companionWindowNumbers ?? []
        }
        windowTracker.onPreemptiveElevationRequested = { [weak self] hostID, mode in
            self?.statusBarControllers[hostID]?.applyPreemptiveElevation(hostWindowID: hostID, mode: mode)
        }
        windowTracker.onHostZOrderNeedsReorder = { [weak self] hostID in
            self?.statusBarControllers[hostID]?.reassertOrderAboveHost(windowID: hostID)
        }
        windowTracker.onStateChange = { [weak self] nextState in
            self?.handleTrackedWindowUpdate(nextState)
        }
    }

    func startObservingViewModelIfNeeded() {
        guard !isObservingViewModel else { return }
        isObservingViewModel = true
        scheduleObservationCycle()
    }

    func scheduleObservationCycle() {
        guard isObservingViewModel, let viewModel else { return }
        withObservationTracking {
            _ = viewModel.isManuallyHidden
            _ = viewModel.dropletPreferences
            _ = CornerPetCoordinator.shared.scopedPreferences
            _ = viewModel.composerStatusBarState.configRevision
            _ = viewModel.customPetCatalogRevision
            _ = viewModel.languageRevision
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.isObservingViewModel else { return }
                self.syncFeatureActivationFromViewModel()
                self.scheduleObservationCycle()
            }
        }
    }

    func syncFeatureActivationFromViewModel() {
        guard isStarted else { return }
        if !isTrackingActive {
            stopTelemetryRuntime()
            windowTracker.stopTracking()
            trackedWindow = .initial
            tearDownAllControllers()
            composerFramesByHost.removeAll()
            return
        }
        windowTracker.startTracking()
        recomputeResolvedBackdrop()
        syncStatusBarPool(with: windowTracker.state)
        syncTelemetryRuntimeState()
        refreshAllDisplayModels()
    }

    func handleTrackedWindowUpdate(_ nextTracked: TrackedWindowState) {
        let wasRunning = shouldRunTelemetry
        let prevTitle = trackedWindow.windowTitle
        let prevWindowID = trackedWindow.hostWindowID
        let wasActive = trackedWindow.isAntigravityActive

        trackedWindow = nextTracked
        syncStatusBarPool(with: nextTracked)
        syncTelemetryRuntimeState()

        if shouldRunTelemetry {
            let switchedToFront = !wasActive && nextTracked.isAntigravityActive
            let titleChanged = prevTitle != nextTracked.windowTitle
            let windowChanged = prevWindowID != nextTracked.hostWindowID
            if !wasRunning || switchedToFront || titleChanged || windowChanged {
                Task { await self.refreshTelemetry(force: true) }
            }
            refreshHostThemeAsync()
            scheduleBackdropLuminanceSample(force: !wasRunning || windowChanged)
        }
    }

    func syncStatusBarPool(with tracked: TrackedWindowState) {
        let active = isStatusBarActive
        let plan = CompanionWindowPoolPlanner.planPool(
            tracked: tracked,
            existingPoolHostIDs: Set(statusBarControllers.keys),
            isFeatureEnabled: active
        )
        for hostID in plan.windowIDsToTearDown {
            statusBarControllers.removeValue(forKey: hostID)?.tearDown(destroyPanel: true)
            petBridgesByHost.removeValue(forKey: hostID)
            statusBarStatesByHost.removeValue(forKey: hostID)
            drawerModelsByHost.removeValue(forKey: hostID)
            drawerMetricsByHost.removeValue(forKey: hostID)
            availableWidthsByHost.removeValue(forKey: hostID)
            splitGapsByHost.removeValue(forKey: hostID)
            composerFramesByHost.removeValue(forKey: hostID)
            liveHintsByHost.removeValue(forKey: hostID)
            snapshotsByHost.removeValue(forKey: hostID)
            lastHostFramesByHost.removeValue(forKey: hostID)
            lastObservedSessionKeyByHost.removeValue(forKey: hostID)
            if expandedDrawerHostWindowID == hostID { expandedDrawerHostWindowID = nil }
        }
        if !isTrackingActive {
            snapshotsByHost.removeAll()
            composerFramesByHost.removeAll()
            liveHintsByHost.removeAll()
        }
        guard active else { return }

        let hostPID = windowTracker.currentHostPID
        for item in plan.items {
            let controller = ensureStatusBarController(for: item.hostWindowID)
            let nextFrame = item.projectedTrackedState.hostFrameCocoa
            let prevFrame = lastHostFramesByHost[item.hostWindowID]
            let unfocusedMoved = !item.isFocusedHost && hasFrameDelta(previous: prevFrame, current: nextFrame)
            lastHostFramesByHost[item.hostWindowID] = nextFrame

            controller.setBackdropAppearance(isDark: resolvedDarkBackdrop)
            controller.applyTrackedWindowState(
                item.projectedTrackedState, hostPID: hostPID, isEnabled: true, isManuallyHidden: false
            )
            if unfocusedMoved { controller.notifyUnfocusedHostGeometryChanged() }
            refreshDisplayModel(forHostWindowID: item.hostWindowID)
        }
    }
}
