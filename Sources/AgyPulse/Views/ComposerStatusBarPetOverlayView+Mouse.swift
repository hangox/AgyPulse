import AgyPulseCore
import AppKit
import Foundation

/// 屋顶萌宠命中测试、悬停撸毛、单双击摸头喂食、拎后颈拖拽与快捷键指令扩展
extension PetRoofCALayerView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let config, config.isPetEnabled else { return nil }
        let local = superview != nil ? convert(point, from: superview) : point
        if isDraggingPet {
            return self
        }
        let hitRect = activeRoofHitRect(config: config)
        return hitRect.contains(local) ? self : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let old = trackingArea {
            removeTrackingArea(old)
        }
        let options: NSTrackingArea.Options = [
            .mouseEnteredAndExited,
            .mouseMoved,
            .cursorUpdate,
            .activeAlways,
            .inVisibleRect,
        ]
        let area = NSTrackingArea(rect: .zero, options: options, owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func cursorUpdate(with event: NSEvent) {
        updateCursorForCurrentState()
    }

    override func mouseMoved(with event: NSEvent) {
        guard !OverlayPerformance.shared.hoverPaused, !OverlayPerformance.shared.roofPaused else { return }
        guard let config, config.isPetEnabled else { return }
        let local = convert(event.locationInWindow, from: nil)
        let hitRect = activeRoofHitRect(config: config)
        let inside = hitRect.contains(local)
        let crossed = isPointerInsidePet != inside
        isPointerInsidePet = inside
        if crossed { updateCursorForCurrentState() }

        let now = ProcessInfo.processInfo.systemUptime
        let dt = min(0.1, max(0.005, now - lastHoverCheckUptime))
        lastHoverCheckUptime = now

        let swarmHoverChanged = updateSwarmHoverMember(at: local, config: config)
        if swarmState.boat.isVisible {
            if swarmHoverChanged {
                renderCurrentFrame()
            }
            return
        }
        let nearPet = abs(Double(local.x) - petState.x) <= 56.0 && Double(local.y) <= Double(config.roofHeight) + 6.0
        if nearPet || inside {
            let direction = petState.direction
            let looking = petState.hoverLookTimer > 0
            let didStroke = petState.updateHoverStroke(
                localX: Double(local.x),
                isInsidePet: inside,
                dx: Double(event.deltaX),
                dt: dt
            )
            if didStroke {
                emitInteraction(.strokePet)
            }
            // 每个事件仍积分抚摸距离。相同方向的连续移动只续期，下一帧由已有时钟绘制。
            if crossed || didStroke || swarmHoverChanged || direction != petState.direction
                || looking != (petState.hoverLookTimer > 0) || (ambientTimer == nil && displayLink == nil) {
                updateTimerAndRenderIfNeeded()
            }
        } else if swarmHoverChanged {
            renderCurrentFrame()
        }
    }

    override func mouseExited(with event: NSEvent) {
        isPointerInsidePet = false
        if hoveredSwarmMemberName != nil {
            hoveredSwarmMemberName = nil
            renderCurrentFrame()
        }
        if !isDraggingPet {
            NSCursor.arrow.set()
        }
        super.mouseExited(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        guard let config, config.isPetEnabled else {
            super.mouseDown(with: event)
            return
        }
        let local = convert(event.locationInWindow, from: nil)
        if event.clickCount >= 2 {
            pendingSingleClickWorkItem?.cancel()
            pendingSingleClickWorkItem = nil
            mouseDownLocalPoint = nil
            performFeedTreat()
            return
        }
        mouseDownLocalPoint = local
        dragStartStateX = petState.x
        dragStartStateY = petState.y
    }

    override func mouseDragged(with event: NSEvent) {
        guard let config, config.isPetEnabled, !swarmState.boat.isVisible, let startPt = mouseDownLocalPoint else { return }
        let local = convert(event.locationInWindow, from: nil)
        let movedDist = hypot(local.x - startPt.x, local.y - startPt.y)
        if !isDraggingPet && movedDist >= 4.0 {
            isDraggingPet = true
            pendingSingleClickWorkItem?.cancel()
            pendingSingleClickWorkItem = nil
        }
        guard isDraggingPet else { return }

        updateCursorForCurrentState()
        let ps = max(0.5, Double(config.petScale))
        let dx = Double(local.x - startPt.x)
        let dy = Double(startPt.y - local.y) / ps
        petState.beginOrUpdateDrag(
            x: dragStartStateX + dx,
            yOffset: dragStartStateY + dy,
            barWidth: Double(bounds.width),
            maxLiftHeight: 22.0
        )
        updateTimerAndRenderIfNeeded()
    }

    override func mouseUp(with event: NSEvent) {
        guard let config, config.isPetEnabled else {
            mouseDownLocalPoint = nil
            return
        }
        let wasDragging = isDraggingPet
        let local = convert(event.locationInWindow, from: nil)
        mouseDownLocalPoint = nil

        if wasDragging {
            isDraggingPet = false
            petState.endDrag(barWidth: Double(bounds.width), splitGap: config.splitGap)
            isPointerInsidePet = petState.petHitRectInBar(
                roofHeight: Double(config.roofHeight),
                petScale: Double(config.petScale)
            ).contains(local)
            updateCursorForCurrentState()
            emitInteraction(.dropLanding)
            updateTimerAndRenderIfNeeded()
            return
        }

        if event.clickCount == 1 {
            scheduleSingleTap()
        }
    }

    func executeCommand(_ command: ComposerStatusBarPetCommand) {
        switch command {
        case .petHead:
            performSingleTap()
        case .feedTreat:
            performFeedTreat()
        case .napNow:
            petState.triggerNapNow()
            updateTimerAndRenderIfNeeded()
        case .ringBellWake, .spinBasketball, .shootBasketball, .previewCelebration, .starThanksCelebration:
            guard let config, config.isPetEnabled else { return }
            executeConfiguredCommand(command, config: config)
        }
    }

    private func executeConfiguredCommand(_ command: ComposerStatusBarPetCommand, config: PetOverlayConfig) {
        switch command {
        case .ringBellWake:
            emitInteraction(petState.triggerRingBellWake(companion: config.petCompanion, customPet: config.customPet))
        case .spinBasketball:
            emitInteraction(petState.triggerSpinBasketball(companion: config.petCompanion, customPet: config.customPet))
        case .shootBasketball:
            let event = petState.triggerThreePointShot(
                companion: config.petCompanion,
                customPet: config.customPet,
                reduceMotion: config.reduceMotion,
                barWidth: Double(bounds.width),
                splitGap: config.splitGap
            )
            emitInteraction(event)
        case .previewCelebration(let tier):
            let rawStyle = config.customPet?.behavior.celebrationStyle ?? config.celebrationStyle
            let previewStyle: ComposerStatusBarPetCelebrationStyle = rawStyle == .off ? .tieredCeremony : rawStyle
            petState.startCelebration(
                tier: tier,
                style: previewStyle,
                reduceMotion: config.reduceMotion,
                customPet: config.customPet
            )
        case .starThanksCelebration(let bubbleText):
            petState.startCelebration(
                tier: .heavy,
                style: .tieredCeremony,
                reduceMotion: config.reduceMotion,
                customPet: config.customPet,
                customBubbleText: bubbleText
            )
        case .petHead, .feedTreat, .napNow:
            break
        }
        updateTimerAndRenderIfNeeded()
    }

    func reportHitSurface() {
        guard let config, config.isPetEnabled else {
            interactionBridge?.resetHitSurface()
            return
        }
        if swarmState.boat.isVisible && !isDraggingPet {
            let now = ProcessInfo.processInfo.systemUptime
            guard (now - lastHitSurfaceReportUptime) >= 0.08 else { return }
            lastHitSurfaceReportUptime = now
        }
        let rect = activeRoofHitRect(config: config)
        interactionBridge?.updateHitSurface(
            rectInBar: rect,
            roofHeight: config.roofHeight,
            isDragging: isDraggingPet
        )
    }

    private func activeRoofHitRect(config: PetOverlayConfig) -> CGRect {
        if swarmState.boat.isVisible {
            return swarmState.boat.boatHitRectInBar(
                roofHeight: Double(config.roofHeight),
                petScale: Double(config.petScale)
            )
        }
        return petState.petHitRectInBar(
            roofHeight: Double(config.roofHeight),
            petScale: Double(config.petScale)
        )
    }

    private func scheduleSingleTap() {
        pendingSingleClickWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.performSingleTap()
            }
        }
        pendingSingleClickWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.20, execute: work)
    }

    private func performSingleTap() {
        pendingSingleClickWorkItem = nil
        guard let config, config.isPetEnabled else { return }
        if swarmState.boat.isVisible {
            for idx in swarmState.boat.seats.indices {
                swarmState.boat.seats[idx].popBounce = 0.9
            }
            updateTimerAndRenderIfNeeded()
            return
        }
        let context = ComposerStatusBarPetTapContext(
            companion: config.petCompanion,
            activityState: config.activityState,
            streamTps: config.streamTps,
            isCriticalContext: config.isCriticalContext,
            customPet: config.customPet,
            aobaiPullMode: config.aobaiPullMode
        )
        let event = petState.triggerTapInteraction(context: context)
        emitInteraction(event)
        updateTimerAndRenderIfNeeded()
    }

    private func performFeedTreat() {
        pendingSingleClickWorkItem?.cancel()
        pendingSingleClickWorkItem = nil
        guard let config, config.isPetEnabled else { return }
        let event = petState.triggerFeedTreat(
            companion: config.petCompanion,
            barWidth: Double(bounds.width),
            splitGap: config.splitGap,
            customPet: config.customPet
        )
        emitInteraction(event)
        updateTimerAndRenderIfNeeded()
    }

    private func emitInteraction(_ event: ComposerStatusBarPetInteractionEvent) {
        if let interactionBridge {
            interactionBridge.emitInteraction(event)
        } else {
            onInteractionEvent?(event)
        }
    }

    private func updateCursorForCurrentState() {
        if isDraggingPet {
            NSCursor.closedHand.set()
        } else if isPointerInsidePet {
            NSCursor.openHand.set()
        } else {
            NSCursor.arrow.set()
        }
    }
}
