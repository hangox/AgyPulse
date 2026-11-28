import AgyPulseCore
import AppKit
import Observation
import SwiftUI

/// 伴随卡实时停靠方位与目标权限状态（供 SwiftUI 随系统设置左右空间变化及权限类型切换实时刷新）
@MainActor
@Observable
final class AccessibilityGuideDockState {
    var dockSide: SystemSettingsDockSide = .floatingFallback
    var permissionKind: SystemPermissionKind = .accessibility
}

/// 辅助功能「系统设置」窗口几何与 ID 快照
struct SystemSettingsWindowSnapshot: Equatable {
    let windowID: Int
    let ownerPID: Int32
    let frameCocoa: CGRect
}

/// 无焦点透明伴随面板：声明瞬态属性避免被调度中心/App Exposé 当作独立窗口排布，按住 Icon 即可跨窗拖拽
final class DockedAccessibilityGuidePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(size: NSSize) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        hidesOnDeactivate = false
        isMovable = false
        isMovableByWindowBackground = false
        collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .ignoresCycle,
            .transient,
            .fullScreenDisallowsTiling,
        ]
        setAccessibilityElement(false)
    }
}

/// 授权辅助伴随卡控制器：触发标准授权、打开系统设置，拖动按兵不动、松手 120Hz 物理弹簧追随
@MainActor
final class AccessibilityGuideWindowController: NSObject, NSWindowDelegate {
    static let systemSettingsBundleId = "com.apple.systempreferences"
    static let companionSize = NSSize(width: 216, height: 276)
    static let trackingIntervalNs: UInt64 = 120_000_000
    static let autoDismissDelayNs: UInt64 = 1_800_000_000
    static let overviewExitCooldownNs: UInt64 = 160_000_000
    static let missingSettingsThreshold = 5

    let permissionManager: AccessibilityPermissionManager
    let dockState = AccessibilityGuideDockState()
    var panel: DockedAccessibilityGuidePanel?
    var followAnimator: PanelSpringFollowAnimator?
    var isMonitoring = false
    var isSessionActive = false
    var isHiddenForSystemOverview = false
    var overviewExitCooldownUntilNs: UInt64 = 0
    var trackingTask: Task<Void, Never>?
    var followDebounceTask: Task<Void, Never>?
    var mouseUpRecheckTask: Task<Void, Never>?
    var overviewRecheckTask: Task<Void, Never>?
    var autoDismissTask: Task<Void, Never>?
    var hadDockedToSystemSettings = false
    var missingSettingsTicks = 0
    var latestSettingsSnapshot: SystemSettingsWindowSnapshot?
    var displayedSettingsFrame: CGRect?
    var lastTargetOrigin: CGPoint?
    var lastOrderedHostWindowID: Int?
    var hasDeferredSettingsFrame = false
    var isDraggingAppIcon = false
    var globalMouseUpMonitor: Any?
    var localMouseUpMonitor: Any?
    var globalMouseDownMonitor: Any?
    var localMouseDownMonitor: Any?
    var workspaceAndScreenObservers: [NSObjectProtocol] = []

    init(permissionManager: AccessibilityPermissionManager = .shared) {
        self.permissionManager = permissionManager
        super.init()
    }

    /// 兼容旧调用入口：触发一次系统授权请求后打开系统设置并贴靠引导伴随卡
    func showWindow() {
        showCompanion(for: .accessibility, openSystemSettings: true)
    }

    /// 打开指定权限的系统设置（可选）并在其侧边弹出实时追踪的无焦点授权辅助卡
    func showCompanion(
        for kind: SystemPermissionKind = .accessibility,
        openSystemSettings: Bool
    ) {
        dockState.permissionKind = kind
        if permissionManager.refreshStatus(for: kind) {
            closeWindow()
            return
        }

        if openSystemSettings {
            if permissionManager.requestPromptOnceIfNeeded(for: kind) {
                closeWindow()
                return
            }
            _ = permissionManager.openSettings(for: kind)
        }

        resetRuntimeTrackingState()
        isSessionActive = true
        _ = ensurePanel()
        _ = refreshTracking(forceCommitDeferred: true)
        installTrackingMonitorsAndObservers()
        startMonitoringIfNeeded()
        startTrackingSystemSettings()
    }

    /// 关闭伴随卡并清理所有监控、定时器、弹簧动画与窗口追踪任务
    func closeWindow() {
        tearDownTrackingResources()
        panel?.close()
    }

    func windowWillClose(_ notification: Notification) {
        _ = notification
        tearDownTrackingResources()
    }

    private func resetRuntimeTrackingState() {
        followAnimator?.stop()
        trackingTask?.cancel()
        trackingTask = nil
        followDebounceTask?.cancel()
        followDebounceTask = nil
        mouseUpRecheckTask?.cancel()
        mouseUpRecheckTask = nil
        overviewRecheckTask?.cancel()
        overviewRecheckTask = nil
        autoDismissTask?.cancel()
        autoDismissTask = nil
        isHiddenForSystemOverview = false
        overviewExitCooldownUntilNs = 0
        hadDockedToSystemSettings = false
        missingSettingsTicks = 0
        latestSettingsSnapshot = nil
        displayedSettingsFrame = nil
        lastTargetOrigin = nil
        lastOrderedHostWindowID = nil
        hasDeferredSettingsFrame = false
        isDraggingAppIcon = false
    }

    private func tearDownTrackingResources() {
        isSessionActive = false
        isHiddenForSystemOverview = false
        overviewExitCooldownUntilNs = 0
        followAnimator?.stop()
        trackingTask?.cancel()
        trackingTask = nil
        followDebounceTask?.cancel()
        followDebounceTask = nil
        mouseUpRecheckTask?.cancel()
        mouseUpRecheckTask = nil
        overviewRecheckTask?.cancel()
        overviewRecheckTask = nil
        autoDismissTask?.cancel()
        autoDismissTask = nil
        removeTrackingMonitorsAndObservers()
        stopMonitoringIfNeeded()
    }

    private func ensurePanel() -> DockedAccessibilityGuidePanel {
        if let existing = panel {
            return existing
        }
        let created = DockedAccessibilityGuidePanel(size: Self.companionSize)
        created.delegate = self
        created.isReleasedWhenClosed = false
        let rootView = AccessibilityGuideCompanionRootView(
            permissionManager: permissionManager,
            dockState: dockState,
            onDragStateChanged: { [weak self] isDragging in
                self?.handleIconDragStateChanged(isDragging)
            },
            onDismiss: { [weak self] in
                self?.closeWindow()
            }
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = NSRect(origin: .zero, size: Self.companionSize)
        created.contentView = hostingView
        created.setContentSize(Self.companionSize)

        let animator = PanelSpringFollowAnimator(panel: created)
        animator.onFrameOrigin = { [weak self] origin in
            self?.panel?.setFrameOrigin(origin)
        }
        animator.onSettled = { [weak self] finalTarget in
            self?.handleSpringSettled(at: finalTarget)
        }
        self.followAnimator = animator
        self.panel = created
        return created
    }

    private func startTrackingSystemSettings() {
        trackingTask?.cancel()
        trackingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.isSessionActive, self.panel != nil else { break }

                if !self.isHiddenForSystemOverview
                    && self.permissionManager.isGranted(for: self.dockState.permissionKind) {
                    self.scheduleAutoDismissAfterGranted()
                    break
                }

                if !self.isDraggingAppIcon, !self.refreshTracking(forceCommitDeferred: false) {
                    break
                }

                try? await Task.sleep(nanoseconds: Self.trackingIntervalNs)
            }
        }
    }

    func scheduleAutoDismissAfterGranted() {
        guard autoDismissTask == nil else { return }
        followDebounceTask?.cancel()
        followDebounceTask = nil
        mouseUpRecheckTask?.cancel()
        mouseUpRecheckTask = nil
        autoDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.autoDismissDelayNs)
            guard !Task.isCancelled, let self else { return }
            self.closeWindow()
        }
    }

    private func startMonitoringIfNeeded() {
        guard !isMonitoring else { return }
        isMonitoring = true
        permissionManager.beginMonitoring()
    }

    private func stopMonitoringIfNeeded() {
        guard isMonitoring else { return }
        isMonitoring = false
        permissionManager.endMonitoring()
    }
}

/// SwiftUI 根包装：自动响应 `dockState` 变更驱动伴随卡方向箭头与目标权限类型实时更新
private struct AccessibilityGuideCompanionRootView: View {
    let permissionManager: AccessibilityPermissionManager
    let dockState: AccessibilityGuideDockState
    let onDragStateChanged: (Bool) -> Void
    let onDismiss: () -> Void

    var body: some View {
        AccessibilityDragGrantCardView(
            permissionManager: permissionManager,
            permissionKind: dockState.permissionKind,
            dockSide: dockState.dockSide,
            onDragStateChanged: onDragStateChanged,
            onDismiss: onDismiss
        )
    }
}
