import AgyPulseCore
import AppKit
import QuartzCore

/// CornerPetPanelController 的窗口跟随、停表门控与 Z-Order 同步扩展
extension CornerPetPanelController {
    var shouldShowPetPanel: Bool {
        preferences.isEnabled && !isManuallyHidden && lastTrackedState.shouldShowOverlay && lastTrackedState.hostFrameCocoa != nil
    }

    func syncStageRenderingSuspension() {
        let shouldSuspend = !panel.isVisible
            || isHostWindowTransitioning
            || isCompletelyOccluded
            || isFullyOccluded
            || isBottomLeftObstructedByComposer
            || isScreenAsleep
        stageView.setRenderingSuspended(shouldSuspend)
        if !shouldSuspend { stageView.syncDisplayLinkState() }
    }

    func solvePetLayout(for hostFrame: CGRect, spec: CornerPetRigSpec) -> CornerPetSolvedLayout {
        let center = CGPoint(x: hostFrame.midX, y: hostFrame.midY)
        let visibleScreen = NSScreen.screens.first(where: { $0.frame.contains(center) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame
        return CornerPetGeometryPlanner.solveLayout(
            hostFrameCocoa: hostFrame,
            spec: spec,
            scale: preferences.effectiveScale,
            dockOptions: CornerPetDockLayoutOptions(preferences: preferences),
            visibleScreenFrame: visibleScreen,
            previousResolvedEdge: currentLayout?.resolvedEdge
        )
    }

    func hideAndResetPanel() {
        engine.interruptCompletedPatrol()
        followAnimator.stop()
        followDebounceTask?.cancel()
        followDebounceTask = nil
        debouncedTransitionHostFrame = nil
        mouseUpRecheckTask?.cancel()
        mouseUpRecheckTask = nil
        fallbackComposerRecheckTask?.cancel()
        fallbackComposerRecheckTask = nil
        isBottomLeftObstructedByComposer = false
        clearDragSnapshot()
        cancelEdgeTransitionAndResetVisual()
        isHostWindowTransitioning = false
        hostTransitionGeneration &+= 1
        hasDeferredHostFrame = false
        displayedHostFrame = nil
        trackedHostWindowID = nil
        elevationMode = .attachedNormal
        if panel.level != .normal { panel.level = .normal }
        if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
        if panel.isVisible { panel.orderOut(nil) }
        syncStageRenderingSuspension()
    }

    func animateToLayout(_ layout: CornerPetSolvedLayout, hostFrame: CGRect) {
        followDebounceTask?.cancel()
        followDebounceTask = nil
        debouncedTransitionHostFrame = nil
        hasDeferredHostFrame = false

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            snapToLayout(layout, hostFrame: hostFrame)
            return
        }

        if isHostWindowTransitioning {
            if panel.isVisible { panel.orderOut(nil) }
            resetPanelAlphaWithoutAnimation(1.0)
            cancelEdgeTransitionAndResetVisual()
        }

        let currentEdge = currentLayout?.resolvedEdge ?? stageView.resolvedDockEdge
        let edgeChanged = currentEdge != layout.resolvedEdge
        if edgeChanged || edgeTransitionStateMachine.isActive {
            if !panel.isVisible && !isHostWindowTransitioning && !edgeTransitionStateMachine.isActive {
                snapToLayout(layout, hostFrame: hostFrame)
                return
            }
            beginOrUpdateEdgeTransition(to: layout, hostFrame: hostFrame)
            return
        }

        // 经历宿主移动/缩放淡出或冷启动隐身时，零位移落位新坐标后原地柔和淡入（绝不飞窗掉帧）
        if isHostWindowTransitioning || !panel.isVisible {
            revealInPlaceAfterHostTransition(layout: layout, hostFrame: hostFrame)
            return
        }

        displayedHostFrame = hostFrame
        let prevOrigin = panel.frame.origin
        currentLayout = layout
        stageView.setResolvedDockEdge(layout.resolvedEdge)
        stageView.setLayoutLedgeLineY(layout.usesDedicatedSidePeek ? nil : layout.ledgeLineLocalY)
        panel.applyManagedFrame(CGRect(origin: prevOrigin, size: layout.stageSize), display: true)
        stageView.frame = CGRect(origin: .zero, size: layout.stageSize)
        panel.alphaValue = 1.0
        panel.orderForCompanionMode(elevationMode, hostWindowID: trackedHostWindowID)
        followAnimator.animate(from: prevOrigin, to: layout.panelOriginCocoa)
        syncStageRenderingSuspension()
    }

    func snapToLayout(_ layout: CornerPetSolvedLayout, hostFrame: CGRect) {
        followDebounceTask?.cancel()
        followDebounceTask = nil
        debouncedTransitionHostFrame = nil
        cancelEdgeTransitionAndResetVisual()
        isHostWindowTransitioning = false
        hostTransitionGeneration &+= 1
        hasDeferredHostFrame = false
        displayedHostFrame = hostFrame
        currentLayout = layout
        stageView.setResolvedDockEdge(layout.resolvedEdge)
        stageView.setLayoutLedgeLineY(layout.usesDedicatedSidePeek ? nil : layout.ledgeLineLocalY)
        followAnimator.snap(to: layout.panelOriginCocoa)
        if panel.frame != layout.petFrameCocoa {
            panel.applyManagedFrame(layout.petFrameCocoa, display: true)
            stageView.frame = CGRect(origin: .zero, size: layout.stageSize)
        }
        panel.alphaValue = 1.0
        panel.orderForCompanionMode(elevationMode, hostWindowID: trackedHostWindowID)
        syncMousePassthrough(at: NSEvent.mouseLocation)
        syncStageRenderingSuspension()
    }

    func cancelEdgeTransitionAndResetVisual() {
        edgeTransitionStateMachine.reset()
        edgeTransitionTargetLayout = nil
        edgeTransitionTargetHostFrame = nil
        stageView.applyEdgeTransitionVisualState(retractProgress: 0.0, opacity: 1.0, isActive: false)
    }

    func beginOrUpdateEdgeTransition(to layout: CornerPetSolvedLayout, hostFrame: CGRect) {
        let wasHidden = !panel.isVisible || isHostWindowTransitioning
        if isHostWindowTransitioning {
            hostTransitionGeneration &+= 1
            isHostWindowTransitioning = false
        }
        engine.interruptCompletedPatrol()
        followAnimator.stop()
        if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }

        edgeTransitionTargetLayout = layout
        edgeTransitionTargetHostFrame = hostFrame
        let currentEdge = currentLayout?.resolvedEdge ?? stageView.resolvedDockEdge
        let result = edgeTransitionStateMachine.beginTransition(
            from: currentEdge,
            to: layout.resolvedEdge,
            isCurrentlyHidden: wasHidden,
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        )
        if result.shouldCommitTargetLayout {
            commitEdgeTransitionTargetLayout(retractProgress: result.retractProgress, opacity: result.opacity)
        } else {
            stageView.applyEdgeTransitionVisualState(
                retractProgress: result.retractProgress,
                opacity: result.opacity,
                isActive: edgeTransitionStateMachine.isActive
            )
        }
        if result.isCompleted {
            edgeTransitionTargetLayout = nil
            edgeTransitionTargetHostFrame = nil
            syncMousePassthrough(at: NSEvent.mouseLocation)
        }
        syncStageRenderingSuspension()
    }

    func commitEdgeTransitionTargetLayout(retractProgress: Double, opacity: Double) {
        guard let targetLayout = edgeTransitionTargetLayout else { return }
        let targetHost = edgeTransitionTargetHostFrame ?? latestHostFrame
        displayedHostFrame = targetHost
        currentLayout = targetLayout
        followAnimator.snap(to: targetLayout.panelOriginCocoa)

        if !panel.isVisible || (retractProgress >= 0.99 && opacity <= 0.01) {
            if panel.isVisible { panel.orderOut(nil) }
            resetPanelAlphaWithoutAnimation(1.0)
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stageView.applyEdgeTransitionVisualState(
            retractProgress: retractProgress,
            opacity: opacity,
            isActive: edgeTransitionStateMachine.isActive
        )
        stageView.setResolvedDockEdge(targetLayout.resolvedEdge)
        stageView.setLayoutLedgeLineY(targetLayout.usesDedicatedSidePeek ? nil : targetLayout.ledgeLineLocalY)
        panel.applyManagedFrame(targetLayout.petFrameCocoa, display: true)
        stageView.frame = CGRect(origin: .zero, size: targetLayout.stageSize)
        stageView.applyRenderSnapshot(stageView.lastSnapshot)
        CATransaction.commit()
        CATransaction.flush()

        panel.orderForCompanionMode(elevationMode, hostWindowID: trackedHostWindowID)
    }

    func bindAnimatorCallbacks() {
        followAnimator.onFrameOrigin = { [weak self] origin in
            self?.panel.applyManagedOrigin(origin)
        }
        followAnimator.onSettled = { [weak self] _ in
            guard let self else { return }
            self.syncMousePassthrough(at: NSEvent.mouseLocation)
            self.syncStageRenderingSuspension()
        }
    }

    func resolvePetOcclusion(petFrameCocoa: CGRect, tracked: TrackedWindowState) -> Bool {
        if let custom = isRectOccludedProvider?(petFrameCocoa) {
            return custom
        }
        return tracked.isOccludedByFrontWindow
    }

    /// 响应全局偏好变动时优先处理左下角输入框碰撞避让，防止直接闪现到输入框上
    func applyUpdatedPreferences(_ next: CornerPetPreferences, petChanged: Bool, sizeChanged: Bool, dockChanged: Bool) {
        if petChanged {
            stageView.updateVisual(assetLoader.loadVisual(for: next.selectedPet))
        }
        guard next.isEnabled else {
            hideAndResetPanel()
            return
        }
        guard petChanged || sizeChanged || dockChanged, let hostFrame = latestHostFrame, shouldShowPetPanel else {
            applyTrackedWindowState(lastTrackedState)
            return
        }
        let visual = assetLoader.loadVisual(for: next.selectedPet)
        let layout = solvePetLayout(for: hostFrame, spec: visual.spec)
        let obstructed = resolveBottomLeftComposerObstruction(
            layout: layout,
            hostFrame: hostFrame,
            tracked: lastTrackedState
        )
        isBottomLeftObstructedByComposer = obstructed
        if obstructed {
            suspendPanelForObstruction(hostWindowID: lastTrackedState.hostWindowID, layout: layout)
            return
        }
        if dockChanged && !petChanged && !sizeChanged {
            animateToLayout(layout, hostFrame: hostFrame)
        } else {
            snapToLayout(layout, hostFrame: hostFrame)
        }
    }

    func resolvePetFullOcclusion(petFrameCocoa: CGRect, occludedByThreshold: Bool) -> Bool {
        guard occludedByThreshold else { return false }
        return isFullyOccludedProvider?(petFrameCocoa) ?? false
    }

    func syncPanelPresentationMode(hostWindowID: Int?, elevationMode nextMode: CompanionWindowElevationMode) {
        let targetLevel = FloatingCompanionPanel.windowLevel(for: nextMode)
        let modeChanged = panel.level != targetLevel || elevationMode != nextMode
        let hostChanged = trackedHostWindowID != hostWindowID
        elevationMode = nextMode
        trackedHostWindowID = hostWindowID
        if panel.level != targetLevel {
            panel.level = targetLevel
        }
        if panel.isVisible && !isHostWindowTransitioning && (modeChanged || (nextMode == .attachedNormal && hostChanged)) {
            panel.orderForCompanionMode(elevationMode, hostWindowID: trackedHostWindowID)
        }
    }

    func installWorkspaceSleepObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        let sleepToken = wsCenter.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isScreenAsleep = true
                self?.syncStageRenderingSuspension()
            }
        }
        let wakeToken = wsCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isScreenAsleep = false
                self?.syncStageRenderingSuspension()
            }
        }
        observers.append(contentsOf: [sleepToken, wakeToken])
    }
}
