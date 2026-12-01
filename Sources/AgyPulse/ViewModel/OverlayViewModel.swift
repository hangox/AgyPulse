import AgyPulseCore
import AppKit
import Observation
import SwiftUI

/// SwiftUI 3 态（纯 3D 水滴直达大块详情面板）浮窗核心响应式 ViewModel
@MainActor
@Observable
public final class OverlayViewModel {
    public static let pollIntervalNs: UInt64 = 1_500_000_000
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
    public internal(set) var hudHeroSlice: HUDHeroRenderSlice = .empty
    public internal(set) var hudTrendSlice: HUDTrendRenderSlice = .empty
    public internal(set) var hudQuotas: [QuotaBucket] = []
    public private(set) var stateMachine: OverlayStateMachine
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
    /// 当前会话的后台安检消耗预警汇总
    public internal(set) var auditSummary: BackgroundAuditSessionSummary = .empty
    /// 设置页手动触发的警示卡预览快照（nil 表示使用真实日志数据）
    public internal(set) var auditPreviewSummary: BackgroundAuditSessionSummary?
    /// 展开大面板内的后台安检卡是否处于明细展开态
    public internal(set) var isAuditCardExpandedInHUD: Bool = false
    /// 每个会话用户已点「查看详情」暂离弹窗的告警级别（同级别不复弹，升级到更高级别可再弹）
    public internal(set) var dismissedAuditPopupLevelBySession: [String: BackgroundAuditAlertLevel] = [:]
    /// 语言切换时递增的刷新令牌，驱动 SwiftUI 视图树无重启即时重绘
    public internal(set) var languageRevision: Int = 0
    /// 屋顶萌宠每日温柔陪伴计数（仅正向记录摸头与投喂次数，跨天自动归零）
    public internal(set) var petDailyStats: ComposerStatusBarPetDailyStats

    @ObservationIgnored public let telemetryService: TelemetryService
    @ObservationIgnored public let windowTracker: AntigravityWindowTracker
    @ObservationIgnored public let anchorStore: DockAnchorStore
    @ObservationIgnored public let preferencesStore: DropletPreferencesStore
    @ObservationIgnored public let petStatsStore = ComposerStatusBarPetStatsStore()
    @ObservationIgnored let petInteractionBridge = ComposerStatusBarPetInteractionBridge()
    @ObservationIgnored public let recapPreferencesStore: SessionRecapPreferencesStore
    @ObservationIgnored public let recapCacheStore: SessionRecapCacheStore
    @ObservationIgnored public let recapSecretStore: SessionRecapSecretStore
    @ObservationIgnored public let recapModelCacheStore = SessionRecapModelCacheStore()
    @ObservationIgnored public private(set) var panelController: FloatingPanelController?
    @ObservationIgnored public private(set) var composerStatusBarController: ComposerStatusBarController?
    @ObservationIgnored var statusBarConfigCoordinator: ComposerStatusBarConfigCoordinator?

    @ObservationIgnored var pollingTask: Task<Void, Never>?
    @ObservationIgnored var activeRefreshTask: Task<Void, Never>?
    @ObservationIgnored var pendingForceRefresh = false
    @ObservationIgnored var pendingForceQuotaRefresh = false
    @ObservationIgnored var lastAppliedQuotaRevision: UInt64 = 0
    @ObservationIgnored var lastLoadMoreFailureUptime: TimeInterval?
    @ObservationIgnored var lastObservedSessionKey: String?
    @ObservationIgnored private var toastDismissTask: Task<Void, Never>?
    @ObservationIgnored var taskHintFeed = DropletTaskHintFeedCoordinator()
    @ObservationIgnored var taskHintWakeTask: Task<Void, Never>?
    @ObservationIgnored var taskHintLayoutDebounceTask: Task<Void, Never>?
    @ObservationIgnored var composerFrameWindowID: Int?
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
    @ObservationIgnored var auditLogMonitor = BackgroundAuditLogMonitor(startupCutoffDate: nil)
    @ObservationIgnored var auditQuotaTracker = BackgroundAuditQuotaImpactTracker()
    @ObservationIgnored var auditQuotaRevision: UInt64 = 0
    @ObservationIgnored var cachedGlobalAuditEvents: [BackgroundAuditEvent] = []
    @ObservationIgnored var cachedAuditLogRevision: UInt64 = 0
    @ObservationIgnored var lastAuditEvalKey: String?
    @ObservationIgnored var mutedAuditSessionIds: Set<String> = []
    @ObservationIgnored var lastAuditExpandedSessionKey: String?

    public init(
        telemetryService: TelemetryService = TelemetryService(),
        windowTracker: AntigravityWindowTracker = AntigravityWindowTracker(),
        anchorStore: DockAnchorStore = DockAnchorStore(),
        preferencesStore: DropletPreferencesStore = DropletPreferencesStore(),
        recapPreferencesStore: SessionRecapPreferencesStore = SessionRecapPreferencesStore(),
        recapCacheStore: SessionRecapCacheStore = SessionRecapCacheStore(),
        recapSecretStore: SessionRecapSecretStore = SessionRecapSecretStore()
    ) {
        let initialAnchor = anchorStore.load()
        let initialState = OverlayStateMachine()
        let initialPreferences = preferencesStore.load()
        L10n.setPreferredLanguage(initialPreferences.appLanguage)
        let initialRecapPrefs = recapPreferencesStore.load()
        let sysDark = Self.currentSystemIsDark()
        let reader = AntigravityThemeReader(antigravityDir: telemetryService.sqliteReader.antigravityDir)
        let initialHostTheme = reader.readSnapshot()
        self.telemetryService = telemetryService
        self.windowTracker = windowTracker
        self.anchorStore = anchorStore
        self.preferencesStore = preferencesStore
        self.recapPreferencesStore = recapPreferencesStore
        self.recapCacheStore = recapCacheStore
        self.recapSecretStore = recapSecretStore
        self.hostThemeReader = reader
        self.latestHostTheme = initialHostTheme
        self.anchorPosition = initialAnchor
        self.stateMachine = initialState
        self.dropletPreferences = initialPreferences
        self.petDailyStats = petStatsStore.load()
        self.recapPreferences = initialRecapPrefs
        self.recapOpenAIAPIKey = recapSecretStore.loadOpenAIAPIKey()
        self.recapCachedCount = recapCacheStore.entryCount()
        self.recapModelCatalog = RecapModelCatalogState(agyModels: recapModelCacheStore.loadAgyModels())
        let initialDark = BackdropContrastEvaluator.resolveDarkBackdrop(
            mode: initialPreferences.contrastMode,
            sampledLuminance: nil,
            hostTheme: initialHostTheme,
            systemIsDark: sysDark,
            previousIsDark: sysDark
        )
        self.resolvedDarkBackdrop = initialDark
        self.resolvedComposerStatusBarDarkBackdrop = initialDark
        self.snapshot = TelemetrySnapshot(
            conversationId: "",
            conversationTitle: L10n.tr("自动跟随活跃会话", en: "Following active session"),
            recentConversations: [],
            stats: .empty(),
            quotas: [],
            timestampMs: 0
        )
        syncDerivedHudSlices()
    }

    /// 3D 透明水滴 MiniDot 当前计算出的发丝弧占比与球心读数（叠加后台安检预警外环联动）
    public var miniDotDisplay: MiniDotRingDisplay {
        let base = MiniDotRingEvaluator.evaluate(stats: snapshot.stats, preferences: dropletPreferences)
        return applyingAuditSeverityIfNeeded(to: base)
    }

    /// 系统屏幕采样权限是否已开启（仅读取状态，不触发弹窗）
    public var hasScreenSamplingPermission: Bool {
        BackdropLuminanceSampler.hasScreenCapturePermission
    }

    /// 浮窗当前是否处于可见活跃状态（等同于 shouldRunTelemetry）
    public var shouldShowPanel: Bool {
        shouldRunTelemetry
    }

    /// 当前停靠角落决定的展开方向
    public var expandDirection: HUDExpandDirection {
        anchorPosition.preferredExpandDirection
    }

    /// 挂载无焦点 NSPanel、启动窗口跟踪并按需开启智能轮询
    public func start() {
        guard !hasStarted else { return }
        hasStarted = true

        let controller = makePanelController()
        let statusBarController = makeComposerStatusBarController()
        composerStatusBarController = statusBarController
        bindDropletMenuCallbacks(to: controller)
        panelController = controller
        installThemeObserver()
        installBackgroundQuotaHandler()
        configureWindowTrackerCallbacks()
        startComposerStatusBarConfigCoordinator()
        windowTracker.startTracking()
        handleTrackedWindowUpdate(windowTracker.state)
        notifyMenuBarIconIfNeeded()
    }

    /// 停止轮询定时器、窗口监听、主题监听与面板事件监视器
    public func stop() {
        hasStarted = false
        stopPollingLoop()
        stopStateFileWatcher()
        telemetryService.setBackgroundQuotaRefreshedHandler(nil)
        toastDismissTask?.cancel()
        taskHintWakeTask?.cancel()
        taskHintLayoutDebounceTask?.cancel()
        recapGenerationTask?.cancel()
        recapIdlePregenTask?.cancel()
        recapModelFetchTasks.cancelAll()
        backdropSampling.sampleTask?.cancel()
        if let themeObserver {
            DistributedNotificationCenter.default().removeObserver(themeObserver)
            self.themeObserver = nil
        }
        windowTracker.stopTracking()
        panelController?.tearDownMonitors()
        composerStatusBarController?.tearDown()
        stopComposerStatusBarConfigCoordinator()
    }

    // MARK: - 界面交互动作接口

    /// 切换会话下拉选项（传入 `"auto"` 或具体会话 ID）
    public func selectConversation(_ id: String) {
        guard !id.isEmpty else { return }
        selectedConversationId = id
        stepLimit = ConversationSQLiteReader.defaultStepLimit
        lastLoadMoreFailureUptime = nil
        Task { await refreshTelemetry(force: true) }
    }

    /// 点击预览卡「展开详情」按钮，或从状态条按需临时呼出详情大面板
    public func expandDetails(collapseOnHoverExit: Bool = false) {
        applyStateMutation { $0.expandDetails(collapseOnHoverExit: collapseOnHoverExit) }
    }

    /// 点击右上角收起按钮 `⌄` 或底部折叠手柄
    public func collapsePanel() {
        applyStateMutation { $0.collapse() }
    }

    /// 切换常驻盯屏开关 `📌`
    public func togglePinned() {
        isTempPinnedForSettingsPreview = false
        applyStateMutation { $0.togglePinned() }
    }

    /// 手动显示或隐藏伴随浮窗（隐藏时同步暂停 1.5s 轮询）
    public func setManuallyHidden(_ hidden: Bool) {
        guard isManuallyHidden != hidden else { return }
        isManuallyHidden = hidden
        notifyMenuBarIconIfNeeded()
        panelController?.setManuallyHidden(hidden, tracked: trackedWindow)
        syncComposerStatusBarState()
        syncTelemetryRunningState()
    }

    /// 同步菜单栏控制中心弹窗可见状态，防止开关交互与外部点击收起产生时序冲突
    public func setControlCenterPopoverVisible(_ visible: Bool) {
        panelController?.setControlCenterPopoverVisible(visible)
    }
}

// MARK: - 快捷交互与辅助属性

public extension OverlayViewModel {
    /// 在 Finder 中打开本地 `~/.gemini/antigravity` 数据目录
    func openAntigravityDataDirectory() {
        let dirURL = telemetryService.sqliteReader.antigravityDir
        NSWorkspace.shared.open(dirURL)
    }

    /// 重置停靠锚点回默认右下角 (20, 20)
    func resetAnchorToDefault() {
        if let panelController {
            panelController.resetAnchorToDefault()
        } else {
            anchorPosition = anchorStore.resetToDefault()
        }
    }

    /// 一键复制当前会话统计摘要并弹出 1.6s Toast
    func copySessionSummaryToPasteboard() {
        let text = TelemetryCopyFormatter.formatClipboardSummary(from: snapshot)
        copyStringToPasteboard(text, toastLabel: "Toast · Copied")
    }

    /// 复制任意文本（如步骤命令行或文件路径）至系统剪贴板
    func copyStringToPasteboard(_ text: String, toastLabel: String? = nil) {
        guard !text.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        if let toastLabel {
            presentToast(toastLabel)
        }
    }
}

// MARK: - SwiftUI 坐标转换与内部状态同步

public extension OverlayViewModel {
    /// 将 SwiftUI 命名空间内测得的左上角矩形转换为 AppKit 左下角矩形并同步给穿透容器
    func updateMeasuredSwiftUIHitRects(
        interactiveSwiftUIRects: [CGRect],
        anchorSwiftUIRect: CGRect?,
        containerHeight: CGFloat
    ) {
        let convertedRects = interactiveSwiftUIRects
            .filter { $0.width > 0 && $0.height > 0 }
            .map { ScreenCoordinateConverter.swiftUIToAppKitRect($0, containerHeight: containerHeight) }
        let convertedAnchor = anchorSwiftUIRect.map {
            ScreenCoordinateConverter.swiftUIToAppKitRect($0, containerHeight: containerHeight)
        }
        panelController?.setCustomInteractiveRects(convertedRects, anchorRect: convertedAnchor)
    }
}

// MARK: - 内部轮询调度、状态同步与 Toast 计时器

extension OverlayViewModel {
    func applyStateMutation(_ mutate: (inout OverlayStateMachine) -> Void) {
        if let panelController {
            panelController.mutateState(mutate)
        } else {
            let prevPhase = stateMachine.phase
            var copy = stateMachine
            mutate(&copy)
            let anim = OverlayAnimationPolicy.animation(from: prevPhase, to: copy.phase)
            withAnimation(anim) {
                stateMachine = copy
            }
            syncTaskHintDisplay()
        }
    }

    func syncFromPanelController(
        nextState: OverlayStateMachine,
        nextAnchor: DockAnchorPosition
    ) {
        let prevPhase = stateMachine.phase
        if anchorPosition != nextAnchor {
            anchorPosition = nextAnchor
            scheduleTaskHintLayoutRefresh(immediate: false)
        }
        guard stateMachine != nextState else { return }
        let expansionChanged = stateMachine.isExpanded != nextState.isExpanded
        if nextState.isDragging {
            stateMachine = nextState
        } else {
            let anim = OverlayAnimationPolicy.animation(from: prevPhase, to: nextState.phase)
            withAnimation(anim) {
                stateMachine = nextState
            }
        }
        if expansionChanged {
            syncTelemetryRunningState(forceRefreshIfStarted: nextState.isExpanded)
            notifyMenuBarIconIfNeeded()
        }
        syncTaskHintDisplay()
    }

    func presentToast(_ message: String) {
        toastDismissTask?.cancel()
        applyStateMutation { $0.showToast(message) }
        toastDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.toastDismissNs)
            guard !Task.isCancelled, let self else { return }
            self.applyStateMutation { $0.clearToast() }
        }
    }
}
