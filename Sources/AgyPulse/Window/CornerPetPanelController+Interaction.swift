import AgyPulseCore
import AppKit

/// CornerPetPanelController 的像素级鼠标穿透、巡游平移与键盘/工作区打断扩展
extension CornerPetPanelController {
    /// 2.5D 萌宠主面板与悬浮缩放微胶囊窗口号集合（供遮挡检测豁免自身）
    public var companionWindowNumbers: [Int] {
        var ids: [Int] = []
        if panel.windowNumber > 0 { ids.append(panel.windowNumber) }
        if let previewId = scalePreviewController.activeWindowNumber { ids.append(previewId) }
        return ids
    }

    func bindStageCallbacks() {
        stageView.onStepFrame = { [weak self] dt in
            guard let self else { return .initial }
            return self.stepRigEngine(dt: dt)
        }
        stageView.onPetClicked = { [weak self] _ in
            self?.engine.triggerPetting()
        }
        stageView.onPetDragChanged = { [weak self] screenPoint, deltaY, isFinished in
            self?.handlePetDrag(screenPointCocoa: screenPoint, deltaScreenY: deltaY, isFinished: isFinished)
        }
        stageView.onContextMenuRequested = { [weak self] in
            self?.buildContextMenu() ?? NSMenu()
        }
    }

    func installInteractionMonitors() {
        installMouseMonitors()
        installInterruptMonitors()
        installMenuTrackingObservers()
    }

    func removeInteractionMonitors() {
        let monitors: [Any?] = [
            globalMouseMoveMonitor,
            localMouseMoveMonitor,
            globalMouseUpMonitor,
            localMouseUpMonitor,
            globalMouseDownMonitor,
            localMouseDownMonitor,
            globalKeyDownMonitor,
            localKeyDownMonitor,
        ]
        monitors.compactMap { $0 }.forEach { NSEvent.removeMonitor($0) }
        globalMouseMoveMonitor = nil
        localMouseMoveMonitor = nil
        globalMouseUpMonitor = nil
        localMouseUpMonitor = nil
        globalMouseDownMonitor = nil
        localMouseDownMonitor = nil
        globalKeyDownMonitor = nil
        localKeyDownMonitor = nil
    }

    func syncMousePassthrough(at screenPointCocoa: CGPoint) {
        if stageView.isSideDragging {
            if panel.ignoresMouseEvents { panel.ignoresMouseEvents = false }
            stageView.syncHoverCursor(isHoveringBody: true)
            return
        }
        guard panel.isVisible, !isHostWindowTransitioning, !followAnimator.isAnimating,
              !edgeTransitionStateMachine.isActive else {
            if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
            stageView.syncHoverCursor(isHoveringBody: false)
            return
        }
        if isMenuTrackingActive {
            if panel.ignoresMouseEvents { panel.ignoresMouseEvents = false }
            stageView.syncHoverCursor(isHoveringBody: false)
            return
        }
        let localInStage = stagePoint(fromScreenPoint: screenPointCocoa)
        let hitsAlphaBody = stageView.isHitAtLocalPoint(localInStage)
        let isNearHotzone = preferences.avoidWindowCornerControls
            && stageView.resolvedDockEdge == .topRight
            && (currentLayout?.cornerControlsHotzoneCocoa.contains(screenPointCocoa) ?? false)
        let occluded = hitsAlphaBody && (isPointOccludedProvider?(screenPointCocoa) ?? false)
        let shouldCapture = hitsAlphaBody && !isNearHotzone && !occluded

        if panel.ignoresMouseEvents != !shouldCapture {
            panel.ignoresMouseEvents = !shouldCapture
        }
        stageView.syncHoverCursor(isHoveringBody: shouldCapture)
    }

    func handleGlobalLeftMouseUp() {
        scheduleFallbackBottomLeftRecheckIfNeeded()
        guard shouldShowPetPanel, hasDeferredHostFrame || isHostWindowTransitioning else {
            return
        }
        mouseUpRecheckTask?.cancel()
        mouseUpRecheckTask = nil
        DispatchQueue.main.async { [weak self] in
            self?.commitDeferredHostLayoutIfNeeded()
        }
        schedulePostMouseUpRecheck()
    }

    private func schedulePostMouseUpRecheck() {
        let recheckNs = UInt64(AgyMotion.windowFollowSettleDebounceMs) * 1_000_000
        mouseUpRecheckTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: recheckNs)
            guard !Task.isCancelled, let self, (NSEvent.pressedMouseButtons & 1) == 0 else { return }
            self.commitDeferredHostLayoutIfNeeded()
        }
    }

    private func commitDeferredHostLayoutIfNeeded() {
        guard shouldShowPetPanel, hasDeferredHostFrame || isHostWindowTransitioning else { return }
        commitNextTrackedUpdateImmediately = true
        onHostWindowRefreshRequested?()
        guard commitNextTrackedUpdateImmediately else { return }
        commitNextTrackedUpdateImmediately = false
        guard let targetHost = latestHostFrame else { return }
        let visual = assetLoader.loadVisual(for: preferences.selectedPet)
        let layout = solvePetLayout(for: targetHost, spec: visual.spec)
        applyWindowFollowUpdate(hostFrame: targetHost, layout: layout, forceCommitDeferred: true)
    }

    private func installMouseMonitors() {
        let moveMask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        globalMouseMoveMonitor = NSEvent.addGlobalMonitorForEvents(matching: moveMask) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncMousePassthrough(at: NSEvent.mouseLocation) }
        }
        localMouseMoveMonitor = NSEvent.addLocalMonitorForEvents(matching: moveMask) { [weak self] event in
            MainActor.assumeIsolated { self?.syncMousePassthrough(at: NSEvent.mouseLocation) }
            return event
        }
        globalMouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleGlobalLeftMouseUp() }
        }
        localMouseUpMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated { self?.handleGlobalLeftMouseUp() }
            return event
        }
    }

    private func installInterruptMonitors() {
        globalMouseDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.handlePotentialPatrolInterruptClick(at: NSEvent.mouseLocation) }
        }
        localMouseDownMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.handlePotentialPatrolInterruptClick(at: NSEvent.mouseLocation) }
            return event
        }
        globalKeyDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            let isReturn = event.keyCode == 36 || event.keyCode == 76
            MainActor.assumeIsolated { self?.handleUserKeyboardInterrupt(isReturnKey: isReturn) }
        }
        localKeyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            let isReturn = event.keyCode == 36 || event.keyCode == 76
            MainActor.assumeIsolated { self?.handleUserKeyboardInterrupt(isReturnKey: isReturn) }
            return event
        }
    }

    private func installMenuTrackingObservers() {
        let center = NotificationCenter.default
        let beginToken = center.addObserver(
            forName: NSMenu.didBeginTrackingNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.isMenuTrackingActive = true }
        }
        let endToken = center.addObserver(
            forName: NSMenu.didEndTrackingNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isMenuTrackingActive = false
                self?.syncMousePassthrough(at: NSEvent.mouseLocation)
            }
        }
        observers.append(contentsOf: [beginToken, endToken])
    }

    private func handleUserKeyboardInterrupt(isReturnKey: Bool) {
        scheduleFallbackBottomLeftRecheckIfNeeded()
        guard isTypingInteractive else { return }
        engine.recordTypingKeystroke(isReturnKey: isReturnKey)
        if engine.isCompletedPatrolActive {
            engine.interruptCompletedPatrol()
        }
    }

    private func handlePotentialPatrolInterruptClick(at screenPointCocoa: CGPoint) {
        let localInStage = stagePoint(fromScreenPoint: screenPointCocoa)
        let hitsPet = stageView.isHitAtLocalPoint(localInStage)
        if !hitsPet {
            engine.resetIdleTimer()
            if engine.isCompletedPatrolActive,
               let hostFrame = latestHostFrame,
               hostFrame.contains(screenPointCocoa) {
                engine.interruptCompletedPatrol()
            }
        }
    }

    private func resolvePointerRecentlyMoved(at screenPoint: CGPoint) -> Bool {
        let now = CACurrentMediaTime()
        if let prevPoint = lastPointerScreenLocation {
            if abs(screenPoint.x - prevPoint.x) + abs(screenPoint.y - prevPoint.y) >= 3.0 {
                lastPointerScreenLocation = screenPoint
                lastPointerMoveTimestamp = now
            }
        } else {
            lastPointerScreenLocation = screenPoint
        }
        return (now - lastPointerMoveTimestamp) < 0.65
    }

    private func stepRigEngine(dt: TimeInterval) -> CornerPetRenderSnapshot {
        stepEdgeTransitionIfNeeded(dt: dt)

        let screenPoint = NSEvent.mouseLocation
        let isPointerRecentlyMoved = resolvePointerRecentlyMoved(at: screenPoint)
        let ptrNormalized = CornerPetGeometryPlanner.normalizedPointInSprite(
            screenPointCocoa: screenPoint,
            petFrameCocoa: panel.frame,
            resolvedEdge: stageView.resolvedDockEdge,
            spriteFrameInStage: stageView.currentRenderSpriteFrame,
            unrotatedStageSize: stageView.unrotatedStageBoundsSize,
            usesDedicatedSidePeek: stageView.isUsingDedicatedSidePeek
        )
        let staticPtrNormalized = resolveStaticAvoidancePointer(at: screenPoint)
        let insideAlphaBody = stageView.isHitAtLocalPoint(stagePoint(fromScreenPoint: screenPoint))
        let allowEyeTracking = isFocusedHost && preferences.eyeTrackingEnabled
        let nearCornerControls = isFocusedHost
            && allowShyAvoidanceOnCurrentEdge
            && stageView.resolvedDockEdge == .topRight
            && (currentLayout?.cornerControlsHotzoneCocoa.contains(screenPoint) ?? false)

        let input = CornerPetTickInput(
            dt: dt,
            spec: stageView.visual.spec,
            pointerNormalizedInStage: (allowEyeTracking || insideAlphaBody) ? ptrNormalized : nil,
            staticPointerNormalizedInStage: staticPtrNormalized,
            isPointerInsideAlphaBody: insideAlphaBody,
            isPointerNearWindowCornerControls: nearCornerControls,
            eyeTrackingEnabled: allowEyeTracking,
            avoidWindowCornerControls: allowShyAvoidanceOnCurrentEdge,
            aiState: aiState,
            typingReactionEnabled: isTypingInteractive && preferences.typingReactionEnabled,
            isSideEdgeDock: stageView.isUsingDedicatedSidePeek,
            canPatrolHorizontally: stageView.resolvedDockEdge == .topRight,
            isPointerNearPetAvoidanceZone: false,
            isPointerRecentlyMoved: isPointerRecentlyMoved
        )
        let wasPeeking = stageView.lastSnapshot.behaviorState == .peeking
        let snapshot = engine.step(input: input)
        if wasPeeking != (snapshot.behaviorState == .peeking) {
            DispatchQueue.main.async { [weak self] in
                self?.syncMousePassthrough(at: NSEvent.mouseLocation)
            }
        }
        syncPatrolOriginIfNeeded(snapshot: snapshot)
        if snapshot.roofPetEchoPulseCount > lastDeliveredRoofEchoCount {
            lastDeliveredRoofEchoCount = snapshot.roofPetEchoPulseCount
            onRoofPetGreetEchoRequested?()
        }
        return snapshot
    }

    private var allowShyAvoidanceOnCurrentEdge: Bool {
        CornerPetGeometryPlanner.shouldAllowShyAvoidance(
            avoidPreference: preferences.avoidWindowCornerControls,
            resolvedEdge: stageView.resolvedDockEdge
        )
    }

    private func resolveStaticAvoidancePointer(at screenPoint: CGPoint) -> CGPoint? {
        guard isFocusedHost,
              allowShyAvoidanceOnCurrentEdge,
              !isMenuTrackingActive,
              !stageView.isSideDragging else {
            return nil
        }
        return CornerPetGeometryPlanner.normalizedPointInSprite(
            screenPointCocoa: screenPoint,
            petFrameCocoa: panel.frame,
            resolvedEdge: stageView.resolvedDockEdge,
            spriteFrameInStage: stageView.restingRenderSpriteFrame,
            unrotatedStageSize: stageView.unrotatedStageBoundsSize,
            usesDedicatedSidePeek: stageView.isUsingDedicatedSidePeek
        )
    }

    private func stepEdgeTransitionIfNeeded(dt: TimeInterval) {
        guard edgeTransitionStateMachine.isActive else { return }
        let result = edgeTransitionStateMachine.step(dt: dt)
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
            syncStageRenderingSuspension()
        }
    }

    private func syncPatrolOriginIfNeeded(snapshot: CornerPetRenderSnapshot) {
        guard let layout = currentLayout,
              layout.resolvedEdge == .topRight,
              let hostFrame = latestHostFrame,
              panel.isVisible,
              !followAnimator.isAnimating,
              !isHostWindowTransitioning,
              !edgeTransitionStateMachine.isActive else {
            return
        }
        let greetStopX = stageView.visual.spec.multiState?.completedSequence.greetStopNormalizedX ?? 0.36
        let center = CGPoint(x: hostFrame.midX, y: hostFrame.midY)
        let visibleScreen = NSScreen.screens.first(where: { $0.frame.contains(center) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame
        let targetX = CornerPetGeometryPlanner.patrolOriginX(
            layout: layout,
            hostFrameCocoa: hostFrame,
            patrolProgress: snapshot.patrolTravelProgress,
            greetStopNormalizedX: greetStopX,
            visibleScreenFrame: visibleScreen
        )
        if abs(panel.frame.origin.x - targetX) > 0.25 || abs(panel.frame.origin.y - layout.panelOriginCocoa.y) > 0.25 {
            panel.applyManagedOrigin(CGPoint(x: targetX, y: layout.panelOriginCocoa.y))
            syncMousePassthrough(at: NSEvent.mouseLocation)
        }
    }

    private func stagePoint(fromScreenPoint screenPointCocoa: CGPoint) -> CGPoint {
        let x = screenPointCocoa.x - panel.frame.minX
        let y = panel.frame.maxY - screenPointCocoa.y
        return CGPoint(x: x, y: y)
    }
}
