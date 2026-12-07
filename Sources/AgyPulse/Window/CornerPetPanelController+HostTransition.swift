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
        if panel.isVisible, !isHostWindowTransitioning, !hasDeferredHostFrame, !followAnimator.isAnimating,
           !edgeTransitionStateMachine.isActive,
           let displayed = displayedHostFrame,
           currentLayout?.resolvedEdge == layout.resolvedEdge,
           abs(displayed.minX - hostFrame.minX) <= 0.5, abs(displayed.maxY - hostFrame.maxY) <= 0.5,
           abs(displayed.width - hostFrame.width) <= 0.5, abs(displayed.height - hostFrame.height) <= 0.5 {
            return
        }
        if edgeTransitionStateMachine.isActive,
           edgeTransitionTargetLayout?.resolvedEdge == layout.resolvedEdge {
            edgeTransitionTargetLayout = layout
            edgeTransitionTargetHostFrame = hostFrame
            if edgeTransitionStateMachine.phase == .revealing {
                displayedHostFrame = hostFrame
                currentLayout = layout
                panel.applyManagedFrame(layout.petFrameCocoa, display: true)
                stageView.frame = CGRect(origin: .zero, size: layout.stageSize)
            }
            return
        }

        let decision = WindowFollowPolicy.decide(
            isPanelVisible: panel.isVisible,
            isDraggingAnchor: false,
            isLeftMouseButtonPressed: (NSEvent.pressedMouseButtons & 1) != 0,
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
            guard isHostWindowTransitioning || hasSignificantHostDisplacement(for: hostFrame) else {
                return
            }
            hasDeferredHostFrame = true
            beginFadeOutTransitionIfNeeded()
        case .animateSpringImmediately:
            animateToLayout(layout, hostFrame: hostFrame)
        case .animateSpringDebounced:
            scheduleDebouncedSpring(layout: layout, hostFrame: hostFrame)
        }
    }

    static func hasSignificantDebouncedHostChange(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        abs(lhs.minX - rhs.minX) > 0.5
            || abs(lhs.minY - rhs.minY) > 0.5
            || abs(lhs.width - rhs.width) > 0.5
            || abs(lhs.height - rhs.height) > 0.5
    }

    private func hasSignificantHostDisplacement(for hostFrame: CGRect) -> Bool {
        guard let displayed = displayedHostFrame else { return true }
        return abs(displayed.minX - hostFrame.minX) > 2.0
            || abs(displayed.maxY - hostFrame.maxY) > 2.0
            || abs(displayed.width - hostFrame.width) > 2.0
            || abs(displayed.height - hostFrame.height) > 2.0
    }

    func beginFadeOutTransitionIfNeeded() {
        guard !isHostWindowTransitioning else { return }
        cancelEdgeTransitionAndResetVisual()
        engine.interruptCompletedPatrol()
        isHostWindowTransitioning = true
        hostTransitionGeneration &+= 1
        let gen = hostTransitionGeneration
        followAnimator.stop()
        if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
        syncStageRenderingSuspension()

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            if panel.isVisible { panel.orderOut(nil) }
            panel.alphaValue = 1.0
            return
        }
        guard panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = AgyMotion.hostTransitionFadeOutSec
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.hostTransitionGeneration == gen, self.isHostWindowTransitioning else { return }
                self.panel.orderOut(nil)
                self.panel.alphaValue = 1.0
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
        panel.alphaValue = 0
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

    func scheduleDebouncedSpring(layout: CornerPetSolvedLayout, hostFrame: CGRect) {
        let shouldTransition = isHostWindowTransitioning || hasSignificantHostDisplacement(for: hostFrame)
        guard shouldTransition else {
            displayedHostFrame = hostFrame
            return
        }
        // 已处于过渡等待且宿主几何变动 <= 0.5pt 时，不取消重排防抖，防止高频遥测饿死揭幕
        if isHostWindowTransitioning,
           followDebounceTask != nil,
           let pendingFrame = debouncedTransitionHostFrame,
           !Self.hasSignificantDebouncedHostChange(pendingFrame, hostFrame) {
            return
        }
        beginFadeOutTransitionIfNeeded()
        debouncedTransitionHostFrame = hostFrame
        followDebounceTask?.cancel()
        let debounceNs = UInt64(AgyMotion.windowFollowSettleDebounceMs) * 1_000_000
        followDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: debounceNs)
            guard !Task.isCancelled, let self else { return }
            self.followDebounceTask = nil
            self.debouncedTransitionHostFrame = nil
            guard self.shouldShowPetPanel, let targetHost = self.latestHostFrame else { return }
            if (NSEvent.pressedMouseButtons & 1) != 0 {
                self.hasDeferredHostFrame = true
                return
            }
            let visual = self.assetLoader.loadVisual(for: self.preferences.selectedPet)
            let nextLayout = self.solvePetLayout(for: targetHost, spec: visual.spec)
            self.animateToLayout(nextLayout, hostFrame: targetHost)
        }
    }
}
