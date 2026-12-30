import AgyPulseCore
import AppKit
import Foundation

/// 一体式状态条抽屉运行时交互状态与局部监听器句柄集合
struct ComposerStatusBarControllerDrawerState {
    var isExpanded = false
    var hasDiagnostics = false
    var hasUpdateBanner = false
    var uiScale: CGFloat = 1.0
    var petRoofHeight: CGFloat = 0
    var resolvedExpandedHeight: CGFloat = ComposerStatusBarLayoutCalculator.barHeight
    var resolvedNeedsScrollFallback = false
    var isContextMenuTracking = false
    var localMouseDownMonitor: Any?
    var localKeyDownMonitor: Any?
    var workspaceActivationObserver: NSObjectProtocol?
    var menuTrackingObservers: [NSObjectProtocol] = []
}

/// ComposerStatusBarController 一体式展开抽屉状态同步、固定包络穿透与多路径失焦收起扩展
extension ComposerStatusBarController {
    static let drawerEscapeKeyCode: UInt16 = 53

    /// 更新抽屉展开高度求解所需的遥测/更新横幅/缩放/宠物屋顶参数（若导致安全高度变化则刷新约束）
    public func updateDrawerLayoutParameters(
        hasDiagnostics: Bool,
        hasUpdateBanner: Bool = false,
        uiScale: CGFloat,
        petRoofHeight: CGFloat
    ) {
        let clampedScale = ComposerStatusBarStyleSpec.clampUIScale(uiScale)
        let safePetHeight = max(0, petRoofHeight)
        let changed = drawerState.hasDiagnostics != hasDiagnostics
            || drawerState.hasUpdateBanner != hasUpdateBanner
            || abs(drawerState.uiScale - clampedScale) > 0.001
            || abs(drawerState.petRoofHeight - safePetHeight) > 0.5
        guard changed else { return }

        let reserveChanged = abs(drawerState.uiScale - clampedScale) > 0.001
            || abs(drawerState.petRoofHeight - safePetHeight) > 0.5
        drawerState.hasDiagnostics = hasDiagnostics
        drawerState.hasUpdateBanner = hasUpdateBanner
        drawerState.uiScale = clampedScale
        drawerState.petRoofHeight = safePetHeight

        if let layout = currentLayout {
            recomputeDrawerHeightAndSyncSurface(for: layout)
        }
        if reserveChanged && !isHostWindowTransitioning && !drawerState.isExpanded {
            scheduleCoalescedReprobe(forceRebind: false)
        }
    }

    /// 展开前切换画布，收起先还原穿透，动画结束后再缩窗。
    public func setDrawerExpanded(_ expanded: Bool) {
        guard drawerState.isExpanded != expanded else { return }
        drawerState.isExpanded = expanded
        if surface.enabled {
            surface.expanded = expanded
            if expanded {
                surface.resetFusedPopupState()
                drawerCollapse.cancel()
            } else {
                surface.clearDrawerResizeState()
                scheduleDrawerContraction()
            }
            updateUnifiedSurface()
            return
        }
        if expanded {
            drawerCollapse.cancel()
            resizeDrawerEnvelope()
        } else {
            if let layout = currentLayout {
                containerView.interactiveRects = combinedInteractiveRects(for: layout)
            }
            scheduleDrawerContraction()
        }
        syncMousePassthrough(at: NSEvent.mouseLocation)
        if expanded {
            boostHotTracking(duration: Self.hotWindowDurationSec)
        }
    }

    /// 内部检测到外部点击、Esc、宿主失活/移动/弹窗遮挡时立即回收交互区并通知 ViewModel 收起
    func dismissDrawerIfExpanded(reason: ComposerStatusBarDrawerDismissReason) {
        guard drawerState.isExpanded else { return }
        setDrawerExpanded(false)
        onDrawerDismissRequested?(reason)
    }

    /// 按当前宿主与屏幕可见区重新计算安全钳制后的抽屉总高度，并同步更新可交互区与 ViewModel
    func recomputeDrawerHeightAndSyncSurface(for layout: ComposerStatusBarLayout) {
        let hostFrame = stableHostFrameCocoa ?? lastTrackedState.hostFrameCocoa ?? layout.barFrameCocoa
        let visibleScreen = screenContaining(hostFrame: hostFrame)?.visibleFrame
        let resolved = ComposerStatusBarDrawerLayoutPlanner.resolveExpandedHeight(
            hasDiagnostics: drawerState.hasDiagnostics,
            hasUpdateBanner: drawerState.hasUpdateBanner,
            barFrameCocoa: layout.barFrameCocoa,
            hostFrameCocoa: hostFrame,
            visibleScreenFrame: visibleScreen,
            uiScale: drawerState.uiScale,
            petRoofHeight: drawerState.petRoofHeight
        )
        let heightChanged = abs(drawerState.resolvedExpandedHeight - resolved.totalHeight) > 0.5
            || drawerState.resolvedNeedsScrollFallback != resolved.needsScrollFallback
        drawerState.resolvedExpandedHeight = resolved.totalHeight
        drawerState.resolvedNeedsScrollFallback = resolved.needsScrollFallback
        containerView.interactiveRects = combinedInteractiveRects(for: layout)
        if heightChanged {
            onDrawerMetricsChanged?(resolved.totalHeight, resolved.needsScrollFallback)
        }
    }

    /// 安装抽屉专属进程内失焦、Esc、前后台切窗及右键菜单跟踪监听
    func installDrawerMonitors() {
        guard drawerState.localMouseDownMonitor == nil else { return }
        drawerState.localMouseDownMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] event in
            MainActor.assumeIsolated { self?.handleLocalMouseDownForDrawer(event) }
            return event
        }
        drawerState.localKeyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            if event.keyCode == Self.drawerEscapeKeyCode {
                MainActor.assumeIsolated { self?.handleEscapeKeyForDrawer() }
            }
            return event
        }
        drawerState.workspaceActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.handleWorkspaceAppActivated(app) }
        }
        let center = NotificationCenter.default
        let beginToken = center.addObserver(
            forName: NSMenu.didBeginTrackingNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.drawerState.isContextMenuTracking = true }
        }
        let endToken = center.addObserver(
            forName: NSMenu.didEndTrackingNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.drawerState.isContextMenuTracking = false
                self?.syncMousePassthrough(at: NSEvent.mouseLocation)
            }
        }
        drawerState.menuTrackingObservers = [beginToken, endToken]
    }

    /// 移除抽屉专属监听器与通知观察者
    func removeDrawerMonitors() {
        [drawerState.localMouseDownMonitor, drawerState.localKeyDownMonitor]
            .compactMap { $0 }
            .forEach { NSEvent.removeMonitor($0) }
        drawerState.localMouseDownMonitor = nil
        drawerState.localKeyDownMonitor = nil
        if let observer = drawerState.workspaceActivationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            drawerState.workspaceActivationObserver = nil
        }
        let center = NotificationCenter.default
        drawerState.menuTrackingObservers.forEach { center.removeObserver($0) }
        drawerState.menuTrackingObservers.removeAll()
        drawerState.isContextMenuTracking = false
    }

    /// 处理全局鼠标按下（含左键/右键）：只读监听绝不吞事件，点在抽屉外时干脆收起
    func handleGlobalMouseDownForDrawer() {
        guard drawerState.isExpanded, !drawerState.isContextMenuTracking else { return }
        let pointer = NSEvent.mouseLocation
        if !containsInteractiveScreenPoint(pointer) {
            dismissDrawerIfExpanded(reason: .outsideMouseDown)
        }
    }

    /// 仅记录左键按下的归属，外部按下期间保持主窗穿透。
    func recordLeftPress(inside: Bool) {
        guard supportsComposerPathDrop else { return }
        ownsLeftPress = inside
        if !inside && !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
    }

    func handleLocalMouseDownForDrawer(_ event: NSEvent) {
        let inside = event.window === panel || (event.window != nil && event.window === dropReceiver?.panel)
        if event.type == .leftMouseDown { recordLeftPress(inside: inside) }
        guard drawerState.isExpanded, !drawerState.isContextMenuTracking else { return }
        if !inside {
            dismissDrawerIfExpanded(reason: .outsideMouseDown)
        }
    }

    /// 处理全局/本地 Esc 按键：若抽屉正处于展开态则立即收起
    func handleEscapeKeyForDrawer() {
        if surface.popup != nil { surface.model?.dismissUnifiedPopup() }
        guard drawerState.isExpanded else { return }
        dismissDrawerIfExpanded(reason: .escapeKey)
    }

    /// 处理前后台应用切换：一旦切离绑定宿主且非右键菜单跟踪中，立即收起抽屉
    func handleWorkspaceAppActivated(_ app: NSRunningApplication?) {
        guard drawerState.isExpanded, !drawerState.isContextMenuTracking else { return }
        if app?.bundleIdentifier != targetBundleIdentifier {
            dismissDrawerIfExpanded(reason: .hostDeactivated)
        }
    }

    /// 统一分流全局键盘事件（Esc 收起抽屉 / 修饰快捷键触发恢复探测 / 宿主输入提速）
    func handleGlobalKeyMonitorEvent(_ event: NSEvent) {
        handleGlobalKeyInput(keyCode: event.keyCode, modifierFlags: event.modifierFlags)
    }

    func handleGlobalKeyInput(keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags) {
        if keyCode == Self.drawerEscapeKeyCode {
            handleEscapeKeyForDrawer()
            if isHiddenByPopup { schedulePopupRecheck(intent: .menu) }
            return
        }
        if ComposerPopupIntent.isMenuKey(keyCode, flags: modifierFlags),
           lastTrackedState.isAntigravityActive, !isHostWindowTransitioning,
           NSWorkspace.shared.frontmostApplication?.bundleIdentifier == targetBundleIdentifier {
            typingProbe.cancel()
            requestPopupCheck(.menu)
            scheduleCoalescedReprobe(forceRebind: false)
            schedulePopupRecheck(delayNs: 180_000_000, intent: .menu)
            return
        }
        if Self.shouldIgnoreKeyModifiersForComposerHotTracking(modifierFlags) {
            handleGlobalKeyShortcutRecoveryIfNeeded()
            return
        }
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == targetBundleIdentifier,
              lastTrackedState.isAntigravityActive else {
            return
        }
        surface.dismissRecapOnInput()
        let isPlainSubmitKey = (keyCode == 36 || keyCode == 76)
            && modifierFlags.isDisjoint(with: [.shift, .option, .control, .command])
        if isPlainSubmitKey && lastTrackedState.hostRouteSignal == .blankNewConversation {
            onHostInteractionDetected?()
        }
        guard !isHostWindowTransitioning else { return }
        let stable = currentLayout != nil && !isHiddenByPopup && !isRelocatingForComposerJump
            && !pendingForceRebind && !isPlainSubmitKey
        if !stable {
            typingProbe.cancel()
            boostHotTracking(duration: Self.hotWindowDurationSec)
            pendingForcePopupCheck = true
            schedulePopupRecheck(delayNs: 180_000_000)
            return
        }
        // 键入不触发滚动按钮强查。换行、焦点及几何变化仍由独立 AX 通知及时唤醒。
        typingProbe.submit { [weak self] phase in
            guard let self, self.isEnabled, !self.isManuallyHidden, self.lastTrackedState.isAntigravityActive,
                  !self.isHostWindowTransitioning, self.lastTrackedState.shouldShowOverlay else { return }
            if phase == .followUp { self.requestPopupCheck(.typing) }
            self.scheduleCoalescedReprobe(forceRebind: false)
        }
    }
}
