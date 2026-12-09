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
    let shellHeight: CGFloat
    let contentHeight: CGFloat
    let cornerRadius: CGFloat
    let needsScrollFallback: Bool
    let isPresented: Bool
    let reduceMotion: Bool
    let onDismissByBarTap: () -> Void

    @State private var hoveredContextCategory: ContextCompositionCategory?
    @State private var isContextTrackHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let dividerColor = ComposerStatusBarSharedStyle.dividerColor(isDarkBackdrop: isDarkBackdrop)
        let fillColor = CompactGlassCardStyle.fillColor(intensity: intensity, isDarkBackdrop: isDarkBackdrop)

        VStack(spacing: 0) {
            scrollableOrDirectBody(dividerColor: dividerColor)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .contentShape(Rectangle())
                // 抽屉内容区拦截点击防止穿透收起；仅底缘状态条与抽屉外部失焦触发收起
                .onTapGesture {}

            Rectangle()
                .fill(dividerColor)
                .frame(height: 0.5)

            ComposerStatusBarDrawerFooterBar(
                displayModel: barDisplayModel,
                motionStyle: motionStyle,
                isDarkBackdrop: isDarkBackdrop,
                onTap: onDismissByBarTap
            )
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
        .overlay(alignment: .topLeading) {
            if isPresented,
               drawerModel.context.hasComposition,
               isContextTrackHovered || hoveredContextCategory != nil {
                ComposerStatusBarContextTooltipCard(
                    context: drawerModel.context,
                    hoveredCategory: hoveredContextCategory,
                    isDarkBackdrop: isDarkBackdrop
                )
                .padding(.top, 110)
                .padding(.horizontal, 14)
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.14), value: isContextTrackHovered)
        .animation(.easeOut(duration: 0.14), value: hoveredContextCategory)
        .onChange(of: isPresented) { _, presented in
            if !presented {
                isContextTrackHovered = false
                hoveredContextCategory = nil
            }
        }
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
    private func scrollableOrDirectBody(dividerColor: Color) -> some View {
        if needsScrollFallback {
            ScrollView(.vertical) {
                drawerSections(dividerColor: dividerColor)
            }
            .scrollIndicators(.hidden)
        } else {
            drawerSections(dividerColor: dividerColor)
        }
    }

    private func drawerSections(dividerColor: Color) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            ComposerStatusBarDrawerHeaderRow(
                header: drawerModel.header,
                motionStyle: motionStyle,
                isDarkBackdrop: isDarkBackdrop
            )
            .staggeredDrawerAppear(isPresented: isPresented, delay: 0.03, reduceMotion: reduceMotion)

            ComposerStatusBarDrawerContextBand(
                context: drawerModel.context,
                isDarkBackdrop: isDarkBackdrop,
                hoveredCategory: $hoveredContextCategory,
                isTrackHovered: $isContextTrackHovered
            )
            .staggeredDrawerAppear(isPresented: isPresented, delay: 0.05, reduceMotion: reduceMotion)

            Rectangle()
                .fill(dividerColor)
                .frame(height: 0.5)

            ComposerStatusBarDrawerSummaryColumns(
                quota5h: drawerModel.quota5h,
                quotaWeekly: drawerModel.quotaWeekly,
                speed: drawerModel.speed,
                isDarkBackdrop: isDarkBackdrop
            )
            .staggeredDrawerAppear(isPresented: isPresented, delay: 0.08, reduceMotion: reduceMotion)

            if let diagnostics = drawerModel.contextDiagnostics {
                Rectangle()
                    .fill(dividerColor)
                    .frame(height: 0.5)

                ComposerStatusBarDrawerDiagnosticsRow(
                    diagnostics: diagnostics,
                    isDarkBackdrop: isDarkBackdrop
                )
                .staggeredDrawerAppear(isPresented: isPresented, delay: 0.11, reduceMotion: reduceMotion)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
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

private extension View {
    @ViewBuilder
    func applyDrawerSingleClearGlass(cornerRadius: CGFloat) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(
                .clear,
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
        } else {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            self.background(.ultraThinMaterial, in: shape)
        }
    }

    func staggeredDrawerAppear(
        isPresented: Bool,
        delay: Double,
        reduceMotion: Bool
    ) -> some View {
        let animation: Animation = reduceMotion
            ? .easeInOut(duration: AgyMotion.statusBarDrawerReduceMotionDuration)
            : (isPresented
                ? .easeOut(duration: 0.18).delay(delay)
                : .easeOut(duration: 0.12))
        return self
            .opacity(isPresented ? 1.0 : 0.0)
            .offset(y: (reduceMotion || isPresented) ? 0 : 4)
            .animation(animation, value: isPresented)
    }
}

/// 驱动状态条底缘 ⇄ 一体式展开抽屉 120Hz 同步高度、圆角与屋顶桌宠抬升的舞台容器
struct ComposerStatusBarSurfaceStageView<PetOverlay: View>: View, @MainActor Animatable {
    var drawerRevealProgress: CGFloat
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

    nonisolated var animatableData: CGFloat {
        get { MainActor.assumeIsolated { drawerRevealProgress } }
        set { MainActor.assumeIsolated { drawerRevealProgress = newValue } }
    }

    var body: some View {
        let clampedProgress = min(1.0, max(0.0, drawerRevealProgress))
        let currentHeight: CGFloat = reduceMotion
            ? (drawerContentPresented ? expandedHeight : collapsedHeight)
            : (collapsedHeight + (expandedHeight - collapsedHeight) * clampedProgress)
        let currentRadius = displayModel.style.cornerRadius
            + (ComposerStatusBarDrawerLayoutPlanner.expandedCornerRadius - displayModel.style.cornerRadius)
            * clampedProgress
        let drawerOpacity: Double = reduceMotion
            ? (drawerContentPresented ? 1.0 : 0.0)
            : Double(min(1.0, max(0.0, clampedProgress * 3.5)))
        let collapsedBarOpacity: Double = reduceMotion
            ? (drawerContentPresented ? 0.0 : 1.0)
            : (renderDrawerShell ? max(0.0, 1.0 - Double(clampedProgress) * 2.5) : 1.0)

        ZStack(alignment: .bottom) {
            if !renderDrawerShell || collapsedBarOpacity > 0.01 {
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
                    onHoverChange: onHoverChange,
                    onTogglePanel: onToggle
                )
                .frame(height: collapsedHeight)
                .opacity(collapsedBarOpacity)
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
                    shellHeight: reduceMotion ? expandedHeight : max(collapsedHeight, currentHeight),
                    contentHeight: expandedHeight,
                    cornerRadius: reduceMotion
                        ? ComposerStatusBarDrawerLayoutPlanner.expandedCornerRadius
                        : currentRadius,
                    needsScrollFallback: needsDrawerScrollFallback,
                    isPresented: drawerContentPresented,
                    reduceMotion: reduceMotion,
                    onDismissByBarTap: onToggle
                )
                .opacity(drawerOpacity)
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
