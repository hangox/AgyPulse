import AgyPulseCore
import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// C 函数指针回调：接收主运行循环上的 AXObserver 事件并转发回 @MainActor 追踪器
private func axObserverEventCallback(
    _: AXObserver,
    _: AXUIElement,
    notification: CFString,
    refcon: UnsafeMutableRawPointer?
) {
    guard let rawPtr = refcon else { return }
    let address = Int(bitPattern: rawPtr)
    let notifName = notification as String
    MainActor.assumeIsolated {
        guard let restoredPtr = UnsafeMutableRawPointer(bitPattern: address) else { return }
        let tracker = Unmanaged<AntigravityWindowTracker>
            .fromOpaque(restoredPtr)
            .takeUnretainedValue()
        tracker.handleAXObserverNotification(name: notifName)
    }
}

/// Antigravity 窗口双通道追踪器（已授权 60fps AXObserver + 未授权 250ms CGWindowList + 前层遮挡感知）
@MainActor
public final class AntigravityWindowTracker: ObservableObject {
    /// 默认精确匹配的宿主 Bundle Identifier（严禁前缀模糊匹配以排除 .helper 子进程）
    public static let targetBundleIdentifier = "com.google.antigravity"
    /// 本追踪器实例绑定的 AppKit 宿主 Provider、Bundle Identifier 与宿主特征档案
    let hostProvider: any HostWindowProvider
    public let targetBundleIdentifier: String
    public let hostProfile: ComposerHostProfile
    /// 零权限降级通道轮询周期（250ms）
    public static let fallbackPollInterval: TimeInterval = 0.25
    /// AXObserver 模式下的轻量前层窗口遮挡与系统接管态检测周期（500ms）
    public static let occlusionPollInterval: TimeInterval = 0.50
    /// 退出调度中心/显示桌面后的平滑落地冷却窗口（160ms）
    static let overviewExitCooldownNs: UInt64 = 160_000_000

    @Published public private(set) var state: TrackedWindowState = .initial
    public var onStateChange: ((TrackedWindowState) -> Void)?
    public var onHostGeometryChangeDetected: ((Int) -> Void)?
    public var onHostZOrderNeedsReorder: ((Int) -> Void)?
    /// 激活快路径在跨进程 AX 遍历前触发的零阻塞前置提层回调（传入宿主窗口 ID 与目标层级模式）
    public var onPreemptiveElevationRequested: ((Int, CompanionWindowElevationMode) -> Void)?
    public var anchorRectCocoaProvider: ((CGRect) -> CGRect)?
    public var selfCompanionWindowIDProvider: (() -> Int?)?
    public var additionalCompanionWindowIDsProvider: (() -> Set<Int>)?
    /// 按宿主窗口 ID 查询对应的多窗萌宠面板窗口号（兼容单组件查询）
    public var companionWindowIDForHostProvider: ((Int) -> Int?)?
    /// 按宿主窗口 ID 查询其挂载的全部伴随窗口号（水滴、状态条、萌宠，用于同层 Z-Order 统一纠偏）
    public var companionWindowIDsForHostProvider: ((Int) -> [Int])?
    public var isDraggingAnchorProvider: (() -> Bool)?

    public var currentHostPID: pid_t { trackedHostPID }
    let permissionManager: AccessibilityPermissionManager
    private var workspaceObservers: [NSObjectProtocol] = []
    private var fallbackTimer: Timer?
    private var occlusionPollTimer: Timer?
    var occlusionRead: Task<Void, Never>?
    var needsFreshStack = false
    let geometryBurst = AXGeometryBurst()
    private var axObserver: AXObserver?
    var observedPID: pid_t = 0
    var trackedHostPID: pid_t = 0
    var lastFocusedHostWindowID: Int?
    var cachedHostApp: NSRunningApplication?
    var isRunning = false
    var isSettingsWindowOpen = false
    var wasSystemDesktopOverviewActive = false
    var overviewExitCooldownUntilNs: UInt64 = 0
    var overviewRecheckTask: Task<Void, Never>?
    var spaceTransitionGuard = SpaceTransitionStabilityGuard()
    var spaceTransitionRecheckTask: Task<Void, Never>?
    var routeStabilizer = HostRouteSignalStabilizer()
    var lastOcclusionUptime: TimeInterval = 0
    var lastRouteProbeUptimeNs: UInt64 = 0
    var routeRecheckTask: Task<Void, Never>?
    var transientNilRecheckTask: Task<Void, Never>?
    var axCoalesceTask: Task<Void, Never>?
    var forceNextRouteProbe = false
    var lastForcedRouteRefreshUptimeNs: UInt64 = 0
    var lastHostInteractionUptimeNs: UInt64 = 0
    var pendingAXForceRouteProbe = false
    var pendingAXBypassWindowCache = false
    var asyncProbeGeneration: UInt64 = 0
    var activeAsyncProbeTask: Task<Void, Never>?
    var hasPendingAsyncRefresh = false
    var pendingAsyncBypassCache = false
    lazy var hostProbeWorker = HostWindowProbeWorker(hostProvider: hostProvider)
    let internalModalProbe: HostInternalModalProbe
    var hoverRecheck: Task<Void, Never>?
    var lastHoverPreElevationCheckUptimeNs: UInt64 = 0
    var lastFullProbeCGWindowIDs: Set<Int> = []

    public init(
        hostProvider: any HostWindowProvider = AntigravityWindowProvider.shared,
        permissionManager: AccessibilityPermissionManager = .shared
    ) {
        self.hostProvider = hostProvider
        self.targetBundleIdentifier = hostProvider.core.descriptor.bundleIdentifier
        self.hostProfile = hostProvider.core.descriptor.id
        self.permissionManager = permissionManager
        self.internalModalProbe = HostInternalModalProbe(hostProvider: hostProvider)
    }

    public convenience init(
        targetBundleIdentifier: String,
        hostProfile: ComposerHostProfile = .antigravity,
        permissionManager: AccessibilityPermissionManager = .shared
    ) {
        _ = targetBundleIdentifier
        self.init(
            hostProvider: HostWindowProviderRegistry.provider(for: hostProfile),
            permissionManager: permissionManager
        )
    }

    /// 启动应用激活监听与双通道窗口位置同步
    public func startTracking() {
        guard !isRunning else { return }
        isRunning = true
        registerWorkspaceNotifications()
        syncTrackingChannelAndRefresh()
    }

    /// 停止所有系统通知监听、AXObserver 与轮询定时器
    public func stopTracking() {
        guard isRunning else { return }
        isRunning = false
        routeRecheckTask?.cancel()
        routeRecheckTask = nil
        axCoalesceTask?.cancel()
        axCoalesceTask = nil
        pendingAXForceRouteProbe = false
        cancelAsyncWindowProbe()
        cancelHoverRecheck()
        cachedHostApp = nil
        resetRouteStabilizerAndRecheck()
        lastRouteProbeUptimeNs = 0
        lastForcedRouteRefreshUptimeNs = 0
        lastHostInteractionUptimeNs = 0
        lastFullProbeCGWindowIDs.removeAll()
        overviewRecheckTask?.cancel()
        overviewRecheckTask = nil
        wasSystemDesktopOverviewActive = false
        overviewExitCooldownUntilNs = 0
        resetSpaceTransitionGuard()
        unregisterWorkspaceNotifications()
        stopFallbackPollingTimer()
        stopOcclusionPollingTimer()
        detachAXObserver()
        internalModalProbe.reset()
    }

    /// 通知追踪器「AgyPulse 偏好设置」窗口当前是否打开（打开且本应用位于前台时保持水滴可见供实时预览）
    public func setSettingsWindowOpen(_ open: Bool) {
        guard isSettingsWindowOpen != open else { return }
        isSettingsWindowOpen = open
        refreshWindowStateFromActiveChannel()
    }

    /// 立即使用当前可用通道刷新一次宿主窗口状态与前层遮挡状态（事件主动刷新默认绕过 WindowList 短缓存）
    public func refreshWindowStateFromActiveChannel(bypassWindowListCache: Bool = true) {
        guard !OverlayMotion.shared.suspended else { return }
        cancelAsyncWindowProbe()
        cancelOcclusionRead()
        let trusted = permissionManager.isTrusted()
        let frontApp = NSWorkspace.shared.frontmostApplication
        let isFrontAntigravity = frontApp?.bundleIdentifier == targetBundleIdentifier
        let isFrontSelf = frontApp?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        let isSettingsPreviewActive = isSettingsWindowOpen && isFrontSelf

        guard let app = findRunningAntigravityApplication(preferredFrontApp: frontApp) else {
            resetTrackingToNoHost(trusted: trusted)
            return
        }

        let pid = app.processIdentifier
        trackedHostPID = pid
        let cacheAgeNs: UInt64 = bypassWindowListCache ? 0 : WindowGeometryProbe.defaultWindowListCacheTtlNs
        let onScreenWindows = WindowGeometryProbe.readOnScreenWindowsFrontToBack(maxAgeNs: cacheAgeNs)
        if handleSystemOverviewGuardIfNeeded(
            onScreenWindows: onScreenWindows,
            isAntigravityActive: isFrontAntigravity,
            trusted: trusted,
            isSettingsPreviewActive: isSettingsPreviewActive
        ) {
            return
        }

        let batch = probeHostBatch(
            pid: pid,
            onScreenWindows: onScreenWindows,
            trusted: trusted,
            isFrontAntigravity: isFrontAntigravity
        )
        if applySpaceTransitionGuardIfNeeded(
            snapshot: batch.primarySnapshot,
            isAntigravityActive: isFrontAntigravity,
            trusted: trusted,
            isSettingsPreviewActive: isSettingsPreviewActive
        ) {
            return
        }

        // 确认宿主落位稳态后再执行前置提层与状态发布，防止 Space 过渡中途抢跑闪烁
        performPreemptiveZOrderOrElevationIfNeeded(
            isFrontAntigravity: isFrontAntigravity,
            hostPID: pid,
            windows: onScreenWindows
        )
        publishSnapshotAndSyncZOrder(
            batch: batch,
            pid: pid,
            onScreenWindows: onScreenWindows,
            isFrontAntigravity: isFrontAntigravity,
            isSettingsPreviewActive: isSettingsPreviewActive
        )
    }
}

// MARK: - 内部通知订阅、AXObserver 生命周期与定时器调度

extension AntigravityWindowTracker {
    func publishIfChanged(_ nextState: TrackedWindowState) {
        guard state != nextState else { return }
        cancelOcclusionRead()
        AgyPulseLog.logTrackedStateChange(previous: state, next: nextState)
        state = nextState
        onStateChange?(nextState)
    }

    func stopOcclusionPollingTimer() {
        cancelOcclusionRead()
        occlusionPollTimer?.invalidate()
        occlusionPollTimer = nil
    }

    func detachAXObserver() {
        geometryBurst.cancel()
        if let observer = axObserver {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        axObserver = nil
        observedPID = 0
    }

    func findRunningAntigravityApplication(preferredFrontApp: NSRunningApplication?) -> NSRunningApplication? {
        if let front = preferredFrontApp, front.bundleIdentifier == targetBundleIdentifier, !front.isTerminated {
            cachedHostApp = front
            return front
        }
        if let cached = cachedHostApp, !cached.isTerminated { return cached }
        let resolved = NSWorkspace.shared.runningApplications.first {
            $0.bundleIdentifier == targetBundleIdentifier && !$0.isTerminated
        }
        cachedHostApp = resolved
        return resolved
    }
}

extension AntigravityWindowTracker {
    func syncOcclusionTimerState(shouldWatch: Bool) {
        if shouldWatch { ensureOcclusionPollingTimerRunning() } else { stopOcclusionPollingTimer() }
    }

    func registerWorkspaceNotifications() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(NotificationCenter.default.addObserver(
            forName: OverlayMotion.suspensionChanged, object: OverlayMotion.shared, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncTrackingChannelAndRefresh() }
        })
        let names: [Notification.Name] = [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didDeactivateApplicationNotification,
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification,
        ]
        for name in names {
            let token = wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let bundle = app?.bundleIdentifier
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if bundle == self.targetBundleIdentifier || bundle == Bundle.main.bundleIdentifier || bundle == nil {
                        self.syncTrackingChannelAndRefresh()
                    } else if name == NSWorkspace.didActivateApplicationNotification || name == NSWorkspace.didHideApplicationNotification {
                        self.refreshLightweightOcclusionTick()
                    }
                }
            }
            workspaceObservers.append(token)
        }
        let spaceToken = wsCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleActiveSpaceDidChange()
            }
        }
        workspaceObservers.append(spaceToken)

        let screenToken = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshWindowStateFromActiveChannel()
            }
        }
        workspaceObservers.append(screenToken)
    }

    func unregisterWorkspaceNotifications() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        for token in workspaceObservers {
            wsCenter.removeObserver(token)
            NotificationCenter.default.removeObserver(token)
        }
        workspaceObservers.removeAll()
    }
}

extension AntigravityWindowTracker {
    func makePollingTimer(interval: TimeInterval, action: @escaping @MainActor () -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: true) { _ in
            MainActor.assumeIsolated {
                action()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    func ensureFallbackPollingTimerRunning() {
        guard fallbackTimer == nil else { return }
        fallbackTimer = makePollingTimer(interval: Self.fallbackPollInterval) { [weak self] in
            self?.refreshWindowStateFromActiveChannel(bypassWindowListCache: false)
        }
    }

    func stopFallbackPollingTimer() {
        fallbackTimer?.invalidate()
        fallbackTimer = nil
    }

    func ensureOcclusionPollingTimerRunning() {
        guard occlusionPollTimer == nil else { return }
        occlusionPollTimer = makePollingTimer(interval: Self.occlusionPollInterval) { [weak self] in
            self?.refreshLightweightOcclusionTick()
        }
    }

    func ensureAXObserverAttached(for pid: pid_t) {
        if axObserver != nil && observedPID == pid {
            return
        }
        detachAXObserver()

        var createdObserver: AXObserver?
        let err = AXObserverCreate(pid, axObserverEventCallback, &createdObserver)
        guard err == .success, let observer = createdObserver else {
            return
        }

        let appElement = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let notifications: [CFString] = [
            kAXMovedNotification as CFString,
            kAXResizedNotification as CFString,
            kAXTitleChangedNotification as CFString,
            kAXFocusedWindowChangedNotification as CFString,
            kAXMainWindowChangedNotification as CFString,
            kAXWindowCreatedNotification as CFString,
            kAXWindowMiniaturizedNotification as CFString,
            kAXWindowDeminiaturizedNotification as CFString,
        ]
        for name in notifications {
            AXObserverAddNotification(observer, appElement, name, refcon)
        }
        CFRunLoopAddSource(
            CFRunLoopGetMain(),
            AXObserverGetRunLoopSource(observer),
            .commonModes
        )
        axObserver = observer
        observedPID = pid
    }
}
