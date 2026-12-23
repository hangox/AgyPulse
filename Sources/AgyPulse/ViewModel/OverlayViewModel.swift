import AgyPulseCore
import AppKit
import Observation
import SwiftUI

/// SwiftUI 3 态（纯 3D 水滴直达大块详情面板）浮窗核心响应式 ViewModel
@MainActor
@Observable
public final class OverlayViewModel {
    public static let pollIntervalNs: UInt64 = 3_000_000_000
    /// 活跃工作态或时间轴微条队列播报中的高频轮询间隔（0.7s）
    public static let activePollIntervalNs: UInt64 = 700_000_000
    public static let toastDismissNs: UInt64 = 1_600_000_000
    public static let pageStepIncrement: Int = 40

    public internal(set) var snapshot: TelemetrySnapshot {
        didSet {
            syncDerivedHudSlices()
        }
    }
    public internal(set) var timelineRenderState: TimelineRenderState = .empty
    var ringDisplay: MiniDotRingDisplay?
    public internal(set) var hudHeroSlice: HUDHeroRenderSlice = .empty
    public internal(set) var hudTrendSlice: HUDTrendRenderSlice = .empty
    public internal(set) var hudQuotas: [QuotaBucket] = []
    public internal(set) var stateMachine: OverlayStateMachine
    public internal(set) var anchorPosition: DockAnchorPosition
    public internal(set) var trackedWindow: TrackedWindowState = .initial
    public private(set) var selectedConversationId: String = "auto"
    public internal(set) var stepLimit: Int = ConversationSQLiteReader.defaultStepLimit
    public internal(set) var isLoadingMoreSteps: Bool = false
    public private(set) var isManuallyHidden: Bool = false
    public internal(set) var dropletPreferences: DropletDisplayPreferences {
        didSet {
            syncDerivedHudSlices()
        }
    }
    public internal(set) var recapPreferences: SessionRecapPreferences
    public internal(set) var recapOpenAIAPIKey: String
    public internal(set) var recapCachedCount: Int
    public internal(set) var isTestingRecapConnection: Bool = false
    public internal(set) var recapConnectionTestMessage: String?
    public internal(set) var recapConnectionTestSucceeded: Bool?
    public internal(set) var recapModelCatalog: RecapModelCatalogState
    public internal(set) var resolvedDarkBackdrop: Bool
    public internal(set) var resolvedComposerStatusBarDarkBackdrop: Bool
    /// 水滴头顶当前正在展示的极简任务微条（经 250ms 切换防抖）
    public internal(set) var displayedTaskHint: DropletTaskHint?
    /// 鼠标/菜单/拖拽当前是否正停留在浮窗交互热区内（控制大面板自动淡化与恢复）
    public internal(set) var isPointerActiveOnOverlay: Bool = false
    /// 鼠标当前悬停或正在拖拽的大面板尺寸调整热区（驱动后台无焦点缩放抓手高亮与提示）
    public internal(set) var hoveredResizeZone: HudResizeZone?
    /// 真实会话切换时递增的脉冲令牌（冷启动首帧与同会话刷新绝不递增）
    public internal(set) var sessionSwitchToken: Int = 0
    /// 输入框顶部状态条当前可用逻辑宽度（驱动响应式分段裁剪）
    public internal(set) var composerStatusBarAvailableWidth: CGFloat = 756
    public internal(set) var composerFrameCocoa: CGRect?
    public internal(set) var isPointerNearTaskHint: Bool = false
    /// 经同窗口稳态缓存与 120ms 防抖后的水滴头顶浮层卡片布局规格
    public internal(set) var settledTaskHintLayoutSpec: DropletTaskHintLayoutSpec = .defaultFull
    /// 输入框顶部状态条遇底部居中圆球时激活的透明裂口区间（nil 表示完整单条态）
    public internal(set) var composerStatusBarSplitGap: ComposerStatusBarSplitGap?
    public internal(set) var composerStatusBarState: ComposerStatusBarViewState = .initial
    /// 当前主动展开大面板或最近交互的宿主窗口 ID（防止多窗同时炸开大面板）
    public internal(set) var activeInteractiveHostWindowID: Int?
    /// 当前原地展开输入框一体式液态玻璃抽屉的宿主窗口 ID（nil 表示全池均处于收起态）
    public internal(set) var expandedDrawerHostWindowID: Int?
    /// 各在屏宿主窗口独立关联的遥测快照缓存（未命中时兜底主 `snapshot`）
    public internal(set) var snapshotsByHostWindowID: [Int: TelemetrySnapshot] = [:]
    /// 各宿主窗口独立的状态条展示状态、可用宽度与裂开区间
    public internal(set) var composerStatusBarStatesByHost: [Int: ComposerStatusBarViewState] = [:]
    public internal(set) var composerStatusBarAvailableWidthsByHost: [Int: CGFloat] = [:]
    public internal(set) var composerStatusBarSplitGapsByHost: [Int: ComposerStatusBarSplitGap] = [:]
    public internal(set) var composerStatusBarDropHoverStatesByHost: [Int: ComposerDropHoverState] = [:]
    public internal(set) var composerStatusBarDrawerModelsByHost: [Int: ComposerStatusBarDrawerModel] = [:]
    public internal(set) var composerStatusBarDrawerMetricsByHost: [Int: ComposerStatusBarDrawerResolvedMetrics] = [:]
    /// 各宿主窗口实时聊天输入框在全局 Cocoa 坐标系下的矩形（供左下角大宠物避让判定）
    public internal(set) var composerFramesByHost: [Int: CGRect] = [:]
    /// 当前会话的后台安检消耗预警汇总
    public internal(set) var auditSummary: BackgroundAuditSessionSummary = .empty
    /// 设置页手动触发的警示卡预览快照（nil 表示使用真实日志数据）
    public internal(set) var auditPreviewSummary: BackgroundAuditSessionSummary?
    /// 展开大面板内的后台安检卡是否处于明细展开态
    public internal(set) var isAuditCardExpandedInHUD: Bool = false
    /// 每个会话用户已点「查看详情」暂离弹窗的告警级别（同级别不复弹，升级到更高级别可再弹）
    public internal(set) var dismissedAuditPopupLevelBySession: [String: BackgroundAuditAlertLevel] = [:]
    /// 当前宿主进程组 SSD 异常写入汇总与预览态
    public internal(set) var diskWriteAlertState = DiskWriteAlertRuntimeState()
    /// 语言切换时递增的刷新令牌，驱动 SwiftUI 视图树无重启即时重绘
    public internal(set) var languageRevision: Int = 0
    /// 屋顶萌宠每日温柔陪伴计数（仅正向记录摸头与投喂次数，跨天自动归零）
    public internal(set) var petDailyStats: ComposerStatusBarPetDailyStats
    /// 多设备今日消耗同步偏好设置（默认关闭，开启后通过 iCloud Drive 单文件分片同步）
    public internal(set) var dailyUsageSyncPreferences: DailyUsageSyncPreferences
    /// ~/.config/agypulse/pets/ 目录热重载出来的开放式自定义宠物列表
    public internal(set) var customPets: [CustomPetDefinition] = []
    public internal(set) var customPetIssues: [CustomPetLoadIssue] = []
    public internal(set) var customPetCatalogRevision: Int = 0

    @ObservationIgnored public let telemetryService: TelemetryService
    @ObservationIgnored public let windowTracker: AntigravityWindowTracker
    @ObservationIgnored public let anchorStore: DockAnchorStore
    @ObservationIgnored public let preferencesStore: DropletPreferencesStore
    @ObservationIgnored public let dailyUsageSyncStore: DailyUsageSyncPreferencesStore
    @ObservationIgnored public let petStatsStore = ComposerStatusBarPetStatsStore()
    @ObservationIgnored let petInteractionBridge = ComposerStatusBarPetInteractionBridge()
    @ObservationIgnored var statusBarPetBridgesByHost: [Int: ComposerStatusBarPetInteractionBridge] = [:]
    @ObservationIgnored var customPetCoordinator: CustomPetCatalogCoordinator?
    @ObservationIgnored public let recapPreferencesStore: SessionRecapPreferencesStore
    @ObservationIgnored public let recapCacheStore: SessionRecapCacheStore
    @ObservationIgnored public let recapSecretStore: SessionRecapSecretStore
    @ObservationIgnored public let recapModelCacheStore = SessionRecapModelCacheStore()
    @ObservationIgnored public let starPromptManager: StarPromptManager
    @ObservationIgnored public internal(set) var panelControllers: [Int: FloatingPanelController] = [:]
    @ObservationIgnored public internal(set) var composerStatusBarControllers: [Int: ComposerStatusBarController] = [:]
    @ObservationIgnored var statusBarConfigCoordinator: ComposerStatusBarConfigCoordinator?
    @ObservationIgnored var onOpenSettingsRequested: (() -> Void)?
    @ObservationIgnored var onOpenStatusBarSettingsForHost: ((ComposerHostProfile) -> Void)?
    @ObservationIgnored var onAccessibilityGuideRequested: (() -> Void)?
    @ObservationIgnored var lastUnfocusedSnapshotRefreshNs: UInt64 = 0
    @ObservationIgnored var lastStatusBarHostFramesByHost: [Int: CGRect] = [:]

    /// 兼容属性：返回当前交互或主目标宿主窗口对应的水滴悬浮面板控制器
    public var panelController: FloatingPanelController? {
        (activeInteractiveHostWindowID ?? trackedWindow.hostWindowID).flatMap { panelControllers[$0] }
            ?? trackedWindow.hostWindowID.flatMap { panelControllers[$0] }
            ?? panelControllers.keys.sorted().first.flatMap { panelControllers[$0] }
    }

    /// 兼容属性：返回当前主目标宿主窗口对应的输入框状态条控制器
    public var composerStatusBarController: ComposerStatusBarController? {
        trackedWindow.hostWindowID.flatMap { composerStatusBarControllers[$0] }
            ?? composerStatusBarControllers.keys.sorted().first.flatMap { composerStatusBarControllers[$0] }
    }

    @ObservationIgnored var fileRefreshTask: Task<Void, Never>?
    @ObservationIgnored var lastFetchStart = 0.0
    @ObservationIgnored var pollingTask: Task<Void, Never>?
    @ObservationIgnored var activeRefreshTask: Task<Void, Never>?
    @ObservationIgnored var pendingForceRefresh = false
    @ObservationIgnored var pendingForceQuotaRefresh = false
    @ObservationIgnored var lastAppliedQuotaRevision: UInt64 = 0
    @ObservationIgnored var lastLoadMoreFailureUptime: TimeInterval?
    @ObservationIgnored var lastObservedSessionKey: String?
    @ObservationIgnored var toastDismissTask: Task<Void, Never>?
    @ObservationIgnored var taskHintFeed = DropletTaskHintFeedCoordinator()
    @ObservationIgnored var taskHintWakeTask: Task<Void, Never>?
    @ObservationIgnored var taskHintLayoutDebounceTask: Task<Void, Never>?
    @ObservationIgnored var composerFrameWindowID: Int?
    @ObservationIgnored var recapExtractionTask: Task<Void, Never>?
    @ObservationIgnored var recapGenerationTask: Task<Void, Never>?
    @ObservationIgnored var recapIdlePregenTask: Task<Void, Never>?
    @ObservationIgnored var recapRuntimeState = RecapRuntimeState()
    @ObservationIgnored var recapModelFetchTasks = RecapModelFetchTasks()
    @ObservationIgnored var backdropSampling = BackdropSamplingState()
    @ObservationIgnored let hostThemeReader: AntigravityThemeReader
    @ObservationIgnored var latestHostTheme: AntigravityThemeSnapshot?
    @ObservationIgnored var themeObserver: NSObjectProtocol?
    @ObservationIgnored var stateFileWatcher: AntigravityStateFileWatcher?
    @ObservationIgnored var pendingForceRecentListRefresh = false
    @ObservationIgnored var isTempPinnedForSettingsPreview = false
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored public var onMenuBarIconNameChanged: ((String) -> Void)?
    @ObservationIgnored public var onAppLanguageChanged: (() -> Void)?
    @ObservationIgnored var lastNotifiedMenuBarIconName: String?
    @ObservationIgnored var lastStatusBarDisplayRefreshUptime: TimeInterval = 0
    @ObservationIgnored var lastTimelineSyncStats: ConversationStatsSnapshot?
    @ObservationIgnored let auditReadyAt = ContinuousClock.now + .seconds(4)
    @ObservationIgnored var auditRead: Task<Void, Never>?
    @ObservationIgnored var auditLogMonitor = BackgroundAuditLogMonitor(startupCutoffDate: nil)
    @ObservationIgnored var auditQuotaTracker = BackgroundAuditQuotaImpactTracker()
    @ObservationIgnored var auditQuotaRevision: UInt64 = 0
    @ObservationIgnored var cachedGlobalAuditEvents: [BackgroundAuditEvent] = []
    @ObservationIgnored var cachedAuditLogRevision: UInt64 = 0
    @ObservationIgnored var lastAuditEvalKey: String?
    @ObservationIgnored var mutedAuditSessionIds: Set<String> = []
    @ObservationIgnored var lastAuditExpandedSessionKey: String?
    @ObservationIgnored var diskWriteMonitor = DiskWriteMonitor()
    @ObservationIgnored var diskWritePollRuntime = DiskWritePollRuntime()
    @ObservationIgnored var pendingStarThanksTask: Task<Void, Never>?

    public init(
        telemetryService: TelemetryService = TelemetryService(),
        windowTracker: AntigravityWindowTracker = AntigravityWindowTracker(),
        anchorStore: DockAnchorStore = DockAnchorStore(),
        preferencesStore: DropletPreferencesStore = DropletPreferencesStore(),
        dailyUsageSyncStore: DailyUsageSyncPreferencesStore = DailyUsageSyncPreferencesStore(),
        recapPreferencesStore: SessionRecapPreferencesStore = SessionRecapPreferencesStore(),
        recapCacheStore: SessionRecapCacheStore = SessionRecapCacheStore(),
        recapSecretStore: SessionRecapSecretStore = SessionRecapSecretStore(),
        starPromptManager: StarPromptManager = .shared
    ) {
        let initialAnchor = anchorStore.load()
        let initialState = OverlayStateMachine()
        let initialPreferences = preferencesStore.load()
        L10n.setPreferredLanguage(initialPreferences.appLanguage)
        let initialSyncPrefs = dailyUsageSyncStore.load()
        let sysDark = Self.currentSystemIsDark()
        let reader = AntigravityThemeReader(antigravityDir: telemetryService.sqliteReader.antigravityDir)
        let initialHostTheme = reader.readSnapshot()
        self.telemetryService = telemetryService
        self.windowTracker = windowTracker
        self.anchorStore = anchorStore
        self.preferencesStore = preferencesStore
        self.dailyUsageSyncStore = dailyUsageSyncStore
        self.recapPreferencesStore = recapPreferencesStore
        self.recapCacheStore = recapCacheStore
        self.recapSecretStore = recapSecretStore
        self.starPromptManager = starPromptManager
        self.hostThemeReader = reader
        self.latestHostTheme = initialHostTheme
        self.anchorPosition = initialAnchor
        self.stateMachine = initialState
        self.dropletPreferences = initialPreferences
        self.dailyUsageSyncPreferences = initialSyncPrefs
        telemetryService.dailyUsageTracker.updateSyncPreferences(initialSyncPrefs)
        self.petDailyStats = petStatsStore.load()
        self.recapPreferences = recapPreferencesStore.load()
        self.recapOpenAIAPIKey = recapSecretStore.loadOpenAIAPIKey()
        self.recapCachedCount = recapCacheStore.entryCount()
        self.recapModelCatalog = RecapModelCatalogState(agyModels: recapModelCacheStore.loadAgyModels())
        let initialDark = BackdropContrastEvaluator.resolveDarkBackdrop(
            mode: initialPreferences.contrastMode, sampledLuminance: nil,
            hostTheme: initialHostTheme, systemIsDark: sysDark, previousIsDark: sysDark
        )
        self.resolvedDarkBackdrop = initialDark
        self.resolvedComposerStatusBarDarkBackdrop = initialDark
        let initialDaily = telemetryService.dailyUsageTracker.currentSnapshot()
        self.snapshot = Self.makeInitialLoadingSnapshot(
            dailyUsage: initialDaily, cacheTTLProfile: telemetryService.cacheTTLTracker.currentProfile()
        )
        syncDerivedHudSlices()
    }

    public var miniDotDisplay: MiniDotRingDisplay {
        let base = ringDisplay ?? MiniDotRingEvaluator.evaluate(stats: snapshot.stats, preferences: dropletPreferences)
        return applyingDiskWriteSeverityIfNeeded(to: applyingAuditSeverityIfNeeded(to: base))
    }

    public var hasScreenSamplingPermission: Bool { BackdropLuminanceSampler.hasScreenCapturePermission }
    public var shouldShowPanel: Bool { shouldRunTelemetry }
    public var expandDirection: HUDExpandDirection { anchorPosition.preferredExpandDirection }

    public func start() {
        guard !hasStarted else { return }
        hasStarted = true
        installThemeObserver()
        installBackgroundQuotaHandler()
        installBackgroundCacheTTLHandler()
        installBackgroundDailyUsageHandler()
        installBackgroundLazyLoadHandlers()
        configureWindowTrackerCallbacks()
        bindWindowTrackerElevationCallbacks()
        startComposerStatusBarConfigCoordinator()
        startCustomPetCatalogCoordinator()
        windowTracker.startTracking()
        handleTrackedWindowUpdate(windowTracker.state)
        notifyMenuBarIconIfNeeded()
    }

    public func stop() {
        hasStarted = false
        stopPollingLoop()
        stopStateFileWatcher()
        telemetryService.setBackgroundQuotaRefreshedHandler(nil)
        telemetryService.setBackgroundQuotaLoadingStateHandler(nil)
        telemetryService.setBackgroundCacheTTLRefreshedHandler(nil)
        telemetryService.setBackgroundDailyUsageRefreshedHandler(nil)
        telemetryService.setBackgroundSessionTreeRefreshedHandler(nil)
        cancelBackgroundTasksOnStop()
        if let themeObserver {
            DistributedNotificationCenter.default().removeObserver(themeObserver)
            self.themeObserver = nil
        }
        windowTracker.stopTracking()
        tearDownCompanionPoolsOnStop()
        stopComposerStatusBarConfigCoordinator()
        stopCustomPetCatalogCoordinator()
    }
}

/// 停用与重置辅助（拆出保持主类体积精简）
private extension OverlayViewModel {
    static func makeInitialLoadingSnapshot(
        dailyUsage: DailyUsageSnapshot,
        cacheTTLProfile: CacheTTLProfileSnapshot
    ) -> TelemetrySnapshot {
        TelemetrySnapshot(
            conversationId: "",
            conversationTitle: L10n.tr("自动跟随活跃会话", en: "Following active session"),
            recentConversations: [],
            stats: .empty(),
            quotas: [],
            timestampMs: 0,
            cacheTTLProfile: cacheTTLProfile,
            dailyUsage: dailyUsage,
            loadingState: TelemetryLoadingState(
                isSessionLoading: true,
                isQuotaLoading: true,
                isDailyUsageLoading: !dailyUsage.hasData && dailyUsage.yesterdayBrief == nil,
                isSessionTreeLoading: false
            )
        )
    }

    func cancelBackgroundTasksOnStop() {
        toastDismissTask?.cancel()
        taskHintWakeTask?.cancel()
        taskHintLayoutDebounceTask?.cancel()
        recapExtractionTask?.cancel()
        recapGenerationTask?.cancel()
        recapIdlePregenTask?.cancel()
        recapModelFetchTasks.cancelAll()
        backdropSampling.sampleTask?.cancel()
        auditRead?.cancel()
        auditRead = nil
        diskWritePollRuntime.reset()
        pendingStarThanksTask?.cancel()
        pendingStarThanksTask = nil
    }
}

// MARK: - 界面交互动作接口

public extension OverlayViewModel {
    /// 切换会话下拉选项（传入 `"auto"` 或具体会话 ID）
    func selectConversation(_ id: String) {
        guard !id.isEmpty else { return }
        selectedConversationId = id
        stepLimit = ConversationSQLiteReader.defaultStepLimit
        lastLoadMoreFailureUptime = nil
        Task { await refreshTelemetry(force: true) }
    }

    /// 点击预览卡「展开详情」按钮，或从状态条按需临时呼出详情大面板
    func expandDetails(collapseOnHoverExit: Bool = false) {
        applyStateMutation { $0.expandDetails(collapseOnHoverExit: collapseOnHoverExit) }
    }

    /// 点击右上角收起按钮 `⌄` 或底部折叠手柄
    func collapsePanel() {
        applyStateMutation { $0.collapse() }
    }

    /// 切换常驻盯屏开关 `📌`
    func togglePinned() {
        isTempPinnedForSettingsPreview = false
        applyStateMutation { $0.togglePinned() }
    }

    /// 注册全局导航回调（供动态创建的多窗水滴打开设置页或权限引导）
    func configureNavigationCallbacks(
        onOpenSettings: @escaping () -> Void,
        onRequestAccessibilityPermission: @escaping () -> Void
    ) {
        onOpenSettingsRequested = onOpenSettings
        onAccessibilityGuideRequested = onRequestAccessibilityPermission
        for controller in panelControllers.values {
            controller.onOpenSettings = onOpenSettings
            controller.onRequestAccessibilityPermission = onRequestAccessibilityPermission
        }
    }

    /// 手动显示或隐藏伴随浮窗（隐藏时同步暂停 1.5s 轮询）
    func setManuallyHidden(_ hidden: Bool) {
        guard isManuallyHidden != hidden else { return }
        isManuallyHidden = hidden
        notifyMenuBarIconIfNeeded()
        syncCompanionPools(with: trackedWindow)
        syncTelemetryRunningState()
    }

    /// 同步菜单栏控制中心弹窗可见状态，防止开关交互与外部点击收起产生时序冲突
    func setControlCenterPopoverVisible(_ visible: Bool) {
        for controller in panelControllers.values {
            controller.setControlCenterPopoverVisible(visible)
        }
    }

    /// 停用伴随浮窗全部池实例与清理状态字典（从 stop() 提取以保持主类精简）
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
