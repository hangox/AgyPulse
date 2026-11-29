import AgyPulseCore
import AppKit
import SwiftUI

/// 水滴与状态条各自的底层画面采样缓存状态
struct BackdropSamplingState {
    var sampleTask: Task<Void, Never>?
    var dropletLuminance: Double?
    var composerBarLuminance: Double?
    var lastSampleNs: UInt64 = 0
}

/// OverlayViewModel 的 3D 水滴反色偏好、系统主题监听与局部屏幕采样调度扩展
public extension OverlayViewModel {
    /// 展开大面板当前最终生效的不透明度（鼠标进入交互区/打开菜单/拖拽时强制 100%，离开按设置淡化）
    var resolvedExpandedPanelOpacity: Double {
        dropletPreferences.resolvedExpandedPanelOpacity(isPointerActive: isPointerActiveOnOverlay)
    }

    /// 切换背景反色模式（自动 / 强制暗底白字 / 强制亮底黑字）
    func setContrastMode(_ mode: DropletContrastMode) {
        guard dropletPreferences.contrastMode != mode else { return }
        dropletPreferences.contrastMode = mode
        preferencesStore.save(dropletPreferences)
        if mode == .auto {
            refreshHostThemeIfNeeded()
        }
        recomputeResolvedBackdrop()
        if mode == .auto {
            scheduleBackdropLuminanceSample(force: true)
        }
    }

    /// 切换外环上下文进度上限（500k 实用阈值 / 模型原生窗口）
    func setContextCapMode(_ mode: ContextRingCapMode) {
        guard dropletPreferences.contextCapMode != mode else { return }
        dropletPreferences.contextCapMode = mode
        preferencesStore.save(dropletPreferences)
        refreshComposerStatusBarDisplayModel()
    }

    /// 切换水滴中心是否展示 `t/s` 单位小字
    func setShowSpeedUnit(_ enabled: Bool) {
        guard dropletPreferences.showSpeedUnit != enabled else { return }
        dropletPreferences.showSpeedUnit = enabled
        preferencesStore.save(dropletPreferences)
    }

    /// 快捷反转水滴单位展示开关
    func toggleShowSpeedUnit() {
        setShowSpeedUnit(!dropletPreferences.showSpeedUnit)
    }

    /// 调整水滴外环进度条线宽（单位 pt，夹紧在 0.5 ... 2.5）
    func setOuterHairlineWidth(_ width: Double) {
        let clamped = DropletDisplayPreferences.clampRingWidth(width)
        guard abs(dropletPreferences.outerHairlineWidth - clamped) > 0.001 else { return }
        dropletPreferences.outerHairlineWidth = clamped
        preferencesStore.save(dropletPreferences)
    }

    /// 调整展开大面板的液态玻璃通透程度并即时保存生效
    func setGlassIntensity(_ intensity: LiquidGlassIntensity) {
        guard dropletPreferences.glassIntensity != intensity else { return }
        dropletPreferences.glassIntensity = intensity
        preferencesStore.save(dropletPreferences)
    }

    /// 调整水滴外环向球内扩散的光晕档位并即时保存生效
    func setRingGlowStyle(_ style: RingGlowStyle) {
        guard dropletPreferences.ringGlowStyle != style else { return }
        dropletPreferences.ringGlowStyle = style
        preferencesStore.save(dropletPreferences)
    }

    /// 切换会话时 3D 水滴微动效风格并持久化
    func setSessionSwitchAnimationStyle(_ style: SessionSwitchAnimationStyle) {
        guard dropletPreferences.sessionSwitchAnimationStyle != style else { return }
        dropletPreferences.sessionSwitchAnimationStyle = style
        preferencesStore.save(dropletPreferences)
    }

    /// 切换工作时是否在水滴上方显示极简任务微条
    func setShowTaskHintPill(_ enabled: Bool) {
        guard dropletPreferences.showTaskHintPill != enabled else { return }
        dropletPreferences.showTaskHintPill = enabled
        preferencesStore.save(dropletPreferences)
        syncTaskHintDisplay()
    }

    /// 快捷反转水滴头顶极简任务微条显示开关
    func toggleShowTaskHintPill() {
        setShowTaskHintPill(!dropletPreferences.showTaskHintPill)
    }

    /// 切换是否在 Antigravity 输入框正上方显示动态统计状态条
    func setShowComposerStatusBar(_ enabled: Bool) {
        guard dropletPreferences.showComposerStatusBar != enabled else { return }
        dropletPreferences.showComposerStatusBar = enabled
        preferencesStore.save(dropletPreferences)
        syncComposerStatusBarState()
    }

    /// 快捷反转输入框顶部状态条显示开关
    func toggleShowComposerStatusBar() {
        setShowComposerStatusBar(!dropletPreferences.showComposerStatusBar)
    }

    /// 切换是否将配额剩余百分比精确显示到 1 位小数（关闭后显示整数）
    func setShowQuotaDecimals(_ enabled: Bool) {
        guard dropletPreferences.showQuotaDecimals != enabled else { return }
        dropletPreferences.showQuotaDecimals = enabled
        preferencesStore.save(dropletPreferences)
        refreshComposerStatusBarDisplayModel()
    }

    /// 切换输入框顶部状态条的运行态光学动画样式并持久化
    func setStatusBarMotionStyle(_ style: ComposerStatusBarMotionStyle) {
        guard dropletPreferences.statusBarMotionStyle != style else { return }
        dropletPreferences.statusBarMotionStyle = style
        preferencesStore.save(dropletPreferences)
    }

    /// 将当前追踪状态与开关统一同步给输入框状态条控制器
    func syncComposerStatusBarState() {
        composerStatusBarController?.applyTrackedWindowState(
            trackedWindow,
            hostPID: windowTracker.currentHostPID,
            isEnabled: dropletPreferences.showComposerStatusBar,
            isManuallyHidden: isManuallyHidden
        )
        refreshComposerStatusBarDisplayModel()
    }

    /// 调节鼠标离开固定/展开大面板时的不透明度（0.20 ... 1.0，实时无动画跟手预览）
    func setInactivePanelOpacity(_ opacity: Double) {
        let clamped = DropletDisplayPreferences.clampInactivePanelOpacity(opacity)
        guard abs(dropletPreferences.inactivePanelOpacity - clamped) > 0.001 else { return }
        dropletPreferences.inactivePanelOpacity = clamped
        preferencesStore.save(dropletPreferences)
        panelController?.setInactivePanelOpacity(clamped, animated: false)
    }

    /// 将水滴与液态玻璃视觉偏好一键恢复为默认设置
    func resetDropletPreferencesToDefault() {
        dropletPreferences = preferencesStore.resetToDefault()
        applyActiveLanguageRefresh()
        recomputeResolvedBackdrop()
        syncComposerStatusBarState()
        panelController?.setInactivePanelOpacity(dropletPreferences.inactivePanelOpacity, animated: false)
        panelController?.setHudScale(dropletPreferences.hudScale)
        panelController?.setHudHeight(dropletPreferences.hudHeight)
    }

    /// 从设置窗口触发实时预览：临时展开并常驻大面板，关闭设置窗后自动还原
    func presentLivePreviewPanelForSettings() {
        setManuallyHidden(false)
        if !stateMachine.isPinned {
            togglePinned()
            isTempPinnedForSettingsPreview = true
        } else if !stateMachine.isExpanded {
            expandDetails()
        }
    }

    /// 设置窗口关闭时还原仅由「实时桌面预览」临时打开的常驻展开态
    func endLivePreviewForSettingsIfNeeded() {
        guard isTempPinnedForSettingsPreview else { return }
        isTempPinnedForSettingsPreview = false
        if stateMachine.isPinned {
            togglePinned()
        }
        collapsePanel()
    }

    /// 同步偏好设置窗口显隐状态给窗口追踪器，避免打开设置窗激活本应用时隐藏水滴
    func setSettingsWindowVisible(_ visible: Bool) {
        windowTracker.setSettingsWindowOpen(visible)
    }

    // MARK: - 拖拽手势代理（基于全局屏幕坐标差值杜绝窗口移动回授抖动）

    func beginDrag() {
        panelController?.beginAnchorDrag()
    }

    func updateDrag(screenDelta: CGPoint) {
        panelController?.updateAnchorDrag(screenDeltaX: screenDelta.x, screenDeltaY: screenDelta.y)
    }

    func endDrag(screenDelta: CGPoint, clickCount: Int? = nil) {
        panelController?.endAnchorDrag(screenDeltaX: screenDelta.x, screenDeltaY: screenDelta.y, clickCount: clickCount)
        scheduleBackdropLuminanceSample(force: true)
    }

    /// 屏幕录制授权刚生效时立即重算背景反色并采样水滴下方画面亮度
    func handleScreenCapturePermissionGranted() {
        recomputeResolvedBackdrop()
        scheduleBackdropLuminanceSample(force: true)
    }

    /// 仅由用户手动点击发起屏幕采样权限授权：首次走系统原生申请，已申请过未授权则直达「录屏与系统录音」设置页
    func requestScreenSamplingPermission() {
        let manager = AccessibilityPermissionManager.shared
        if manager.requestScreenCapturePromptOnceIfNeeded() {
            handleScreenCapturePermissionGranted()
            return
        }
        _ = manager.openScreenCaptureSettings()
    }

    /// 本机是否存在 Antigravity 会话数据目录（仅只读探测存在性）
    var hasAntigravityDataDirectory: Bool {
        var isDirectory: ObjCBool = false
        let path = telemetryService.sqliteReader.antigravityDir.path
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// 本机探测到的可用 Antigravity CLI (`agy`) 路径（未找到时返回 nil）
    var detectedAgyCLIPath: String? {
        SessionRecapGenerator.resolveAgyExecutablePath(configuredPath: recapPreferences.agyCLIPath)
    }

    /// 切换默认停靠角落并保存相对边距
    func setAnchorCorner(_ corner: AnchorCorner) {
        if let panelController {
            panelController.setAnchorCorner(corner)
        } else {
            let def = DockAnchorPosition.defaultPosition
            let next = DockAnchorPosition(corner: corner, dx: def.dx, dy: def.dy)
            anchorStore.save(next)
            anchorPosition = next
        }
    }
}

extension OverlayViewModel {
    func bindDropletMenuCallbacks(to controller: FloatingPanelController) {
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
            self?.windowTracker.isScreenPointOccludedBeforeHost(point) ?? false
        }
        controller.shouldIgnoreOutsideClickAt = { [weak self] point in
            self?.composerStatusBarController?.containsInteractiveScreenPoint(point) ?? false
        }
        controller.currentShowComposerStatusBarProvider = { [weak self] in
            self?.dropletPreferences.showComposerStatusBar ?? true
        }
        controller.onToggleComposerStatusBar = { [weak self] in
            self?.toggleShowComposerStatusBar()
        }
        controller.onHostZOrderCheckRequested = { [weak self] in
            self?.windowTracker.refreshWindowStateFromActiveChannel()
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
        windowTracker.onPreemptiveElevationRequested = { [weak self] hostID, mode in
            self?.panelController?.applyPreemptiveElevation(hostWindowID: hostID, mode: mode)
            self?.composerStatusBarController?.applyPreemptiveElevation(hostWindowID: hostID, mode: mode)
        }
        windowTracker.onHostZOrderNeedsReorder = { [weak self] hostID in
            self?.panelController?.reassertOrderAboveHost(windowID: hostID)
            self?.composerStatusBarController?.reassertOrderAboveHost(windowID: hostID)
        }
        controller.setInactivePanelOpacity(dropletPreferences.inactivePanelOpacity, animated: false)
        controller.setHudScale(dropletPreferences.hudScale)
        controller.setHudHeight(dropletPreferences.hudHeight)
        controller.setBackdropAppearance(isDark: resolvedDarkBackdrop)
        composerStatusBarController?.setBackdropAppearance(isDark: resolvedComposerStatusBarDarkBackdrop)
    }

    func updatePointerActiveOnOverlay(_ active: Bool) {
        guard isPointerActiveOnOverlay != active else { return }
        withAnimation(.easeInOut(duration: 0.22)) {
            isPointerActiveOnOverlay = active
        }
    }

    func installThemeObserver() {
        guard themeObserver == nil else { return }
        let name = Notification.Name("AppleInterfaceThemeChangedNotification")
        themeObserver = DistributedNotificationCenter.default().addObserver(
            forName: name,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.recomputeResolvedBackdrop()
            }
        }
    }

    func recomputeResolvedBackdrop() {
        let hasPerm = BackdropLuminanceSampler.hasScreenCapturePermission
        let sysDark = Self.currentSystemIsDark()

        let nextDroplet = BackdropContrastEvaluator.resolveDarkBackdrop(
            mode: dropletPreferences.contrastMode,
            sampledLuminance: hasPerm ? backdropSampling.dropletLuminance : nil,
            hostTheme: latestHostTheme,
            systemIsDark: sysDark,
            previousIsDark: resolvedDarkBackdrop
        )
        let nextBar = BackdropContrastEvaluator.resolveDarkBackdrop(
            mode: dropletPreferences.contrastMode,
            sampledLuminance: hasPerm ? backdropSampling.composerBarLuminance : nil,
            hostTheme: latestHostTheme,
            systemIsDark: sysDark,
            previousIsDark: resolvedComposerStatusBarDarkBackdrop
        )

        panelController?.setBackdropAppearance(isDark: nextDroplet)
        composerStatusBarController?.setBackdropAppearance(isDark: nextBar)

        if nextDroplet != resolvedDarkBackdrop {
            withAnimation(.easeInOut(duration: 0.22)) { resolvedDarkBackdrop = nextDroplet }
        }
        if nextBar != resolvedComposerStatusBarDarkBackdrop {
            withAnimation(.easeInOut(duration: 0.22)) { resolvedComposerStatusBarDarkBackdrop = nextBar }
            refreshComposerStatusBarDisplayModel()
        }
    }

    /// 零权限读取 Antigravity 本地主题配置，发现变更时同步重算深浅外观
    func refreshHostThemeIfNeeded() {
        guard dropletPreferences.contrastMode == .auto else { return }
        let snapshot = hostThemeReader.readSnapshot()
        guard snapshot != latestHostTheme else { return }
        latestHostTheme = snapshot
        recomputeResolvedBackdrop()
    }

    func scheduleBackdropLuminanceSample(force: Bool) {
        guard shouldShowPanel,
              dropletPreferences.contrastMode == .auto,
              BackdropLuminanceSampler.hasScreenCapturePermission,
              let hostWindowID = trackedWindow.hostWindowID, hostWindowID > 0 else {
            return
        }

        let canSampleDroplet = !stateMachine.isDragging && !(panelController?.isFollowAnimating ?? false)
        let dropletFrame = canSampleDroplet ? panelController?.currentLayout?.anchorFrame : nil
        let composerBarFrame = dropletPreferences.showComposerStatusBar
            ? composerStatusBarController?.currentBarScreenFrameCocoa
            : nil
        guard dropletFrame != nil || composerBarFrame != nil else { return }

        let nowNs = DispatchTime.now().uptimeNanoseconds
        let throttleIntervalNs: UInt64 = 12_000_000_000
        if !force, nowNs - backdropSampling.lastSampleNs < throttleIntervalNs {
            return
        }
        backdropSampling.lastSampleNs = nowNs

        backdropSampling.sampleTask?.cancel()
        backdropSampling.sampleTask = Task { @MainActor [weak self] in
            let sample = await BackdropLuminanceSampler.sampleLuminances(
                dropletAnchorCocoaFrame: dropletFrame,
                composerBarCocoaFrame: composerBarFrame,
                hostWindowID: hostWindowID
            )
            guard !Task.isCancelled, let self else { return }
            guard self.trackedWindow.hostWindowID == hostWindowID else { return }
            if let dropletLum = sample.dropletLuminance { self.backdropSampling.dropletLuminance = dropletLum }
            if let barLum = sample.composerBarLuminance { self.backdropSampling.composerBarLuminance = barLum }
            self.recomputeResolvedBackdrop()
        }
    }

    static func currentSystemIsDark() -> Bool {
        if let app = NSApp,
           let matched = app.effectiveAppearance.bestMatch(from: [.darkAqua, .vibrantDark, .aqua, .vibrantLight]) {
            return matched == .darkAqua || matched == .vibrantDark
        }
        return UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
    }
}
