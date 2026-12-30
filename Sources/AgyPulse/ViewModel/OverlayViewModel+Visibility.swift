import AgyPulseCore
import AppKit
import SwiftUI

/// OverlayViewModel 的水滴/状态条独立显隐开关、遥测启停统一调度与面板回调绑定扩展
public extension OverlayViewModel {
    /// 水滴悬浮球或详情大面板当前是否应上屏显示
    var shouldShowFloatingPanel: Bool {
        !isManuallyHidden && trackedWindow.shouldShowOverlay && (modePolicy.effectiveShowDroplet || stateMachine.isExpanded)
    }

    /// 是否应运行遥测轮询、文件监听与配额刷新（水滴或 Antigravity 状态条任一启用，或临时展开面板时激活）
    var shouldRunTelemetry: Bool {
        !isManuallyHidden && trackedWindow.shouldShowOverlay
            && (isUnified || dropletPreferences.showDroplet
                || resolvedStatusBarPreferences(for: .antigravity).showComposerStatusBar
                || stateMachine.isExpanded)
    }

    /// 切换是否常驻显示右侧 3D 水滴悬浮球（关闭后仅保留状态条，展开详情面板时临时出现）
    func setShowDroplet(_ enabled: Bool) {
        guard !isUnified, dropletPreferences.showDroplet != enabled else { return }
        dropletPreferences.showDroplet = enabled
        preferencesStore.save(dropletPreferences)
        if !enabled, stateMachine.isExpanded, !isTempPinnedForSettingsPreview {
            collapsePanel()
        }
        syncDropletPanelPool(with: trackedWindow)
        syncTaskHintDisplay()
        syncTelemetryRunningState(forceRefreshIfStarted: enabled)
        notifyMenuBarIconIfNeeded()
    }

    /// 快捷反转右侧 3D 水滴悬浮球常驻开关
    func toggleShowDroplet() {
        setShowDroplet(!dropletPreferences.showDroplet)
    }

    /// 切换是否在输入框正上方显示动态统计状态条（支持全部默认或单宿主独立开关）
    func setShowComposerStatusBar(_ enabled: Bool, for scope: HostPreferenceScope = .globalDefault) {
        guard !isUnified, resolvedStatusBarPreferences(for: scope).showComposerStatusBar != enabled else { return }
        if !enabled && scope != .host(.codex) {
            dismissAllStatusBarDrawers()
        }
        updateStatusBarSlice(
            for: scope,
            persist: true,
            syncPool: true,
            refreshTelemetryIfStarted: enabled
        ) { slice in
            slice.showComposerStatusBar = enabled
        }
    }

    /// 快捷反转 Antigravity 输入框顶部状态条显示开关
    func toggleShowComposerStatusBar() {
        let scope = interactiveStatusBarScope(for: .antigravity)
        let current = resolvedStatusBarPreferences(for: .antigravity).showComposerStatusBar
        setShowComposerStatusBar(!current, for: scope)
    }
}

extension OverlayViewModel {
    func stopStateFileWatcher() {
        cancelFileRefresh()
        stateFileWatcher?.stop()
        stateFileWatcher = nil
    }

    func cancelFileRefresh() {
        fileRefreshTask?.cancel()
        fileRefreshTask = nil
    }

    /// 连续 WAL 写入合并到固定的尾次刷新。切会话、用户操作和模型变更不等待。
    func scheduleFileRefresh(immediate: Bool) {
        let urgent = immediate || snapshot.loadingState.isSessionLoading
        if urgent { cancelFileRefresh() }
        guard fileRefreshTask == nil else { return }
        // 键鼠静置不代表会话停止输出，文件事件仍按前台响应时间合并。
        let delay = urgent ? 0 : max(0, lastFetchStart + 0.5 - ProcessInfo.processInfo.systemUptime)
        fileRefreshTask = Task { @MainActor [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled, let self else { return }
            self.fileRefreshTask = nil
            guard self.shouldRunTelemetry else { return }
            await self.refreshTelemetry(force: true)
        }
    }

    /// 按需统一启停文件监听与轮询循环，避免各开关处重复实现
    func syncTelemetryRunningState(forceRefreshIfStarted: Bool = false) {
        if shouldRunTelemetry {
            let wasPolling = pollingTask != nil
            startStateFileWatcher()
            if !wasPolling {
                startPollingLoop()
            }
            if forceRefreshIfStarted && wasPolling {
                Task { await self.refreshTelemetry(force: true) }
            }
        } else {
            stopPollingLoop()
            stopStateFileWatcher()
        }
    }

    func bindDropletPanelCallbacks(to controller: FloatingPanelController, hostWindowID: Int) {
        controller.onHideOverlay = { [weak self] in
            self?.setManuallyHidden(true)
        }
        controller.currentContrastModeProvider = { [weak self] in
            self?.dropletPreferences.contrastMode ?? .auto
        }
        controller.onSelectContrastMode = { [weak self] mode in
            self?.setContrastMode(mode)
        }
        controller.onPointerActiveChanged = { [weak self] active in
            self?.updatePointerActiveOnOverlay(active)
        }
        controller.isPointOccludedProvider = { [weak self] point in
            self?.windowTracker.isScreenPointOccludedBeforeHost(point, hostWindowID: hostWindowID) ?? false
        }
        controller.shouldIgnoreOutsideClickAt = { [weak self] point in
            self?.composerStatusBarControllers[hostWindowID]?.containsInteractiveScreenPoint(point) ?? false
        }
        controller.currentShowComposerStatusBarProvider = { [weak self] in
            self?.resolvedStatusBarPreferences(for: .antigravity).showComposerStatusBar ?? true
        }
        controller.onToggleComposerStatusBar = { [weak self] in
            self?.toggleShowComposerStatusBar()
        }
        controller.isAccessibilityTrustedProvider = {
            AccessibilityPermissionManager.shared.refreshTrustStatus()
        }
        controller.onToggleDroplet = { [weak self] in
            self?.toggleShowDroplet()
        }
        controller.onHostZOrderCheckRequested = { [weak self] in
            self?.windowTracker.refreshGeometryFromWindowStack()
        }
        controller.onHostInteractionDetected = { [weak self] in
            self?.windowTracker.scheduleRouteRefreshAfterInteraction()
        }
        controller.onPointerHoverElevationCheck = { [weak self] point, buttons, isMouseDown in
            self?.windowTracker.updatePointerHoverPreElevation(
                at: point,
                pressedMouseButtons: buttons,
                isMouseDownEvent: isMouseDown
            )
        }
    }

    func bindWindowTrackerElevationCallbacks() {
        windowTracker.onPreemptiveElevationRequested = { [weak self] hostID, mode in
            self?.panelControllers[hostID]?.applyPreemptiveElevation(hostWindowID: hostID, mode: mode)
            self?.composerStatusBarControllers[hostID]?.applyPreemptiveElevation(hostWindowID: hostID, mode: mode)
        }
        windowTracker.onHostZOrderNeedsReorder = { [weak self] hostID in
            self?.panelControllers[hostID]?.reassertOrderAboveHost(windowID: hostID)
            self?.composerStatusBarControllers[hostID]?.reassertOrderAboveHost(windowID: hostID)
        }
    }
}
