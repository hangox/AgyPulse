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
            HStack(alignment: .top, spacing: 10) {
                primarySpeedBlock
                verticalOpticalDivider
                    .padding(.top, HeroMetricsLayout.dividerTopPadding)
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

extension HUDHeroMetricsCardView {
    enum HeroMetricsLayout {
        static let cacheColumnWidth: CGFloat = 126
        static let headerRowHeight: CGFloat = 16
        static let headerToValueSpacing: CGFloat = 4
        static let primaryValueHeight: CGFloat = 30
        static let midBandHeight: CGFloat = 9
        static let footnoteRowHeight: CGFloat = 13
        static let dividerHeight: CGFloat = 62
        static let dividerTopPadding: CGFloat = 5
    }
}

private extension HUDHeroMetricsCardView {
    struct CacheDisplaySpec {
        let color: Color
        let footnoteColor: Color
        let steadyFootnoteText: String?
        let steadyFootnoteColor: Color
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
        let steadyFootnoteColor = resolveSteadyFootnoteColor(evaluated: evaluated)
        return CacheDisplaySpec(
            color: color,
            footnoteColor: footnoteColor,
            steadyFootnoteText: evaluated.steadyFootnoteText,
            steadyFootnoteColor: steadyFootnoteColor,
            badgeText: evaluated.badgeText,
            valueText: evaluated.primaryText,
            ratio: evaluated.barRatio,
            footnoteText: evaluated.footnoteText,
            tooltipText: evaluated.tooltipText,
            showsPercentSymbol: evaluated.showsPercentSymbol,
            isTextStatus: isTextStatus
        )
    }

    func resolveSteadyFootnoteColor(evaluated: CacheHitDisplayModel) -> Color {
        switch evaluated.steadyTone {
        case .warning:
            return SemanticTokens.warningSpec.color(isDark: isDarkBackdrop)
        case .critical:
            return SemanticTokens.dangerSpec.color(isDark: isDarkBackdrop)
        case .healthy:
            return evaluated.tone != .healthy
                ? SemanticTokens.successSpec.color(isDark: isDarkBackdrop)
                : SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop)
        case .neutral:
            return SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)
        }
    }

    var primarySpeedBlock: some View {
        let summary = slice.summary
        let speedText = hasSteps ? String(format: "%.1f", summary.latestStreamTps) : "-"

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(L10n.tr("流式生成速率", en: "Stream Speed"))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(SemanticTokens.textMuted)
                    .lineLimit(1)

                if let badgeText = slice.latestBadgeText {
                    latestStepBadge(badgeText: badgeText)
                }
            }
            .frame(height: HeroMetricsLayout.headerRowHeight, alignment: .leading)

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                let speedFontSize: CGFloat = speedText.count >= 6 ? 22 : 25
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
            .padding(.top, HeroMetricsLayout.headerToValueSpacing)
            .frame(height: HeroMetricsLayout.primaryValueHeight + HeroMetricsLayout.headerToValueSpacing, alignment: .bottomLeading)

            Color.clear
                .frame(height: HeroMetricsLayout.midBandHeight)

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
                .minimumScaleFactor(0.78)
                .frame(height: HeroMetricsLayout.footnoteRowHeight, alignment: .leading)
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

        return VStack(alignment: .leading, spacing: 0) {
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
            .frame(height: HeroMetricsLayout.headerRowHeight, alignment: .leading)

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
            .padding(.top, HeroMetricsLayout.headerToValueSpacing)
            .frame(height: HeroMetricsLayout.primaryValueHeight + HeroMetricsLayout.headerToValueSpacing, alignment: .bottomLeading)

            metricProgressBar(ratio: cache.ratio, color: cache.color)
                .frame(height: HeroMetricsLayout.midBandHeight, alignment: .center)

            cacheFootnoteView(cache: cache)
                .frame(height: HeroMetricsLayout.footnoteRowHeight, alignment: .leading)
        }
        .frame(width: HeroMetricsLayout.cacheColumnWidth, alignment: .leading)
        .help(cache.tooltipText ?? L10n.tr("缓存命中率", en: "Cache Hit"))
    }

    @ViewBuilder
    func cacheFootnoteView(cache: CacheDisplaySpec) -> some View {
        if let steadyText = cache.steadyFootnoteText {
            Text(makeCombinedCacheFootnote(steadyText: steadyText, cache: cache))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.78)
        } else {
            Text(cache.footnoteText)
                .font(.system(size: 9.5, weight: .regular, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(cache.footnoteColor)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
        }
    }

    func makeCombinedCacheFootnote(steadyText: String, cache: CacheDisplaySpec) -> AttributedString {
        var steadyAttr = AttributedString(steadyText)
        steadyAttr.font = .system(size: 9.5, weight: .medium, design: .monospaced)
        steadyAttr.foregroundColor = cache.steadyFootnoteColor

        var separatorAttr = AttributedString(" · ")
        separatorAttr.font = .system(size: 9.5, weight: .regular, design: .monospaced)
        separatorAttr.foregroundColor = SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)

        var stepAttr = AttributedString(cache.footnoteText)
        stepAttr.font = .system(size: 9.5, weight: .regular, design: .monospaced)
        stepAttr.foregroundColor = cache.footnoteColor

        return steadyAttr + separatorAttr + stepAttr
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
