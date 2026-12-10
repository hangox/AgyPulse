import AgyPulseCore
import SwiftUI

/// ComposerStatusBarContentView 抽屉动画控制、舞台组装与屋顶桌宠协同扩展
extension ComposerStatusBarContentView {
    @ViewBuilder
    func drawerPetOverlay(
        effectivePetScale: CGFloat,
        roofHeight: CGFloat,
        collapsedHeight: CGFloat,
        effectiveSplitGap: ComposerStatusBarSplitGap?,
        isCriticalContext: Bool
    ) -> some View {
        if petCompanion.isEnabled || customPet != nil {
            ComposerStatusBarPetOverlayView(
                petCompanion: petCompanion,
                customPet: customPet,
                petRenderStyle: petRenderStyle,
                celebrationStyle: celebrationStyle,
                aobaiPullMode: aobaiPullMode,
                petScale: effectivePetScale,
                activityState: displayModel.activityState,
                streamTps: streamTps,
                isDarkBackdrop: isDarkBackdrop,
                isCriticalContext: isCriticalContext,
                splitGap: effectiveSplitGap,
                roofHeight: roofHeight,
                reactionToken: petReactionToken,
                isDrawerExpanded: isDrawerExpanded,
                sessionSwitchToken: sessionSwitchToken,
                conversationId: conversationId,
                petBeamSync: petBeamSync,
                interactionBridge: petInteractionBridge,
                swarmSession: swarmSession,
                swarmPetsEnabled: swarmPetsEnabled,
                swarmDemoDirectorEnabled: swarmDemoDirectorEnabled,
                onInteractionEvent: onPetInteractionEvent
            )
            .frame(height: roofHeight + collapsedHeight)
            .offset(y: -roofHeight)
        }
    }

    func syncDrawerTransition(expanded: Bool, animated: Bool) {
        drawerCollapseTask?.cancel()
        drawerCollapseTask = nil
        if expanded {
            performDrawerExpand(animated: animated)
        } else {
            performDrawerCollapse(animated: animated)
        }
    }

    private func performDrawerExpand(animated: Bool) {
        renderDrawerShell = true
        guard animated else {
            drawerRevealProgress = 1.0
            drawerKineticProgress = 1.0
            drawerContentPresented = true
            return
        }
        if reduceMotion {
            drawerRevealProgress = 1.0
            drawerKineticProgress = 1.0
            withAnimation(.easeInOut(duration: AgyMotion.statusBarDrawerReduceMotionDuration)) {
                drawerContentPresented = true
            }
        } else {
            let spring = Animation.spring(
                duration: AgyMotion.statusBarDrawerExpandDuration,
                bounce: AgyMotion.statusBarDrawerExpandBounce
            )
            withAnimation(spring) {
                drawerRevealProgress = 1.0
                drawerContentPresented = true
            }
            let kineticCurve = Animation.timingCurve(
                0.22, 1.0, 0.36, 1.0,
                duration: AgyMotion.statusBarDrawerKineticExpandDuration
            )
            withAnimation(kineticCurve) {
                drawerKineticProgress = 1.0
            }
        }
    }

    private func performDrawerCollapse(animated: Bool) {
        guard animated else {
            drawerRevealProgress = 0.0
            drawerKineticProgress = 0.0
            drawerContentPresented = false
            renderDrawerShell = false
            return
        }
        let spec = ComposerStatusBarDrawerLayoutPlanner.resolvedTransitionSpec(
            isExpanding: false,
            reduceMotion: reduceMotion
        )
        if reduceMotion {
            withAnimation(.easeInOut(duration: spec.duration)) {
                drawerContentPresented = false
            }
            scheduleDrawerCollapseCleanup(delaySec: spec.duration + 0.02, resetProgress: true)
        } else {
            withAnimation(.timingCurve(0.32, 0, 0.2, 1, duration: spec.duration)) {
                drawerRevealProgress = 0.0
                drawerKineticProgress = 0.0
                drawerContentPresented = false
            }
            scheduleDrawerCollapseCleanup(delaySec: spec.duration + 0.03, resetProgress: false)
        }
    }

    private func scheduleDrawerCollapseCleanup(delaySec: Double, resetProgress: Bool) {
        let delayNs = UInt64(delaySec * 1_000_000_000)
        drawerCollapseTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled, !isDrawerExpanded else { return }
            if resetProgress {
                drawerRevealProgress = 0.0
                drawerKineticProgress = 0.0
            }
            renderDrawerShell = false
        }
    }
}
