import AgyPulseCore
import SwiftUI

/// 摘要流第 2 列「周用量」常驻迷你 7 日周期柱（同基线 18pt 高度，已过实测高亮，未来天数淡点占位）
struct ComposerStatusBarWeeklySparkBars: View {
    let days: [WeeklyQuotaCycleDayItem]
    let accentColor: Color
    let isDarkBackdrop: Bool
    var kineticMetrics: DrawerKineticMetrics = .full

    private struct SparkColors {
        let maxPct: Double
        let futureFill: Color
        let unrecordedFill: Color
    }

    private struct SparkBarVisual {
        let height: CGFloat
        let color: Color
        let opacity: Double
    }

    var body: some View {
        let colors = SparkColors(
            maxPct: max(5.0, days.compactMap(\.droppedPct).max() ?? 5.0),
            futureFill: isDarkBackdrop
                ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.11)
                : Color.black.opacity(0.08),
            unrecordedFill: isDarkBackdrop
                ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.18)
                : Color.black.opacity(0.14)
        )

        HStack(alignment: .bottom, spacing: 2) {
            ForEach(Array(days.enumerated()), id: \.element.id) { idx, day in
                barCapsule(day: day, index: idx, colors: colors)
            }
        }
        .frame(height: 18, alignment: .bottom)
    }

    private func barCapsule(day: WeeklyQuotaCycleDayItem, index: Int, colors: SparkColors) -> some View {
        let fill = kineticMetrics.sparkBarFill(index: index, count: days.count)
        let visual = resolveBarVisual(day: day, fill: fill, colors: colors)
        return Capsule(style: .continuous)
            .fill(visual.color)
            .frame(width: 3.5, height: visual.height)
            .opacity(visual.opacity)
    }

    private func resolveBarVisual(day: WeeklyQuotaCycleDayItem, fill: CGFloat, colors: SparkColors) -> SparkBarVisual {
        if day.kind == .future {
            return SparkBarVisual(height: 2.0, color: colors.futureFill, opacity: 0.85)
        }
        guard let dropped = day.droppedPct else {
            return SparkBarVisual(height: 2.5, color: colors.unrecordedFill, opacity: 0.90)
        }
        if dropped <= 0.05 {
            let color = day.kind == .today ? accentColor.opacity(0.65) : colors.unrecordedFill
            return SparkBarVisual(height: 3.0, color: color, opacity: 0.95)
        }
        let ratio = min(1.0, max(0.24, dropped / colors.maxPct))
        let height = 3.0 + (CGFloat(ratio) * 18.0 - 3.0) * fill
        let color = day.kind == .today ? accentColor : accentColor.opacity(0.45)
        return SparkBarVisual(height: height, color: color, opacity: 0.25 + 0.75 * Double(fill))
    }
}

/// 悬停「周用量」列时展示的本周期每日实测掉额与节奏明细玻璃浮层（严禁嵌套第二层 .glassEffect）
struct ComposerStatusBarWeeklyTooltipCard: View {
    let cycle: WeeklyQuotaCycleBreakdown
    let tone: ComposerStatusBarTone
    var hasNo5hLimit: Bool = false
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

        VStack(alignment: .leading, spacing: 6) {
            headerRow(primaryText: primaryText, secondaryText: secondaryText)

            Rectangle().fill(dividerColor).frame(height: 0.5)

            dailyBreakdownSection(primaryText: primaryText, secondaryText: secondaryText, mutedText: mutedText)

            Rectangle().fill(dividerColor).frame(height: 0.5)

            paceSummaryRow(primaryText: primaryText, secondaryText: secondaryText, mutedText: mutedText)

            footerNoteRow(secondaryText: secondaryText, mutedText: mutedText)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(width: 304, alignment: .leading)
        .background(shape.fill(cardBg))
        .overlay(shape.strokeBorder(borderCol, lineWidth: 0.75))
        .shadow(color: Color.black.opacity(isDarkBackdrop ? 0.42 : 0.14), radius: 14, x: 0, y: 6)
    }
}

private extension ComposerStatusBarWeeklyTooltipCard {
    struct ChartPalette {
        let primary: Color
        let secondary: Color
        let muted: Color
        let accent: Color
        let historyBar: Color
    }

    func headerRow(primaryText: Color, secondaryText: Color) -> some View {
        let usedText = String(format: "%.1f%%", cycle.usedPct)
        let leftText = String(format: "%.1f%%", cycle.remainingPct)
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(L10n.tr("本周期已用 \(usedText)", en: "Cycle Used \(usedText)"))
                .font(.system(size: 11.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(primaryText)
                .lineLimit(1)

            Spacer(minLength: 6)

            Text(L10n.tr("余 \(leftText) · \(cycle.resetCountdownText)", en: "Left \(leftText) · \(cycle.resetCountdownText)"))
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(secondaryText)
                .lineLimit(1)
        }
    }

    func dailyBreakdownSection(primaryText: Color, secondaryText: Color, mutedText: Color) -> some View {
        let accent = ComposerStatusBarSharedStyle.toneColor(for: tone, isDarkBackdrop: isDarkBackdrop)
        let historyBar = Color(red: 0x64 / 255.0, green: 0x74 / 255.0, blue: 0x8B / 255.0)
            .opacity(isDarkBackdrop ? 0.85 : 0.72)
        let palette = ChartPalette(
            primary: primaryText,
            secondary: secondaryText,
            muted: mutedText,
            accent: accent,
            historyBar: historyBar
        )
        let maxPct = max(5.0, cycle.days.compactMap(\.droppedPct).max() ?? 5.0)

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(L10n.tr("每日实测掉额（当前周期）", en: "Daily Quota Drop (Current Cycle)"))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(secondaryText)
                    .lineLimit(1)

                Spacer(minLength: 4)

                let metaText = hasNo5hLimit
                    ? "\(cycle.groupDisplayName) · \(L10n.tr("无 5h 限制", en: "No 5h limit"))"
                    : cycle.groupDisplayName
                Text(metaText)
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(mutedText)
                    .lineLimit(1)
            }

            HStack(alignment: .bottom, spacing: 5) {
                ForEach(cycle.days) { day in
                    dayColumn(day: day, maxPct: maxPct, palette: palette)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    func dayColumn(day: WeeklyQuotaCycleDayItem, maxPct: Double, palette: ChartPalette) -> some View {
        let isToday = day.kind == .today
        let isFuture = day.kind == .future
        let barHeight = resolveChartBarHeight(day: day, maxPct: maxPct)
        let barColor = resolveChartBarColor(day: day, palette: palette)
        let valueLabel = resolveValueLabel(day: day)
        let valueColor = isToday && (day.droppedPct ?? 0) > 0 ? palette.primary : palette.muted

        return VStack(spacing: 2) {
            Spacer(minLength: 0)
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(barColor)
                .frame(maxWidth: 14, minHeight: barHeight, maxHeight: barHeight)

            Text(day.shortDateLabel)
                .font(.system(size: 8.5, weight: isToday ? .semibold : .regular, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(isToday ? palette.primary : (isFuture ? palette.muted.opacity(0.6) : palette.secondary))
                .lineLimit(1)

            Text(valueLabel)
                .font(.system(size: 8, weight: .regular, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(valueColor)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, minHeight: 46, maxHeight: 46, alignment: .bottom)
    }

    func resolveChartBarHeight(day: WeeklyQuotaCycleDayItem, maxPct: Double) -> CGFloat {
        if day.kind == .future { return 2 }
        guard let dropped = day.droppedPct else { return 2 }
        if dropped <= 0.05 { return 2.5 }
        return max(3, min(22, CGFloat(dropped / max(1.0, maxPct)) * 22))
    }

    func resolveChartBarColor(day: WeeklyQuotaCycleDayItem, palette: ChartPalette) -> Color {
        if day.kind == .future { return palette.muted.opacity(0.20) }
        guard let dropped = day.droppedPct, dropped > 0.05 else {
            return palette.muted.opacity(0.32)
        }
        return day.kind == .today ? palette.accent : palette.historyBar
    }

    func resolveValueLabel(day: WeeklyQuotaCycleDayItem) -> String {
        if day.kind == .future { return "·" }
        guard let dropped = day.droppedPct else { return "–" }
        return String(format: "%.1f%%", dropped)
    }

    func paceSummaryRow(primaryText: Color, secondaryText: Color, mutedText: Color) -> some View {
        let avgText = String(format: "%.1f", cycle.dailyAverageUsedPct)
        let rightText: String = {
            if let budget = cycle.remainingDailyBudgetPct {
                let dText = String(format: "%.1f", cycle.remainingDays)
                let bText = String(format: "%.1f", budget)
                return L10n.tr("余 \(dText)天可日均 \(bText)%", en: "\(dText)d left · \(bText)%/d")
            }
            return L10n.tr("即将进入下个重置周期", en: "Cycle ending soon")
        }()

        return HStack(spacing: 6) {
            Text(L10n.tr("周期日均 \(avgText)%/天", en: "Avg \(avgText)%/d"))
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(primaryText)
                .lineLimit(1)

            Spacer(minLength: 4)

            Text(rightText)
                .font(.system(size: 10, weight: .regular, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(secondaryText)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .foregroundStyle(mutedText)
    }

    func footerNoteRow(secondaryText: Color, mutedText: Color) -> some View {
        let leftNote: String = {
            if let untracked = cycle.untrackedPct {
                let uText = String(format: "%.1f%%", untracked)
                return L10n.tr("含早期/离线未逐日记录 \(uText)", en: "Untracked prior \(uText)")
            }
            return L10n.tr("本周期已完整逐日记录", en: "Full cycle recorded")
        }()
        let rightNote = cycle.isMultiDeviceSynced
            ? L10n.tr("多端按账号去重", en: "Multi-Mac max dedup")
            : L10n.tr("仅本机在线采样", en: "Local sampling")

        return HStack(spacing: 6) {
            Text(leftNote)
                .font(.system(size: 9.5, weight: .regular, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(cycle.untrackedPct != nil ? secondaryText : mutedText)
                .lineLimit(1)

            Spacer(minLength: 4)

            Text(rightNote)
                .font(.system(size: 9.5, weight: .regular))
                .foregroundStyle(mutedText)
                .lineLimit(1)
        }
    }
}
