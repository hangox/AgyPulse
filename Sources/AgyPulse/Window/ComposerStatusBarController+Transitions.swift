import AgyPulseCore
import AppKit
import Foundation
import QuartzCore

/// ComposerStatusBarController 宿主迁移过渡、弹窗遮挡淡出及即时落位动画扩展
extension ComposerStatusBarController {
    /// 状态条本体在全局 Cocoa 屏幕坐标系下的当前可见矩形（剔除阴影出血边）
    public var currentBarScreenFrameCocoa: CGRect? {
        guard panel.isVisible, !isHostWindowTransitioning, !isHiddenByPopup,
              !isRelocatingForComposerJump, let layout = currentLayout else {
            return nil
        }
        let referenceOrigin = (revealAnimator.isAnimating ? revealTargetFrame?.origin : nil) ?? panel.frame.origin
        return layout.barRectInPanel.offsetBy(dx: referenceOrigin.x, dy: referenceOrigin.y)
    }

    func bindRevealAnimator() {
        revealAnimator.onFrameOrigin = { [weak self] origin in
            self?.panel.applyManagedOrigin(origin)
        }
        revealAnimator.onSettled = { [weak self] _ in
            guard let self else { return }
            self.revealTargetFrame = nil
            guard !self.isHostWindowTransitioning, !self.isHiddenByPopup, !self.isFadingOutForTransition,
                  !self.isRelocatingForComposerJump, self.panel.isVisible else {
                return
            }
            if let layout = self.currentLayout, self.panel.frame != layout.panelEnvelopeFrame {
                self.panel.applyManagedFrame(layout.panelEnvelopeFrame, display: true)
            }
            self.syncDropReceiver()
            self.syncMousePassthrough(at: NSEvent.mouseLocation)
        }
    }

    func stopRevealAnimator() {
        resetRelocationFade()
        revealAnimator.stop()
        revealTargetFrame = nil
        isAnimatingRevealFadeIn = false
    }

    func resetTransitionForNewHost(hostFrameCocoa: CGRect) {
        drawerCollapse.cancel()
        stopRevealAnimator()
        cancelRelocationTransition()
        boostHotTracking(duration: Self.hotWindowDurationSec)
        hostSettleTask?.cancel()
        hostSettleTask = nil
        popupRecheckTask?.cancel()
        popupRecheckTask = nil
        isHostWindowTransitioning = false
        isHiddenByPopup = false
        unavailableRecoveryUntilUptime = 0
        lastLayoutRecoveryArmUptime = 0
        pendingRevealWithFade = false
        isFadingOutForTransition = false
        floatingControlClearDebounceTask?.cancel()
        floatingControlClearDebounceTask = nil
        resetHoverAvoidanceState()
        activeFloatingControlFrameCocoa = nil
        pendingPopupIntent = .routine
        pendingForcePopupCheck = true
        pendingForceFloatingControlCheck = true
        updateReportedSplitGap(nil)
        stableHostFrameCocoa = hostFrameCocoa
        lastComposerFrameCocoa = nil
    }

    func hidePanelKeepingState() {
        drawerCollapse.cancel()
        if surface.popup == nil && surface.isFusedPopupActive { surface.resetFusedPopupState() }
        resetPathDropState()
        stopRevealAnimator()
        cancelRelocationTransition()
        fadeTransitionGeneration &+= 1
        isFadingOutForTransition = false
        if panel.isVisible { panel.orderOut(nil) }
        if panel.alphaValue != 1 { panel.alphaValue = 1 }
        if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
        containerView.interactiveRects = []
        containerView.anchorHitRect = .zero
        updateReportedSplitGap(nil)
    }

    /// 将状态条层级复位回同层 `.normal`，避免隐藏或退避期间残留 `normal + 1`
    func resetPresentationToAttachedNormal() {
        elevationMode = .attachedNormal
        if panel.level != .normal { panel.level = .normal }
    }

    /// 外部窗口在前层遮挡状态条时立即压回正常层级并隐去（保留轮询以便让开后恢复）
    func hideForExternalWindowOcclusion() {
        dismissDrawerIfExpanded(reason: .externalWindowOccluded)
        cancelRelocationTransition()
        isHiddenByPopup = false
        pendingRevealWithFade = false
        resetPresentationToAttachedNormal()
        hidePanelKeepingState()
    }

    /// 根据状态条自身遮挡态独立计算目标窗口层级，避免水滴未遮挡时误把已被外部遮挡的状态条提前抬升
    func resolveTargetElevationMode(
        for tracked: TrackedWindowState,
        ignoreCachedLayout: Bool
    ) -> CompanionWindowElevationMode {
        guard tracked.isAntigravityActive || tracked.isPointerHoveringExposedHost else {
            return .attachedNormal
        }
        guard !ignoreCachedLayout, let layout = currentLayout else {
            return .attachedNormal
        }
        if isLayoutOccludedByExternalWindow(layout) {
            hideForExternalWindowOcclusion()
            return .attachedNormal
        }
        return .elevatedAboveActiveHost
    }

    /// 激活快路径前置提层：仅在状态条确认未处于过渡/弹窗隐藏且未被外部窗口遮挡时同步切换层级
    public func applyPreemptiveElevation(hostWindowID: Int, mode: CompanionWindowElevationMode) {
        guard isEnabled,
              !isManuallyHidden,
              !isHostWindowTransitioning,
              !isHiddenByPopup,
              !isRelocatingForComposerJump,
              panel.isVisible,
              trackedHostWindowID == hostWindowID,
              let layout = currentLayout else {
            return
        }
        guard mode == .attachedNormal || !isLayoutOccludedByExternalWindow(layout) else {
            hideForExternalWindowOcclusion()
            return
        }
        syncPanelPresentationMode(hostWindowID: hostWindowID, elevationMode: mode)
    }

    /// 检测目标布局在当前屏幕窗口 Z-Order 中是否已被宿主前方的外部窗口遮挡（后台悬停预抬升期采用严格防擦边阈值）
    func isLayoutOccludedByExternalWindow(_ layout: ComposerStatusBarLayout) -> Bool {
        let barScreenRectCocoa = layout.barRectInPanel.offsetBy(
            dx: layout.panelEnvelopeFrame.minX,
            dy: layout.panelEnvelopeFrame.minY
        )
        let isBackgroundHoverPreElevation = !lastTrackedState.isAntigravityActive
            && lastTrackedState.isPointerHoveringExposedHost
        let minRatio = isBackgroundHoverPreElevation ? 0.01 : 0.15
        let safetyPadding: CGFloat = isBackgroundHoverPreElevation ? 4.0 : 0.0
        return isRectOccludedBeforeHostProvider?(barScreenRectCocoa, minRatio, safetyPadding) == true
    }

    func beginHostWindowTransition(isMousePressed: Bool) {
        pipeline.invalidate()
        dismissDrawerIfExpanded(reason: .hostMovedOrResized)
        cancelRelocationTransition()
        isHostWindowTransitioning = true
        isHiddenByPopup = false
        pendingRevealWithFade = true
        fadeOutPanel(reason: .hostTransition)

        if isMousePressed {
            hostSettleTask?.cancel()
            hostSettleTask = nil
        } else {
            scheduleHostSettleReveal(delayNs: Self.hostSettleDelayNonMouseNs)
        }
    }

    func fadeOutForPopupAvoidance() {
        dismissDrawerIfExpanded(reason: .hostPopupObscured)
        cancelRelocationTransition()
        isHiddenByPopup = true
        fadeOutPanel(reason: .popupAvoidance)
    }

    func fadeOutPanel(reason: ComposerStatusBarDismissReason) {
        drawerCollapse.cancel()
        resetPathDropState()
        if !panel.ignoresMouseEvents {
            panel.ignoresMouseEvents = true
        }
        containerView.interactiveRects = []
        containerView.anchorHitRect = .zero

        guard panel.isVisible else {
            stopRevealAnimator()
            return
        }
        // 已有离场动画在运行时绝不中断，避免高频轮询/AX 通知把向下沉降弹簧提前停掉
        guard !isFadingOutForTransition else { return }

        stopRevealAnimator()
        isFadingOutForTransition = true
        fadeTransitionGeneration &+= 1
        let generation = fadeTransitionGeneration
        let dismissPlan = ComposerStatusBarRevealPlanner.planDismiss(
            currentOrigin: panel.frame.origin,
            reason: reason,
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        )
        if dismissPlan.shouldSlide {
            revealAnimator.animate(from: dismissPlan.startOrigin, to: dismissPlan.targetOrigin)
        }

        animateCompanionFade(
            showing: false, duration: dismissPlan.fadeDuration, relocation: reason == .composerRelocation
        ) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.fadeTransitionGeneration == generation else { return }
                if self.isHostWindowTransitioning || self.isHiddenByPopup {
                    self.cancelRelocationTransition()
                    self.stopRevealAnimator()
                    self.isFadingOutForTransition = false
                    self.panel.orderOut(nil)
                    self.panel.alphaValue = 1.0
                } else if self.isRelocatingForComposerJump {
                    self.stopRevealAnimator()
                    self.isFadingOutForTransition = false
                    self.completeRelocationAndReveal()
                } else {
                    // 宿主已结束移动但新布局尚未返回，不能遗留全透明窗口。
                    self.hidePanelKeepingState()
                }
            }
        }
    }

    func scheduleHostSettleReveal(delayNs: UInt64) {
        hostSettleTask?.cancel()
        hostSettleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled, let self else { return }
            self.attemptHostSettledReveal()
        }
    }

    func checkLiveHostFrameDuringTransition() {
        guard isHostWindowTransitioning,
              let hostWindowID = lastTrackedState.hostWindowID,
              let liveHostFrame = readLiveHostFrameCocoa(windowID: hostWindowID),
              let stable = stableHostFrameCocoa else {
            return
        }
        if hasSignificantChange(stable, liveHostFrame) {
            stableHostFrameCocoa = liveHostFrame
            scheduleHostSettleReveal(delayNs: Self.hostSettleDelayNonMouseNs)
        } else if hostSettleTask == nil, !Self.isLeftMouseButtonCurrentlyPressed {
            scheduleHostSettleReveal(delayNs: Self.hostSettleDelayNonMouseNs)
        }
    }

    func attemptHostSettledReveal() {
        hostSettleTask = nil
        guard isEnabled,
              !isManuallyHidden,
              lastTrackedState.shouldShowOverlay,
              lastTrackedState.isAccessibilityTrusted,
              let hostWindowID = lastTrackedState.hostWindowID else {
            tearDownActiveTrackingAndHide()
            return
        }
        guard !Self.isLeftMouseButtonCurrentlyPressed else { return }

        let liveHostFrame = readLiveHostFrameCocoa(windowID: hostWindowID, bypassCache: true) ?? lastTrackedState.hostFrameCocoa
        if let liveHostFrame,
           let stable = stableHostFrameCocoa,
           hasSignificantChange(stable, liveHostFrame) {
            stableHostFrameCocoa = liveHostFrame
            scheduleHostSettleReveal(delayNs: Self.hostSettleDelayNonMouseNs)
            return
        }

        isHostWindowTransitioning = false
        isFadingOutForTransition = false
        pendingForcePopupCheck = true
        pendingForceFloatingControlCheck = true
        refreshComposerPlacement(
            forceRebind: false,
            hostFrameOverride: liveHostFrame,
            forceFadeReveal: true
        )
        if !lastTrackedState.isAntigravityActive {
            scheduleUnfocusedPostResizeRecheck(delayNs: 240_000_000)
        }
        ensurePollTimerRunning()
    }

    func applyImmediatePlacement(
        to layout: ComposerStatusBarLayout,
        isPopupRestore: Bool = false
    ) {
        let revealing = isAnimatingRevealFadeIn || revealAnimator.isAnimating
        if revealing, !isFadingOutForTransition, !isPopupRestore, panel.isVisible,
           currentLayout == layout, revealTargetFrame == layout.panelEnvelopeFrame { return }
        let wasVisible = panel.isVisible
        let isRecoveringOpacity = isFadingOutForTransition || (!isAnimatingRevealFadeIn && panel.alphaValue < 0.99)
        if wasVisible, !isRecoveringOpacity, !isPopupRestore, !isAnimatingRevealFadeIn, !revealAnimator.isAnimating,
           currentLayout == layout, panel.frame == layout.panelEnvelopeFrame, !containerView.anchorHitRect.isEmpty {
            syncDropReceiver()
            return
        }
        syncLayoutHitSurface(layout)

        let plan = ComposerStatusBarRevealPlanner.planReveal(
            targetOrigin: layout.panelEnvelopeFrame.origin,
            wasVisible: wasVisible,
            isRecoveringOpacity: isRecoveringOpacity,
            isPopupRestore: isPopupRestore,
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        )

        if plan.shouldAnimate {
            startBottomUpRevealAnimation(plan: plan, layout: layout)
        } else {
            applySteadyOrReducedMotionPlacement(to: layout, wasVisible: wasVisible)
        }

        syncDropReceiver()
        syncMousePassthrough(at: NSEvent.mouseLocation)
    }

    /// 旧位置已经淡出，直接原窗换宽，避免先退场再上屏导致可见性回调重建动画与宿主探测。
    func prepareRevealFrame(origin: CGPoint, size: CGSize) {
        let wasVisible = panel.isVisible
        if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
        if panel.alphaValue != 0 { panel.alphaValue = 0 }
        panel.applyManagedFrame(CGRect(origin: origin, size: size), display: false)
        if !wasVisible { orderPanelForCurrentMode() }
    }

    private func startBottomUpRevealAnimation(
        plan: ComposerStatusBarRevealPlan,
        layout: ComposerStatusBarLayout
    ) {
        stopRevealAnimator()
        fadeTransitionGeneration &+= 1
        let generation = fadeTransitionGeneration
        isFadingOutForTransition = false
        isAnimatingRevealFadeIn = true
        revealTargetFrame = layout.panelEnvelopeFrame

        prepareRevealFrame(origin: plan.startOrigin, size: layout.panelEnvelopeFrame.size)

        revealAnimator.animate(from: plan.startOrigin, to: plan.targetOrigin)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = plan.fadeDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1.0
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.fadeTransitionGeneration == generation else { return }
                self.isAnimatingRevealFadeIn = false
                self.syncDropReceiver()
                self.syncMousePassthrough(at: NSEvent.mouseLocation)
            }
        }
    }

    private func applySteadyOrReducedMotionPlacement(
        to layout: ComposerStatusBarLayout,
        wasVisible: Bool
    ) {
        if revealAnimator.isAnimating {
            let sizeChanged = revealTargetFrame.map {
                abs($0.width - layout.panelEnvelopeFrame.width) > 0.5
                    || abs($0.height - layout.panelEnvelopeFrame.height) > 0.5
            } ?? true
            if sizeChanged {
                stopRevealAnimator()
                if panel.frame != layout.panelEnvelopeFrame {
                    panel.applyManagedFrame(layout.panelEnvelopeFrame, display: true)
                }
            } else if let target = revealTargetFrame,
                      hypot(target.minX - layout.panelEnvelopeFrame.minX,
                            target.minY - layout.panelEnvelopeFrame.minY) > 0.5 {
                revealTargetFrame = layout.panelEnvelopeFrame
                revealAnimator.animate(from: panel.frame.origin, to: layout.panelEnvelopeFrame.origin)
            }
            return
        }

        if (!wasVisible || hasSignificantLayoutChange(for: layout)) && panel.frame != layout.panelEnvelopeFrame {
            panel.applyManagedFrame(layout.panelEnvelopeFrame, display: true)
        }
        if !wasVisible {
            fadeTransitionGeneration &+= 1
            isFadingOutForTransition = false
            isAnimatingRevealFadeIn = false
            panel.alphaValue = 1.0
            orderPanelForCurrentMode()
        } else if !isAnimatingRevealFadeIn && (panel.alphaValue < 0.99 || isFadingOutForTransition) {
            fadeTransitionGeneration &+= 1
            isFadingOutForTransition = false
            panel.alphaValue = 1.0
        }
    }
}
