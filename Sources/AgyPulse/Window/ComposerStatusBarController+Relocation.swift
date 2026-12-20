import AgyPulseCore
import AppKit
import Foundation
import QuartzCore

/// ComposerStatusBarController 跨会话输入框大幅跳变时的「旧位淡出 → 新位浮现」两阶段重定位扩展
extension ComposerStatusBarController {
    func cancelRelocationTransition() {
        isRelocatingForComposerJump = false
        pendingRelocationLayout = nil
    }

    func shouldRelocateComposerJump(
        fromComposer: CGRect?,
        toComposer: CGRect,
        fromLayout: ComposerStatusBarLayout?,
        toLayout: ComposerStatusBarLayout
    ) -> Bool {
        let isRecoveringOpacity = isFadingOutForTransition || (!isAnimatingRevealFadeIn && panel.alphaValue < 0.99)
        return ComposerStatusBarRelocationPlanner.shouldRelocateWithFade(
            ComposerStatusBarRelocationContext(
                previousComposerFrame: fromComposer,
                nextComposerFrame: toComposer,
                previousLayout: fromLayout,
                nextLayout: toLayout,
                wasVisible: panel.isVisible,
                isLeftMousePressed: Self.isLeftMouseButtonCurrentlyPressed,
                isRecoveringOpacity: isRecoveringOpacity
            )
        )
    }

    func beginRelocationTransition(to layout: ComposerStatusBarLayout, composerFrame: CGRect) {
        dismissDrawerIfExpanded(reason: .hostMovedOrResized)
        floatingControlClearDebounceTask?.cancel()
        floatingControlClearDebounceTask = nil
        activeFloatingControlFrameCocoa = nil
        pendingForceFloatingControlCheck = true
        pendingForcePopupCheck = true
        boostHotTracking(duration: Self.composerChangeBoostSec)
        unavailableRecoveryUntilUptime = 0
        lastComposerFrameCocoa = composerFrame
        reportComposerFrameIfChanged(composerFrame)
        isRelocatingForComposerJump = true
        pendingRelocationLayout = layout
        // 严禁在此更新 currentLayout/panel.frame，保持旧位置与旧宽度完成向下沉降淡出
        let wasVisible = panel.isVisible
        fadeOutPanel(reason: .composerRelocation)
        if !wasVisible {
            completeRelocationAndReveal()
        }
    }

    func updatePendingRelocationLayout(_ layout: ComposerStatusBarLayout, composerFrame: CGRect) {
        unavailableRecoveryUntilUptime = 0
        lastComposerFrameCocoa = composerFrame
        reportComposerFrameIfChanged(composerFrame)
        pendingRelocationLayout = layout
        if !isFadingOutForTransition && !panel.isVisible {
            completeRelocationAndReveal()
        }
    }

    func completeRelocationAndReveal() {
        let targetLayout = pendingRelocationLayout
        cancelRelocationTransition()
        guard let targetLayout,
              isEnabled,
              !isManuallyHidden,
              lastTrackedState.shouldShowOverlay,
              lastTrackedState.isAccessibilityTrusted,
              let hostWindowID = lastTrackedState.hostWindowID,
              !isHostWindowTransitioning,
              !isHiddenByPopup else {
            panel.orderOut(nil)
            panel.alphaValue = 1.0
            return
        }
        if isLayoutOccludedByExternalWindow(targetLayout) {
            hideForExternalWindowOcclusion()
            return
        }

        syncLayoutHitSurface(targetLayout)
        syncPanelPresentationMode(
            hostWindowID: hostWindowID,
            elevationMode: lastTrackedState.companionElevationMode(isTargetOccluded: false)
        )
        let revealPlan = ComposerStatusBarRelocationPlanner.planReveal(
            targetOrigin: targetLayout.panelEnvelopeFrame.origin,
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        )
        startRelocationRevealAnimation(plan: revealPlan, layout: targetLayout)
        notifyBarScreenFrameChangedIfNeeded(wasVisible: false)
    }

    private func startRelocationRevealAnimation(
        plan: ComposerStatusBarRelocationRevealPlan,
        layout: ComposerStatusBarLayout
    ) {
        stopRevealAnimator()
        fadeTransitionGeneration &+= 1
        let generation = fadeTransitionGeneration
        isFadingOutForTransition = false
        isAnimatingRevealFadeIn = true
        revealTargetFrame = layout.panelEnvelopeFrame

        if panel.isVisible {
            panel.orderOut(nil)
        }
        panel.alphaValue = 0
        let startFrame = CGRect(origin: plan.startOrigin, size: layout.panelEnvelopeFrame.size)
        panel.applyManagedFrame(startFrame, display: true)
        if !panel.ignoresMouseEvents {
            panel.ignoresMouseEvents = true
        }
        orderPanelForCurrentMode()

        if plan.shouldSlide {
            revealAnimator.animate(from: plan.startOrigin, to: plan.targetOrigin)
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = plan.fadeDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1.0
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.fadeTransitionGeneration == generation else { return }
                self.isAnimatingRevealFadeIn = false
                if !self.revealAnimator.isAnimating {
                    self.revealTargetFrame = nil
                    self.syncDropReceiver()
                    self.syncMousePassthrough(at: NSEvent.mouseLocation)
                }
            }
        }
    }
}
