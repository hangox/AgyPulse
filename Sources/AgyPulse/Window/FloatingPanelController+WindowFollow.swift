import AgyPulseCore
import AppKit
import QuartzCore

/// FloatingPanelController 延迟窗口跟随、左键松手触发与 120Hz 物理弹簧收尾扩展
extension FloatingPanelController {
    static var isLeftMouseButtonCurrentlyPressed: Bool {
        (NSEvent.pressedMouseButtons & 1) != 0
    }

    func bindFollowAnimator() {
        followAnimator.onFrameOrigin = { [weak self] origin in
            self?.panel.applyManagedOrigin(origin)
        }
        followAnimator.onSettled = { [weak self] _ in
            guard let self else { return }
            if !self.hasDeferredHostFrame, let targetHost = self.latestHostFrame {
                let (solved, _) = self.solveDockLayout(for: targetHost)
                self.currentLayout = solved
                if self.customInteractiveRects == nil {
                    self.containerView.anchorHitRect = solved.anchorFrameInPanel
                    self.containerView.interactiveRects = self.computeInteractiveHitRects(for: solved)
                }
                if self.panel.frame != solved.panelEnvelopeFrame {
                    self.panel.applyManagedFrame(solved.panelEnvelopeFrame, display: true)
                }
            }
            self.syncMousePassthrough(at: NSEvent.mouseLocation)
            self.onFollowAnimationSettled?()
        }
    }

    func applyWindowFollowUpdate(hostFrame: CGRect, forceCommitDeferred: Bool) {
        if panel.isVisible, !isHostWindowTransitioning, !hasDeferredHostFrame, !followAnimator.isAnimating,
           let displayed = displayedHostFrame, currentLayout?.expandDirection == anchorPosition.preferredExpandDirection,
           abs(displayed.minX - hostFrame.minX) <= 0.5, abs(displayed.minY - hostFrame.minY) <= 0.5,
           abs(displayed.width - hostFrame.width) <= 0.5, abs(displayed.height - hostFrame.height) <= 0.5 {
            return
        }
        let decision = WindowFollowPolicy.decide(
            isPanelVisible: panel.isVisible,
            isDraggingAnchor: isPointerPressedOnAnchor || stateMachine.isDragging || isResizingHud,
            isLeftMouseButtonPressed: Self.isLeftMouseButtonCurrentlyPressed,
            forceCommitDeferred: forceCommitDeferred,
            isHostWindowTransitioning: isHostWindowTransitioning
        )

        switch decision {
        case .snapImmediately:
            commitImmediateSnap(in: hostFrame)
        case .deferUntilMouseRelease:
            deferFollowUntilMouseRelease(in: hostFrame)
        case .animateSpringImmediately:
            commitSpringAnimation(in: hostFrame)
        case .animateSpringDebounced:
            scheduleDebouncedSpringAnimation(in: hostFrame)
        }
    }

    func handleGlobalLeftMouseUp() {
        guard panel.isVisible || isHostWindowTransitioning,
              !isPointerPressedOnAnchor,
              !stateMachine.isDragging,
              !isResizingHud else {
            return
        }
        mouseUpRecheckTask?.cancel()
        mouseUpRecheckTask = nil

        DispatchQueue.main.async { [weak self] in
            guard let self,
                  self.panel.isVisible || self.isHostWindowTransitioning,
                  !self.isPointerPressedOnAnchor,
                  !self.stateMachine.isDragging,
                  !self.isResizingHud else {
                return
            }
            self.commitNextTrackedWindowUpdateImmediately = true
            self.onHostWindowRefreshRequested?()
            // 若底层几何未发生新变化（状态相等被去重），在此补发已暂存的延迟位移弹簧动画或恢复淡出中的浮窗
            if self.commitNextTrackedWindowUpdateImmediately {
                self.commitNextTrackedWindowUpdateImmediately = false
                if self.hasDeferredHostFrame || self.isHostWindowTransitioning,
                   let targetHost = self.latestHostFrame {
                    self.applyWindowFollowUpdate(hostFrame: targetHost, forceCommitDeferred: true)
                }
            }
        }

        schedulePostMouseUpRecheck()
    }

    func resetTrackingStateAndHidePanel(reason: String = "unknown") {
        AgyPulseLog.logPanelHidden(reason: reason, wasVisible: panel.isVisible, hostWindowID: trackedHostWindowID)
        followAnimator.stop()
        clearHostTransitionState(advanceGeneration: true)
        windowFollowDebounceTask?.cancel()
        windowFollowDebounceTask = nil
        mouseUpRecheckTask?.cancel()
        mouseUpRecheckTask = nil
        hasDeferredHostFrame = false
        commitNextTrackedWindowUpdateImmediately = false
        displayedHostFrame = nil
        resetPresentationToAttachedNormal()
        if panel.isVisible { panel.orderOut(nil) }
        panel.alphaValue = 1.0
        if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
        dragStartAnchorOrigin = nil
        lastDragScreenDelta = .zero
        isPointerPressedOnAnchor = false
        isPointerInsideInteractiveZone = false
        pointerOcclusionCache.reset(); isResizingHud = false
        syncPointerActiveState()
    }

    func clearHostTransitionState(advanceGeneration: Bool) {
        if advanceGeneration {
            hostTransitionGeneration &+= 1
        }
        isHostWindowTransitioning = false
        isFadingOutForHostTransition = false
        preTransitionEnvelopeOrigin = nil
        preTransitionAnchorCenter = nil
        preTransitionScreenFrame = nil
    }

    func solveDockLayout(for hostFrame: CGRect) -> (layout: SolvedDockLayout, screen: NSScreen?) {
        let targetScreen = screenContaining(hostFrame: hostFrame)
        let solved = DockAnchorCalculator.solvePanelAndAnchorLayout(
            hostFrame: hostFrame,
            anchorSize: currentAnchorElementSize(),
            panelSize: currentEnvelopeSize,
            anchor: anchorPosition,
            visibleScreenFrame: targetScreen?.visibleFrame
        )
        return (solved, targetScreen)
    }

    func applySolvedDockLayout(_ solved: SolvedDockLayout) {
        currentLayout = solved
        if let customRects = customInteractiveRects {
            containerView.interactiveRects = customRects
        } else {
            containerView.anchorHitRect = solved.anchorFrameInPanel
            containerView.interactiveRects = computeInteractiveHitRects(for: solved)
        }
    }

    func removeAllEventMonitors() {
        let monitors: [Any?] = [
            globalMouseMoveMonitor,
            localMouseMoveMonitor,
            globalMouseMonitor,
            localMouseMonitor,
            globalMouseUpMonitor,
            localMouseUpMonitor,
            globalKeyMonitor,
            localKeyMonitor,
        ]
        monitors.compactMap { $0 }.forEach { NSEvent.removeMonitor($0) }
        globalMouseMoveMonitor = nil
        localMouseMoveMonitor = nil
        globalMouseMonitor = nil
        localMouseMonitor = nil
        globalMouseUpMonitor = nil
        localMouseUpMonitor = nil
        globalKeyMonitor = nil
        localKeyMonitor = nil

        let center = NotificationCenter.default
        menuTrackingObservers.forEach { center.removeObserver($0) }
        menuTrackingObservers.removeAll()
    }
}

private extension FloatingPanelController {
    func commitImmediateSnap(in hostFrame: CGRect) {
        let wasVisible = panel.isVisible
        windowFollowDebounceTask?.cancel()
        windowFollowDebounceTask = nil
        clearHostTransitionState(advanceGeneration: true)
        hasDeferredHostFrame = false
        displayedHostFrame = hostFrame
        followAnimator.stop()
        recalculateAndPositionPanel(in: hostFrame, animated: false)
        presentPanelAfterImmediateSnap(wasVisible: wasVisible)
        syncMousePassthrough(at: NSEvent.mouseLocation)
    }

    func deferFollowUntilMouseRelease(in hostFrame: CGRect) {
        windowFollowDebounceTask?.cancel()
        windowFollowDebounceTask = nil
        guard isHostWindowTransitioning || hasSignificantEnvelopeDisplacement(for: hostFrame) else {
            return
        }
        hasDeferredHostFrame = true
        beginHostTransitionFadeOutIfNeeded()
        if stateMachine.phase == .expandedTransient {
            mutateState { $0.collapseTransientIfNeeded() }
        }
    }

    func commitSpringAnimation(in hostFrame: CGRect) {
        windowFollowDebounceTask?.cancel()
        windowFollowDebounceTask = nil
        hasDeferredHostFrame = false
        displayedHostFrame = hostFrame
        if isHostWindowTransitioning || !panel.isVisible || exceedsDirectSpringDistance(for: hostFrame) {
            revealAndAnimateAfterHostTransition(in: hostFrame)
        } else {
            recalculateAndPositionPanel(in: hostFrame, animated: true)
        }
    }

    func scheduleDebouncedSpringAnimation(in hostFrame: CGRect) {
        let shouldTransition = isHostWindowTransitioning || hasSignificantEnvelopeDisplacement(for: hostFrame)
        guard shouldTransition else {
            displayedHostFrame = hostFrame
            return
        }
        beginHostTransitionFadeOutIfNeeded()
        if stateMachine.phase == .expandedTransient {
            mutateState { $0.collapseTransientIfNeeded() }
        }
        windowFollowDebounceTask?.cancel()
        let debounceNs = UInt64(AgyMotion.windowFollowSettleDebounceMs) * 1_000_000
        windowFollowDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: debounceNs)
            guard !Task.isCancelled,
                  let self,
                  self.panel.isVisible || self.isHostWindowTransitioning,
                  !Self.isLeftMouseButtonCurrentlyPressed,
                  !self.isPointerPressedOnAnchor,
                  !self.stateMachine.isDragging,
                  !self.isResizingHud,
                  let targetHost = self.latestHostFrame else {
                return
            }
            self.commitSpringAnimation(in: targetHost)
        }
    }

    func schedulePostMouseUpRecheck() {
        let recheckNs = UInt64(AgyMotion.windowFollowSettleDebounceMs) * 1_000_000
        mouseUpRecheckTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: recheckNs)
            guard !Task.isCancelled,
                  let self,
                  self.panel.isVisible || self.isHostWindowTransitioning,
                  !Self.isLeftMouseButtonCurrentlyPressed,
                  !self.isPointerPressedOnAnchor,
                  !self.stateMachine.isDragging,
                  !self.isResizingHud else {
                return
            }
            self.commitNextTrackedWindowUpdateImmediately = true
            self.onHostWindowRefreshRequested?()
            self.commitNextTrackedWindowUpdateImmediately = false
        }
    }

    func beginHostTransitionFadeOutIfNeeded() {
        guard !isHostWindowTransitioning else { return }
        capturePreTransitionSnapshot()
        followAnimator.stop()
        hoverDelayTask?.cancel()
        hoverExitTask?.cancel()

        isHostWindowTransitioning = true
        AgyPulseLog.logPanelTransitionFadeOut(winID: trackedHostWindowID, isVisible: panel.isVisible, displacementFrame: latestHostFrame)
        hostTransitionGeneration &+= 1
        let generation = hostTransitionGeneration

        if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
        isPointerInsideInteractiveZone = false
        syncHoveredResizeZone(pointInPanel: nil, shouldCapture: false)
        syncPointerActiveState()

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            isFadingOutForHostTransition = false
            if panel.isVisible { panel.orderOut(nil) }
            panel.alphaValue = 1.0
            return
        }

        guard panel.isVisible else {
            isFadingOutForHostTransition = false
            return
        }

        isFadingOutForHostTransition = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = AgyMotion.hostTransitionFadeOutSec
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self,
                      self.hostTransitionGeneration == generation,
                      self.isFadingOutForHostTransition else {
                    return
                }
                self.isFadingOutForHostTransition = false
                self.panel.orderOut(nil)
                self.panel.alphaValue = 1.0
            }
        }
    }

    func capturePreTransitionSnapshot() {
        let origin = panel.frame.origin
        preTransitionEnvelopeOrigin = origin
        if let layout = currentLayout {
            preTransitionAnchorCenter = CGPoint(
                x: origin.x + layout.anchorFrameInPanel.midX,
                y: origin.y + layout.anchorFrameInPanel.midY
            )
        } else {
            preTransitionAnchorCenter = CGPoint(x: panel.frame.midX, y: panel.frame.midY)
        }
        let hostRef = displayedHostFrame ?? latestHostFrame ?? panel.frame
        preTransitionScreenFrame = screenContaining(hostFrame: hostRef)?.frame
    }

    func revealAndAnimateAfterHostTransition(in hostFrame: CGRect) {
        AgyPulseLog.logPanelTransitionReveal(winID: trackedHostWindowID, targetHostFrame: hostFrame)
        let (solved, targetScreen) = solveDockLayout(for: hostFrame)
        applySolvedDockLayout(solved)

        let targetOrigin = solved.panelEnvelopeFrame.origin
        let targetAnchorCenter = CGPoint(
            x: targetOrigin.x + solved.anchorFrameInPanel.midX,
            y: targetOrigin.y + solved.anchorFrameInPanel.midY
        )
        let plan = WindowFollowEntryPlanner.planEntry(WindowFollowEntryInput(
            anchorCorner: anchorPosition.corner, previousEnvelopeOrigin: preTransitionEnvelopeOrigin,
            previousAnchorCenter: preTransitionAnchorCenter, previousScreenFrame: preTransitionScreenFrame,
            targetEnvelopeOrigin: targetOrigin, targetAnchorCenter: targetAnchorCenter,
            targetHostFrame: hostFrame, targetScreenFrame: targetScreen?.frame,
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        ))

        clearHostTransitionState(advanceGeneration: true)
        hoverDelayTask?.cancel()
        hoverExitTask?.cancel()
        startHostTransitionEntryAnimation(plan: plan, solved: solved)
    }

    func startHostTransitionEntryAnimation(plan: WindowFollowEntryPlan, solved: SolvedDockLayout) {
        let targetAlpha = resolvedEffectivePanelAlpha()
        if plan.mode == .snapWithoutMotion {
            followAnimator.snap(to: plan.targetEnvelopeOrigin)
            panel.applyManagedFrame(solved.panelEnvelopeFrame, display: true)
            panel.alphaValue = targetAlpha
            orderPanelForCurrentMode()
            syncMousePassthrough(at: NSEvent.mouseLocation)
            return
        }

        let revealGeneration = hostTransitionGeneration
        let startFrame = CGRect(origin: plan.startEnvelopeOrigin, size: currentEnvelopeSize)
        if panel.isVisible { panel.orderOut(nil) }
        panel.alphaValue = 0
        panel.applyManagedFrame(startFrame, display: true)
        if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
        isPointerInsideInteractiveZone = false
        orderPanelForCurrentMode()
        syncPointerActiveState()

        let distance = hypot(plan.targetEnvelopeOrigin.x - plan.startEnvelopeOrigin.x,
                             plan.targetEnvelopeOrigin.y - plan.startEnvelopeOrigin.y)
        if distance > 0.5 {
            followAnimator.animate(from: plan.startEnvelopeOrigin, to: plan.targetEnvelopeOrigin)
        } else {
            followAnimator.snap(to: plan.targetEnvelopeOrigin)
            panel.applyManagedFrame(solved.panelEnvelopeFrame, display: true)
            syncMousePassthrough(at: NSEvent.mouseLocation)
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = AgyMotion.hostTransitionFadeInSec
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = targetAlpha
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.hostTransitionGeneration == revealGeneration else { return }
                if abs(self.panel.alphaValue - targetAlpha) > 0.002, !self.isHostWindowTransitioning {
                    self.applyEffectivePanelOpacity(animated: false)
                }
            }
        }
    }

    func hasSignificantEnvelopeDisplacement(for hostFrame: CGRect) -> Bool {
        let candidate = solveDockLayout(for: hostFrame).layout.panelEnvelopeFrame.origin
        let ref = currentLayout?.panelEnvelopeFrame.origin ?? panel.frame.origin
        return hypot(candidate.x - ref.x, candidate.y - ref.y) > 0.5
    }
}
