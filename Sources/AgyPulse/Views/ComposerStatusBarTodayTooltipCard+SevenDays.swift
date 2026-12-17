import AgyPulseCore
import SwiftUI

extension ComposerStatusBarTodayTooltipCard {
    struct SevenDaysPalette {
        let primary: Color
        let secondary: Color
        let muted: Color
        let accent: Color
        let historyBar: Color
    }

    func sevenDaysTrendSection(primaryText: Color, secondaryText: Color, mutedText: Color) -> some View {
        let days = Array(today.recentDays.suffix(7))
        let maxTokens = max(1, days.map { max(0, $0.totalTokens) }.max() ?? 1)
        let todayKey = DailyUsageSnapshot.dayKey(for: Date())
        let palette = SevenDaysPalette(
            primary: primaryText,
            secondary: secondaryText,
            muted: mutedText,
            accent: SemanticTokens.accentSpec.color(isDark: isDarkBackdrop),
            historyBar: Color(red: 0x64 / 255.0, green: 0x74 / 255.0, blue: 0x8B / 255.0)
                .opacity(isDarkBackdrop ? 0.85 : 0.72)
        )

        return VStack(alignment: .leading, spacing: 5) {
            sevenDaysHeaderRow(palette: palette)

            HStack(alignment: .bottom, spacing: 5) {
                ForEach(days, id: \.dateKey) { day in
                    sevenDaysBarColumn(
                        day: day,
                        maxTokens: maxTokens,
                        isToday: day.dateKey == todayKey,
                        palette: palette
                    )
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func sevenDaysHeaderRow(palette: SevenDaysPalette) -> some View {
        let sevenText = TelemetryCopyFormatter.formatCompactVolumeTokens(today.recentSevenDaysTotalTokens)
        let rightSummary: String = {
            if let cycleText = today.currentCycleTokensText {
                return L10n.tr(
                    "本周期 \(cycleText) · 7日 \(sevenText)",
                    en: "Cycle \(cycleText) · 7d \(sevenText)"
                )
            }
            return L10n.tr("7日合计 \(sevenText)", en: "7d Total \(sevenText)")
        }()

        return HStack(spacing: 6) {
            Text(L10n.tr("近 7 天趋势", en: "7-Day Trend"))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(palette.secondary)
                .lineLimit(1)

            Spacer(minLength: 4)

            Text(rightSummary)
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(palette.muted)
                .lineLimit(1)
        }
    }

    private func sevenDaysBarColumn(
        day: DailyUsageDayBrief,
        maxTokens: Int,
        isToday: Bool,
        palette: SevenDaysPalette
    ) -> some View {
        let tokens = max(0, day.totalTokens)
        let ratio = CGFloat(tokens) / CGFloat(max(1, maxTokens))
        let barHeight: CGFloat = tokens > 0 ? max(3, ratio * 22) : 2
        let barColor: Color = {
            if tokens == 0 {
                return palette.muted.opacity(0.25)
            }
            return isToday ? palette.accent : palette.historyBar
        }()
        let valueText = tokens > 0 ? TelemetryCopyFormatter.formatCompactVolumeTokens(tokens) : "0"

        return VStack(spacing: 2) {
            Spacer(minLength: 0)
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(barColor)
                .frame(maxWidth: 14, minHeight: barHeight, maxHeight: barHeight)

            Text(Self.shortDateLabel(dateKey: day.dateKey, isToday: isToday))
                .font(.system(size: 8.5, weight: isToday ? .semibold : .regular, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(isToday ? palette.primary : palette.secondary)
                .lineLimit(1)

            Text(valueText)
                .font(.system(size: 8, weight: .regular, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(tokens > 0 && isToday ? palette.primary : palette.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44, alignment: .bottom)
    }

    private static func shortDateLabel(dateKey: String, isToday: Bool) -> String {
        if isToday {
            return L10n.tr("今", en: "Now")
        }
        let parts = dateKey.split(separator: "-")
        guard parts.count == 3 else {
            return dateKey
        }
        return "\(parts[1])/\(parts[2])"
    }
}
