import AgyPulseCore
import SwiftUI

private struct UsageColumnSpec {
    let title: String
    let metaBadge: String
    let primaryValue: String
    let primaryColor: Color
    let morphSlot: DrawerMorphSlot
    let sparkValues: [Double]
    let sparkTint: Color
    let subtitle: String
    let isHovered: Bool
}

/// 抽屉开放摘要流第 4/5 列（本会话消耗 & 今日消耗）共用视图渲染扩展
extension ComposerStatusBarDrawerSummaryColumns {
    var sessionColumnView: some View {
        let primaryText = SemanticTokens.textPrimarySpec.color(isDark: isDarkBackdrop)
        let mutedText = SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)
        let sparkTint = isDarkBackdrop
            ? SemanticTokens.accentSpec.color(isDark: true).opacity(0.85)
            : SemanticTokens.accentSpec.color(isDark: false).opacity(0.75)

        let spec = UsageColumnSpec(
            title: session.columnTitle,
            metaBadge: session.metaBadgeText,
            primaryValue: session.totalTokensText,
            primaryColor: session.hasData ? primaryText : mutedText,
            morphSlot: .session,
            sparkValues: session.recentStepSparkValues,
            sparkTint: sparkTint,
            subtitle: session.subtitleText,
            isHovered: isSessionHovered
        )
        return usageSummaryColumnView(spec: spec) { isSessionHovered = $0 }
    }

    var todayColumnView: some View {
        let primaryText = SemanticTokens.textPrimarySpec.color(isDark: isDarkBackdrop)
        let secondaryText = SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop)
        let mutedText = SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)
        let sparkTint = isDarkBackdrop
            ? SemanticTokens.textSecondarySpec.color(isDark: true)
            : Color(red: 0x47 / 255.0, green: 0x55 / 255.0, blue: 0x69 / 255.0)
        let valueColor = today.hasData
            ? primaryText
            : (today.isShowingYesterdayFallback ? secondaryText : mutedText)

        let spec = UsageColumnSpec(
            title: today.columnTitle,
            metaBadge: today.metaBadgeText,
            primaryValue: today.totalTokensText,
            primaryColor: valueColor,
            morphSlot: .today,
            sparkValues: today.hourlySparkValues,
            sparkTint: sparkTint,
            subtitle: today.subtitleText,
            isHovered: isTodayHovered
        )
        return usageSummaryColumnView(spec: spec) { isTodayHovered = $0 }
    }

    private func usageSummaryColumnView(
        spec: UsageColumnSpec,
        onHoverChange: @escaping (Bool) -> Void
    ) -> some View {
        let mutedText = SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)
        let hoverBg = spec.isHovered
            ? (isDarkBackdrop ? Color.white.opacity(0.05) : Color.black.opacity(0.035))
            : Color.clear

        return VStack(alignment: .leading, spacing: 5) {
            usageColumnHeaderRow(spec: spec)

            HStack(alignment: .bottom, spacing: 5) {
                Text(spec.primaryValue)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(spec.primaryColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.84)
                    .drawerMorphTargetAnchor(spec.morphSlot)
                    .opacity(hiddenMorphSlots.contains(spec.morphSlot) ? 0 : 1)

                Spacer(minLength: 3)

                ComposerStatusBarDrawerSparkBars(
                    values: spec.sparkValues,
                    isDarkBackdrop: isDarkBackdrop,
                    barColor: spec.sparkTint,
                    kineticMetrics: kineticMetrics
                )
            }

            Text(spec.subtitle)
                .font(.system(size: 10, weight: .regular, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(mutedText)
                .lineLimit(1)
                .minimumScaleFactor(0.84)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(hoverBg))
        .padding(.horizontal, -5)
        .padding(.vertical, -3)
        .contentShape(Rectangle())
        .onHover(perform: onHoverChange)
    }

    private func usageColumnHeaderRow(spec: UsageColumnSpec) -> some View {
        let primaryText = SemanticTokens.textPrimarySpec.color(isDark: isDarkBackdrop)
        let secondaryText = SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop)
        let mutedText = SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)

        return HStack(spacing: 4) {
            Text(spec.title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(spec.isHovered ? primaryText : secondaryText)
                .lineLimit(1)

            Spacer(minLength: 4)

            Text(spec.metaBadge)
                .font(.system(size: 10, weight: .regular, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(mutedText)
                .lineLimit(1)
        }
    }
}
