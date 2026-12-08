import AgyPulseCore
import SwiftUI

/// 一体式抽屉顶行：实时活动状态圆点 + 会话标题 + 活跃模型名 + 右侧简洁活动短态
struct ComposerStatusBarDrawerHeaderRow: View {
    let header: ComposerStatusBarDrawerHeader
    let motionStyle: ComposerStatusBarMotionStyle
    let isDarkBackdrop: Bool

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

/// 抽屉主视觉上下文带：大号百分比 + 已用/上限/85%压缩线余量 + 8pt 连续分段槽 + 极简一行真实图例
struct ComposerStatusBarDrawerContextBand: View {
    let context: ComposerStatusBarDrawerContext
    let isDarkBackdrop: Bool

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
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(context.hasSteps ? "\(context.usagePercent)%" : "-%")
                    .font(.system(size: 27, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(severityColor)

                Text(contextMetricSubtitle)
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(primaryText.opacity(0.90))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 8)

                Text(L10n.tr("当前上下文", en: "Context"))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(mutedText)
                    .lineLimit(1)
            }

            contextProportionTrack(
                accentColor: accentColor,
                successColor: successColor,
                dangerColor: dangerColor
            )

            HStack(spacing: 10) {
                legendDotItem(
                    dotColor: accentColor,
                    text: L10n.tr(
                        "已缓存 \(TelemetryCopyFormatter.formatCompactTokens(context.cachedTokens))",
                        en: "Cached \(TelemetryCopyFormatter.formatCompactTokens(context.cachedTokens))"
                    ),
                    textColor: secondaryText
                )

                legendDotItem(
                    dotColor: successColor,
                    text: L10n.tr(
                        "本轮新增 \(TelemetryCopyFormatter.formatCompactTokens(context.inputTokens))",
                        en: "New \(TelemetryCopyFormatter.formatCompactTokens(context.inputTokens))"
                    ),
                    textColor: secondaryText
                )

                legendDotItem(
                    dotColor: mutedText.opacity(0.55),
                    text: L10n.tr(
                        "剩余 \(TelemetryCopyFormatter.formatCompactTokens(context.remainingTokens))",
                        en: "Free \(TelemetryCopyFormatter.formatCompactTokens(context.remainingTokens))"
                    ),
                    textColor: mutedText
                )

                if context.compactCount > 0 {
                    Text("·")
                        .font(.system(size: 10))
                        .foregroundStyle(mutedText)
                    Text(L10n.tr("已压缩 \(context.compactCount) 次", en: "Compacted \(context.compactCount)x"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(SemanticTokens.compactingSpec.color(isDark: isDarkBackdrop))
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                Text(L10n.tr("85% 自动压缩线", en: "85% Auto-Compact"))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(dangerColor)
                    .lineLimit(1)
            }
        }
    }

    private var contextMetricSubtitle: String {
        let usedText = TelemetryCopyFormatter.formatCompactTokens(context.usedTokens)
        let capText = TelemetryCopyFormatter.formatCompactTokens(context.capTokens)
        if context.exceededCompactTokens > 0 {
            let overText = TelemetryCopyFormatter.formatCompactTokens(context.exceededCompactTokens)
            return L10n.tr(
                "\(usedText) / \(capText) · 已超 85% 自动压缩线 \(overText)",
                en: "\(usedText) / \(capText) · \(overText) past 85% compact line"
            )
        }
        let remText = TelemetryCopyFormatter.formatCompactTokens(context.remainingToCompactTokens)
        return L10n.tr(
            "\(usedText) / \(capText) · 距 85% 自动压缩线余 \(remText)",
            en: "\(usedText) / \(capText) · \(remText) to 85% compact line"
        )
    }

    private func contextProportionTrack(
        accentColor: Color,
        successColor: Color,
        dangerColor: Color
    ) -> some View {
        let trackFill = isDarkBackdrop
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.11)
            : Color.black.opacity(0.075)

        return GeometryReader { geo in
            let width = max(1, geo.size.width)
            let cachedW = width * CGFloat(context.cachedRatio)
            let inputW = width * CGFloat(context.inputRatio)
            let markerX = min(width - 1.5, max(0, width * CGFloat(ComposerStatusBarDrawerContext.autoCompactLineRatio)))

            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(trackFill)
                    .frame(height: 8)

                HStack(spacing: 0) {
                    if cachedW > 0.5 {
                        Rectangle()
                            .fill(accentColor)
                            .frame(width: cachedW, height: 8)
                    }
                    if inputW > 0.5 {
                        Rectangle()
                            .fill(successColor)
                            .frame(width: inputW, height: 8)
                    }
                }
                .clipShape(Capsule(style: .continuous))

                Rectangle()
                    .fill(dangerColor)
                    .frame(width: 1.5, height: 12)
                    .offset(x: markerX)
            }
            .frame(height: 12, alignment: .center)
        }
        .frame(height: 12)
    }

    private func legendDotItem(dotColor: Color, text: String, textColor: Color) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(dotColor)
                .frame(width: 5.5, height: 5.5)
            Text(text)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(textColor)
                .lineLimit(1)
        }
    }
}

/// 开放式 3 列摘要流：5h 额度 | 周用量 | 生成速率（仅两道 0.5pt 竖线分隔，零内部方框）
struct ComposerStatusBarDrawerSummaryColumns: View {
    let quota5h: ComposerStatusBarDrawerQuotaColumn
    let quotaWeekly: ComposerStatusBarDrawerQuotaColumn
    let speed: ComposerStatusBarDrawerSpeedColumn
    let isDarkBackdrop: Bool

    var body: some View {
        let dividerColor = ComposerStatusBarSharedStyle.dividerColor(isDarkBackdrop: isDarkBackdrop)

        HStack(alignment: .top, spacing: 14) {
            quotaColumnView(quota5h)
                .frame(maxWidth: .infinity, alignment: .leading)

            Rectangle()
                .fill(dividerColor)
                .frame(width: 0.5, height: 48)
                .padding(.top, 2)

            quotaColumnView(quotaWeekly)
                .frame(maxWidth: .infinity, alignment: .leading)

            Rectangle()
                .fill(dividerColor)
                .frame(width: 0.5, height: 48)
                .padding(.top, 2)

            speedColumnView
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func quotaColumnView(_ column: ComposerStatusBarDrawerQuotaColumn) -> some View {
        let secondaryText = SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop)
        let mutedText = SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)
        let valueColor = column.hasData
            ? ComposerStatusBarSharedStyle.toneColor(for: column.tone, isDarkBackdrop: isDarkBackdrop)
            : mutedText
        let trackFill = isDarkBackdrop
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.11)
            : Color.black.opacity(0.075)
        let fillRatio = column.hasData ? max(0.02, min(1.0, column.remainingPct / 100.0)) : 0

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text(column.title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(secondaryText)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text(column.resetCountdownText)
                    .font(.system(size: 10, weight: .regular, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(mutedText)
                    .lineLimit(1)
            }

            Text(column.percentText)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(valueColor)
                .lineLimit(1)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(trackFill)
                        .frame(height: 3)

                    if fillRatio > 0 {
                        Capsule(style: .continuous)
                            .fill(valueColor)
                            .frame(width: max(3, geo.size.width * CGFloat(fillRatio)), height: 3)
                    }
                }
            }
            .frame(height: 3)
        }
    }

    private var speedColumnView: some View {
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

                    Text("t/s")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(mutedText)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                ComposerStatusBarDrawerSparkBars(
                    values: speed.recentSparkValues,
                    isDarkBackdrop: isDarkBackdrop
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
}
