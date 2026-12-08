import AgyPulseCore
import AppKit
import QuartzCore

/// CornerPetPanelController 的宿主调整过渡扩展：移动/缩放立即淡出停表、防抖不饿死与停稳原地揭幕
extension CornerPetPanelController {
    func applyWindowFollowUpdate(
        hostFrame: CGRect,
        layout: CornerPetSolvedLayout,
        forceCommitDeferred: Bool
    ) {
        let referenceFrame = edgeTransitionTargetHostFrame ?? displayedHostFrame
        let hasSignificantMove = hasSignificantHostDisplacement(from: referenceFrame, to: hostFrame)
        let isLeftPressed = (NSEvent.pressedMouseButtons & 1) != 0
        if tryContinueSteadyOrActiveEdgeTransition(
            hostFrame: hostFrame,
            layout: layout,
            hasSignificantMove: hasSignificantMove,
            isLeftPressed: isLeftPressed
        ) {
            return
        }

        let decision = WindowFollowPolicy.decide(
            isPanelVisible: panel.isVisible,
            isDraggingAnchor: false,
            isLeftMouseButtonPressed: isLeftPressed,
            forceCommitDeferred: forceCommitDeferred,
            isHostWindowTransitioning: isHostWindowTransitioning
        )
        switch decision {
        case .snapImmediately:
            snapToLayout(layout, hostFrame: hostFrame)
        case .deferUntilMouseRelease:
            followDebounceTask?.cancel()
            followDebounceTask = nil
            debouncedTransitionHostFrame = nil
            guard isHostWindowTransitioning || hasSignificantMove else { return }
            hasDeferredHostFrame = true
            beginFadeOutTransitionIfNeeded()
        case .animateSpringImmediately:
            animateToLayout(layout, hostFrame: hostFrame)
        case .animateSpringDebounced:
            guard isHostWindowTransitioning || hasSignificantMove else {
                displayedHostFrame = hostFrame
                return
            }
            beginFadeOutTransitionIfNeeded()
            scheduleDebouncedHostSettle(
                hostFrame: hostFrame,
                delayMs: AgyMotion.cornerPetHostSettleDebounceMs
            )
        }
    }

    private func tryContinueSteadyOrActiveEdgeTransition(
        hostFrame: CGRect,
        layout: CornerPetSolvedLayout,
        hasSignificantMove: Bool,
        isLeftPressed: Bool
    ) -> Bool {
        if panel.isVisible, !isHostWindowTransitioning, !hasDeferredHostFrame, !followAnimator.isAnimating,
           !edgeTransitionStateMachine.isActive,
           let displayed = displayedHostFrame,
           currentLayout?.resolvedEdge == layout.resolvedEdge,
           abs(displayed.minX - hostFrame.minX) <= 0.5, abs(displayed.maxY - hostFrame.maxY) <= 0.5,
           abs(displayed.width - hostFrame.width) <= 0.5, abs(displayed.height - hostFrame.height) <= 0.5 {
            return true
        }
        if edgeTransitionStateMachine.isActive,
           !hasSignificantMove,
           !isLeftPressed,
           edgeTransitionTargetLayout?.resolvedEdge == layout.resolvedEdge {
            edgeTransitionTargetLayout = layout
            edgeTransitionTargetHostFrame = hostFrame
            if edgeTransitionStateMachine.phase == .revealing {
                displayedHostFrame = hostFrame
                currentLayout = layout
                panel.applyManagedFrame(layout.petFrameCocoa, display: true)
                stageView.frame = CGRect(origin: .zero, size: layout.stageSize)
            }
            return true
        }
        return false
    }

    func handleImmediateHostGeometryNotification() {
        guard shouldShowPetPanel,
              let hostID = trackedHostWindowID ?? lastTrackedState.hostWindowID,
              let liveFrame = liveHostFrameProvider?(hostID) else {
            return
        }
        let isLeftPressed = (NSEvent.pressedMouseButtons & 1) != 0
        if isHostWindowTransitioning {
            let needsReschedule = debouncedTransitionHostFrame.map {
                Self.hasSignificantDebouncedHostChange($0, liveFrame)
            } ?? true
            guard needsReschedule else { return }
            latestHostFrame = liveFrame
            if isLeftPressed {
                hasDeferredHostFrame = true
                followDebounceTask?.cancel()
                followDebounceTask = nil
                debouncedTransitionHostFrame = nil
            } else {
                scheduleDebouncedHostSettle(hostFrame: liveFrame, delayMs: AgyMotion.cornerPetHostSettleDebounceMs)
            }
            return
        }

        let referenceFrame = edgeTransitionTargetHostFrame ?? displayedHostFrame
        guard hasSignificantHostDisplacement(from: referenceFrame, to: liveFrame) else { return }
        latestHostFrame = liveFrame
        if isLeftPressed {
            hasDeferredHostFrame = true
            followDebounceTask?.cancel()
            followDebounceTask = nil
            debouncedTransitionHostFrame = nil
            beginFadeOutTransitionIfNeeded()
        } else {
            beginFadeOutTransitionIfNeeded()
            scheduleDebouncedHostSettle(hostFrame: liveFrame, delayMs: AgyMotion.cornerPetHostSettleDebounceMs)
        }
    }

    static func hasSignificantDebouncedHostChange(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        abs(lhs.minX - rhs.minX) > 0.5
            || abs(lhs.minY - rhs.minY) > 0.5
            || abs(lhs.width - rhs.width) > 0.5
            || abs(lhs.height - rhs.height) > 0.5
    }

    func hasSignificantHostDisplacement(from referenceFrame: CGRect?, to hostFrame: CGRect) -> Bool {
        guard let reference = referenceFrame else { return true }
        return abs(reference.minX - hostFrame.minX) > 2.0
            || abs(reference.maxY - hostFrame.maxY) > 2.0
            || abs(reference.width - hostFrame.width) > 2.0
            || abs(reference.height - hostFrame.height) > 2.0
    }

    func beginFadeOutTransitionIfNeeded() {
        guard !isHostWindowTransitioning else { return }
        isHostWindowTransitioning = true
        hostTransitionGeneration &+= 1
        let gen = hostTransitionGeneration
        followAnimator.stop()
        engine.interruptCompletedPatrol()
        if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
        syncStageRenderingSuspension()

        let effectivelyInvisible = !panel.isVisible
            || panel.alphaValue <= 0.05
            || (edgeTransitionStateMachine.isActive && edgeTransitionStateMachine.opacity <= 0.08)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || effectivelyInvisible {
            if panel.isVisible { panel.orderOut(nil) }
            resetPanelAlphaWithoutAnimation(1.0)
            cancelEdgeTransitionAndResetVisual()
            return
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = AgyMotion.hostTransitionFadeOutSec
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.hostTransitionGeneration == gen, self.isHostWindowTransitioning else { return }
                self.panel.orderOut(nil)
                self.resetPanelAlphaWithoutAnimation(1.0)
                self.cancelEdgeTransitionAndResetVisual()
            }
        }
    }

    func revealInPlaceAfterHostTransition(layout: CornerPetSolvedLayout, hostFrame: CGRect) {
        followDebounceTask?.cancel()
        followDebounceTask = nil
        debouncedTransitionHostFrame = nil
        hasDeferredHostFrame = false
        isHostWindowTransitioning = false
        hostTransitionGeneration &+= 1
        let revealGen = hostTransitionGeneration

        displayedHostFrame = hostFrame
        currentLayout = layout
        followAnimator.snap(to: layout.panelOriginCocoa)
        stageView.setResolvedDockEdge(layout.resolvedEdge)
        stageView.setLayoutLedgeLineY(layout.resolvedEdge.usesHorizontalLedgeArtwork ? layout.ledgeLineLocalY : nil)

        if panel.isVisible { panel.orderOut(nil) }
        resetPanelAlphaWithoutAnimation(0)
        cancelEdgeTransitionAndResetVisual()
        panel.applyManagedFrame(layout.petFrameCocoa, display: true)
        stageView.frame = CGRect(origin: .zero, size: layout.stageSize)
        if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
        panel.orderForCompanionMode(elevationMode, hostWindowID: trackedHostWindowID)
        syncStageRenderingSuspension()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = AgyMotion.hostTransitionFadeInSec
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1.0
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.hostTransitionGeneration == revealGen, !self.isHostWindowTransitioning else { return }
                self.panel.alphaValue = 1.0
                self.syncMousePassthrough(at: NSEvent.mouseLocation)
            }
        }
    }

    func scheduleDebouncedHostSettle(hostFrame: CGRect, delayMs: Int) {
        // 已处于过渡等待且宿主几何变动 <= 0.5pt 时，不取消重排防抖，防止高频遥测饿死揭幕
        if isHostWindowTransitioning,
           followDebounceTask != nil,
           let pendingFrame = debouncedTransitionHostFrame,
           !Self.hasSignificantDebouncedHostChange(pendingFrame, hostFrame) {
            return
        }
        debouncedTransitionHostFrame = hostFrame
        followDebounceTask?.cancel()
        let debounceNs = UInt64(max(1, delayMs)) * 1_000_000
        followDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: debounceNs)
            guard !Task.isCancelled, let self else { return }
            self.followDebounceTask = nil
            self.debouncedTransitionHostFrame = nil
            self.attemptSettledHostReveal(anchorFrame: hostFrame)
        }
    }

    func resetPanelAlphaWithoutAnimation(_ alpha: CGFloat) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            panel.animator().alphaValue = alpha
            panel.alphaValue = alpha
        }
    }

    private func attemptSettledHostReveal(anchorFrame: CGRect) {
        guard shouldShowPetPanel else { return }
        if (NSEvent.pressedMouseButtons & 1) != 0 {
            hasDeferredHostFrame = true
            return
        }
        let hostID = trackedHostWindowID ?? lastTrackedState.hostWindowID
        let liveFrame = hostID.flatMap { liveHostFrameProvider?($0) }
        let anchorCompare = latestHostFrame ?? anchorFrame
        if let liveFrame,
           Self.hasSignificantDebouncedHostChange(anchorFrame, liveFrame)
               || Self.hasSignificantDebouncedHostChange(anchorCompare, liveFrame) {
            latestHostFrame = liveFrame
            scheduleDebouncedHostSettle(
                hostFrame: liveFrame,
                delayMs: AgyMotion.cornerPetHostSettleDebounceMs
            )
            return
        }
        guard let targetHost = liveFrame ?? latestHostFrame else { return }
        latestHostFrame = targetHost
        let visual = assetLoader.loadVisual(for: preferences.selectedPet)
        let nextLayout = solvePetLayout(for: targetHost, spec: visual.spec)
        let occluded = resolvePetOcclusion(petFrameCocoa: nextLayout.petFrameCocoa, tracked: lastTrackedState)
        let fullyOccluded = resolvePetFullOcclusion(petFrameCocoa: nextLayout.petFrameCocoa, occludedByThreshold: occluded)
        let obstructedByComposer = resolveBottomLeftComposerObstruction(
            layout: nextLayout,
            hostFrame: targetHost,
            tracked: lastTrackedState
        )
        isCompletelyOccluded = occluded
        isFullyOccluded = fullyOccluded
        isBottomLeftObstructedByComposer = obstructedByComposer
        if fullyOccluded || obstructedByComposer {
            suspendPanelForObstruction(
                hostWindowID: hostID,
                layout: obstructedByComposer ? nextLayout : nil
            )
            return
        }
        syncPanelPresentationMode(
            hostWindowID: hostID,
            elevationMode: lastTrackedState.companionElevationMode(isTargetOccluded: occluded)
        )
        animateToLayout(nextLayout, hostFrame: targetHost)
    }
}
