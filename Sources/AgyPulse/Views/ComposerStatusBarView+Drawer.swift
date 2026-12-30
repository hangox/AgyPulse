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

/// 驱动状态条底缘 ⇄ 一体式展开抽屉 120Hz 同步高度、圆角与屋顶桌宠抬升的舞台容器
struct ComposerStatusBarSurfaceStageView<PetOverlay: View>: View, @MainActor Animatable {
    var drawerRevealProgress: CGFloat
    var drawerKineticProgress: CGFloat
    let collapsedHeight: CGFloat
    let expandedHeight: CGFloat
    let reduceMotion: Bool
    let renderDrawerShell: Bool
    let drawerContentPresented: Bool
    var appearanceControls: CompanionAppearanceControls?
    let drawerModel: ComposerStatusBarDrawerModel?
    let displayModel: ComposerStatusBarDisplayModel
    let activePlan: ComposerStatusBarSplitPlan?
    let targetProgress: CGFloat
    var dropHoverState: ComposerDropHoverState = .inactive
    let resolvedWidth: CGFloat
    let constrainedWidth: CGFloat?
    let isDarkBackdrop: Bool
    let intensity: LiquidGlassIntensity
    let motionStyle: ComposerStatusBarMotionStyle
    let petBeamSync: ComposerStatusBarPetBeamSync
    let showsExternalShadow: Bool
    var suppressShellBackdrop: Bool = false
    let needsDrawerScrollFallback: Bool
    var inlineUpdatePrompt: AppUpdateInlinePromptSnapshot?
    let isHovered: Bool
    let onHoverChange: (Bool) -> Void
    var onInstallInlineUpdate: (() -> Void)?
    var onDismissInlineUpdate: (() -> Void)?
    let onToggle: (() -> Void)?
    @ViewBuilder let petOverlay: () -> PetOverlay

    nonisolated var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { MainActor.assumeIsolated { AnimatablePair(drawerRevealProgress, drawerKineticProgress) } }
        set {
            MainActor.assumeIsolated {
                drawerRevealProgress = newValue.first
                drawerKineticProgress = newValue.second
            }
        }
    }

    var body: some View {
        let clampedProgress = min(1.0, max(0.0, drawerRevealProgress))
        let clampedKinetic = min(1.0, max(0.0, drawerKineticProgress))
        let currentHeight: CGFloat = reduceMotion
            ? (drawerContentPresented ? expandedHeight : collapsedHeight)
            : (collapsedHeight + (expandedHeight - collapsedHeight) * clampedProgress)
        let currentRadius = displayModel.style.cornerRadius
            + (ComposerStatusBarDrawerLayoutPlanner.expandedCornerRadius - displayModel.style.cornerRadius)
            * clampedProgress
        let activeRadius = reduceMotion
            ? ComposerStatusBarDrawerLayoutPlanner.expandedCornerRadius
            : currentRadius
        let opacities = ComposerStatusBarDrawerMorphPlanner.stageOpacities(
            globalProgress: clampedProgress,
            isPresented: drawerContentPresented,
            reduceMotion: reduceMotion,
            renderDrawerShell: renderDrawerShell
        )
        let kineticMetrics = ComposerStatusBarDrawerKineticPlanner.resolve(
            revealProgress: clampedProgress,
            kineticProgress: clampedKinetic,
            reduceMotion: reduceMotion
        )
        let summaryColumns = ComposerStatusBarDrawerLayoutPlanner.resolveSummaryColumns(
            drawerWidth: resolvedWidth,
            omits5hQuotaColumn: drawerModel?.omits5hQuotaColumn == true
        )
        let resolvableSlots = ComposerStatusBarDrawerMorphPlanner.resolvableMorphSlots(
            displayModel: displayModel,
            needsScrollFallback: needsDrawerScrollFallback,
            shows5hInSummary: summaryColumns.shows5hColumn,
            showsSessionInSummary: summaryColumns.showsSessionColumn,
            showsTodayInSummary: summaryColumns.showsTodayColumn
        )
        let activeHiddenSlots: Set<DrawerMorphSlot> = opacities.isFlightActive ? resolvableSlots : []

        ZStack(alignment: .bottom) {
            if renderDrawerShell {
                ComposerStatusBarMorphSourceProbeView(
                    displayModel: displayModel,
                    isDarkBackdrop: isDarkBackdrop,
                    motionStyle: motionStyle
                )
            }

            if !renderDrawerShell || opacities.collapsedBarOpacity > 0.01 {
                LiquidBridgeAnimatedBarView(
                    progress: targetProgress,
                    displayModel: displayModel,
                    splitPlan: activePlan,
                    dropHoverState: dropHoverState,
                    resolvedWidth: resolvedWidth,
                    constrainedWidth: constrainedWidth,
                    isDarkBackdrop: isDarkBackdrop,
                    intensity: intensity,
                    motionStyle: motionStyle,
                    petBeamSync: petBeamSync,
                    showsExternalShadow: showsExternalShadow,
                    suppressShellBackdrop: suppressShellBackdrop,
                    isHovered: isHovered,
                    hiddenMorphSlots: activeHiddenSlots,
                    inlineUpdatePrompt: inlineUpdatePrompt,
                    onHoverChange: onHoverChange,
                    onTogglePanel: onToggle
                )
                .frame(height: collapsedHeight)
                .opacity(opacities.collapsedBarOpacity)
                .allowsHitTesting(!renderDrawerShell)
            }

            if renderDrawerShell, let drawerModel {
                ComposerStatusBarDrawerView(
                    drawerModel: drawerModel,
                    barDisplayModel: displayModel,
                    dropHoverState: dropHoverState,
                    isDarkBackdrop: isDarkBackdrop,
                    intensity: intensity,
                    motionStyle: motionStyle,
                    showsExternalShadow: showsExternalShadow,
                    drawerWidth: resolvedWidth,
                    shellHeight: reduceMotion ? expandedHeight : max(collapsedHeight, currentHeight),
                    contentHeight: expandedHeight,
                    cornerRadius: activeRadius,
                    needsScrollFallback: needsDrawerScrollFallback,
                    isPresented: drawerContentPresented,
                    stageOpacities: opacities,
                    kineticMetrics: kineticMetrics,
                    hiddenMorphSlots: activeHiddenSlots,
                    appearanceControls: appearanceControls,
                    inlineUpdatePrompt: inlineUpdatePrompt,
                    onInstallInlineUpdate: onInstallInlineUpdate,
                    onDismissInlineUpdate: onDismissInlineUpdate,
                    onDismissByBarTap: onToggle ?? {}
                )
                .opacity(opacities.drawerShellOpacity)
            }
        }
        .overlayPreferenceValue(DrawerMorphAnchorKey.self) { anchors in
            if opacities.isFlightActive, let drawerModel, !activeHiddenSlots.isEmpty {
                ComposerStatusBarDrawerMorphOverlay(
                    anchors: anchors,
                    progress: clampedProgress,
                    activeSlots: activeHiddenSlots,
                    displayModel: displayModel,
                    drawerModel: drawerModel,
                    isDarkBackdrop: isDarkBackdrop
                )
                .clipShape(RoundedRectangle(cornerRadius: activeRadius, style: .continuous))
                .allowsHitTesting(false)
            }
        }
        .frame(width: constrainedWidth)
        .frame(maxWidth: constrainedWidth ?? .infinity)
        .frame(height: currentHeight, alignment: .bottom)
        .overlay(alignment: .topLeading) {
            petOverlay()
        }
    }
}
