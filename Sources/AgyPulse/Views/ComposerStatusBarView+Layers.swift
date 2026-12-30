import AgyPulseCore
import SwiftUI

/// LiquidBridgeAnimatedBarView 子层（折痕高光、单行/迁移文字排版、背景与边框色计算）
extension LiquidBridgeAnimatedBarView {
    func standardBackdropLayer(shape: LiquidBridgeSplitBarShape, style: ComposerStatusBarStyleSpec) -> some View {
        ZStack {
            shape.fill(resolvedFillColor(style: style))
            if let tintFill = resolvedTintOverlay(style: style) {
                shape.fill(tintFill)
            }
            if let dropTint = ComposerStatusBarDropVisualStyle.tintFillColor(
                for: dropHoverState,
                isDarkBackdrop: isDarkBackdrop
            ) {
                shape.fill(dropTint)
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
            textOverlayLayer(effectiveProgress: splitPlan != nil ? progress : 0)
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
        }
        .clipShape(shape)
        .applyLiquidBridgeGlassEffect(shape: shape, useRegular: intensity == .regular)
        .overlay {
            shape
                .stroke(
                    resolvedBorderGradient(style: style),
                    lineWidth: (isHovered || dropHoverState.isActive) ? 0.9 : 0.5
                )
                .clipShape(shape)
        }
        .background {
            if showsExternalShadow {
                LiquidBridgeExternalShadowLayer(shape: shape, isDarkBackdrop: isDarkBackdrop)
                    .transition(.opacity)
            }
        }
    }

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
        if dropHoverState.isActive {
            ComposerStatusBarDropOverlayView(
                state: dropHoverState,
                style: displayModel.style,
                isDarkBackdrop: isDarkBackdrop
            )
            .frame(maxWidth: splitPlan?.gap.gapMinXInBar)
            .frame(maxWidth: .infinity, alignment: .leading)
            .allowsHitTesting(false)
        } else if let plan = splitPlan {
            migratingContentView(plan: plan, effectiveProgress: effectiveProgress)
                .allowsHitTesting(false)
        } else {
            singleContentView
                .allowsHitTesting(false)
        }
    }

    var singleContentView: some View {
        let style = displayModel.style
        let dotLeadingBleed = style.singleContentLeadingClipBleed
        let outerLeadingPadding = max(0, style.horizontalPadding - dotLeadingBleed)
        let rowsContent = VStack(alignment: .leading, spacing: style.rowSpacing) {
            ForEach(Array(displayModel.rows.enumerated()), id: \.element.id) { rowIndex, row in
                bridgeRowView(
                    row,
                    showDot: rowIndex == 0 && style.showActivityDot,
                    style: style,
                    hiddenMorphSlots: rowIndex == 0 ? hiddenMorphSlots : []
                )
            }
        }
        // 将活动圆点左溢光晕所需的出血宽度留在 .clipped() 内侧，保持外侧总边距与圆点横坐标不变
        .padding(.leading, dotLeadingBleed)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .clipped()

        return Group {
            if let prompt = inlineUpdatePrompt, resolvedWidth >= 320 {
                HStack(alignment: .center, spacing: 6) {
                    rowsContent
                    ComposerStatusBarUpdateBadgeView(
                        prompt: prompt,
                        isDarkBackdrop: isDarkBackdrop
                    )
                }
            } else {
                rowsContent
            }
        }
        .padding(.leading, outerLeadingPadding)
        .padding(.trailing, style.horizontalPadding)
        .padding(.vertical, displayModel.rows.count > 1 ? style.verticalPadding : 0)
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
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
                bridgeActivityPulseDot
            } else {
                Color.clear.frame(width: 0, height: style.rowHeight)
            }

            ForEach(Array(migration.orderedItems.enumerated()), id: \.element.id) { idx, item in
                bridgeSegmentView(item.segment, style: style)
                    .opacity(opacities.itemOpacities[idx])
            }

            if migration.orderedItems.count > 1 {
                ForEach(1..<migration.orderedItems.count, id: \.self) { idx in
                    if style.showDividers {
                        bridgeSegmentDivider
                            .opacity(opacities.dividerOpacities[idx - 1])
                    } else {
                        Color.clear.frame(width: 0, height: 11)
                    }
                }
            }
        }
        .frame(height: style.rowHeight)
    }

    private func bridgeRowView(
        _ row: ComposerStatusBarRow,
        showDot: Bool,
        style: ComposerStatusBarStyleSpec,
        hiddenMorphSlots: Set<DrawerMorphSlot>
    ) -> some View {
        ComposerStatusBarRowContentView(
            row: row, showDot: showDot, activityState: displayModel.activityState,
            motionStyle: motionStyle, style: style, isDarkBackdrop: isDarkBackdrop, hiddenMorphSlots: hiddenMorphSlots
        )
    }

    private var bridgeActivityPulseDot: some View {
        ComposerStatusBarActivityDotView(
            activityState: displayModel.activityState,
            motionStyle: motionStyle,
            isDarkBackdrop: isDarkBackdrop,
            uiScale: displayModel.style.uiScale
        )
    }

    private var bridgeSegmentDivider: some View {
        let dividerColor = isDarkBackdrop
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.14)
            : Color.black.opacity(0.09)
        return Rectangle()
            .fill(dividerColor)
            .frame(width: 0.5, height: 11.0 * displayModel.style.uiScale)
    }

    private func bridgeSegmentView(_ segment: ComposerStatusBarSegment, style: ComposerStatusBarStyleSpec) -> some View {
        ComposerStatusBarSegmentView(segment: segment, style: style, isDarkBackdrop: isDarkBackdrop)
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
        if let dropBorder = ComposerStatusBarDropVisualStyle.borderGradient(
            for: dropHoverState,
            isDarkBackdrop: isDarkBackdrop
        ) {
            return dropBorder
        }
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
