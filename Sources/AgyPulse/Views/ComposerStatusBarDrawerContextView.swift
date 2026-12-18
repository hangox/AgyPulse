import AgyPulseCore
import SwiftUI

/// 抽屉主视觉上下文带：大号百分比 + 已用/上限/自动压缩线余量 + 真实上下文组成多段胶囊槽（无明细自动回退缓存/新增）
struct ComposerStatusBarDrawerContextBand: View {
    let context: ComposerStatusBarDrawerContext
    let isDarkBackdrop: Bool
    var kineticMetrics: DrawerKineticMetrics = .full
    var hiddenMorphSlots: Set<DrawerMorphSlot> = []
    @Binding var hoveredCategory: ContextCompositionCategory?
    @Binding var isTrackHovered: Bool

    var body: some View {
        let severityColor = ComposerStatusBarSharedStyle.severityColor(
            context.severity,
            hasSteps: context.hasSteps,
            isDarkBackdrop: isDarkBackdrop
        )
        let primaryText = SemanticTokens.textPrimarySpec.color(isDark: isDarkBackdrop)
        let secondaryText = SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop)
        let mutedText = SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)
        let dangerColor = SemanticTokens.dangerSpec.color(isDark: isDarkBackdrop)
        let accentColor = SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)
        let successColor = SemanticTokens.successSpec.color(isDark: isDarkBackdrop)

        VStack(alignment: .leading, spacing: 7) {
            topMetricRow(severityColor: severityColor, primaryText: primaryText, mutedText: mutedText)
            contextProportionTrack(accentColor: accentColor, successColor: successColor, dangerColor: dangerColor)
            if context.hasComposition {
                compositionLegendRow(secondaryText: secondaryText, dangerColor: dangerColor)
            } else {
                fallbackLegendRow(
                    accentColor: accentColor,
                    successColor: successColor,
                    secondaryText: secondaryText,
                    mutedText: mutedText,
                    dangerColor: dangerColor
                )
            }
        }
    }

    private func topMetricRow(severityColor: Color, primaryText: Color, mutedText: Color) -> some View {
        let contextPercentText = (context.isLoading && !context.hasSteps) ? "…" : "\(context.usagePercent)%"
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(contextPercentText)
                .font(.system(size: 27, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(severityColor)
                .drawerMorphTargetAnchor(.context)
                .opacity(hiddenMorphSlots.contains(.context) ? 0 : 1)

            Text(contextMetricSubtitle)
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(primaryText.opacity(0.90))
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 8)

            if context.hasComposition {
                compositionRightMeta(mutedText: mutedText)
            } else {
                Text(L10n.tr("当前上下文", en: "Context"))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(mutedText)
                    .lineLimit(1)
            }
        }
    }

    private func compositionRightMeta(mutedText: Color) -> some View {
        let freeText = TelemetryCopyFormatter.formatCompactTokens(context.remainingTokens)
        return HStack(spacing: 5) {
            if context.compactCount > 0 {
                Text(L10n.tr("已压缩 \(context.compactCount) 次", en: "Compacted \(context.compactCount)x"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(SemanticTokens.compactingSpec.color(isDark: isDarkBackdrop))
                    .lineLimit(1)
                Text("·")
                    .font(.system(size: 10))
                    .foregroundStyle(mutedText)
            }
            Text(L10n.tr("剩余 \(freeText)", en: "Free \(freeText)"))
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(mutedText)
                .lineLimit(1)
        }
    }

    private var contextMetricSubtitle: String {
        let capText = TelemetryCopyFormatter.formatCompactTokens(context.capTokens)
        guard context.hasSteps else {
            if context.isLoading {
                return L10n.tr(
                    "正在读取活跃会话上下文…",
                    en: "Loading active session context…"
                )
            }
            return L10n.tr(
                "新会话 · 上限 \(capText)，发送首条消息后开始统计",
                en: "New chat · Cap \(capText), starts after first message"
            )
        }
        let usedText = TelemetryCopyFormatter.formatCompactTokens(context.usedTokens)
        if context.exceededCompactTokens > 0 {
            let overText = TelemetryCopyFormatter.formatCompactTokens(context.exceededCompactTokens)
            return L10n.tr(
                "\(usedText) / \(capText) · 已超自动压缩线 \(overText)",
                en: "\(usedText) / \(capText) · \(overText) past auto-compact"
            )
        }
        let remText = TelemetryCopyFormatter.formatCompactTokens(context.remainingToCompactTokens)
        return L10n.tr(
            "\(usedText) / \(capText) · 距自动压缩线余 \(remText)",
            en: "\(usedText) / \(capText) · \(remText) to auto-compact"
        )
    }

    private func contextProportionTrack(accentColor: Color, successColor: Color, dangerColor: Color) -> some View {
        let trackFill = isDarkBackdrop
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.11)
            : Color.black.opacity(0.075)
        let seamColor = isDarkBackdrop
            ? SemanticTokens.bgPopoverSpec.color(isDark: true).opacity(0.92)
            : Color.white.opacity(0.92)

        return GeometryReader { geo in
            let width = max(1, geo.size.width)
            let markerX = min(width - 1.5, max(0, width * CGFloat(context.autoCompactLineRatio)))

            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(trackFill)
                    .frame(height: 8)

                Group {
                    if context.hasComposition {
                        compositionSegmentsTrack(totalWidth: width, seamColor: seamColor)
                    } else {
                        fallbackCacheTrack(totalWidth: width, accentColor: accentColor, successColor: successColor)
                    }
                }
                .mask(alignment: .leading) {
                    Rectangle()
                        .frame(width: max(0, width * kineticMetrics.contextBarFill))
                }

                Rectangle()
                    .fill(dangerColor)
                    .frame(width: 1.5, height: 12)
                    .scaleEffect(x: 1, y: max(0.01, kineticMetrics.compactLineScale), anchor: .center)
                    .opacity(Double(kineticMetrics.compactLineScale))
                    .offset(x: markerX)
                    .allowsHitTesting(false)
            }
            .frame(height: 12, alignment: .center)
            .contentShape(Rectangle())
            .onHover { hovering in
                isTrackHovered = hovering
                if !hovering && hoveredCategory != nil {
                    hoveredCategory = nil
                }
            }
        }
        .frame(height: 12)
    }
}

// MARK: - 进度条分段、图例行与配色辅助

private extension ComposerStatusBarDrawerContextBand {
    func compositionSegmentsTrack(totalWidth: CGFloat, seamColor: Color) -> some View {
        let widths = resolvedSegmentWidths(totalWidth: totalWidth)
        let segments = context.compositionSegments

        return HStack(spacing: 0) {
            ForEach(Array(segments.enumerated()), id: \.element.id) { index, segment in
                let segWidth = widths[index]
                let isDimmed = hoveredCategory != nil && hoveredCategory != segment.category

                Rectangle()
                    .fill(Self.color(for: segment.category, isDarkBackdrop: isDarkBackdrop))
                    .frame(width: segWidth, height: 8)
                    .opacity(isDimmed ? 0.30 : 1.0)
                    .overlay(alignment: .leading) {
                        if index > 0 {
                            Rectangle()
                                .fill(seamColor)
                                .frame(width: 1.5, height: 8)
                        }
                    }
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        hoveredCategory = hovering
                            ? segment.category
                            : (hoveredCategory == segment.category ? nil : hoveredCategory)
                    }
            }
        }
        .clipShape(Capsule(style: .continuous))
        .animation(.easeOut(duration: 0.14), value: hoveredCategory)
    }

    func fallbackCacheTrack(totalWidth: CGFloat, accentColor: Color, successColor: Color) -> some View {
        let cachedW = totalWidth * CGFloat(context.cachedRatio)
        let inputW = totalWidth * CGFloat(context.inputRatio)

        return HStack(spacing: 0) {
            if cachedW > 0.5 {
                Rectangle().fill(accentColor).frame(width: cachedW, height: 8)
            }
            if inputW > 0.5 {
                Rectangle().fill(successColor).frame(width: inputW, height: 8)
            }
        }
        .clipShape(Capsule(style: .continuous))
    }

    /// 保证非零组成段至少有 3pt 最小可视宽度，差额从最宽段微借以维持总长一致
    func resolvedSegmentWidths(totalWidth: CGFloat) -> [CGFloat] {
        let segments = context.compositionSegments
        guard !segments.isEmpty else { return [] }
        var widths = segments.map { max(3.0, totalWidth * CGFloat($0.ratioOfCap)) }
        let maxAllowed = min(totalWidth, totalWidth * CGFloat(segments.reduce(0.0) { $0 + $1.ratioOfCap }))
        let sum = widths.reduce(0, +)
        if sum > maxAllowed, maxAllowed > 0 {
            let excess = sum - maxAllowed
            if let widestIdx = widths.indices.max(by: { widths[$0] < widths[$1] }) {
                widths[widestIdx] = max(3.0, widths[widestIdx] - excess)
            }
        }
        return widths
    }

    func compositionLegendRow(secondaryText: Color, dangerColor: Color) -> some View {
        HStack(spacing: 10) {
            ForEach(context.compositionSegments) { segment in
                let isActive = hoveredCategory == segment.category
                let isDimmed = hoveredCategory != nil && !isActive
                legendDotItem(
                    dotColor: Self.color(for: segment.category, isDarkBackdrop: isDarkBackdrop),
                    text: "\(segment.title) \(TelemetryCopyFormatter.formatCompactTokens(segment.tokens))",
                    textColor: isActive ? SemanticTokens.textPrimarySpec.color(isDark: isDarkBackdrop) : secondaryText
                )
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(isActive ? SemanticTokens.accentTintSpec.color(isDark: isDarkBackdrop) : Color.clear)
                )
                .padding(.horizontal, -4)
                .padding(.vertical, -1)
                .opacity(isDimmed ? 0.48 : 1.0)
                .contentShape(Rectangle())
                .onHover { hovering in
                    hoveredCategory = hovering
                        ? segment.category
                        : (hoveredCategory == segment.category ? nil : hoveredCategory)
                }
            }
            Spacer(minLength: 6)
            compactLineCaption(dangerColor: dangerColor)
        }
    }

    func fallbackLegendRow(
        accentColor: Color,
        successColor: Color,
        secondaryText: Color,
        mutedText: Color,
        dangerColor: Color
    ) -> some View {
        let cachedStr = TelemetryCopyFormatter.formatCompactTokens(context.cachedTokens)
        let inputStr = TelemetryCopyFormatter.formatCompactTokens(context.inputTokens)
        let freeStr = TelemetryCopyFormatter.formatCompactTokens(context.remainingTokens)

        return HStack(spacing: 10) {
            legendDotItem(dotColor: accentColor, text: L10n.tr("已缓存 \(cachedStr)", en: "Cached \(cachedStr)"), textColor: secondaryText)
            legendDotItem(dotColor: successColor, text: L10n.tr("本轮新增 \(inputStr)", en: "New \(inputStr)"), textColor: secondaryText)
            legendDotItem(dotColor: mutedText.opacity(0.55), text: L10n.tr("剩余 \(freeStr)", en: "Free \(freeStr)"), textColor: mutedText)

            if context.compactCount > 0 {
                Text("·").font(.system(size: 10)).foregroundStyle(mutedText)
                Text(L10n.tr("已压缩 \(context.compactCount) 次", en: "Compacted \(context.compactCount)x"))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(SemanticTokens.compactingSpec.color(isDark: isDarkBackdrop))
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            compactLineCaption(dangerColor: dangerColor)
        }
    }

    func compactLineCaption(dangerColor: Color) -> some View {
        let label = context.autoCompactLineShortLabel
        return Text(L10n.tr("\(label) 自动压缩线", en: "\(label) Auto-Compact"))
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(dangerColor)
            .lineLimit(1)
    }

    func legendDotItem(dotColor: Color, text: String, textColor: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(dotColor).frame(width: 5.5, height: 5.5)
            Text(text)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(textColor)
                .lineLimit(1)
        }
    }

}

extension ComposerStatusBarDrawerContextBand {
    /// 上下文组成四段克制语义配色（冷石板灰 / 晴海蓝 / 翡翠绿 / 暖琥珀）
    static func color(for category: ContextCompositionCategory, isDarkBackdrop: Bool) -> Color {
        switch category {
        case .systemAndTools:
            return Color(red: 0x64 / 255.0, green: 0x74 / 255.0, blue: 0x8B / 255.0)
        case .toolOutput:
            return SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)
        case .conversation:
            return SemanticTokens.successSpec.color(isDark: isDarkBackdrop)
        case .images:
            return SemanticTokens.warningSpec.color(isDark: isDarkBackdrop)
        }
    }
}
