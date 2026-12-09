import AgyPulseCore
import SwiftUI

/// 悬停上下文进度条或图例时向下安全展开的液态卡片明细浮层（严禁嵌套第二层 .glassEffect）
struct ComposerStatusBarContextTooltipCard: View {
    let context: ComposerStatusBarDrawerContext
    let hoveredCategory: ContextCompositionCategory?
    let isDarkBackdrop: Bool

    var body: some View {
        let primaryText = SemanticTokens.textPrimarySpec.color(isDark: isDarkBackdrop)
        let secondaryText = SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop)
        let mutedText = SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)
        let dividerColor = ComposerStatusBarSharedStyle.dividerColor(isDarkBackdrop: isDarkBackdrop)
        let cardBg = isDarkBackdrop
            ? SemanticTokens.bgCardSpec.color(isDark: true).opacity(0.96)
            : Color.white.opacity(0.96)
        let borderCol = SemanticTokens.borderDefaultSpec.color(isDark: isDarkBackdrop)
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)

        VStack(alignment: .leading, spacing: 7) {
            headerSummary(primaryText: primaryText, secondaryText: secondaryText)

            Rectangle()
                .fill(dividerColor)
                .frame(height: 0.5)

            VStack(alignment: .leading, spacing: 3) {
                ForEach(context.compositionSegments) { segment in
                    segmentRow(
                        segment,
                        primaryText: primaryText,
                        mutedText: mutedText
                    )
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: 520, alignment: .leading)
        .background(shape.fill(cardBg))
        .overlay(shape.strokeBorder(borderCol, lineWidth: 0.75))
        .shadow(
            color: Color.black.opacity(isDarkBackdrop ? 0.45 : 0.14),
            radius: 14,
            x: 0,
            y: 6
        )
    }

    private func headerSummary(primaryText: Color, secondaryText: Color) -> some View {
        let usedText = TelemetryCopyFormatter.formatCompactTokens(context.usedTokens)
        let capText = TelemetryCopyFormatter.formatCompactTokens(context.capTokens)
        let cachedText = TelemetryCopyFormatter.formatCompactTokens(context.cachedTokens)
        let inputText = TelemetryCopyFormatter.formatCompactTokens(context.inputTokens)
        let cachePct = context.usedTokens > 0
            ? String(format: "%.1f%%", Double(context.cachedTokens) * 100.0 / Double(context.usedTokens))
            : "0.0%"

        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(
                L10n.tr(
                    "上下文组成 · \(usedText) / \(capText) (\(context.usagePercent)%)",
                    en: "Composition · \(usedText) / \(capText) (\(context.usagePercent)%)"
                )
            )
            .font(.system(size: 11.5, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(primaryText)
            .lineLimit(1)

            Spacer(minLength: 6)

            Text(
                L10n.tr(
                    "已缓存 \(cachedText) (\(cachePct)) · 新增 \(inputText)",
                    en: "Cached \(cachedText) (\(cachePct)) · New \(inputText)"
                )
            )
            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(secondaryText)
            .lineLimit(1)
        }
    }

    private func segmentRow(
        _ segment: ComposerStatusBarDrawerContextSegment,
        primaryText: Color,
        mutedText: Color
    ) -> some View {
        let isHighlighted = hoveredCategory == segment.category
        let tokensText = TelemetryCopyFormatter.formatCompactTokens(segment.tokens)
        let pctText = String(format: "%.1f%%", segment.shareOfUsedPct)

        return HStack(spacing: 8) {
            Circle()
                .fill(ComposerStatusBarDrawerContextBand.color(for: segment.category, isDarkBackdrop: isDarkBackdrop))
                .frame(width: 6, height: 6)

            Text(segment.title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(primaryText)
                .frame(width: 72, alignment: .leading)
                .lineLimit(1)

            Text("\(tokensText) (\(pctText))")
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(primaryText)
                .frame(width: 96, alignment: .trailing)
                .lineLimit(1)

            Text(segment.detailSubtitle)
                .font(.system(size: 10.5, weight: .regular))
                .foregroundStyle(mutedText)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3.5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isHighlighted ? SemanticTokens.accentTintSpec.color(isDark: isDarkBackdrop) : Color.clear)
        )
    }
}
