import AgyPulseCore
import SwiftUI

/// Antigravity 输入框正上方 6pt 的动态 Liquid Glass 遥测状态条（支持自定义多行、脚本引擎与 Q 弹水熔断紧致双翼）
struct ComposerStatusBarView: View {
    let viewModel: OverlayViewModel
    var hostWindowID: Int?

    var body: some View {
        let hostSnapshot = viewModel.snapshot(forHostWindowID: hostWindowID)
        let displayModel = viewModel.statusBarViewState(forHostWindowID: hostWindowID).displayModel
        let isDark = viewModel.resolvedComposerStatusBarDarkBackdrop
        let petCompanion = viewModel.dropletPreferences.statusBarPetCompanion
        let isPetEnabled = petCompanion.isEnabled || viewModel.activeCustomPet != nil
        let bleed = ComposerStatusBarLayoutCalculator.panelShadowBleed
        let statusBarScale = viewModel.dropletPreferences.statusBarScale
        let petScale = viewModel.dropletPreferences.statusBarPetScale
        let effectivePetScale = DropletDisplayPreferences.resolvedEffectivePetScale(
            statusBarScale: statusBarScale,
            petScale: petScale
        )
        let extraTop = isPetEnabled
            ? ComposerStatusBarLayoutCalculator.petRoofExtraBleed(forScale: Double(effectivePetScale))
            : 0

        ComposerStatusBarContentView(
            displayModel: displayModel,
            isDarkBackdrop: isDark,
            motionStyle: viewModel.dropletPreferences.statusBarMotionStyle,
            petCompanion: petCompanion,
            customPet: viewModel.activeCustomPet,
            petRenderStyle: viewModel.dropletPreferences.statusBarPetRenderStyle,
            celebrationStyle: viewModel.dropletPreferences.statusBarPetCelebrationStyle,
            aobaiPullMode: viewModel.dropletPreferences.aobaiSleighPullMode,
            petScaleMultiplier: CGFloat(petScale),
            sessionSwitchToken: viewModel.sessionSwitchToken,
            conversationId: hostSnapshot.conversationId,
            streamTps: hostSnapshot.stats.summary.latestStreamTps,
            showsExternalShadow: viewModel.statusBarExternalShadow(forHostWindowID: hostWindowID),
            splitGap: viewModel.statusBarSplitGap(forHostWindowID: hostWindowID),
            totalBarWidth: viewModel.statusBarAvailableWidth(forHostWindowID: hostWindowID),
            petInteractionBridge: viewModel.statusBarPetBridge(forHostWindowID: hostWindowID),
            onTogglePanel: {
                viewModel.toggleDetailsFromStatusBar(forHostWindowID: hostWindowID)
            }
        )
        .padding(.top, bleed + extraTop)
        .padding(.leading, bleed)
        .padding(.trailing, bleed)
        .padding(.bottom, bleed)
        .environment(\.colorScheme, isDark ? .dark : .light)
        .environment(\.liquidGlassIntensity, viewModel.dropletPreferences.glassIntensity)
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
    var showsExternalShadow: Bool = true
    var splitGap: ComposerStatusBarSplitGap?
    var totalBarWidth: CGFloat?
    var petInteractionBridge: ComposerStatusBarPetInteractionBridge?
    var onPetInteractionEvent: ((ComposerStatusBarPetInteractionEvent) -> Void)?
    var onTogglePanel: (() -> Void)?

    @Environment(\.liquidGlassIntensity) private var intensity
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @State private var isHovered = false
    @State private var measuredWidth: CGFloat = 0
    @State private var retainedSplitGap: ComposerStatusBarSplitGap?
    @State private var clearRetainedGapTask: Task<Void, Never>?
    @State private var petBeamSync = ComposerStatusBarPetBeamSync()
    @State private var petReactionToken = 0

    var body: some View {
        let resolvedWidth = resolveTotalBarWidth()
        let isSplitActive = splitGap != nil
        let targetProgress: CGFloat = isSplitActive ? 1.0 : 0.0
        let activeGap = splitGap ?? retainedSplitGap
        let activePlan = activeGap.map {
            ComposerStatusBarSplitPlanner.planSplit(
                displayModel: displayModel,
                barWidth: resolvedWidth,
                gap: $0
            )
        }
        let splitTransitionAnimation: Animation = reduceMotion
            ? .easeInOut(duration: 0.14)
            : (isSplitActive
                ? .spring(duration: AgyMotion.statusBarSplitSpringDuration, bounce: AgyMotion.statusBarSplitSpringBounce)
                : .spring(duration: AgyMotion.statusBarMergeSpringDuration, bounce: AgyMotion.statusBarMergeSpringBounce))

        let uiScale = displayModel.style.uiScale
        let effectivePetScale = DropletDisplayPreferences.resolvedEffectivePetScale(
            statusBarScale: Double(uiScale),
            petScale: Double(petScaleMultiplier)
        )
        let roofHeight = ComposerStatusBarLayoutCalculator.petRoofHeight(forScale: Double(effectivePetScale))
        let constrainedWidth = resolvedExplicitBarWidth()
        let isCriticalContext = displayModel.segments.contains { $0.id == "context" && $0.tone == .critical }

        return LiquidBridgeAnimatedBarView(
            progress: targetProgress,
            displayModel: displayModel,
            splitPlan: activePlan,
            resolvedWidth: resolvedWidth,
            constrainedWidth: constrainedWidth,
            isDarkBackdrop: isDarkBackdrop,
            intensity: intensity,
            motionStyle: motionStyle,
            petBeamSync: petBeamSync,
            showsExternalShadow: showsExternalShadow,
            isHovered: isHovered,
            onHoverChange: { hovering in
                withAnimation(.easeOut(duration: 0.14)) {
                    isHovered = hovering
                }
            },
            onTogglePanel: {
                if petCompanion.isEnabled || customPet != nil {
                    petReactionToken &+= 1
                }
                onTogglePanel?()
            }
        )
        .frame(width: constrainedWidth)
        .frame(maxWidth: constrainedWidth ?? .infinity)
        .frame(height: displayModel.computedBarHeight)
        .overlay(alignment: .topLeading) {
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
                    splitGap: splitGap,
                    roofHeight: roofHeight,
                    reactionToken: petReactionToken,
                    sessionSwitchToken: sessionSwitchToken,
                    conversationId: conversationId,
                    petBeamSync: petBeamSync,
                    interactionBridge: petInteractionBridge,
                    onInteractionEvent: onPetInteractionEvent
                )
                .frame(height: roofHeight + displayModel.computedBarHeight)
                .offset(y: -roofHeight)
            }
        }
        .background {
            GeometryReader { geo in
                Color.clear
                    .onAppear { updateMeasuredWidth(geo.size.width) }
                    .onChange(of: geo.size.width) { _, nextWidth in
                        updateMeasuredWidth(nextWidth)
                    }
            }
        }
        .onAppear {
            if let splitGap {
                retainedSplitGap = splitGap
            }
        }
        .onChange(of: splitGap) { _, nextGap in
            handleSplitGapChanged(nextGap)
        }
        .onDisappear {
            clearRetainedGapTask?.cancel()
            clearRetainedGapTask = nil
        }
        .animation(splitTransitionAnimation, value: targetProgress)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: showsExternalShadow)
        .help(displayModel.tooltipText)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L10n.tr("AgyPulse 输入框状态条", en: "AgyPulse Composer Status Bar"))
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
    let resolvedWidth: CGFloat
    let constrainedWidth: CGFloat?
    let isDarkBackdrop: Bool
    let intensity: LiquidGlassIntensity
    let motionStyle: ComposerStatusBarMotionStyle
    let petBeamSync: ComposerStatusBarPetBeamSync
    let showsExternalShadow: Bool
    let isHovered: Bool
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

        ZStack {
            shape.fill(resolvedFillColor(style: style))
            if let tintFill = resolvedTintOverlay(style: style) {
                shape.fill(tintFill)
            }

            ComposerStatusBarGlowOverlayView(
                activityState: displayModel.activityState,
                motionStyle: motionStyle,
                isDarkBackdrop: isDarkBackdrop,
                cornerRadius: style.cornerRadius,
                petBeamSync: petBeamSync
            )

            pinchHighlightLayer(in: shape)
        }
        .frame(width: constrainedWidth)
        .frame(minWidth: 0, maxWidth: constrainedWidth ?? .infinity)
        .frame(height: displayModel.computedBarHeight)
        // 文字层通过 overlay 叠加并用受限容器裁剪，彻底避免内部 fixedSize 把外层形状撑破面板边界切平圆角
        .overlay {
            textOverlayLayer(effectiveProgress: effectiveProgress)
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
        }
        .clipShape(shape)
        .applyLiquidBridgeGlassEffect(shape: shape, useRegular: intensity == .regular)
        .overlay {
            shape
                .stroke(resolvedBorderGradient(style: style), lineWidth: isHovered ? 0.75 : 0.5)
                .clipShape(shape)
        }
        .background {
            if showsExternalShadow {
                LiquidBridgeExternalShadowLayer(shape: shape, isDarkBackdrop: isDarkBackdrop)
                    .transition(.opacity)
            }
        }
        .contentShape(shape)
        .onTapGesture { onTogglePanel?() }
        .onHover(perform: onHoverChange)
    }
}
