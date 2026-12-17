import AgyPulseCore
import SwiftUI

/// 悬停「本会话」列或中/窄窗底栏会话项时展示的玻璃明细浮层（严禁嵌套第二层 .glassEffect）
struct ComposerStatusBarSessionTooltipCard: View {
    let session: ComposerStatusBarDrawerSessionColumn
    let isDarkBackdrop: Bool

    var body: some View {
        let primaryText = SemanticTokens.textPrimarySpec.color(isDark: isDarkBackdrop)
        let secondaryText = SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop)
        let mutedText = SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)
        let dividerColor = ComposerStatusBarSharedStyle.dividerColor(isDarkBackdrop: isDarkBackdrop)

        ComposerStatusBarUsageTooltipCardShell(isDarkBackdrop: isDarkBackdrop) {
            headerRow(primaryText: primaryText, secondaryText: secondaryText)

            if session.totalTokens > 0 {
                Rectangle().fill(dividerColor).frame(height: 0.5)
                ComposerStatusBarUsageBreakdownList(
                    inputTokens: session.inputTokens,
                    cachedTokens: session.cachedTokens,
                    outputTokens: session.outputTokens,
                    thinkingTokens: session.thinkingTokens,
                    candidateTokens: session.candidateTokens,
                    cacheDetailText: L10n.tr("复用上下文（命中率 \(session.cacheHitText)）", en: "Reused ctx (hit \(session.cacheHitText))"),
                    isDarkBackdrop: isDarkBackdrop
                )
            }

            Rectangle().fill(dividerColor).frame(height: 0.5)
            footerRow(secondaryText: secondaryText, mutedText: mutedText)
        }
    }

    private func headerRow(primaryText: Color, secondaryText: Color) -> some View {
        let titleText = L10n.tr(
            "本会话消耗 · 总计 \(session.totalTokensText)",
            en: "Session · Total \(session.totalTokensText)"
        )
        let shareSuffix: String = session.sessionSharePct.map { pct in
            let formatted = String(format: "%.0f%%", pct)
            return L10n.tr(" · 占今日 \(formatted)", en: " · \(formatted) today")
        } ?? ""

        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(titleText)
                .font(.system(size: 11.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(primaryText)
                .lineLimit(1)

            Spacer(minLength: 6)

            Text("\(session.metaBadgeText)\(shareSuffix)")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(secondaryText)
                .lineLimit(1)
        }
    }

    private func footerRow(secondaryText: Color, mutedText: Color) -> some View {
        let accentColor = SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)
        let durationText = TelemetryCopyFormatter.formatCompactDuration(seconds: session.totalDurationSec)

        return HStack(spacing: 6) {
            if let estWeekly = session.estimatedSessionWeeklyPctText {
                Text(L10n.tr("估算周额度", en: "Est. weekly"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(secondaryText)
                    .lineLimit(1)
                Text(estWeekly)
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(accentColor)
                    .lineLimit(1)
            } else if !durationText.isEmpty {
                Text(L10n.tr("累计推理 \(durationText)", en: "Elapsed \(durationText)"))
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(secondaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Text(L10n.tr("仅统计当前活跃会话", en: "Current active session"))
                .font(.system(size: 9.5, weight: .regular))
                .foregroundStyle(mutedText)
                .lineLimit(1)
        }
    }
}
