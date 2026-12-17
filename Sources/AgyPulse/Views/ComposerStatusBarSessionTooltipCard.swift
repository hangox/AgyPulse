import AgyPulseCore
import SwiftUI

/// 悬停「本会话」列或中/窄窗底栏会话项时展示的玻璃明细浮层（严禁嵌套第二层 .glassEffect）
struct ComposerStatusBarSessionTooltipCard: View {
    let session: ComposerStatusBarDrawerSessionColumn
    let isDarkBackdrop: Bool
    var maxVisibleDerivedCount: Int = 5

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

            if session.hasDerivedChildren {
                Rectangle().fill(dividerColor).frame(height: 0.5)
                derivedBreakdownSection(
                    primaryText: primaryText,
                    secondaryText: secondaryText,
                    mutedText: mutedText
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
        let stepBadge = session.hasDerivedChildren
            ? L10n.tr("\(session.stepCount)步", en: "\(session.stepCount) stp")
            : session.metaBadgeText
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

            Text("\(stepBadge)\(shareSuffix)")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(secondaryText)
                .lineLimit(1)
        }
    }

    private func derivedBreakdownSection(
        primaryText: Color,
        secondaryText: Color,
        mutedText: Color
    ) -> some View {
        let total = max(1, session.totalTokens)
        let derivedPct = Int((Double(session.derivedTotalTokens) * 100.0 / Double(total)).rounded())
        let accentColor = SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)
        let successColor = SemanticTokens.successSpec.color(isDark: isDarkBackdrop)
        let visibleLimit = max(1, maxVisibleDerivedCount)
        let visibleChildren = Array(session.derivedChildren.prefix(visibleLimit))
        let overflowChildren = session.derivedChildren.dropFirst(visibleLimit)

        return VStack(alignment: .leading, spacing: 3.5) {
            derivedBreakdownHeader(
                derivedPct: derivedPct,
                secondaryText: secondaryText,
                mutedText: mutedText
            )

            derivedShareRow(
                item: DerivedShareRowItem(
                    dotColor: accentColor,
                    label: L10n.tr("主会话", en: "Main"),
                    tokens: session.mainTotalTokens,
                    secondaryColor: secondaryText
                ),
                total: total,
                primaryText: primaryText
            )

            ForEach(visibleChildren) { child in
                derivedShareRow(
                    item: DerivedShareRowItem(
                        dotColor: child.isRunning ? successColor : mutedText.opacity(0.65),
                        label: child.displayName,
                        tokens: child.totalTokens,
                        secondaryColor: secondaryText
                    ),
                    total: total,
                    primaryText: primaryText
                )
            }

            if !overflowChildren.isEmpty {
                derivedOverflowRow(
                    overflowChildren: overflowChildren,
                    total: total,
                    primaryText: primaryText,
                    mutedText: mutedText
                )
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func derivedBreakdownHeader(
        derivedPct: Int,
        secondaryText: Color,
        mutedText: Color
    ) -> some View {
        let title = L10n.tr(
            "来源拆解（主 + \(session.derivedChildCount) 衍生）",
            en: "Breakdown (Main + \(session.derivedChildCount) sub)"
        )
        return HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(secondaryText)
                .lineLimit(1)

            Spacer(minLength: 4)

            Text(L10n.tr("衍生占 \(derivedPct)%", en: "Sub \(derivedPct)%"))
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(mutedText)
                .lineLimit(1)
        }
    }

    private func derivedOverflowRow(
        overflowChildren: ArraySlice<DerivedChildSessionUsage>,
        total: Int,
        primaryText: Color,
        mutedText: Color
    ) -> some View {
        let restTokens = overflowChildren.reduce(0) { $0 + $1.totalTokens }
        let restLabel = L10n.tr(
            "其余 \(overflowChildren.count) 个子会话",
            en: "\(overflowChildren.count) more sub-sessions"
        )
        return derivedShareRow(
            item: DerivedShareRowItem(
                dotColor: mutedText.opacity(0.45),
                label: restLabel,
                tokens: restTokens,
                secondaryColor: mutedText
            ),
            total: total,
            primaryText: primaryText
        )
    }

    private struct DerivedShareRowItem {
        let dotColor: Color
        let label: String
        let tokens: Int
        let secondaryColor: Color
    }

    private func derivedShareRow(
        item: DerivedShareRowItem,
        total: Int,
        primaryText: Color
    ) -> some View {
        let ratio = min(1.0, max(0.06, Double(max(0, item.tokens)) / Double(max(1, total))))
        let tokText = TelemetryCopyFormatter.formatCompactVolumeTokens(item.tokens)
        let barColor = SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop).opacity(0.68)
        let trackFill = isDarkBackdrop
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.11)
            : Color.black.opacity(0.075)

        return HStack(spacing: 6) {
            Circle().fill(item.dotColor).frame(width: 5, height: 5)

            Text(item.label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(item.secondaryColor)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)

            ZStack(alignment: .leading) {
                Capsule(style: .continuous).fill(trackFill).frame(width: 48, height: 3.5)
                Capsule(style: .continuous).fill(barColor).frame(width: 48 * CGFloat(ratio), height: 3.5)
            }

            Text(tokText)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(primaryText)
                .frame(width: 54, alignment: .trailing)
                .lineLimit(1)
        }
    }

    private func footerRow(secondaryText: Color, mutedText: Color) -> some View {
        let accentColor = SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)
        let durationText = TelemetryCopyFormatter.formatCompactDuration(seconds: session.totalDurationSec)
        let scopeText = session.hasDerivedChildren
            ? L10n.tr("含 \(session.derivedChildCount) 个衍生子会话", en: "Incl. \(session.derivedChildCount) derived")
            : L10n.tr("仅统计当前活跃会话", en: "Current active session")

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

            Text(scopeText)
                .font(.system(size: 9.5, weight: .regular))
                .foregroundStyle(mutedText)
                .lineLimit(1)
        }
    }
}
