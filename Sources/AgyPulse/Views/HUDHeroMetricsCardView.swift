import AgyPulseCore
import SwiftUI

/// 大块 Liquid Glass 面板的核心双峰 Hero 指标卡（速率 + 缓存命中率双主角，下方三列均衡呈现上下文 / 首字延迟 / 累计输出）
public struct HUDHeroMetricsCardView: View, Equatable {
    public let slice: HUDHeroRenderSlice
    public let isDarkBackdrop: Bool

    public init(
        slice: HUDHeroRenderSlice,
        isDarkBackdrop: Bool
    ) {
        self.slice = slice
        self.isDarkBackdrop = isDarkBackdrop
    }

    public init(
        stats: ConversationStatsSnapshot,
        miniDisplay: MiniDotRingDisplay,
        isDarkBackdrop: Bool
    ) {
        self.slice = HUDHeroRenderSlice.build(
            from: stats,
            contextRatio: miniDisplay.contextRatio,
            contextSeverity: miniDisplay.severity
        )
        self.isDarkBackdrop = isDarkBackdrop
    }

    public var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                primarySpeedBlock
                verticalOpticalDivider
                primaryCacheBlock
            }

            horizontalOpticalDivider
            secondaryMetricsRow
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .liquidGlassWell(cornerRadius: 18, isDarkBackdrop: isDarkBackdrop)
    }
}

private extension HUDHeroMetricsCardView {
    struct CacheDisplaySpec {
        let color: Color
        let footnoteColor: Color
        let badgeText: String?
        let valueText: String
        let ratio: Double
        let footnoteText: String
        let tooltipText: String?
        let showsPercentSymbol: Bool
        let isTextStatus: Bool
    }

    var accentColor: Color {
        SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)
    }

    var accentTintColor: Color {
        SemanticTokens.accentTintSpec.color(isDark: isDarkBackdrop)
    }

    var cacheDisplaySpec: CacheDisplaySpec {
        let evaluated = slice.cacheDisplay
        let isTextStatus = !evaluated.showsPercentSymbol && evaluated.badgeText != nil
        let color: Color
        switch evaluated.tone {
        case .neutral:
            color = isTextStatus
                ? SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop)
                : SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)
        case .healthy:
            color = SemanticTokens.successSpec.color(isDark: isDarkBackdrop)
        case .warning:
            color = SemanticTokens.warningSpec.color(isDark: isDarkBackdrop)
        case .critical:
            color = SemanticTokens.dangerSpec.color(isDark: isDarkBackdrop)
        }
        let footnoteColor: Color
        if evaluated.latestStepRate != nil {
            switch evaluated.latestStepTone {
            case .warning:
                footnoteColor = SemanticTokens.warningSpec.color(isDark: isDarkBackdrop)
            case .critical:
                footnoteColor = SemanticTokens.dangerSpec.color(isDark: isDarkBackdrop)
            case .neutral, .healthy:
                footnoteColor = SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)
            }
        } else {
            footnoteColor = SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)
        }
        return CacheDisplaySpec(
            color: color,
            footnoteColor: footnoteColor,
            badgeText: evaluated.badgeText,
            valueText: evaluated.primaryText,
            ratio: evaluated.barRatio,
            footnoteText: evaluated.footnoteText,
            tooltipText: evaluated.tooltipText,
            showsPercentSymbol: evaluated.showsPercentSymbol,
            isTextStatus: isTextStatus
        )
    }

    var primarySpeedBlock: some View {
        let summary = slice.summary
        let speedText = hasSteps ? String(format: "%.1f", summary.latestStreamTps) : "-"

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(L10n.tr("流式生成速率", en: "Stream Speed"))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(SemanticTokens.textMuted)
                    .lineLimit(1)

                if let badgeText = slice.latestBadgeText {
                    latestStepBadge(badgeText: badgeText)
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                let speedFontSize: CGFloat = speedText.count >= 6 ? 22 : 26
                RollingDigitText(
                    text: speedText,
                    font: .system(size: speedFontSize, weight: .bold, design: .rounded),
                    fontSize: speedFontSize,
                    color: hasSteps ? accentColor : SemanticTokens.textPrimary,
                    minimumScaleFactor: 0.75
                )

                Text("tok/s")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(SemanticTokens.textMuted)
            }

            let speedFmt = L10n.tr("端到端 %.1f · 均 %.1f · 峰 %.1f", en: "E2E %.1f · Avg %.1f · Peak %.1f")
            let speedFootnote = hasSteps
                ? String(
                    format: speedFmt,
                    summary.latestE2eTps,
                    summary.avgStreamTps,
                    summary.peakStreamTps
                )
                : L10n.tr("端到端 - · 均 - · 峰 -", en: "E2E - · Avg - · Peak -")
            Text(speedFootnote)
                .font(.system(size: 9.5, weight: .regular, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(SemanticTokens.textMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.80)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    func latestStepBadge(badgeText: String) -> some View {
        let fgColor = slice.latestBadgeUsesModelColor
            ? StepModelBadgeStyle.foreground(for: slice.latestBadgePhase, isDarkBackdrop: isDarkBackdrop)
            : accentColor
        let bgColor = slice.latestBadgeUsesModelColor
            ? StepModelBadgeStyle.background(for: slice.latestBadgePhase, isDarkBackdrop: isDarkBackdrop)
            : accentTintColor

        return Text(verbatim: badgeText)
            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(fgColor)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule(style: .continuous).fill(bgColor))
            .help(slice.latestBadgeTooltip ?? badgeText)
    }

    var primaryCacheBlock: some View {
        let cache = cacheDisplaySpec

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(L10n.tr("缓存命中率", en: "Cache Hit"))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(SemanticTokens.textMuted)
                    .lineLimit(1)
                Spacer(minLength: 2)
                if let badgeText = cache.badgeText {
                    Text(badgeText)
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(cache.color)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            Capsule(style: .continuous)
                                .fill(cache.color.opacity(isDarkBackdrop ? 0.16 : 0.12))
                        )
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 1.5) {
                let cacheFontSize: CGFloat = cache.isTextStatus
                    ? 18
                    : (cache.valueText.count >= 5 ? 22 : 25)
                RollingDigitText(
                    text: cache.valueText,
                    font: .system(
                        size: cacheFontSize,
                        weight: cache.isTextStatus ? .semibold : .bold,
                        design: .rounded
                    ),
                    fontSize: cacheFontSize,
                    color: cache.color,
                    minimumScaleFactor: 0.78
                )

                if cache.showsPercentSymbol {
                    Text("%")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(cache.color.opacity(0.82))
                }
            }
            .frame(minHeight: 30, alignment: .leading)

            metricProgressBar(ratio: cache.ratio, color: cache.color)
                .padding(.top, 1)

            Text(cache.footnoteText)
                .font(.system(size: 9.5, weight: .regular, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(cache.footnoteColor)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(width: 112, alignment: .leading)
        .help(cache.tooltipText ?? L10n.tr("缓存命中率", en: "Cache Hit"))
    }
}

#if DEBUG
#Preview("Hero 指标卡 · 浅/深") {
    PreviewDualThemeStack(padding: 22) { isDark in
        HUDHeroMetricsCardView(
            stats: AgyPulsePreviewFixtures.makeSampleStats(),
            miniDisplay: AgyPulsePreviewFixtures.sampleMiniDisplayIdle,
            isDarkBackdrop: isDark
        )
        .frame(width: 352)
    }
}
#endif
