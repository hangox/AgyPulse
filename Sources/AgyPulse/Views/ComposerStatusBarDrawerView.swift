import AgyPulseCore
import SwiftUI

/// 一体式无 Tab 液态玻璃状态条展开抽屉（单一 .clear Liquid Glass 壳体、Even-Odd 中心挖空投影、零盒中盒）
struct ComposerStatusBarDrawerView: View {
    let drawerModel: ComposerStatusBarDrawerModel
    let barDisplayModel: ComposerStatusBarDisplayModel
    let isDarkBackdrop: Bool
    let intensity: LiquidGlassIntensity
    let motionStyle: ComposerStatusBarMotionStyle
    let showsExternalShadow: Bool
    let drawerWidth: CGFloat
    let shellHeight: CGFloat
    let contentHeight: CGFloat
    let cornerRadius: CGFloat
    let needsScrollFallback: Bool
    let isPresented: Bool
    let stageOpacities: DrawerMorphStageOpacities
    let kineticMetrics: DrawerKineticMetrics
    let hiddenMorphSlots: Set<DrawerMorphSlot>
    let onDismissByBarTap: () -> Void

    @State var hoveredContextCategory: ContextCompositionCategory?
    @State var isContextTrackHovered = false
    @State var tooltipHoverMachine = DrawerTooltipHoverStateMachine()
    @State var tooltipDismissTask: Task<Void, Never>?
    @State private var measuredBodyHeight: CGFloat = 0

    var body: some View {
        let summaryColumns = ComposerStatusBarDrawerLayoutPlanner.resolveSummaryColumns(
            drawerWidth: drawerWidth,
            omits5hQuotaColumn: drawerModel.omits5hQuotaColumn
        )
        let showsSessionColumn = summaryColumns.showsSessionColumn
        let showsTodayColumn = summaryColumns.showsTodayColumn
        let footerHeight = ComposerStatusBarDrawerLayoutPlanner.footerBarHeight(forUIScale: barDisplayModel.style.uiScale)
        let effectiveNeedsScroll = needsScrollFallback || (measuredBodyHeight > max(0, contentHeight - footerHeight - 0.5) + 1.0)
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let dividerColor = ComposerStatusBarSharedStyle.dividerColor(isDarkBackdrop: isDarkBackdrop)
        let fillColor = CompactGlassCardStyle.fillColor(intensity: intensity, isDarkBackdrop: isDarkBackdrop)
        let fallbackSessionSegment: ComposerStatusBarSegment? = (
            !showsSessionColumn && drawerModel.session.hasData
        )
            ? ComposerStatusBarSegment(
                id: "session",
                label: L10n.tr("会话", en: "Sess"),
                value: drawerModel.session.totalTokensText,
                tone: .neutral
            )
            : nil
        let fallbackTodaySegment: ComposerStatusBarSegment? = (
            !showsTodayColumn && (drawerModel.today.hasData || drawerModel.today.isShowingYesterdayFallback)
        )
            ? ComposerStatusBarSegment(
                id: "today",
                label: drawerModel.today.isShowingYesterdayFallback
                    ? L10n.tr("昨日", en: "Yest")
                    : L10n.tr("今日", en: "Today"),
                value: drawerModel.today.totalTokensText,
                tone: .neutral
            )
            : nil

        VStack(spacing: 0) {
            scrollableOrDirectBody(
                dividerColor: dividerColor,
                summaryColumns: summaryColumns,
                useScrollFallback: effectiveNeedsScroll
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .contentShape(Rectangle())
                // 抽屉内容区拦截点击防止穿透收起；仅底缘状态条与抽屉外部失焦触发收起
                .onTapGesture {}

            Rectangle()
                .fill(dividerColor)
                .frame(height: 0.5)
                .scaleEffect(x: max(0.001, kineticMetrics.horizontalDividerScale), y: 1, anchor: .center)
                .opacity(stageOpacities.footerOpacity)

            ComposerStatusBarDrawerFooterBar(
                displayModel: barDisplayModel,
                isDarkBackdrop: isDarkBackdrop,
                showsSessionInSummary: showsSessionColumn,
                showsTodayInSummary: showsTodayColumn,
                fallbackSessionSegment: fallbackSessionSegment,
                fallbackTodaySegment: fallbackTodaySegment,
                onSessionHoverChange: { hovering in
                    handleTriggerHover(.session, isHovered: hovering)
                },
                onTodayHoverChange: { hovering in
                    handleTriggerHover(.today, isHovered: hovering)
                },
                handleScale: kineticMetrics.footerHandleScale,
                onTap: onDismissByBarTap
            )
            .opacity(stageOpacities.footerOpacity)
        }
        .frame(height: contentHeight, alignment: .bottom)
        .frame(height: shellHeight, alignment: .bottom)
        .frame(maxWidth: .infinity)
        .background(shape.fill(fillColor))
        .overlay(alignment: .top) {
            topCatchlightEdge(shape: shape)
        }
        .clipShape(shape)
        .applyDrawerSingleClearGlass(cornerRadius: cornerRadius)
        .applyDrawerTooltipOverlays(
            drawerModel: drawerModel,
            isPresented: isPresented,
            isDarkBackdrop: isDarkBackdrop,
            hover: DrawerTooltipHoverState(
                activeTooltip: tooltipHoverMachine.activeTooltip,
                hoveredContextCategory: hoveredContextCategory,
                onCardHover: handleCardHover
            )
        )
        .animation(.easeOut(duration: 0.14), value: tooltipHoverMachine.activeTooltip)
        .animation(.easeOut(duration: 0.14), value: hoveredContextCategory)
        .onChange(of: isContextTrackHovered || hoveredContextCategory != nil) { _, hovered in
            handleTriggerHover(.context, isHovered: hovered)
        }
        .onChange(of: isPresented) { _, presented in
            if !presented { resetTooltipHover() }
        }
        .onDisappear { resetTooltipHover() }
        .overlay {
            shape
                .strokeBorder(
                    CompactGlassCardStyle.fresnelBorderGradient(isDarkBackdrop: isDarkBackdrop, isHovered: false),
                    lineWidth: 0.75
                )
                .allowsHitTesting(false)
        }
        .background {
            if showsExternalShadow {
                CompactCardExternalShadowLayer(
                    cornerRadius: cornerRadius,
                    isDarkBackdrop: isDarkBackdrop,
                    profile: .standard
                )
            }
        }
    }

    @ViewBuilder
    private func scrollableOrDirectBody(
        dividerColor: Color,
        summaryColumns: SummaryColumnVisibility,
        useScrollFallback: Bool
    ) -> some View {
        if useScrollFallback {
            ScrollView(.vertical) {
                drawerSections(dividerColor: dividerColor, summaryColumns: summaryColumns)
            }
            .scrollIndicators(.hidden)
        } else {
            drawerSections(dividerColor: dividerColor, summaryColumns: summaryColumns)
        }
    }

    private func drawerSections(
        dividerColor: Color,
        summaryColumns: SummaryColumnVisibility
    ) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            ComposerStatusBarDrawerHeaderRow(
                header: drawerModel.header, motionStyle: motionStyle,
                isDarkBackdrop: isDarkBackdrop, hiddenMorphSlots: hiddenMorphSlots
            )
            .opacity(stageOpacities.headerOpacity)

            ComposerStatusBarDrawerContextBand(
                context: drawerModel.context, isDarkBackdrop: isDarkBackdrop,
                kineticMetrics: kineticMetrics, hiddenMorphSlots: hiddenMorphSlots,
                hoveredCategory: $hoveredContextCategory, isTrackHovered: $isContextTrackHovered
            )
            .opacity(stageOpacities.contextOpacity)

            drawerHorizontalDivider(color: dividerColor)
                .opacity(stageOpacities.summaryOpacity)

            ComposerStatusBarDrawerSummaryColumns(
                quota5h: drawerModel.quota5h, quotaWeekly: drawerModel.quotaWeekly,
                speed: drawerModel.speed, session: drawerModel.session, today: drawerModel.today,
                summaryColumns: summaryColumns,
                isDarkBackdrop: isDarkBackdrop, kineticMetrics: kineticMetrics,
                hiddenMorphSlots: hiddenMorphSlots,
                isSessionHovered: tooltipTriggerBinding(for: .session),
                isTodayHovered: tooltipTriggerBinding(for: .today),
                isWeeklyHovered: tooltipTriggerBinding(for: .weekly)
            )
            .opacity(stageOpacities.summaryOpacity)

            if let diagnostics = drawerModel.contextDiagnostics {
                drawerHorizontalDivider(color: dividerColor)
                    .opacity(stageOpacities.diagnosticsOpacity)

                ComposerStatusBarDrawerDiagnosticsRow(
                    diagnostics: diagnostics, isDarkBackdrop: isDarkBackdrop, kineticMetrics: kineticMetrics
                )
                .opacity(stageOpacities.diagnosticsOpacity)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background {
            GeometryReader { geo in
                Color.clear
                    .onAppear { updateMeasuredBodyHeight(geo.size.height) }
                    .onChange(of: geo.size.height) { _, nextHeight in updateMeasuredBodyHeight(nextHeight) }
            }
        }
    }

    private func updateMeasuredBodyHeight(_ height: CGFloat) {
        if height > 1, abs(measuredBodyHeight - height) > 0.5 { measuredBodyHeight = height }
    }

    private func drawerHorizontalDivider(color: Color) -> some View {
        Rectangle()
            .fill(color)
            .frame(height: 0.5)
            .scaleEffect(x: max(0.001, kineticMetrics.horizontalDividerScale), y: 1, anchor: .center)
    }

    private func topCatchlightEdge(shape: RoundedRectangle) -> some View {
        let topGlow = isDarkBackdrop
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.06)
            : Color.white.opacity(0.28)
        return LinearGradient(
            colors: [topGlow, Color.clear],
            startPoint: .topLeading,
            endPoint: .bottom
        )
        .frame(height: 32)
        .clipShape(shape)
        .allowsHitTesting(false)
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
    let drawerModel: ComposerStatusBarDrawerModel?
    let displayModel: ComposerStatusBarDisplayModel
    let activePlan: ComposerStatusBarSplitPlan?
    let targetProgress: CGFloat
    let resolvedWidth: CGFloat
    let constrainedWidth: CGFloat?
    let isDarkBackdrop: Bool
    let intensity: LiquidGlassIntensity
    let motionStyle: ComposerStatusBarMotionStyle
    let petBeamSync: ComposerStatusBarPetBeamSync
    let showsExternalShadow: Bool
    let needsDrawerScrollFallback: Bool
    let isHovered: Bool
    let onHoverChange: (Bool) -> Void
    let onToggle: () -> Void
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
                    resolvedWidth: resolvedWidth,
                    constrainedWidth: constrainedWidth,
                    isDarkBackdrop: isDarkBackdrop,
                    intensity: intensity,
                    motionStyle: motionStyle,
                    petBeamSync: petBeamSync,
                    showsExternalShadow: showsExternalShadow,
                    isHovered: isHovered,
                    hiddenMorphSlots: activeHiddenSlots,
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
                    onDismissByBarTap: onToggle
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
