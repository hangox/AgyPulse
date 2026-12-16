import AgyPulseCore
import SwiftUI

/// 一体式抽屉顶行：实时活动状态圆点 + 会话标题 + 活跃模型名 + 右侧简洁活动短态
struct ComposerStatusBarDrawerHeaderRow: View {
    let header: ComposerStatusBarDrawerHeader
    let motionStyle: ComposerStatusBarMotionStyle
    let isDarkBackdrop: Bool
    var hiddenMorphSlots: Set<DrawerMorphSlot> = []

    var body: some View {
        let primaryText = SemanticTokens.textPrimarySpec.color(isDark: isDarkBackdrop)
        let secondaryText = SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop)
        let mutedText = SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)

        HStack(spacing: 7) {
            ComposerStatusBarActivityDotView(
                activityState: header.activityState,
                motionStyle: motionStyle,
                isDarkBackdrop: isDarkBackdrop,
                uiScale: 1.05
            )
            .drawerMorphTargetAnchor(.activityDot)
            .opacity(hiddenMorphSlots.contains(.activityDot) ? 0 : 1)

            Text(header.conversationTitle)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(primaryText)
                .lineLimit(1)
                .truncationMode(.tail)

            Text("·")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(mutedText)

            Text(header.modelLabel)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(secondaryText)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(0.5)

            Spacer(minLength: 10)

            Text(header.liveActivityTitle)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(activityStatusColor)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)
        }
    }

    private var activityStatusColor: Color {
        switch header.activityState {
        case .idle:
            return SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop)
        case .thinking:
            return SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)
        case .streaming:
            return SemanticTokens.successSpec.color(isDark: isDarkBackdrop)
        case .tool:
            return SemanticTokens.warningSpec.color(isDark: isDarkBackdrop)
        case .compacting:
            return SemanticTokens.compactingSpec.color(isDark: isDarkBackdrop)
        }
    }
}

/// 开放式 3/4 列摘要流：5h 额度 | 周用量 | 生成速率 (| 今日消耗)（仅 0.5pt 竖线分隔，零内部方框）
struct ComposerStatusBarDrawerSummaryColumns: View {
    let quota5h: ComposerStatusBarDrawerQuotaColumn
    let quotaWeekly: ComposerStatusBarDrawerQuotaColumn
    let speed: ComposerStatusBarDrawerSpeedColumn
    var today: ComposerStatusBarDrawerTodayColumn = .empty
    var showsTodayColumn: Bool = false
    let isDarkBackdrop: Bool
    var kineticMetrics: DrawerKineticMetrics = .full
    var hiddenMorphSlots: Set<DrawerMorphSlot> = []
    @Binding var isTodayHovered: Bool
    @Binding var isWeeklyHovered: Bool

    var body: some View {
        let dividerColor = ComposerStatusBarSharedStyle.dividerColor(isDarkBackdrop: isDarkBackdrop)

        HStack(alignment: .top, spacing: showsTodayColumn ? 12 : 14) {
            quotaColumnView(quota5h, morphSlot: .quota5h, barFill: kineticMetrics.quota5hBarFill)
                .frame(maxWidth: .infinity, alignment: .leading)

            summaryVerticalDivider(color: dividerColor)

            weeklyQuotaColumnView
                .frame(maxWidth: .infinity, alignment: .leading)

            summaryVerticalDivider(color: dividerColor)

            speedColumnView
                .frame(maxWidth: .infinity, alignment: .leading)

            if showsTodayColumn {
                summaryVerticalDivider(color: dividerColor)

                todayColumnView
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

private extension ComposerStatusBarDrawerSummaryColumns {
    func summaryVerticalDivider(color: Color) -> some View {
        Rectangle()
            .fill(color)
            .frame(width: 0.5, height: 54)
            .scaleEffect(x: 1, y: max(0.01, kineticMetrics.verticalDividerScale), anchor: .top)
            .padding(.top, 2)
    }

    var weeklyQuotaColumnView: some View {
        let hoverBg = isWeeklyHovered
            ? (isDarkBackdrop ? Color.white.opacity(0.05) : Color.black.opacity(0.035))
            : Color.clear

        return quotaColumnView(
            quotaWeekly,
            morphSlot: .quotaWeekly,
            barFill: kineticMetrics.quotaWeeklyBarFill,
            isTitleHighlighted: isWeeklyHovered
        )
        .padding(.horizontal, 5)
        .padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(hoverBg))
        .padding(.horizontal, -5)
        .padding(.vertical, -3)
        .contentShape(Rectangle())
        .onHover { hovering in
            isWeeklyHovered = hovering
        }
    }

    func quotaColumnView(
        _ column: ComposerStatusBarDrawerQuotaColumn,
        morphSlot: DrawerMorphSlot,
        barFill: CGFloat,
        isTitleHighlighted: Bool = false
    ) -> some View {
        let primaryText = SemanticTokens.textPrimarySpec.color(isDark: isDarkBackdrop)
        let secondaryText = SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop)
        let mutedText = SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)
        let valueColor = column.hasData
            ? ComposerStatusBarSharedStyle.toneColor(for: column.tone, isDarkBackdrop: isDarkBackdrop)
            : mutedText
        let fillRatio = column.hasData ? max(0.02, min(1.0, column.remainingPct / 100.0)) : 0

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text(column.title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(isTitleHighlighted ? primaryText : secondaryText)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text(column.resetCountdownText)
                    .font(.system(size: 10, weight: .regular, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(mutedText)
                    .lineLimit(1)
            }

            HStack(alignment: .bottom, spacing: 6) {
                Text(column.percentText)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(valueColor)
                    .lineLimit(1)
                    .drawerMorphTargetAnchor(morphSlot)
                    .opacity(hiddenMorphSlots.contains(morphSlot) ? 0 : 1)

                if let cycle = column.weeklyCycle, !cycle.days.isEmpty {
                    Spacer(minLength: 4)

                    ComposerStatusBarWeeklySparkBars(
                        days: cycle.days,
                        accentColor: valueColor,
                        isDarkBackdrop: isDarkBackdrop,
                        kineticMetrics: kineticMetrics
                    )
                }
            }

            quotaProgressBar(fillRatio: fillRatio, barFill: barFill, valueColor: valueColor)

            if let dailyDropText = column.dailyDropText {
                Text(dailyDropText)
                    .font(.system(size: 10, weight: .regular, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(mutedText)
                    .lineLimit(1)
            }
        }
    }

    func quotaProgressBar(fillRatio: Double, barFill: CGFloat, valueColor: Color) -> some View {
        let trackFill = isDarkBackdrop
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.11)
            : Color.black.opacity(0.075)
        return GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(trackFill)
                    .frame(height: 3)

                if fillRatio > 0, barFill > 0.001 {
                    Capsule(style: .continuous)
                        .fill(valueColor)
                        .frame(width: max(3 * barFill, geo.size.width * CGFloat(fillRatio) * barFill), height: 3)
                }
            }
        }
        .frame(height: 3)
    }

    var speedColumnView: some View {
        let secondaryText = SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop)
        let mutedText = SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)
        let accentColor = SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)
        let cacheColor = speed.hasSteps
            ? ComposerStatusBarSharedStyle.toneColor(for: speed.cacheHitTone, isDarkBackdrop: isDarkBackdrop)
            : mutedText

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text(L10n.tr("生成速率", en: "Speed"))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(secondaryText)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if speed.hasSteps {
                    Text(L10n.tr("均 \(String(format: "%.1f", speed.avgTps))", en: "Avg \(String(format: "%.1f", speed.avgTps))"))
                        .font(.system(size: 10, weight: .regular, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(mutedText)
                        .lineLimit(1)
                }
            }

            HStack(alignment: .bottom, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 2.5) {
                    Text(speed.primaryTpsText)
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(speed.hasSteps ? accentColor : mutedText)
                        .lineLimit(1)
                        .drawerMorphTargetAnchor(.speed)
                        .opacity(hiddenMorphSlots.contains(.speed) ? 0 : 1)

                    Text("t/s")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(mutedText)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                ComposerStatusBarDrawerSparkBars(
                    values: speed.recentSparkValues,
                    isDarkBackdrop: isDarkBackdrop,
                    kineticMetrics: kineticMetrics
                )
            }

            HStack(spacing: 4) {
                Text(L10n.tr("缓存命中 \(speed.cacheHitText)", en: "Cache \(speed.cacheHitText)"))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(cacheColor)
                    .lineLimit(1)

                Text("·")
                    .font(.system(size: 10))
                    .foregroundStyle(mutedText)

                Text(L10n.tr("首字 \(speed.ttftText)", en: "TTFT \(speed.ttftText)"))
                    .font(.system(size: 10, weight: .regular, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(mutedText)
                    .lineLimit(1)
            }
        }
    }

    var todayColumnView: some View {
        let primaryText = SemanticTokens.textPrimarySpec.color(isDark: isDarkBackdrop)
        let secondaryText = SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop)
        let mutedText = SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)
        let sparkTint = isDarkBackdrop
            ? SemanticTokens.textSecondarySpec.color(isDark: true)
            : Color(red: 0x47 / 255.0, green: 0x55 / 255.0, blue: 0x69 / 255.0)
        let hoverBg = isTodayHovered
            ? (isDarkBackdrop ? Color.white.opacity(0.05) : Color.black.opacity(0.035))
            : Color.clear

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text(today.columnTitle)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(isTodayHovered ? primaryText : secondaryText)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text(today.metaBadgeText)
                    .font(.system(size: 10, weight: .regular, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(mutedText)
                    .lineLimit(1)
            }

            HStack(alignment: .bottom, spacing: 6) {
                Text(today.totalTokensText)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(
                        today.hasData
                            ? primaryText
                            : (today.isShowingYesterdayFallback ? secondaryText : mutedText)
                    )
                    .lineLimit(1)
                    .drawerMorphTargetAnchor(.today)
                    .opacity(hiddenMorphSlots.contains(.today) ? 0 : 1)

                Spacer(minLength: 4)

                ComposerStatusBarDrawerSparkBars(
                    values: today.hourlySparkValues,
                    isDarkBackdrop: isDarkBackdrop,
                    barColor: sparkTint,
                    kineticMetrics: kineticMetrics
                )
            }

            Text(today.subtitleText)
                .font(.system(size: 10, weight: .regular, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(mutedText)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(hoverBg))
        .padding(.horizontal, -5)
        .padding(.vertical, -3)
        .contentShape(Rectangle())
        .onHover { hovering in
            isTodayHovered = hovering
        }
    }
}
