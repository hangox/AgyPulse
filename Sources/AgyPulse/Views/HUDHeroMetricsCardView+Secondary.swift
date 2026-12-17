import AgyPulseCore
import SwiftUI

/// Hero 指标卡次级指标列与光学分隔线扩展（控制单文件行数在 400 行内）
extension HUDHeroMetricsCardView {
    var hasSteps: Bool {
        slice.totalSteps > 0
    }

    var secondaryMetricsRow: some View {
        HStack(alignment: .top, spacing: 10) {
            contextColumn
            ttftColumn
            cumulativeColumn
        }
    }

    private var contextColumn: some View {
        let summary = slice.summary
        let ctxStr = hasSteps ? TelemetryCopyFormatter.formatCompactTokens(summary.latestContextTokens) : "-"
        let contextRatio = min(max(slice.contextRatio, hasSteps ? 0.02 : 0.0), 1.0)
        let contextBarColor = DropletVisualTokens.arcColor(
            severity: slice.contextSeverity,
            activityState: slice.activityState,
            isDarkBackdrop: isDarkBackdrop
        )

        return VStack(alignment: .leading, spacing: 3) {
            Text(L10n.tr("当前上下文", en: "Context"))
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

    private var ttftColumn: some View {
        let summary = slice.summary
        let ttftStr = hasSteps ? String(format: "%.1fs", summary.latestTtftSec) : "-"
        let streamFmt = L10n.tr("流式 %.1fs", en: "Stream %.1fs")
        let streamStr = slice.latestStreamSec.map { String(format: streamFmt, $0) }
            ?? L10n.tr("流式 -", en: "Stream -")

        return VStack(alignment: .leading, spacing: 3) {
            Text(L10n.tr("首字延迟", en: "TTFT"))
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

    private var cumulativeColumn: some View {
        let summary = slice.summary
        let outText = hasSteps ? TelemetryCopyFormatter.formatCompactVolumeTokens(summary.sumOutput) : "0"
        let thinkTok = TelemetryCopyFormatter.formatCompactVolumeTokens(summary.sumThink)
        let candTok = TelemetryCopyFormatter.formatCompactVolumeTokens(summary.sumCandidate)
        let pillFill = isDarkBackdrop
            ? SemanticTokens.bgSubtleSpec.dark.color.opacity(0.78)
            : Color.black.opacity(0.06)
        let stepBadgeText = L10n.isEnglish
            ? (summary.stepCount == 1 ? "1 step" : "\(summary.stepCount) steps")
            : "\(summary.stepCount)步"
        let breakdownText = hasSteps
            ? L10n.tr("思 \(thinkTok) · 正 \(candTok)", en: "Thk \(thinkTok) · Out \(candTok)")
            : L10n.tr("思 0 · 正 0", en: "Thk 0 · Out 0")

        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(L10n.tr("累计输出", en: "Output"))
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(SemanticTokens.textMuted)
                    .lineLimit(1)
                Text(verbatim: stepBadgeText)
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

            Text(breakdownText)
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
            .frame(width: 0.5, height: HeroMetricsLayout.dividerHeight)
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
