import AgyPulseCore
import SwiftUI

/// 悬停「今日消耗」列或窄窗底栏补位项时展示的玻璃明细浮层（严禁嵌套第二层 .glassEffect）
struct ComposerStatusBarTodayTooltipCard: View {
    let today: ComposerStatusBarDrawerTodayColumn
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

            if today.totalTokens > 0 {
                Rectangle().fill(dividerColor).frame(height: 0.5)
                tokenBreakdownSection(primaryText: primaryText, mutedText: mutedText)
            }

            if today.recentSevenDaysTotalTokens > 0 && !today.recentDays.isEmpty {
                Rectangle().fill(dividerColor).frame(height: 0.5)
                sevenDaysTrendSection(primaryText: primaryText, secondaryText: secondaryText, mutedText: mutedText)
            }

            if !today.modelBreakdowns.isEmpty {
                Rectangle().fill(dividerColor).frame(height: 0.5)
                modelBreakdownSection(primaryText: primaryText, secondaryText: secondaryText, mutedText: mutedText)
            }

            if today.deviceBreakdowns.count > 1 {
                Rectangle().fill(dividerColor).frame(height: 0.5)
                deviceBreakdownSection(primaryText: primaryText, secondaryText: secondaryText, mutedText: mutedText)
            }

            if let estWeekly = today.estimatedSessionWeeklyPctText {
                Rectangle().fill(dividerColor).frame(height: 0.5)
                calibrationEstimateRow(estWeekly: estWeekly, secondaryText: secondaryText, mutedText: mutedText)
            }

            footerNoteRow(secondaryText: secondaryText, mutedText: mutedText)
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

    private func headerRow(primaryText: Color, secondaryText: Color) -> some View {
        let titleText: String = {
            if today.hasData {
                return L10n.tr(
                    "今日消耗 · 总计 \(today.totalTokensText)",
                    en: "Today · Total \(today.totalTokensText)"
                )
            }
            if today.isShowingYesterdayFallback {
                return L10n.tr(
                    "今日暂无 · 昨日 \(today.totalTokensText)",
                    en: "0 Today · Yest \(today.totalTokensText)"
                )
            }
            return L10n.tr("近 7 天消耗", en: "Last 7 Days")
        }()
        let shareSuffix: String = today.sessionSharePct.map { pct in
            let formatted = String(format: "%.0f%%", pct)
            return L10n.tr(" · 本会话 \(formatted)", en: " · Sess \(formatted)")
        } ?? ""

        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(titleText)
                .font(.system(size: 11.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(primaryText)
                .lineLimit(1)

            Spacer(minLength: 6)

            Text("\(today.metaBadgeText)\(shareSuffix)")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(secondaryText)
                .lineLimit(1)
        }
    }

    private func tokenBreakdownSection(primaryText: Color, mutedText: Color) -> some View {
        let slateColor = Color(red: 0x64 / 255.0, green: 0x74 / 255.0, blue: 0x8B / 255.0)
        let accentColor = SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)
        let successColor = SemanticTokens.successSpec.color(isDark: isDarkBackdrop)
        let inText = TelemetryCopyFormatter.formatCompactTokens(today.inputTokens)
        let cacheText = TelemetryCopyFormatter.formatCompactTokens(today.cachedTokens)
        let outText = TelemetryCopyFormatter.formatCompactTokens(today.outputTokens)
        let thinkText = TelemetryCopyFormatter.formatCompactTokens(today.thinkingTokens)
        let candText = TelemetryCopyFormatter.formatCompactTokens(today.candidateTokens)

        return VStack(alignment: .leading, spacing: 4) {
            breakdownRow(
                dotColor: successColor, label: L10n.tr("新增输入", en: "New Input"),
                value: inText, detail: L10n.tr("未命中缓存输入", en: "Uncached prompt"),
                colors: (primaryText, mutedText)
            )
            breakdownRow(
                dotColor: accentColor, label: L10n.tr("缓存读取", en: "Cached"),
                value: cacheText,
                detail: today.isShowingYesterdayFallback
                    ? L10n.tr("昨日命中率 \(today.cacheHitText)", en: "Yest hit \(today.cacheHitText)")
                    : L10n.tr("今日命中率 \(today.cacheHitText)", en: "Hit rate \(today.cacheHitText)"),
                colors: (primaryText, mutedText)
            )
            breakdownRow(
                dotColor: slateColor, label: L10n.tr("模型输出", en: "Output"),
                value: outText, detail: L10n.tr("思考 \(thinkText) · 正文 \(candText)", en: "Think \(thinkText) · Text \(candText)"),
                colors: (primaryText, mutedText)
            )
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
                .frame(width: 52, alignment: .trailing)
                .lineLimit(1)

            Text(detail)
                .font(.system(size: 10, weight: .regular))
                .foregroundStyle(colors.muted)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func modelBreakdownSection(
        primaryText: Color,
        secondaryText: Color,
        mutedText: Color
    ) -> some View {
        let total = max(1, today.totalTokens)
        let barColor = SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop).opacity(0.68)
        let trackFill = isDarkBackdrop
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.11)
            : Color.black.opacity(0.075)

        return VStack(alignment: .leading, spacing: 3.5) {
            ForEach(today.modelBreakdowns.prefix(3)) { item in
                let ratio = min(1.0, max(0.06, Double(item.totalTokens) / Double(total)))
                let tokText = TelemetryCopyFormatter.formatCompactTokens(item.totalTokens)
                HStack(spacing: 6) {
                    Text(item.modelLabel)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(secondaryText)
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
                        .frame(width: 46, alignment: .trailing)
                        .lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .foregroundStyle(mutedText)
    }
}

private extension ComposerStatusBarTodayTooltipCard {
    func deviceBreakdownSection(
        primaryText: Color,
        secondaryText: Color,
        mutedText: Color
    ) -> some View {
        let total = max(1, today.totalTokens)
        let accentColor = SemanticTokens.accentSpec.color(isDark: isDarkBackdrop).opacity(0.72)
        let trackFill = isDarkBackdrop
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.11)
            : Color.black.opacity(0.075)

        return VStack(alignment: .leading, spacing: 3.5) {
            ForEach(today.deviceBreakdowns.prefix(4)) { device in
                let ratio = min(1.0, max(0.06, Double(device.totalTokens) / Double(total)))
                let tokText = TelemetryCopyFormatter.formatCompactTokens(device.totalTokens)
                HStack(spacing: 6) {
                    HStack(spacing: 4) {
                        Text(device.deviceName)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(secondaryText)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if device.isCurrentDevice {
                            Text(L10n.tr("本机", en: "This"))
                                .font(.system(size: 8.5, weight: .medium))
                                .foregroundStyle(mutedText)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    ZStack(alignment: .leading) {
                        Capsule(style: .continuous).fill(trackFill).frame(width: 48, height: 3.5)
                        Capsule(style: .continuous).fill(accentColor).frame(width: 48 * CGFloat(ratio), height: 3.5)
                    }

                    Text(tokText)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(primaryText)
                        .frame(width: 46, alignment: .trailing)
                        .lineLimit(1)
                }
            }
        }
    }

    private func calibrationEstimateRow(
        estWeekly: String,
        secondaryText: Color,
        mutedText: Color
    ) -> some View {
        let accentColor = SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)
        return HStack(spacing: 6) {
            Text(L10n.tr("本会话估算周额度", en: "Est. session weekly"))
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(secondaryText)
                .lineLimit(1)

            Text(estWeekly)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(accentColor)
                .lineLimit(1)

            Spacer(minLength: 4)

            Text(L10n.tr("\(today.calibrationSampleCount) 次动态校准", en: "\(today.calibrationSampleCount) cal samples"))
                .font(.system(size: 9.5, weight: .regular))
                .foregroundStyle(mutedText)
                .lineLimit(1)
        }
    }

    private func footerNoteRow(secondaryText: Color, mutedText: Color) -> some View {
        let weeklyLabel: String? = {
            if let resetDetail = today.weeklyResetDetailText {
                return resetDetail
            }
            if let weeklyDrop = today.quotaDailyDropWeeklyText {
                return L10n.tr("周额度 \(weeklyDrop)", en: "Weekly \(weeklyDrop)")
            }
            return nil
        }()
        let scopeNote = today.deviceBreakdowns.count > 1
            ? L10n.tr("已同步 \(today.deviceBreakdowns.count) 台设备", en: "\(today.deviceBreakdowns.count) Macs synced")
            : L10n.tr("仅统计本机会话", en: "Local sessions only")

        return HStack(spacing: 6) {
            if let weeklyLabel {
                Text(weeklyLabel)
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(scopeNote)
                .font(.system(size: 9.5, weight: .regular))
                .foregroundStyle(mutedText)
                .lineLimit(1)
        }
    }
}
