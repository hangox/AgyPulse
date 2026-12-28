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
        // 新列的浮控、弹窗已由同一份几何快照复核，避免换宽时再次启动快速轮询。
        unavailableRecoveryUntilUptime = 0
        lastComposerFrameCocoa = composerFrame
        reportComposerFrameIfChanged(composerFrame)
        isRelocatingForComposerJump = true
        pendingRelocationLayout = layout.replacingDrawerReserve(0)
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

        // 层级切换可能同步接收窗。先标记入场，避免接收窗在旧位提前上屏再被弹簧收回。
        isAnimatingRevealFadeIn = true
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

        // 原窗已经完成内容淡出。只改一次包络，避免反复切换窗口可见性。
        if panel.isVisible, panel.alphaValue == 1, containerView.layer != nil {
            let frame = CGRect(origin: plan.startOrigin, size: layout.panelEnvelopeFrame.size)
            if panel.frame != frame { panel.applyManagedFrame(frame, display: false) }
        } else {
            prepareRevealFrame(origin: plan.startOrigin, size: layout.panelEnvelopeFrame.size)
        }

        if plan.shouldSlide {
            revealAnimator.animate(from: plan.startOrigin, to: plan.targetOrigin)
        }
        animateCompanionFade(showing: true, duration: plan.fadeDuration, relocation: panel.alphaValue == 1) { [weak self] in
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

    /// 跨列只让内容图层做透明度插值，窗口原点仍由原来的显示时钟与弹簧驱动。
    func animateCompanionFade(
        showing: Bool, duration: TimeInterval, relocation: Bool, completion: @escaping @Sendable () -> Void
    ) {
        let curve = CAMediaTimingFunction(name: showing ? .easeOut : .easeIn)
        guard relocation, let layer = containerView.layer else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = duration
                context.timingFunction = curve
                panel.animator().alphaValue = showing ? 1 : 0
            } completionHandler: { completion() }
            return
        }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = showing ? 0.0 : (layer.presentation()?.opacity ?? layer.opacity)
        animation.toValue = showing ? 1.0 : 0.0
        animation.duration = duration
        animation.timingFunction = curve
        CATransaction.begin()
        CATransaction.setCompletionBlock(completion)
        CATransaction.setDisableActions(true)
        layer.applyOpacity(showing ? 1 : 0)
        layer.add(animation, forKey: Self.relocationFadeKey)
        CATransaction.commit()
    }

    static let relocationFadeKey = "agypulse.composer.relocation.fade"

    func resetRelocationFade() {
        guard let layer = containerView.layer, layer.opacity != 1 || layer.animation(forKey: Self.relocationFadeKey) != nil else {
            return
        }
        layer.removeAnimation(forKey: Self.relocationFadeKey)
        OverlayLayerUpdates.withoutActions { layer.applyOpacity(1) }
    }
}
