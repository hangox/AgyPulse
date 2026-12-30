import AgyPulseCore
import AppKit
import SwiftUI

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

    /// 切换是否将配额剩余百分比精确显示到 1 位小数（关闭后显示整数）
    func setShowQuotaDecimals(_ enabled: Bool, for scope: HostPreferenceScope = .globalDefault) {
        guard resolvedStatusBarPreferences(for: scope).showQuotaDecimals != enabled else { return }
        updateStatusBarSlice(for: scope, persist: true, syncPool: false) { slice in
            slice.showQuotaDecimals = enabled
        }
    }

    /// 将当前追踪状态与开关统一同步给全池输入框状态条控制器
    func syncComposerStatusBarState() {
        syncComposerStatusBarPool(with: trackedWindow)
        refreshComposerStatusBarDisplayModel()
    }

    /// 调节鼠标离开固定/展开大面板时的不透明度（0.20 ... 1.0，实时无动画跟手预览）
    func setInactivePanelOpacity(_ opacity: Double) {
        let clamped = DropletDisplayPreferences.clampInactivePanelOpacity(opacity)
        guard abs(dropletPreferences.inactivePanelOpacity - clamped) > 0.001 else { return }
        dropletPreferences.inactivePanelOpacity = clamped
        preferencesStore.save(dropletPreferences)
        for controller in panelControllers.values {
            controller.setInactivePanelOpacity(clamped, animated: false)
        }
    }

    /// 将水滴与液态玻璃视觉偏好一键恢复为默认设置
    func resetDropletPreferencesToDefault() {
        if isUnified { setUnifiedStatusBarEnabled(false) }
        dropletPreferences = preferencesStore.resetToDefault()
        applyActiveLanguageRefresh()
        recomputeResolvedBackdrop()
        syncCompanionPools(with: trackedWindow)
        syncTaskHintDisplay()
        syncTelemetryRunningState(forceRefreshIfStarted: true)
        notifyMenuBarIconIfNeeded()
        for controller in panelControllers.values {
            controller.setInactivePanelOpacity(dropletPreferences.inactivePanelOpacity, animated: false)
            controller.setHudScale(dropletPreferences.hudScale)
            controller.setHudHeight(dropletPreferences.hudHeight)
        }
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

    func beginDrag(forHostWindowID hostWindowID: Int? = nil) {
        if let hostWindowID { activeInteractiveHostWindowID = hostWindowID }
        let target = hostWindowID.flatMap { panelControllers[$0] } ?? panelController
        target?.beginAnchorDrag()
    }

    func updateDrag(screenDelta: CGPoint, forHostWindowID hostWindowID: Int? = nil) {
        let target = hostWindowID.flatMap { panelControllers[$0] } ?? panelController
        target?.updateAnchorDrag(screenDeltaX: screenDelta.x, screenDeltaY: screenDelta.y)
    }

    func endDrag(screenDelta: CGPoint, clickCount: Int? = nil, forHostWindowID hostWindowID: Int? = nil) {
        let target = hostWindowID.flatMap { panelControllers[$0] } ?? panelController
        target?.endAnchorDrag(screenDeltaX: screenDelta.x, screenDeltaY: screenDelta.y, clickCount: clickCount)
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
        let def = DockAnchorPosition.defaultPosition
        let next = DockAnchorPosition(corner: corner, dx: def.dx, dy: def.dy)
        anchorStore.save(next)
        anchorPosition = next
        if let primaryController = panelController {
            primaryController.setAnchorCorner(corner)
            broadcastAnchorPositionToPool(next, excludingHostID: primaryController.fixedHostWindowID)
        }
    }
}

extension OverlayViewModel {
    func bindDropletMenuCallbacks(to controller: FloatingPanelController, hostWindowID: Int) {
        bindDropletPanelCallbacks(to: controller, hostWindowID: hostWindowID)
        if !isUnified { controller.setDropletEnabled(modePolicy.effectiveShowDroplet, tracked: trackedWindow) }
        controller.setInactivePanelOpacity(dropletPreferences.inactivePanelOpacity, animated: false)
        controller.setHudScale(dropletPreferences.hudScale)
        controller.setHudHeight(dropletPreferences.hudHeight)
        controller.setBackdropAppearance(isDark: resolvedDarkBackdrop)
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
        let sysDark = Self.currentSystemIsDark()
        let barContrastMode = resolvedStatusBarPreferences(for: .antigravity).contrastMode

        let nextDroplet = BackdropContrastEvaluator.resolveDarkBackdrop(
            mode: isUnified ? barContrastMode : dropletPreferences.contrastMode,
            hostTheme: latestHostTheme,
            systemIsDark: sysDark
        )
        let nextBar = BackdropContrastEvaluator.resolveDarkBackdrop(
            mode: barContrastMode,
            hostTheme: latestHostTheme,
            systemIsDark: sysDark
        )

        for controller in panelControllers.values {
            controller.setBackdropAppearance(isDark: nextDroplet)
        }
        for controller in composerStatusBarControllers.values {
            controller.setBackdropAppearance(isDark: nextBar)
        }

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
        let barContrast = resolvedStatusBarPreferences(for: .antigravity).contrastMode
        guard dropletPreferences.contrastMode == .auto || barContrast == .auto else { return }
        let snapshot = hostThemeReader.readSnapshot()
        guard snapshot != latestHostTheme else { return }
        latestHostTheme = snapshot
        recomputeResolvedBackdrop()
    }

    static func currentSystemIsDark() -> Bool {
        if let app = NSApp,
           let matched = app.effectiveAppearance.bestMatch(from: [.darkAqua, .vibrantDark, .aqua, .vibrantLight]) {
            return matched == .darkAqua || matched == .vibrantDark
        }
        return UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
    }
}
