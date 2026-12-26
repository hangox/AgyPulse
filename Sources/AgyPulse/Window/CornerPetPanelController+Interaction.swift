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

    /// 控制中心、设置、鼠标和庆祝通知共用相同的停表唤醒逻辑。
    func patHead() {
        stageView.wakeFromSleepHold()
        engine.triggerPetting()
    }

    func triggerCompletedPatrol() {
        stageView.wakeFromSleepHold()
        engine.triggerCompletedPatrol()
    }

    func toggleSleep() {
        stageView.wakeFromSleepHold()
        engine.toggleSleep()
    }

    func bindStageCallbacks() {
        stageView.remainingIdleTime = { [weak self] in
            guard let self, self.aiState == .idle, let spec = self.stageView.visual.spec.multiState else { return nil }
            return self.engine.remainingTimeToSleep(threshold: spec.idleSleepAfterSec)
        }
        stageView.onQuietElapsed = { [weak self] elapsed in
            guard let self, self.aiState == .idle else { return }
            self.engine.advanceQuietTime(elapsed)
        }
        stageView.onStepFrame = { [weak self] dt in
            guard let self else { return .initial }
            return self.stepRigEngine(dt: dt)
        }
        stageView.onPetClicked = { [weak self] _ in
            self?.patHead()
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
        let localMonitors: [Any?] = [
            localMouseMoveMonitor,
            localMouseUpMonitor,
            localMouseDownMonitor,
            localKeyDownMonitor,
        ]
        localMonitors.compactMap { $0 }.forEach { NSEvent.removeMonitor($0) }
        let sharedTokens: [Any?] = [
            globalMouseMoveMonitor,
            globalMouseUpMonitor,
            globalMouseDownMonitor,
            globalKeyDownMonitor,
        ]
        sharedTokens.forEach { OverlayPointerMonitor.shared.remove($0) }
        globalMouseMoveMonitor = nil
        localMouseMoveMonitor = nil
        globalMouseUpMonitor = nil
        localMouseUpMonitor = nil
        globalMouseDownMonitor = nil
        localMouseDownMonitor = nil
        globalKeyDownMonitor = nil
        localKeyDownMonitor = nil
    }

    private func wakeForEyeTracking() {
        if isFocusedHost, stageView.quietSince != nil, preferences.eyeTrackingEnabled,
           CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .mouseMoved) < 0.25 {
            stageView.wakeFromSleepHold()
        }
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
        wakeForEyeTracking()
        if stageView.ambientTimer != nil, panel.frame.insetBy(dx: -80, dy: -80).contains(screenPointCocoa) {
            stageView.promoteToDisplayLinkForInteractionIfNeeded()
        }
        if panel.ignoresMouseEvents && !panel.frame.contains(screenPointCocoa) { return }
        let localInStage = stagePoint(fromScreenPoint: screenPointCocoa)
        let hitsAlphaBody = stageView.isHitAtLocalPoint(localInStage)
        let isNearHotzone = preferences.avoidWindowCornerControls
            && stageView.resolvedDockEdge == .topRight
            && (currentLayout?.cornerControlsHotzoneCocoa.contains(screenPointCocoa) ?? false)
        let occluded = hitsAlphaBody && (isPointOccludedProvider?(screenPointCocoa) ?? false)
        let shouldCapture = hitsAlphaBody && !isNearHotzone && !occluded
        if shouldCapture { stageView.wakeFromSleepHold() }

        if panel.ignoresMouseEvents != !shouldCapture {
            panel.ignoresMouseEvents = !shouldCapture
        }
        stageView.syncHoverCursor(isHoveringBody: shouldCapture)
    }

    func handleGlobalLeftMouseUp() {
        scheduleFallbackBottomLeftRecheckIfNeeded()
        guard shouldShowPetPanel, hasDeferredHostFrame else { return }
        hasDeferredHostFrame = false
        mouseUpRecheckTask?.cancel()
        mouseUpRecheckTask = nil
        DispatchQueue.main.async { [weak self] in
            self?.onHostWindowRefreshRequested?()
        }
        // 松手时追踪快照可能还停在上一次拖动位置，直接以实时位置开始停稳检查。
        let hostID = trackedHostWindowID ?? lastTrackedState.hostWindowID
        if let targetHost = hostID.flatMap({ liveHostFrameProvider?($0) }) ?? latestHostFrame {
            latestHostFrame = targetHost
            scheduleDebouncedHostSettle(
                hostFrame: targetHost,
                delayMs: AgyMotion.cornerPetMouseUpSettleDebounceMs
            )
        } else {
            schedulePostMouseUpRecheck()
        }
    }

    private func schedulePostMouseUpRecheck() {
        let recheckNs = UInt64(AgyMotion.cornerPetMouseUpSettleDebounceMs) * 1_000_000
        mouseUpRecheckTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: recheckNs)
            guard !Task.isCancelled, let self,
                  self.shouldShowPetPanel,
                  !self.isLeftMouseButtonPressed() else {
                return
            }
            self.onHostWindowRefreshRequested?()
            if let targetHost = self.latestHostFrame, self.followDebounceTask == nil {
                self.scheduleDebouncedHostSettle(
                    hostFrame: targetHost,
                    delayMs: AgyMotion.cornerPetMouseUpSettleDebounceMs
                )
            }
        }
    }

    private func installMouseMonitors() {
        let moveMask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        globalMouseMoveMonitor = OverlayPointerMonitor.shared.observe(includingDrags: true) { [weak self] point in
            self?.syncMousePassthrough(at: point)
        }
        localMouseMoveMonitor = NSEvent.addLocalMonitorForEvents(matching: moveMask) { [weak self] event in
            MainActor.assumeIsolated { self?.syncMousePassthrough(at: NSEvent.mouseLocation) }
            return event
        }
        globalMouseUpMonitor = OverlayPointerMonitor.shared.observeLeftMouseUp { [weak self] in
            self?.handleGlobalLeftMouseUp()
        }
        localMouseUpMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated { self?.handleGlobalLeftMouseUp() }
            return event
        }
    }

    private func installInterruptMonitors() {
        globalMouseDownMonitor = OverlayPointerMonitor.shared.observeMouseDown { [weak self] eventType in
            guard eventType == .leftMouseDown else { return }
            self?.handlePotentialPatrolInterruptClick(at: NSEvent.mouseLocation)
        }
        localMouseDownMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.handlePotentialPatrolInterruptClick(at: NSEvent.mouseLocation) }
            return event
        }
        globalKeyDownMonitor = OverlayPointerMonitor.shared.observeKeyDown { [weak self] keyCode, _ in
            let isReturn = keyCode == 36 || keyCode == 76
            self?.handleUserKeyboardInterrupt(isReturnKey: isReturn)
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
        stageView.wakeFromSleepHold()
        engine.recordTypingKeystroke(isReturnKey: isReturnKey)
        if engine.isCompletedPatrolActive {
            engine.interruptCompletedPatrol()
        }
    }

    private func handlePotentialPatrolInterruptClick(at screenPointCocoa: CGPoint) {
        guard latestHostFrame?.contains(screenPointCocoa) == true || panel.frame.contains(screenPointCocoa) else { return }
        stageView.wakeFromSleepHold()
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
        let tracking = !OverlayPerformance.shared.hoverPaused
        let insideAlphaBody = tracking && stageView.isHitAtLocalPoint(stagePoint(fromScreenPoint: screenPoint))
        let allowEyeTracking = tracking && isFocusedHost && preferences.eyeTrackingEnabled
        let nearCornerControls = isFocusedHost
            && allowShyAvoidanceOnCurrentEdge
            && stageView.resolvedDockEdge == .topRight
            && (currentLayout?.cornerControlsHotzoneCocoa.contains(screenPoint) ?? false)

        let input = CornerPetTickInput(
            dt: dt,
            spec: stageView.visual.spec,
            pointerNormalizedInStage: (allowEyeTracking || insideAlphaBody) ? ptrNormalized : nil,
            staticPointerNormalizedInStage: tracking ? staticPtrNormalized : nil,
            isPointerInsideAlphaBody: insideAlphaBody,
            isPointerNearWindowCornerControls: nearCornerControls,
            eyeTrackingEnabled: allowEyeTracking,
            avoidWindowCornerControls: allowShyAvoidanceOnCurrentEdge,
            aiState: aiState,
            typingReactionEnabled: isTypingInteractive && preferences.typingReactionEnabled,
            isSideEdgeDock: stageView.isUsingDedicatedSidePeek,
            canPatrolHorizontally: stageView.resolvedDockEdge == .topRight,
            isPointerNearPetAvoidanceZone: false,
            isPointerRecentlyMoved: tracking && isPointerRecentlyMoved
        )
        let wasPeeking = stageView.lastSnapshot.behaviorState == .peeking
        let snapshot = engine.stepFrame(input: input)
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
