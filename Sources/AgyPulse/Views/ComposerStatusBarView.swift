import AgyPulseCore
import SwiftUI

/// Antigravity 输入框正上方 6pt 的动态 Liquid Glass 遥测状态条（支持自定义多行、脚本引擎与 Q 弹水熔断紧致双翼）
struct ComposerStatusBarView: View {
    let viewModel: OverlayViewModel
    var hostWindowID: Int?

    let surface: UnifiedBarSurface

    var body: some View {
        let displayModel = viewModel.statusBarViewState(forHostWindowID: hostWindowID).displayModel
        let drawerModel = viewModel.statusBarDrawerModel(forHostWindowID: hostWindowID)
        let inlineUpdatePrompt = AppUpdateManager.shared.inlineUpdatePrompt
        let isDrawerExpanded = viewModel.isStatusBarDrawerExpanded(forHostWindowID: hostWindowID)
        let drawerMetrics = viewModel.statusBarDrawerMetrics(
            forHostWindowID: hostWindowID,
            hasDiagnostics: drawerModel.hasDiagnostics,
            hasUpdateBanner: inlineUpdatePrompt != nil,
            barHeight: displayModel.computedBarHeight,
            uiScale: displayModel.style.uiScale
        )
        let isDark = viewModel.resolvedComposerStatusBarDarkBackdrop
        let barPrefs = viewModel.resolvedStatusBarPreferences(for: .antigravity)
        let retreat = surface.enabled && (surface.expanded || surface.popup != nil || surface.isFusedPopupActive)
        // 抽屉上屏期间屋顶已退场，避免继续订阅每次流式输出的整份会话快照。
        let hostSnapshot = retreat ? nil : viewModel.snapshot(forHostWindowID: hostWindowID)
        let suppressShellBackdrop = surface.enabled && !surface.compact && surface.isFusedPopupActive

        ComposerStatusBarContentView(
            displayModel: displayModel,
            isDarkBackdrop: isDark,
            motionStyle: barPrefs.statusBarMotionStyle,
            petCompanion: retreat ? .off : barPrefs.statusBarPetCompanion,
            customPet: retreat ? nil : viewModel.activeCustomPet(for: .antigravity),
            petRenderStyle: barPrefs.statusBarPetRenderStyle,
            celebrationStyle: barPrefs.statusBarPetCelebrationStyle,
            aobaiPullMode: barPrefs.aobaiSleighPullMode,
            petScaleMultiplier: CGFloat(barPrefs.statusBarPetScale),
            sessionSwitchToken: viewModel.sessionSwitchToken,
            conversationId: hostSnapshot?.conversationId ?? "",
            streamTps: hostSnapshot?.stats.summary.latestStreamTps ?? 0,
            swarmSession: hostSnapshot?.swarmSession,
            swarmPetsEnabled: barPrefs.statusBarPetSwarmEnabled,
            showsExternalShadow: viewModel.statusBarExternalShadow(forHostWindowID: hostWindowID),
            suppressShellBackdrop: suppressShellBackdrop,
            splitGap: viewModel.statusBarSplitGap(forHostWindowID: hostWindowID),
            dropHoverState: viewModel.statusBarDropHoverState(forHostWindowID: hostWindowID),
            totalBarWidth: (surface.enabled && surface.barRect.width > 40)
                ? surface.barRect.width
                : viewModel.statusBarAvailableWidth(forHostWindowID: hostWindowID),
            petInteractionBridge: viewModel.statusBarPetBridge(forHostWindowID: hostWindowID),
            appearanceControls: CompanionAppearanceControls(viewModel: viewModel, host: .antigravity),
            drawerModel: drawerModel,
            isDrawerExpanded: !surface.enabled && isDrawerExpanded,
            expandedDrawerHeight: drawerMetrics.expandedHeight,
            needsDrawerScrollFallback: drawerMetrics.needsScrollFallback,
            inlineUpdatePrompt: inlineUpdatePrompt,
            onInstallInlineUpdate: {
                viewModel.dismissStatusBarDrawer(forHostWindowID: hostWindowID ?? viewModel.trackedWindow.hostWindowID ?? -1)
                AppCoordinator.shared.checkForUpdates()
            },
            onDismissInlineUpdate: {
                AppUpdateManager.shared.dismissInlineUpdatePrompt()
            },
            onToggleDrawer: surface.enabled ? nil : {
                viewModel.toggleStatusBarDrawer(forHostWindowID: hostWindowID)
            },
            onTogglePanel: surface.enabled ? nil : {
                viewModel.toggleDetailsFromStatusBar(forHostWindowID: hostWindowID)
            }
        )
        .modifier(UnifiedBarHost(
            viewModel: viewModel, surface: surface, model: drawerModel, gap: viewModel.statusBarSplitGap(forHostWindowID: hostWindowID)
        ))
        .environment(\.colorScheme, isDark ? .dark : .light)
        .environment(\.liquidGlassIntensity, barPrefs.glassIntensity)
    }
}

/// 纯数据驱动的状态条视觉卡体（通过单玻璃 LiquidBridgeSplitBarShape 实现 120Hz 水熔断/融合）
struct ComposerStatusBarContentView: View {
    let displayModel: ComposerStatusBarDisplayModel
    let isDarkBackdrop: Bool
    var motionStyle: ComposerStatusBarMotionStyle = .plainLine
    var petCompanion: ComposerStatusBarPetCompanion = .off
    var customPet: CustomPetDefinition?
    var petRenderStyle: ComposerStatusBarPetRenderStyle = .emoji3d
    var celebrationStyle: ComposerStatusBarPetCelebrationStyle = .tieredCeremony
    var aobaiPullMode: AobaiSleighPullMode = .defaultMode
    var petScaleMultiplier: CGFloat = 1.0
    var sessionSwitchToken: Int = 0
    var conversationId: String = ""
    var streamTps: Double = 60.0
    var swarmSession: SwarmSessionSnapshot?
    var swarmPetsEnabled: Bool = false
    var swarmDemoDirectorEnabled: Bool = false
    var showsExternalShadow: Bool = true
    var suppressShellBackdrop: Bool = false
    var splitGap: ComposerStatusBarSplitGap?
    var dropHoverState: ComposerDropHoverState = .inactive
    var totalBarWidth: CGFloat?
    var petInteractionBridge: ComposerStatusBarPetInteractionBridge?
    var onPetInteractionEvent: ((ComposerStatusBarPetInteractionEvent) -> Void)?
    var appearanceControls: CompanionAppearanceControls?
    var drawerModel: ComposerStatusBarDrawerModel?
    var isDrawerExpanded: Bool = false
    var expandedDrawerHeight: CGFloat?
    var needsDrawerScrollFallback: Bool = false
    var inlineUpdatePrompt: AppUpdateInlinePromptSnapshot?
    var onInstallInlineUpdate: (() -> Void)?
    var onDismissInlineUpdate: (() -> Void)?
    var onToggleDrawer: (() -> Void)?
    var onTogglePanel: (() -> Void)?

    @Environment(\.liquidGlassIntensity) var intensity
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @State var isHovered = false
    @State var measuredWidth: CGFloat = 0
    @State var retainedSplitGap: ComposerStatusBarSplitGap?
    @State var clearRetainedGapTask: Task<Void, Never>?
    @State var petBeamSync = ComposerStatusBarPetBeamSync()
    @State var petReactionToken = 0
    @State var renderDrawerShell = false
    @State var drawerRevealProgress: CGFloat = 0
    @State var drawerKineticProgress: CGFloat = 0
    @State var drawerContentPresented = false
    @State var drawerCollapseTask: Task<Void, Never>?

    var body: some View {
        let resolvedWidth = resolveTotalBarWidth()
        let forceMergedBar = isDrawerExpanded || suppressShellBackdrop
        let effectiveSplitGap = forceMergedBar ? nil : splitGap
        let isSplitActive = effectiveSplitGap != nil
        let targetProgress: CGFloat = isSplitActive ? 1.0 : 0.0
        let activeGap = effectiveSplitGap ?? (forceMergedBar ? nil : retainedSplitGap)
        let activePlan = activeGap.map {
            ComposerStatusBarSplitPlanner.planSplit(displayModel: displayModel, barWidth: resolvedWidth, gap: $0)
        }
        let splitTransitionAnimation: Animation = reduceMotion
            ? .easeInOut(duration: 0.14)
            : (isSplitActive
                ? .spring(duration: AgyMotion.statusBarSplitSpringDuration, bounce: AgyMotion.statusBarSplitSpringBounce)
                : .spring(duration: AgyMotion.statusBarMergeSpringDuration, bounce: AgyMotion.statusBarMergeSpringBounce))

        return stageView(
            resolvedWidth: resolvedWidth,
            effectiveSplitGap: effectiveSplitGap,
            activePlan: activePlan,
            targetProgress: targetProgress
        )
        .background {
            // 运行时优先使用求解器给出的宽度，只有没有显式宽度的预览才需要反向测量。
            if resolvedExplicitBarWidth() == nil {
                GeometryReader { geo in
                    Color.clear
                        .onAppear { updateMeasuredWidth(geo.size.width) }
                        .onChange(of: geo.size.width) { _, nextWidth in updateMeasuredWidth(nextWidth) }
                }
            }
        }
        .onAppear {
            if let splitGap, !forceMergedBar { retainedSplitGap = splitGap }
            syncDrawerTransition(expanded: isDrawerExpanded, animated: false)
        }
        .onChange(of: splitGap) { _, nextGap in handleSplitGapChanged(forceMergedBar ? nil : nextGap) }
        .onChange(of: isDrawerExpanded) { _, expanded in
            handleSplitGapChanged((expanded || suppressShellBackdrop) ? nil : splitGap)
            syncDrawerTransition(expanded: expanded, animated: true)
        }
        .onChange(of: suppressShellBackdrop) { _, suppressed in
            handleSplitGapChanged((isDrawerExpanded || suppressed) ? nil : splitGap)
        }
        .onDisappear {
            clearRetainedGapTask?.cancel(); clearRetainedGapTask = nil
            drawerCollapseTask?.cancel(); drawerCollapseTask = nil
        }
        .animation(splitTransitionAnimation, value: targetProgress)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: showsExternalShadow)
        .help(isDrawerExpanded ? "" : resolvedTooltipText)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L10n.tr("反反重力条输入框状态条", en: "AgyPulse Composer Status Bar"))
    }

    private func stageView(
        resolvedWidth: CGFloat,
        effectiveSplitGap: ComposerStatusBarSplitGap?,
        activePlan: ComposerStatusBarSplitPlan?,
        targetProgress: CGFloat
    ) -> some View {
        let effectivePetScale = DropletDisplayPreferences.resolvedEffectivePetScale(
            statusBarScale: Double(displayModel.style.uiScale),
            petScale: Double(petScaleMultiplier)
        )
        let roofHeight = ComposerStatusBarLayoutCalculator.petRoofHeight(forScale: Double(effectivePetScale))
        let collapsedHeight = displayModel.computedBarHeight
        let resolvedExpandedHeight = max(collapsedHeight, expandedDrawerHeight ?? collapsedHeight)
        let isCriticalContext = displayModel.segments.contains { $0.id == "context" && $0.tone == .critical }
        let toggleAction: (() -> Void)? = (onToggleDrawer != nil || onTogglePanel != nil) ? { handleBarToggle() } : nil

        return ComposerStatusBarSurfaceStageView(
            drawerRevealProgress: drawerRevealProgress,
            drawerKineticProgress: drawerKineticProgress,
            collapsedHeight: collapsedHeight,
            expandedHeight: resolvedExpandedHeight,
            reduceMotion: reduceMotion,
            renderDrawerShell: renderDrawerShell,
            drawerContentPresented: drawerContentPresented,
            appearanceControls: appearanceControls,
            drawerModel: drawerModel,
            displayModel: displayModel,
            activePlan: activePlan,
            targetProgress: targetProgress,
            dropHoverState: dropHoverState,
            resolvedWidth: resolvedWidth,
            constrainedWidth: resolvedExplicitBarWidth(),
            isDarkBackdrop: isDarkBackdrop,
            intensity: intensity,
            motionStyle: motionStyle,
            petBeamSync: petBeamSync,
            showsExternalShadow: showsExternalShadow,
            suppressShellBackdrop: suppressShellBackdrop,
            needsDrawerScrollFallback: needsDrawerScrollFallback,
            inlineUpdatePrompt: inlineUpdatePrompt,
            isHovered: isHovered,
            onHoverChange: { hovering in withAnimation(.easeOut(duration: 0.14)) { isHovered = hovering } },
            onInstallInlineUpdate: onInstallInlineUpdate,
            onDismissInlineUpdate: onDismissInlineUpdate,
            onToggle: toggleAction,
            petOverlay: {
                drawerPetOverlay(
                    effectivePetScale: effectivePetScale,
                    roofHeight: roofHeight,
                    collapsedHeight: collapsedHeight,
                    effectiveSplitGap: effectiveSplitGap,
                    isCriticalContext: isCriticalContext
                )
            }
        )
    }

    private func handleBarToggle() {
        if let onToggleDrawer {
            onToggleDrawer()
            return
        }
        if petCompanion.isEnabled || customPet != nil { petReactionToken &+= 1 }
        onTogglePanel?()
    }

    private func handleSplitGapChanged(_ nextGap: ComposerStatusBarSplitGap?) {
        clearRetainedGapTask?.cancel()
        clearRetainedGapTask = nil
        if let nextGap {
            retainedSplitGap = nextGap
            return
        }
        if reduceMotion {
            retainedSplitGap = nil
            return
        }
        let delayNs = UInt64((AgyMotion.statusBarMergeSpringDuration + 0.12) * 1_000_000_000)
        clearRetainedGapTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled else { return }
            clearRetainedGapTask = nil
            if splitGap == nil {
                retainedSplitGap = nil
            }
        }
    }

    private func resolvedExplicitBarWidth() -> CGFloat? {
        guard let totalBarWidth, totalBarWidth > 40 else {
            return nil
        }
        return min(totalBarWidth, displayModel.style.maxWidth)
    }

    private func resolveTotalBarWidth() -> CGFloat {
        if let explicit = resolvedExplicitBarWidth() {
            return explicit
        }
        if measuredWidth > 40 {
            return measuredWidth
        }
        return min(displayModel.style.maxWidth, 780)
    }

    private var resolvedTooltipText: String {
        guard let prompt = inlineUpdatePrompt else {
            return displayModel.tooltipText
        }
        if displayModel.tooltipText.isEmpty {
            return prompt.tooltipText
        }
        return "\(displayModel.tooltipText)\n\(prompt.tooltipText)"
    }

    private func updateMeasuredWidth(_ width: CGFloat) {
        guard width > 40, abs(measuredWidth - width) > 0.5 else { return }
        measuredWidth = width
    }
}

/// 驱动水熔断 Animatable 进度（0.0 完整单条 ⇄ 1.0 紧致双翼）的单玻璃宿主视图
struct LiquidBridgeAnimatedBarView: View, @MainActor Animatable {
    var progress: CGFloat
    let displayModel: ComposerStatusBarDisplayModel
    let splitPlan: ComposerStatusBarSplitPlan?
    var dropHoverState: ComposerDropHoverState = .inactive
    let resolvedWidth: CGFloat
    let constrainedWidth: CGFloat?
    let isDarkBackdrop: Bool
    let intensity: LiquidGlassIntensity
    let motionStyle: ComposerStatusBarMotionStyle
    let petBeamSync: ComposerStatusBarPetBeamSync
    let showsExternalShadow: Bool
    var suppressShellBackdrop: Bool = false
    let isHovered: Bool
    let hiddenMorphSlots: Set<DrawerMorphSlot>
    var inlineUpdatePrompt: AppUpdateInlinePromptSnapshot?
    let onHoverChange: (Bool) -> Void
    let onTogglePanel: (() -> Void)?

    nonisolated var animatableData: CGFloat {
        get { MainActor.assumeIsolated { progress } }
        set { MainActor.assumeIsolated { progress = newValue } }
    }

    var body: some View {
        let style = displayModel.style
        let gapCenterX = splitPlan?.gap.gapCenterXInBar ?? (resolvedWidth * 0.5)
        let gapHalfWidth = splitPlan?.gap.gapHalfWidth ?? (ComposerStatusBarSplitPlanner.minGapWidth * 0.5)
        let effectiveProgress = splitPlan != nil ? progress : 0
        let shape = LiquidBridgeSplitBarShape(
            progress: effectiveProgress,
            gapCenterX: gapCenterX,
            gapHalfWidth: gapHalfWidth,
            cornerRadius: style.cornerRadius
        )

        Group {
            if suppressShellBackdrop {
                // 单壳融合期间跳过自身填充、玻璃、描边与外投影，仅渲染透明底上的文字层与热区，确保零双阴影且 0px 位移
                Color.clear
                    .frame(width: constrainedWidth)
                    .frame(minWidth: 0, maxWidth: constrainedWidth ?? .infinity)
                    .frame(height: displayModel.computedBarHeight)
                    .overlay {
                        textOverlayLayer(effectiveProgress: effectiveProgress)
                            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                            .clipped()
                    }
            } else {
                standardBackdropLayer(shape: shape, style: style)
            }
        }
        .contentShape(shape)
        .modifier(OptionalTapGestureModifier(action: onTogglePanel))
        .onHover(perform: onHoverChange)
    }
}

private struct OptionalTapGestureModifier: ViewModifier {
    let action: (() -> Void)?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let action {
            content.onTapGesture(perform: action)
        } else {
            content
        }
    }
}
