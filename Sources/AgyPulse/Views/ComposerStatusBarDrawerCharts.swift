import AgyPulseCore
import SwiftUI

/// 摘要流第 3 列迷你速率波形柱（最多展示最近 6 步真实 displayTps，无数据静默留空）
struct ComposerStatusBarDrawerSparkBars: View {
    let values: [Double]
    let isDarkBackdrop: Bool

    var body: some View {
        let accentColor = SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)
        let mutedFill = isDarkBackdrop
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.14)
            : Color.black.opacity(0.10)
        let visible = Array(values.suffix(6))
        let maxVal = max(10.0, visible.max() ?? 10.0)

        HStack(alignment: .bottom, spacing: 2.5) {
            if visible.isEmpty {
                ForEach(0..<6, id: \.self) { _ in
                    Capsule(style: .continuous)
                        .fill(mutedFill)
                        .frame(width: 4, height: 3)
                }
            } else {
                ForEach(Array(visible.enumerated()), id: \.offset) { idx, tps in
                    let isLatest = idx == visible.count - 1
                    let ratio = min(1.0, max(0.22, tps / maxVal))
                    Capsule(style: .continuous)
                        .fill(isLatest ? accentColor : accentColor.opacity(0.45))
                        .frame(width: 4, height: CGFloat(ratio) * 18)
                }
            }
        }
        .frame(height: 18, alignment: .bottom)
    }
}

/// 抽屉开放式上下文深度双栏（左：上下文爬坡轨迹；右：单步净增 Top 4）
struct ComposerStatusBarDrawerDiagnosticsRow: View {
    let diagnostics: ComposerStatusBarDrawerDiagnostics
    let isDarkBackdrop: Bool

    var body: some View {
        let dividerColor = ComposerStatusBarSharedStyle.dividerColor(isDarkBackdrop: isDarkBackdrop)

        HStack(alignment: .top, spacing: 14) {
            trajectoryColumn
                .frame(maxWidth: .infinity, alignment: .leading)

            Rectangle()
                .fill(dividerColor)
                .frame(width: 0.5, height: 92)
                .padding(.top, 2)

            topDeltasColumn
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var trajectoryColumn: some View {
        let primaryText = SemanticTokens.textPrimarySpec.color(isDark: isDarkBackdrop)
        let secondaryText = SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop)
        let mutedText = SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)
        let accentColor = SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)
        let dangerColor = SemanticTokens.dangerSpec.color(isDark: isDarkBackdrop)
        let compactColor = SemanticTokens.compactingSpec.color(isDark: isDarkBackdrop)

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(L10n.tr("上下文爬坡轨迹", en: "Context Trajectory"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(primaryText)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text("Step \(diagnostics.startStepIdx) → \(diagnostics.endStepIdx)")
                    .font(.system(size: 10, weight: .regular, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(mutedText)
                    .lineLimit(1)
            }

            let labelLayout = diagnostics.thresholdLabelLayout
            let shieldFill = isDarkBackdrop
                ? SemanticTokens.bgPopoverSpec.dark.color.opacity(0.76)
                : SemanticTokens.bgPopoverSpec.light.color.opacity(0.76)

            ZStack(alignment: labelLayout.isLeading ? .topLeading : .topTrailing) {
                trajectoryCanvas(
                    accentColor: accentColor,
                    dangerColor: dangerColor,
                    compactColor: compactColor
                )
                .frame(height: ComposerStatusBarDrawerLayoutPlanner.trajectoryCanvasHeight)

                Text("85%")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(dangerColor.opacity(0.92))
                    .padding(.horizontal, labelLayout.needsBackdropShield ? 3 : 0)
                    .background {
                        if labelLayout.needsBackdropShield {
                            Capsule(style: .continuous).fill(shieldFill)
                        }
                    }
                    .padding(.top, labelLayout.topOffsetPt)
            }

            HStack(spacing: 6) {
                Text("#\(diagnostics.startStepIdx) (\(TelemetryCopyFormatter.formatCompactTokens(diagnostics.startTokens)))")
                    .font(.system(size: 9.5, weight: .regular, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(mutedText)
                    .lineLimit(1)

                if let drop = diagnostics.latestCompactionDrop {
                    Text(
                        L10n.tr(
                            "#\(drop.stepIdx) 压缩 -\(TelemetryCopyFormatter.formatCompactTokens(drop.dropTokens))",
                            en: "#\(drop.stepIdx) Cmp -\(TelemetryCopyFormatter.formatCompactTokens(drop.dropTokens))"
                        )
                    )
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(compactColor)
                    .lineLimit(1)
                }

                Spacer(minLength: 4)

                Text(
                    L10n.tr(
                        "当前 #\(diagnostics.endStepIdx) (\(TelemetryCopyFormatter.formatCompactTokens(diagnostics.endTokens)))",
                        en: "Now #\(diagnostics.endStepIdx) (\(TelemetryCopyFormatter.formatCompactTokens(diagnostics.endTokens)))"
                    )
                )
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(secondaryText)
                .lineLimit(1)
            }
        }
    }

    private func trajectoryCanvas(
        accentColor: Color,
        dangerColor: Color,
        compactColor: Color
    ) -> some View {
        Canvas { ctx, size in
            guard size.width > 8, size.height > 8, diagnostics.points.count >= 2 else { return }
            let insetY = ComposerStatusBarDrawerLayoutPlanner.trajectoryInsetY
            let drawableH = max(4, size.height - insetY * 2)
            let compactY = insetY + drawableH * CGFloat(1.0 - diagnostics.autoCompactLineYRatio)
            drawThresholdLine(ctx: &ctx, width: size.width, compactY: compactY, dangerColor: dangerColor)

            let count = diagnostics.points.count
            let coords = diagnostics.points.enumerated().map { idx, pt in
                CGPoint(
                    x: count > 1 ? size.width * CGFloat(idx) / CGFloat(count - 1) : size.width,
                    y: insetY + drawableH * CGFloat(1.0 - pt.ratioToScaleMax)
                )
            }
            drawTrajectoryAreaAndLine(ctx: &ctx, coords: coords, bottomY: size.height - insetY, accentColor: accentColor)
            drawTrajectoryDots(ctx: &ctx, coords: coords, dangerColor: dangerColor, accentColor: accentColor, compactColor: compactColor)
        }
    }

    private func drawThresholdLine(
        ctx: inout GraphicsContext,
        width: CGFloat,
        compactY: CGFloat,
        dangerColor: Color
    ) {
        var thresholdPath = Path()
        thresholdPath.move(to: CGPoint(x: 0, y: compactY))
        thresholdPath.addLine(to: CGPoint(x: width, y: compactY))
        ctx.stroke(
            thresholdPath,
            with: .color(dangerColor.opacity(0.60)),
            style: StrokeStyle(lineWidth: 1, dash: [3, 3])
        )
    }

    private func drawTrajectoryAreaAndLine(
        ctx: inout GraphicsContext,
        coords: [CGPoint],
        bottomY: CGFloat,
        accentColor: Color
    ) {
        if let firstCoord = coords.first, let lastCoord = coords.last {
            var areaPath = Path()
            areaPath.move(to: CGPoint(x: firstCoord.x, y: bottomY))
            coords.forEach { areaPath.addLine(to: $0) }
            areaPath.addLine(to: CGPoint(x: lastCoord.x, y: bottomY))
            areaPath.closeSubpath()
            ctx.fill(
                areaPath,
                with: .linearGradient(
                    Gradient(colors: [accentColor.opacity(0.18), accentColor.opacity(0.01)]),
                    startPoint: CGPoint(x: 0, y: 4),
                    endPoint: CGPoint(x: 0, y: bottomY)
                )
            )
        }
        var linePath = Path()
        for (idx, coord) in coords.enumerated() {
            if idx == 0 { linePath.move(to: coord) } else { linePath.addLine(to: coord) }
        }
        ctx.stroke(linePath, with: .color(accentColor), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
    }

    private func drawTrajectoryDots(
        ctx: inout GraphicsContext,
        coords: [CGPoint],
        dangerColor: Color,
        accentColor: Color,
        compactColor: Color
    ) {
        for (idx, pt) in diagnostics.points.enumerated() where pt.isCompactionDrop {
            let coord = coords[idx]
            ctx.fill(Path(ellipseIn: CGRect(x: coord.x - 3, y: coord.y - 3, width: 6, height: 6)), with: .color(compactColor))
        }
        if let endCoord = coords.last {
            let endColor = diagnostics.endTokens >= Int(Double(diagnostics.scaleMaxTokens) * 0.85)
                ? dangerColor
                : accentColor
            ctx.fill(Path(ellipseIn: CGRect(x: endCoord.x - 2.8, y: endCoord.y - 2.8, width: 5.6, height: 5.6)), with: .color(endColor))
        }
    }
}

private extension ComposerStatusBarDrawerDiagnosticsRow {
    var topDeltasColumn: some View {
        let primaryText = SemanticTokens.textPrimarySpec.color(isDark: isDarkBackdrop)
        let secondaryText = SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop)
        let mutedText = SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)
        let trackFill = isDarkBackdrop
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.10)
            : Color.black.opacity(0.07)

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(L10n.tr("单步净增 Top 4", en: "Top 4 Step Deltas"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(primaryText)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text(L10n.tr("步间精确增量", en: "Step Delta"))
                    .font(.system(size: 10, weight: .regular))
                    .foregroundStyle(mutedText)
                    .lineLimit(1)
            }

            if diagnostics.topDeltas.isEmpty {
                Text(L10n.tr("近期步骤无净增", en: "No positive step deltas"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(mutedText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .frame(height: 68)
            } else {
                VStack(alignment: .leading, spacing: 4.5) {
                    ForEach(diagnostics.topDeltas) { item in
                        topDeltaRow(
                            item: item,
                            secondaryText: secondaryText,
                            mutedText: mutedText,
                            trackFill: trackFill
                        )
                    }
                }
            }
        }
    }

    func topDeltaRow(
        item: ComposerStatusBarDrawerStepDelta,
        secondaryText: Color,
        mutedText: Color,
        trackFill: Color
    ) -> some View {
        let badgeColor = ToolActionBadgeStyle.foreground(
            for: item.actionKind,
            isDarkBackdrop: isDarkBackdrop
        )

        return HStack(spacing: 5) {
            Text("#\(item.stepIdx)")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(mutedText)
                .frame(minWidth: 22, alignment: .leading)

            HStack(spacing: 3) {
                Text(item.actionBadge)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(badgeColor)
                    .lineLimit(1)

                Text("· \(item.actionText)")
                    .font(.system(size: 10, weight: .regular))
                    .foregroundStyle(secondaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(trackFill)
                    .frame(width: 44, height: 3.5)

                Capsule(style: .continuous)
                    .fill(badgeColor)
                    .frame(width: max(4, 44 * CGFloat(item.ratioToMaxDelta)), height: 3.5)
            }

            Text(item.formattedDelta)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(badgeColor)
                .frame(minWidth: 42, alignment: .trailing)
        }
    }
}
