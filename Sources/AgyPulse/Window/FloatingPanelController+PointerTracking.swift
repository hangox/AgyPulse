import AgyPulseCore
import AppKit
import QuartzCore

/// FloatingPanelController 坐标求解、内核级 ignoresMouseEvents 动态穿透、单源 Hover 与事件监听扩展
extension FloatingPanelController {
    /// 同步无焦点伴随面板的 AppKit 外观，使 .glassEffect、右键菜单与下拉菜单严格跟随 Antigravity 宿主明暗而非系统外观
    public func setBackdropAppearance(isDark: Bool) {
        let targetName: NSAppearance.Name = isDark ? .darkAqua : .aqua
        guard panel.appearance?.name != targetName else { return }
        panel.appearance = NSAppearance(named: targetName)
    }

    /// 同步菜单栏控制中心弹窗可见状态，避免打开或关闭瞬间触发外部点击误收起大面板
    public func setControlCenterPopoverVisible(_ visible: Bool) {
        isControlCenterPopoverVisible = visible
        if visible {
            lastControlCenterDismissNs = nil
            hoverExitTask?.cancel()
        } else {
            lastControlCenterDismissNs = DispatchTime.now().uptimeNanoseconds
        }
    }

    func bindContainerCallbacks() {
        containerView.onContextMenuRequested = { [weak self] in
            self?.buildAnchorContextMenu() ?? NSMenu()
        }
    }

    func recalculateAndPositionPanel(in hostFrame: CGRect, animated: Bool = false) {
        let (solved, _) = solveDockLayout(for: hostFrame)
        applySolvedDockLayout(solved)

        let targetOrigin = solved.panelEnvelopeFrame.origin
        let displacement = hypot(panel.frame.minX - targetOrigin.x, panel.frame.minY - targetOrigin.y)
        if animated && panel.isVisible && displacement > 0.5 {
            hoverDelayTask?.cancel()
            hoverExitTask?.cancel()
            if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
            isPointerInsideInteractiveZone = false
            followAnimator.animate(from: panel.frame.origin, to: targetOrigin)
            return
        }

        followAnimator.snap(to: targetOrigin)
        if panel.frame != solved.panelEnvelopeFrame {
            panel.applyManagedFrame(solved.panelEnvelopeFrame, display: true)
        }
        syncMousePassthrough(at: NSEvent.mouseLocation)
    }

    func notifyStateChanged() {
        onStateOrAnchorChanged?(stateMachine, anchorPosition)
    }

    func syncPointerActiveState() {
        let active = panel.isVisible && (
            isPointerInsideInteractiveZone
                || isMenuTrackingActive
                || isPointerPressedOnAnchor
                || stateMachine.isDragging
                || isResizingHud
        )
        guard active != lastReportedPointerActive else { return }
        lastReportedPointerActive = active
        applyEffectivePanelOpacity(animated: true)
        onPointerActiveChanged?(active)
    }

    func resolvedEffectivePanelAlpha() -> CGFloat {
        CGFloat(
            DropletDisplayPreferences(inactivePanelOpacity: inactivePanelOpacity)
                .resolvedPanelAlpha(
                    isExpanded: stateMachine.isExpanded,
                    isPointerActive: lastReportedPointerActive
                )
        )
    }

    func applyEffectivePanelOpacity(animated: Bool, forceWhenHidden: Bool = false) {
        guard !isHostWindowTransitioning else { return }
        guard panel.isVisible || forceWhenHidden else { return }
        let targetAlpha = resolvedEffectivePanelAlpha()
        guard abs(panel.alphaValue - targetAlpha) > 0.002 else { return }

        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().alphaValue = targetAlpha
            }
        } else {
            panel.alphaValue = targetAlpha
        }
    }

    func isPointInsideOtherOwnWindow(_ screenPoint: CGPoint) -> Bool {
        guard let windows = NSApp?.windows else { return false }
        return windows.contains { win in
            win !== panel && win.isVisible && win.canBecomeKey && win.frame.contains(screenPoint)
        }
    }

    func syncMousePassthrough(at screenPoint: CGPoint) {
        guard panel.isVisible, !isFollowAnimating else {
            resetPassthroughToIgnored()
            return
        }
        if isMenuTrackingActive {
            if panel.ignoresMouseEvents { panel.ignoresMouseEvents = false }
            syncPointerActiveState()
            return
        }

        let isDraggingOrResizing = isPointerPressedOnAnchor || stateMachine.isDragging || isResizingHud
        let pointInPanel = CGPoint(
            x: screenPoint.x - panel.frame.minX,
            y: screenPoint.y - panel.frame.minY
        )
        let hitsInteractive = FloatingPointerPassthroughPolicy.shouldCapturePointer(
            pointInPanel: pointInPanel,
            interactiveRects: containerView.interactiveRects,
            isDraggingOrPressed: false
        )
        let isCovered = resolveCachedOcclusion(
            at: screenPoint,
            isDraggingOrResizing: isDraggingOrResizing,
            hitsInteractive: hitsInteractive
        )
        let shouldCapture = isDraggingOrResizing || (hitsInteractive && !isCovered)

        if panel.ignoresMouseEvents != !shouldCapture {
            panel.ignoresMouseEvents = !shouldCapture
        }
        // 收起态仅水滴本体触发悬停展开，防止点上方警示卡按钮时误展开大面板
        let hitsHover = stateMachine.isExpanded ? shouldCapture : (shouldCapture && containerView.anchorHitRect.contains(pointInPanel))
        if !isDraggingOrResizing, hitsHover != isPointerInsideInteractiveZone {
            isPointerInsideInteractiveZone = hitsHover
            handleHoverSignal(hitsHover)
        }
        syncHoveredResizeZone(pointInPanel: pointInPanel, shouldCapture: shouldCapture)
        syncPointerNearTaskHint(pointInPanel: isDraggingOrResizing ? nil : pointInPanel)
        syncPointerActiveState()
    }

    private func resetPassthroughToIgnored() {
        if !panel.ignoresMouseEvents {
            panel.ignoresMouseEvents = true
        }
        pointerOcclusionCache.reset()
        isPointerInsideInteractiveZone = false
        syncHoveredResizeZone(pointInPanel: nil, shouldCapture: false)
        syncPointerNearTaskHint(pointInPanel: nil)
        syncPointerActiveState()
    }

    func installEventMonitors() {
        let moveMask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        globalMouseMoveMonitor = NSEvent.addGlobalMonitorForEvents(matching: moveMask) { [weak self] _ in
            MainActor.assumeIsolated {
                let point = NSEvent.mouseLocation
                self?.syncMousePassthrough(at: point)
                self?.onPointerHoverElevationCheck?(point, NSEvent.pressedMouseButtons, false)
            }
        }
        localMouseMoveMonitor = NSEvent.addLocalMonitorForEvents(matching: moveMask) { [weak self] event in
            MainActor.assumeIsolated {
                let point = NSEvent.mouseLocation
                self?.syncMousePassthrough(at: point)
                self?.onPointerHoverElevationCheck?(point, NSEvent.pressedMouseButtons, false)
            }
            return event
        }
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                let point = NSEvent.mouseLocation
                self?.handleGlobalMouseDownElevationAndZOrder(at: point)
                self?.handlePotentialOutsideClick(at: point, eventWindow: nil)
            }
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            let eventWindow = event.window
            MainActor.assumeIsolated {
                self?.handlePotentialOutsideClick(at: NSEvent.mouseLocation, eventWindow: eventWindow)
            }
            return event
        }
        installMouseUpAndMenuObservers()
        installKeyboardMonitors()
    }

    func currentAnchorElementSize() -> CGSize {
        DockAnchorCalculator.miniDotSize
    }

    /// 当前包络窗口总体尺寸（综合大浮窗缩放倍率与基准逻辑高度）
    var currentEnvelopeSize: CGSize {
        DockAnchorCalculator.panelEnvelopeSize(forHudScale: hudScale, hudHeight: hudHeight)
    }

    /// 当前停靠位置及屏幕可见区域下，大浮窗允许拖拽到的最大缩放后高度（扣除 8pt 桥接与 12pt 屏幕留白）
    public var maxAvailableHudScaledHeight: CGFloat? {
        guard let layout = currentLayout else { return nil }
        let hostRef = hasDeferredHostFrame
            ? (displayedHostFrame ?? latestHostFrame ?? layout.anchorFrame)
            : (latestHostFrame ?? layout.anchorFrame)
        guard let visibleScreen = screenContaining(hostFrame: hostRef)?.visibleFrame else {
            return nil
        }
        let bridgeGap: CGFloat = 8
        let screenSafetyPadding: CGFloat = 12
        let available: CGFloat
        switch layout.expandDirection {
        case .topLeft, .topRight:
            available = visibleScreen.maxY - screenSafetyPadding - (layout.anchorFrame.maxY + bridgeGap)
        case .bottomLeft, .bottomRight:
            available = (layout.anchorFrame.minY - bridgeGap) - (visibleScreen.minY + screenSafetyPadding)
        }
        return max(CGFloat(DropletDisplayPreferences.minHudHeight * hudScale), available)
    }

    func computeInteractiveHitRects(for solved: SolvedDockLayout) -> [CGRect] {
        let anchorRect = solved.anchorFrameInPanel
        switch stateMachine.phase {
        case .miniDot:
            return [anchorRect]
        case .expandedTransient, .expandedPinned:
            let hudRect = expandedCardRectInPanel(
                cardSize: DockAnchorCalculator.scaledHudSize(for: hudScale, baseHeight: hudHeight),
                anchorRect: anchorRect,
                direction: solved.expandDirection,
                gap: 8
            )
            return combineWithBridge(anchorRect: anchorRect, cardRect: hudRect)
        }
    }

    func screenContaining(hostFrame: CGRect) -> NSScreen? {
        let center = CGPoint(x: hostFrame.midX, y: hostFrame.midY)
        return NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main
    }

    func expandedCardRectInPanel(
        cardSize: CGSize,
        anchorRect: CGRect,
        direction: HUDExpandDirection,
        gap: CGFloat
    ) -> CGRect {
        let originX: CGFloat
        let originY: CGFloat
        switch direction {
        case .topLeft:
            originX = anchorRect.maxX - cardSize.width
            originY = anchorRect.maxY + gap
        case .topRight:
            originX = anchorRect.minX
            originY = anchorRect.maxY + gap
        case .bottomLeft:
            originX = anchorRect.maxX - cardSize.width
            originY = anchorRect.minY - gap - cardSize.height
        case .bottomRight:
            originX = anchorRect.minX
            originY = anchorRect.minY - gap - cardSize.height
        }
        return CGRect(x: originX, y: originY, width: cardSize.width, height: cardSize.height)
    }
}

private extension FloatingPanelController {
    func installMouseUpAndMenuObservers() {
        globalMouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleGlobalLeftMouseUp()
            }
        }
        localMouseUpMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] event in
            let clickCount = max(1, event.clickCount)
            MainActor.assumeIsolated {
                self?.latestLeftMouseUpClickCount = clickCount
                self?.handleGlobalLeftMouseUp()
            }
            return event
        }

        let center = NotificationCenter.default
        let beginToken = center.addObserver(
            forName: NSMenu.didBeginTrackingNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isMenuTrackingActive = true
                self?.hoverExitTask?.cancel()
                self?.syncPointerActiveState()
            }
        }
        let endToken = center.addObserver(
            forName: NSMenu.didEndTrackingNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isMenuTrackingActive = false
                self?.syncMousePassthrough(at: NSEvent.mouseLocation)
                self?.syncPointerActiveState()
            }
        }
        menuTrackingObservers = [beginToken, endToken]
    }

    func installKeyboardMonitors() {
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard event.keyCode == Self.escapeKeyCode else { return }
            MainActor.assumeIsolated {
                self?.handleEscapeKey()
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            if event.keyCode == Self.escapeKeyCode {
                MainActor.assumeIsolated {
                    self?.handleEscapeKey()
                }
            }
            return event
        }
    }

    func handleHoverSignal(_ isHovering: Bool) {
        guard !isMenuTrackingActive, !followAnimator.isAnimating else {
            return
        }
        hoverDelayTask?.cancel()
        hoverExitTask?.cancel()

        if isHovering {
            let delayNs = UInt64(AgyMotion.hoverTriggerDelayMs) * 1_000_000
            hoverDelayTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: delayNs)
                guard !Task.isCancelled, let self else { return }
                self.mutateState { $0.onHoverChanged(true) }
            }
        } else {
            let exitNs = UInt64(AgyMotion.hoverExitGraceMs) * 1_000_000
            hoverExitTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: exitNs)
                guard !Task.isCancelled, let self else { return }
                self.mutateState { $0.onHoverChanged(false) }
            }
        }
    }

    func combineWithBridge(anchorRect: CGRect, cardRect: CGRect) -> [CGRect] {
        if let bridge = FloatingPointerPassthroughPolicy.hoverBridgeRect(
            between: anchorRect,
            and: cardRect
        ) {
            return [anchorRect, bridge, cardRect]
        }
        return [anchorRect, cardRect]
    }

    func handlePotentialOutsideClick(at screenPoint: CGPoint, eventWindow: NSWindow?) {
        // 收起水滴态与常驻固定态不响应外部点击收起，直接早退避免空白区点击空跑状态机事务
        guard stateMachine.phase == .expandedTransient,
              shouldIgnoreOutsideClickAt?(screenPoint) != true else {
            return
        }
        let pointInPanel = CGPoint(x: screenPoint.x - panel.frame.minX, y: screenPoint.y - panel.frame.minY)
        let insideOtherOwnWindow = (eventWindow != nil && eventWindow !== panel && eventWindow?.canBecomeKey == true)
            || (NSApp?.windows.contains {
                $0 !== panel && $0.isVisible && $0.canBecomeKey && $0.frame.contains(screenPoint)
            } == true)
        let nowNs = DispatchTime.now().uptimeNanoseconds
        let elapsedSinceDismiss = lastControlCenterDismissNs.map { nowNs >= $0 ? nowNs - $0 : 0 }

        let context = OutsideClickContext(
            isPanelVisible: panel.isVisible,
            isResizingHud: isResizingHud,
            isInsideOtherOwnWindow: insideOtherOwnWindow,
            isControlCenterVisible: isControlCenterPopoverVisible,
            elapsedSinceControlCenterDismissNs: elapsedSinceDismiss
        )
        guard FloatingPointerPassthroughPolicy.shouldTriggerOutsideClick(
            context: context,
            pointInPanel: pointInPanel,
            interactiveRects: containerView.interactiveRects
        ) else {
            return
        }
        mutateState { $0.onOutsideClick() }
    }

    func handleEscapeKey() {
        guard panel.isVisible, stateMachine.isExpanded else {
            return
        }
        mutateState { $0.onEscapePressed() }
    }
}
