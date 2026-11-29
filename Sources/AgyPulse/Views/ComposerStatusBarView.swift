import AgyPulseCore
import SwiftUI

/// Antigravity 输入框正上方 6pt 的动态 Liquid Glass 遥测状态条（支持自定义多行、脚本引擎与 Q 弹水熔断紧致双翼）
struct ComposerStatusBarView: View {
    let viewModel: OverlayViewModel

    var body: some View {
        let displayModel = viewModel.composerStatusBarState.displayModel
        let isDark = viewModel.resolvedComposerStatusBarDarkBackdrop

        ComposerStatusBarContentView(
            displayModel: displayModel,
            isDarkBackdrop: isDark,
            motionStyle: viewModel.dropletPreferences.statusBarMotionStyle,
            showsExternalShadow: viewModel.showsComposerStatusBarExternalShadow,
            splitGap: viewModel.composerStatusBarSplitGap,
            totalBarWidth: viewModel.composerStatusBarAvailableWidth,
            onTogglePanel: {
                viewModel.toggleDetailsFromStatusBar()
            }
        )
        .padding(ComposerStatusBarLayoutCalculator.panelShadowBleed)
        .environment(\.colorScheme, isDark ? .dark : .light)
        .environment(\.liquidGlassIntensity, viewModel.dropletPreferences.glassIntensity)
    }
}

/// 纯数据驱动的状态条视觉卡体（通过单玻璃 LiquidBridgeSplitBarShape 实现 120Hz 水熔断/融合）
struct ComposerStatusBarContentView: View {
    let displayModel: ComposerStatusBarDisplayModel
    let isDarkBackdrop: Bool
    var motionStyle: ComposerStatusBarMotionStyle = .plainLine
    var showsExternalShadow: Bool = true
    var splitGap: ComposerStatusBarSplitGap?
    var totalBarWidth: CGFloat?
    var onTogglePanel: (() -> Void)?

    @Environment(\.liquidGlassIntensity) private var intensity
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @State private var isHovered = false
    @State private var measuredWidth: CGFloat = 0
    @State private var retainedSplitGap: ComposerStatusBarSplitGap?
    @State private var clearRetainedGapTask: Task<Void, Never>?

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

        LiquidBridgeAnimatedBarView(
            progress: targetProgress,
            displayModel: displayModel,
            splitPlan: activePlan,
            resolvedWidth: resolvedWidth,
            isDarkBackdrop: isDarkBackdrop,
            intensity: intensity,
            motionStyle: motionStyle,
            showsExternalShadow: showsExternalShadow,
            isHovered: isHovered,
            onHoverChange: { hovering in
                withAnimation(.easeOut(duration: 0.14)) {
                    isHovered = hovering
                }
            },
            onTogglePanel: onTogglePanel
        )
        .frame(maxWidth: .infinity)
        .frame(height: displayModel.computedBarHeight)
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

    private func resolveTotalBarWidth() -> CGFloat {
        if measuredWidth > 40 {
            return measuredWidth
        }
        if let totalBarWidth, totalBarWidth > 40 {
            return totalBarWidth
        }
        return displayModel.style.maxWidth
    }

    private func updateMeasuredWidth(_ width: CGFloat) {
        guard width > 40, abs(measuredWidth - width) > 0.5 else { return }
        measuredWidth = width
    }
}

/// 驱动水熔断 Animatable 进度（0.0 完整单条 ⇄ 1.0 紧致双翼）的单玻璃宿主视图
private struct LiquidBridgeAnimatedBarView: View, @MainActor Animatable {
    var progress: CGFloat
    let displayModel: ComposerStatusBarDisplayModel
    let splitPlan: ComposerStatusBarSplitPlan?
    let resolvedWidth: CGFloat
    let isDarkBackdrop: Bool
    let intensity: LiquidGlassIntensity
    let motionStyle: ComposerStatusBarMotionStyle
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
                cornerRadius: style.cornerRadius
            )

            pinchHighlightLayer(in: shape)
            textOverlayLayer(effectiveProgress: effectiveProgress)
        }
        .frame(maxWidth: .infinity)
        .frame(height: displayModel.computedBarHeight)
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

private extension LiquidBridgeAnimatedBarView {
    @ViewBuilder
    func pinchHighlightLayer(in shape: LiquidBridgeSplitBarShape) -> some View {
        GeometryReader { geo in
            let rect = CGRect(origin: .zero, size: geo.size)
            if let line = LiquidBridgeSplitBarShape.pinchHighlight(
                in: rect,
                progress: shape.progress,
                gapCenterX: shape.gapCenterX,
                gapHalfWidth: shape.gapHalfWidth,
                fillet: shape.fillet,
                tPinch: shape.tPinch
            ) {
                let highlightColor = isDarkBackdrop
                    ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.85 * line.opacity)
                    : Color.white.opacity(0.95 * line.opacity)
                Path { p in
                    p.move(to: CGPoint(x: line.x1, y: line.y))
                    p.addLine(to: CGPoint(x: line.x2, y: line.y))
                }
                .stroke(highlightColor, style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
            }
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    func textOverlayLayer(effectiveProgress: CGFloat) -> some View {
        if let plan = splitPlan {
            migratingContentView(plan: plan, effectiveProgress: effectiveProgress)
                .allowsHitTesting(false)
        } else {
            singleContentView
                .allowsHitTesting(false)
        }
    }

    var singleContentView: some View {
        let style = displayModel.style
        return VStack(alignment: .leading, spacing: style.rowSpacing) {
            ForEach(Array(displayModel.rows.enumerated()), id: \.element.id) { rowIndex, row in
                contentBridge.rowView(
                    row,
                    showDot: rowIndex == 0 && style.showActivityDot,
                    style: style
                )
            }
        }
        .padding(.horizontal, style.horizontalPadding)
        .padding(.vertical, displayModel.rows.count > 1 ? style.verticalPadding : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    func migratingContentView(plan: ComposerStatusBarSplitPlan, effectiveProgress: CGFloat) -> some View {
        let style = displayModel.style
        let migrations = ComposerStatusBarSplitPlanner.planRowMigrations(
            displayModel: displayModel,
            splitPlan: plan
        )

        return VStack(alignment: .leading, spacing: style.rowSpacing) {
            ForEach(Array(migrations.enumerated()), id: \.element.id) { rowIndex, migration in
                migratingRowView(
                    migration: migration,
                    showDot: rowIndex == 0 && style.showActivityDot,
                    plan: plan,
                    effectiveProgress: effectiveProgress
                )
            }
        }
        .padding(.vertical, displayModel.rows.count > 1 ? style.verticalPadding : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    func migratingRowView(
        migration: ComposerStatusBarRowMigrationPlan,
        showDot: Bool,
        plan: ComposerStatusBarSplitPlan,
        effectiveProgress: CGFloat
    ) -> some View {
        let style = displayModel.style
        let layoutSpec = ComposerStatusBarMigrationLayoutSpec(
            style: style,
            showDot: showDot,
            barWidth: resolvedWidth,
            gapMaxX: plan.gap.gapMaxXInBar
        )
        let opacities = ComposerStatusBarSplitPlanner.resolveMigrationOpacities(
            orderedItems: migration.orderedItems,
            style: style,
            spec: layoutSpec,
            progress: effectiveProgress
        )

        return LiquidBridgeRowLayout(
            orderedItems: migration.orderedItems,
            progress: effectiveProgress,
            gapMaxX: plan.gap.gapMaxXInBar,
            horizontalPadding: style.horizontalPadding,
            itemSpacing: style.itemSpacing,
            showDividers: style.showDividers
        ) {
            if showDot {
                contentBridge.activityPulseDot
            } else {
                Color.clear.frame(width: 0, height: style.rowHeight)
            }

            ForEach(Array(migration.orderedItems.enumerated()), id: \.element.id) { idx, item in
                contentBridge.segmentView(item.segment, style: style)
                    .opacity(opacities.itemOpacities[idx])
            }

            if migration.orderedItems.count > 1 {
                ForEach(1..<migration.orderedItems.count, id: \.self) { idx in
                    if style.showDividers {
                        contentBridge.segmentDivider
                            .opacity(opacities.dividerOpacities[idx - 1])
                    } else {
                        Color.clear.frame(width: 0, height: 11)
                    }
                }
            }
        }
        .frame(height: style.rowHeight)
    }

    var contentBridge: ComposerStatusBarContentView {
        ComposerStatusBarContentView(
            displayModel: displayModel,
            isDarkBackdrop: isDarkBackdrop,
            motionStyle: motionStyle,
            showsExternalShadow: showsExternalShadow,
            splitGap: nil,
            totalBarWidth: resolvedWidth,
            onTogglePanel: onTogglePanel
        )
    }

    func resolvedFillColor(style: ComposerStatusBarStyleSpec) -> Color {
        _ = style
        return CompactGlassCardStyle.fillColor(intensity: intensity, isDarkBackdrop: isDarkBackdrop)
    }

    func resolvedTintOverlay(style: ComposerStatusBarStyleSpec) -> Color? {
        guard let tint = style.backgroundTintHex.flatMap({
            Color(agypulseHex: $0.resolvedHex(isDark: isDarkBackdrop))
        }) else {
            return nil
        }
        return tint.opacity(isDarkBackdrop ? 0.16 : 0.12)
    }

    func resolvedBorderGradient(style: ComposerStatusBarStyleSpec) -> LinearGradient {
        if let tint = style.borderTintHex.flatMap({
            Color(agypulseHex: $0.resolvedHex(isDark: isDarkBackdrop))
        }) {
            let color = tint.opacity(isHovered ? 0.65 : 0.42)
            return LinearGradient(colors: [color, color], startPoint: .top, endPoint: .bottom)
        }
        return CompactGlassCardStyle.statusBarBorderGradient(
            isDarkBackdrop: isDarkBackdrop,
            isHovered: isHovered
        )
    }
}
