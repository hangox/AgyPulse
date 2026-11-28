import AgyPulseCore
import SwiftUI

/// 大块 Liquid Glass 面板的核心双峰 Hero 指标卡（速率 + 缓存命中率双主角，下方三列均衡呈现上下文 / 首字延迟 / 累计输出）
public struct HUDHeroMetricsCardView: View {
    public let stats: ConversationStatsSnapshot
    public let miniDisplay: MiniDotRingDisplay
    public let isDarkBackdrop: Bool

    public init(
        stats: ConversationStatsSnapshot,
        miniDisplay: MiniDotRingDisplay,
        isDarkBackdrop: Bool
    ) {
        self.stats = stats
        self.miniDisplay = miniDisplay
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
        let badgeText: String?
        let valueText: String
        let ratio: Double
        let footnoteText: String
        let showsPercentSymbol: Bool
        let isTextStatus: Bool
    }

    var hasSteps: Bool {
        stats.totalSteps > 0
    }

    var accentColor: Color {
        SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)
    }

    var accentTintColor: Color {
        SemanticTokens.accentTintSpec.color(isDark: isDarkBackdrop)
    }

    var cacheDisplaySpec: CacheDisplaySpec {
        let evaluated = CacheHitEvaluator.evaluate(stats: stats)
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
        return CacheDisplaySpec(
            color: color,
            badgeText: evaluated.badgeText,
            valueText: evaluated.primaryText,
            ratio: evaluated.barRatio,
            footnoteText: evaluated.footnoteText,
            showsPercentSymbol: evaluated.showsPercentSymbol,
            isTextStatus: isTextStatus
        )
    }

    var primarySpeedBlock: some View {
        let summary = stats.summary
        let latest = stats.steps.last
        let speedText = hasSteps ? String(format: "%.1f", summary.latestStreamTps) : "-"
        let showStepModel = stats.orchestrator != nil || stats.modelsUsed.count > 1

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("流式生成速率")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(SemanticTokens.textMuted)
                    .lineLimit(1)

                if let latest {
                    latestStepBadge(for: latest, showStepModel: showStepModel)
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

            let speedFootnote = hasSteps
                ? String(
                    format: "端到端 %.1f · 均 %.1f · 峰 %.1f",
                    summary.latestE2eTps,
                    summary.avgStreamTps,
                    summary.peakStreamTps
                )
                : "端到端 - · 均 - · 峰 -"
            Text(speedFootnote)
                .font(.system(size: 9.5, weight: .regular, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(SemanticTokens.textMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.80)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    func latestStepBadge(for latest: StepMetrics, showStepModel: Bool) -> some View {
        let modelTag = TelemetryCopyFormatter.stepModelTag(latest.modelLabel, in: stats.modelsUsed)
        let shouldAppendModel = showStepModel && !modelTag.isEmpty && modelTag != "-" && modelTag != "Unknown"
        let badgeText = shouldAppendModel ? "#\(latest.idx) · \(modelTag)" : "#\(latest.idx)"
        let fgColor = shouldAppendModel
            ? StepModelBadgeStyle.foreground(for: latest.orchestratorPhase, isDarkBackdrop: isDarkBackdrop)
            : accentColor
        let bgColor = shouldAppendModel
            ? StepModelBadgeStyle.background(for: latest.orchestratorPhase, isDarkBackdrop: isDarkBackdrop)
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
            .help(TelemetryCopyFormatter.stepModelTooltip(for: latest))
    }

    var primaryCacheBlock: some View {
        let cache = cacheDisplaySpec

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text("缓存命中率")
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
                .foregroundStyle(SemanticTokens.textMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(width: 112, alignment: .leading)
    }

    var secondaryMetricsRow: some View {
        HStack(alignment: .top, spacing: 10) {
            contextColumn
            ttftColumn
            cumulativeColumn
        }
    }

    var contextColumn: some View {
        let summary = stats.summary
        let ctxStr = hasSteps ? TelemetryCopyFormatter.formatCompactTokens(summary.latestContextTokens) : "-"
        let contextRatio = min(max(miniDisplay.contextRatio, hasSteps ? 0.02 : 0.0), 1.0)
        let contextBarColor = DropletVisualTokens.arcColor(
            severity: miniDisplay.severity,
            activityState: stats.liveActivity.state,
            isDarkBackdrop: isDarkBackdrop
        )

        return VStack(alignment: .leading, spacing: 3) {
            Text("当前上下文")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(SemanticTokens.textMuted)
                .lineLimit(1)
            RollingDigitText(
                text: ctxStr,
                font: .system(size: 14, weight: .bold, design: .rounded),
                fontSize: 14,
                color: SemanticTokens.textPrimary
            )
            metricProgressBar(ratio: contextRatio, color: contextBarColor)
                .padding(.top, 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var ttftColumn: some View {
        let summary = stats.summary
        let latest = stats.steps.last
        let ttftStr = hasSteps ? String(format: "%.1fs", summary.latestTtftSec) : "-"
        let streamStr = latest.map { String(format: "流式 %.1fs", $0.streamSec) } ?? "流式 -"

        return VStack(alignment: .leading, spacing: 3) {
            Text("首字延迟")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(SemanticTokens.textMuted)
                .lineLimit(1)
            RollingDigitText(
                text: ttftStr,
                font: .system(size: 14, weight: .bold, design: .rounded),
                fontSize: 14,
                color: SemanticTokens.textPrimary
            )
            Text(streamStr)
                .font(.system(size: 9.5, weight: .regular, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(SemanticTokens.textMuted)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var cumulativeColumn: some View {
        let summary = stats.summary
        let outText = hasSteps ? TelemetryCopyFormatter.formatCompactTokens(summary.sumOutput) : "0"
        let thinkTok = TelemetryCopyFormatter.formatCompactTokens(summary.sumThink)
        let candTok = TelemetryCopyFormatter.formatCompactTokens(summary.sumCandidate)
        let pillFill = isDarkBackdrop
            ? SemanticTokens.bgSubtleSpec.dark.color.opacity(0.78)
            : Color.black.opacity(0.06)

        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text("累计输出")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(SemanticTokens.textMuted)
                    .lineLimit(1)
                Text(verbatim: "\(summary.stepCount)步")
                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(SemanticTokens.textSecondary)
                    .padding(.horizontal, 4.5)
                    .padding(.vertical, 0.5)
                    .background(Capsule(style: .continuous).fill(pillFill))
            }

            HStack(alignment: .firstTextBaseline, spacing: 2) {
                RollingDigitText(
                    text: outText,
                    font: .system(size: 14, weight: .bold, design: .rounded),
                    fontSize: 14,
                    color: SemanticTokens.textPrimary
                )
                Text("tok")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(SemanticTokens.textMuted)
            }

            Text(hasSteps ? "思 \(thinkTok) · 正 \(candTok)" : "思 0 · 正 0")
                .font(.system(size: 9, weight: .regular, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(SemanticTokens.textMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    func metricProgressBar(ratio: Double, color: Color) -> some View {
        let trackFill = isDarkBackdrop
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.10)
            : Color.black.opacity(0.07)

        return GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(trackFill)
                Capsule(style: .continuous)
                    .fill(color)
                    .frame(width: geo.size.width * ratio)
                    .shadow(
                        color: color.opacity(isDarkBackdrop ? 0.28 : 0.35),
                        radius: 2.0,
                        x: 0,
                        y: 0
                    )
            }
        }
        .frame(height: 3)
    }

    var verticalOpticalDivider: some View {
        let midColor = isDarkBackdrop
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.12)
            : Color.black.opacity(0.10)
        return Rectangle()
            .fill(
                LinearGradient(
                    colors: [.clear, midColor, .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .frame(width: 0.5, height: 56)
    }

    var horizontalOpticalDivider: some View {
        let midColor = isDarkBackdrop
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.10)
            : Color.black.opacity(0.08)
        return Rectangle()
            .fill(
                LinearGradient(
                    colors: [.clear, midColor, .clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .frame(height: 0.5)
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
