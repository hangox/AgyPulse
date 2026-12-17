import AgyPulseCore
import SwiftUI

/// 「本会话 / 今日消耗」悬停玻璃明细卡共用的外框壳体与三项 Token 拆解列表（严禁嵌套第二层 .glassEffect）
struct ComposerStatusBarUsageTooltipCardShell<Content: View>: View {
    let isDarkBackdrop: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        let cardBg = isDarkBackdrop
            ? SemanticTokens.bgCardSpec.color(isDark: true).opacity(0.96)
            : Color.white.opacity(0.96)
        let borderCol = SemanticTokens.borderDefaultSpec.color(isDark: isDarkBackdrop)
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)

        VStack(alignment: .leading, spacing: 6) {
            content()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: 340, alignment: .leading)
        .background(shape.fill(cardBg))
        .overlay(shape.strokeBorder(borderCol, lineWidth: 0.75))
        .shadow(
            color: Color.black.opacity(isDarkBackdrop ? 0.45 : 0.14),
            radius: 14,
            x: 0,
            y: 6
        )
    }
}

/// 累计消耗三项拆解（新增输入 / 缓存读取 / 模型输出）与实际净耗小计行
struct ComposerStatusBarUsageBreakdownList: View {
    let inputTokens: Int
    let cachedTokens: Int
    let outputTokens: Int
    let thinkingTokens: Int
    let candidateTokens: Int
    let cacheDetailText: String
    let isDarkBackdrop: Bool

    var body: some View {
        let primaryText = SemanticTokens.textPrimarySpec.color(isDark: isDarkBackdrop)
        let secondaryText = SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop)
        let mutedText = SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)
        let slateColor = Color(red: 0x64 / 255.0, green: 0x74 / 255.0, blue: 0x8B / 255.0)
        let accentColor = SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)
        let successColor = SemanticTokens.successSpec.color(isDark: isDarkBackdrop)

        let inText = TelemetryCopyFormatter.formatCompactVolumeTokens(inputTokens)
        let cacheText = TelemetryCopyFormatter.formatCompactVolumeTokens(cachedTokens)
        let outText = TelemetryCopyFormatter.formatCompactVolumeTokens(outputTokens)
        let thinkText = TelemetryCopyFormatter.formatCompactVolumeTokens(thinkingTokens)
        let candText = TelemetryCopyFormatter.formatCompactVolumeTokens(candidateTokens)
        let netText = TelemetryCopyFormatter.formatCompactVolumeTokens(max(0, inputTokens) + max(0, outputTokens))

        VStack(alignment: .leading, spacing: 4) {
            breakdownRow(
                dotColor: successColor,
                label: L10n.tr("新增输入", en: "New Input"),
                value: inText,
                detail: L10n.tr("未命中缓存输入", en: "Uncached prompt"),
                colors: (primaryText, mutedText)
            )
            breakdownRow(
                dotColor: accentColor,
                label: L10n.tr("缓存读取", en: "Cached"),
                value: cacheText,
                detail: cacheDetailText,
                colors: (primaryText, mutedText)
            )
            breakdownRow(
                dotColor: slateColor,
                label: L10n.tr("模型输出", en: "Output"),
                value: outText,
                detail: L10n.tr("思考 \(thinkText) · 正文 \(candText)", en: "Think \(thinkText) · Text \(candText)"),
                colors: (primaryText, mutedText)
            )
            netSummaryRow(netText: netText, primaryText: primaryText, secondaryText: secondaryText, mutedText: mutedText)
        }
    }

    private func breakdownRow(
        dotColor: Color,
        label: String,
        value: String,
        detail: String,
        colors: (primary: Color, muted: Color)
    ) -> some View {
        HStack(spacing: 7) {
            Circle().fill(dotColor).frame(width: 5.5, height: 5.5)

            Text(label)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(colors.primary)
                .frame(width: 56, alignment: .leading)
                .lineLimit(1)

            Text(value)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(colors.primary)
                .frame(width: 58, alignment: .trailing)
                .lineLimit(1)

            Text(detail)
                .font(.system(size: 10, weight: .regular))
                .foregroundStyle(colors.muted)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func netSummaryRow(
        netText: String,
        primaryText: Color,
        secondaryText: Color,
        mutedText: Color
    ) -> some View {
        HStack(spacing: 6) {
            Text(L10n.tr("实际净耗（不含缓存）", en: "Net (excl. cache)"))
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(secondaryText)
                .lineLimit(1)

            Text(netText)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(primaryText)
                .lineLimit(1)

            Spacer(minLength: 4)

            Text(L10n.tr("净入 + 输出", en: "In + Out"))
                .font(.system(size: 9.5, weight: .regular))
                .foregroundStyle(mutedText)
                .lineLimit(1)
        }
        .padding(.top, 2)
    }
}
