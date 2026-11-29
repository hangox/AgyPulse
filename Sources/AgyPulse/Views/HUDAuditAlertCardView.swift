import AgyPulseCore
import SwiftUI

/// 展开大面板内的后台安检消耗卡片（平时无事件隐藏；静默态折叠单行；超限态展开对比条与最近 3 条明细）
struct HUDAuditAlertCardView: View, Equatable {
    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    let summary: BackgroundAuditSessionSummary
    let isExpanded: Bool
    let isDarkBackdrop: Bool
    let onToggleExpand: () -> Void
    let onToggleMute: () -> Void

    nonisolated static func == (lhs: HUDAuditAlertCardView, rhs: HUDAuditAlertCardView) -> Bool {
        lhs.summary == rhs.summary
            && lhs.isExpanded == rhs.isExpanded
            && lhs.isDarkBackdrop == rhs.isDarkBackdrop
    }

    var body: some View {
        if summary.level == .none {
            EmptyView()
        } else if isExpanded {
            expandedCard
        } else {
            collapsedBar
        }
    }
}

private extension HUDAuditAlertCardView {
    var primaryTextColor: Color {
        SemanticTokens.textPrimarySpec.color(isDark: isDarkBackdrop)
    }

    var secondaryTextColor: Color {
        SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop)
    }

    var mutedTextColor: Color {
        SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)
    }

    var accentColor: Color {
        SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)
    }

    var statusColor: Color {
        summary.level == .critical
            ? SemanticTokens.dangerSpec.color(isDark: isDarkBackdrop)
            : SemanticTokens.warningSpec.color(isDark: isDarkBackdrop)
    }

    var statusTintColor: Color {
        summary.level == .critical
            ? SemanticTokens.dangerTintSpec.color(isDark: isDarkBackdrop)
            : SemanticTokens.warningTintSpec.color(isDark: isDarkBackdrop)
    }

    var collapsedBar: some View {
        let tokText = TelemetryCopyFormatter.formatCompactTokens(summary.totalEstimatedTokens)
        let summaryText = L10n.tr(
            "后台安检 \(summary.eventCount) 次 · ≈\(tokText) tok（占 \(summary.sharePercentInt)%）",
            en: "Bg Audit ×\(summary.eventCount) · ≈\(tokText) tok (\(summary.sharePercentInt)%)"
        )

        return Button(action: onToggleExpand) {
            HStack(spacing: 8) {
                Text(verbatim: summaryText)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(secondaryTextColor)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 6)

                Text(L10n.tr("展开 ›", en: "Expand ›"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(mutedTextColor)
            }
            .padding(.horizontal, 14)
            .frame(height: 38)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlassWell(cornerRadius: 12, isDarkBackdrop: isDarkBackdrop)
        }
        .buttonStyle(.plain)
    }

    var expandedCard: some View {
        let borderTint = (summary.level == .warning || summary.level == .critical)
            ? statusColor.opacity(isDarkBackdrop ? 0.42 : 0.36)
            : Color.clear

        return VStack(alignment: .leading, spacing: 9) {
            expandedHeaderRow
            compareProgressBar
            legendRow
            recentDetailsList
            adviceFooterRow
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .liquidGlassWell(cornerRadius: 14, isDarkBackdrop: isDarkBackdrop)
        .overlay {
            if borderTint != .clear {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(borderTint, lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
    }

    var expandedHeaderRow: some View {
        let subtleBtnBg = isDarkBackdrop
            ? SemanticTokens.bgSubtleSpec.dark.color
            : SemanticTokens.bgSubtleSpec.light.color

        return HStack(spacing: 6) {
            Button(action: onToggleExpand) {
                HStack(spacing: 6) {
                    Text(L10n.tr("后台安检消耗", en: "Background Audit"))
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(primaryTextColor)

                    Text(verbatim: L10n.tr("占本会话 \(summary.sharePercentInt)%", en: "\(summary.sharePercentInt)% of session"))
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(statusColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(statusTintColor)
                        )
                }
            }
            .buttonStyle(.plain)

            Spacer(minLength: 6)

            Button(action: onToggleMute) {
                Text(summary.isMuted ? L10n.tr("已静音", en: "Muted") : L10n.tr("本会话静音", en: "Mute Session"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(summary.isMuted ? mutedTextColor : secondaryTextColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(subtleBtnBg)
                    )
            }
            .buttonStyle(.plain)
        }
    }

    var compareProgressBar: some View {
        let auditFraction = min(max(summary.shareRatio, 0.04), 0.96)
        let mainFraction = 1.0 - auditFraction

        return GeometryReader { geo in
            let totalWidth = max(0, geo.size.width - 2)
            let mainWidth = max(4, totalWidth * mainFraction)
            let auditWidth = max(4, totalWidth * auditFraction)

            HStack(spacing: 2) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(accentColor)
                    .frame(width: mainWidth, height: 6)
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(statusColor)
                    .frame(width: auditWidth, height: 6)
            }
        }
        .frame(height: 6)
    }

    var legendRow: some View {
        let mainText = TelemetryCopyFormatter.formatCompactTokens(summary.mainSessionTokens)
        let auditText = TelemetryCopyFormatter.formatCompactTokens(summary.totalEstimatedTokens)
        let mainLegend = L10n.tr(
            "主对话 \(mainText) (\(summary.mainSharePercentInt)%)",
            en: "Main \(mainText) (\(summary.mainSharePercentInt)%)"
        )
        let auditLegend = L10n.tr(
            "安检 ≈\(auditText) (\(summary.sharePercentInt)%) · \(summary.eventCount) 次",
            en: "Audit ≈\(auditText) (\(summary.sharePercentInt)%) · ×\(summary.eventCount)"
        )

        return HStack {
            Text(verbatim: mainLegend)
                .font(.system(size: 10, weight: .regular, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(secondaryTextColor)

            Spacer(minLength: 6)

            Text(verbatim: auditLegend)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(statusColor)
        }
    }

    var recentDetailsList: some View {
        let items = summary.recentEvents(limit: 3)
        let listBg = isDarkBackdrop
            ? SemanticTokens.bgSubtleSpec.dark.color.opacity(0.72)
            : SemanticTokens.bgSubtleSpec.light.color

        return VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, event in
                Text(verbatim: formatEventLine(event))
                    .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(index == 0 ? primaryTextColor : secondaryTextColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(listBg)
        )
    }

    var adviceFooterRow: some View {
        let text = summary.level == .critical
            ? L10n.tr(
                "安检消耗已超过主对话，强烈建议立即切换工具或新开短会话",
                en: "Audit overhead exceeds main chat. Switch tools or start a short session."
            )
            : L10n.tr(
                "建议：此类 SSH / 凭据 / 配置巡检改用其他工具或新开短会话",
                en: "Tip: Use another tool or a short session for SSH/credential checks."
            )
        return Text(text)
            .font(.system(size: 10.5, weight: .regular))
            .foregroundStyle(summary.level == .critical ? statusColor : mutedTextColor)
            .fixedSize(horizontal: false, vertical: true)
    }

    func formatEventLine(_ event: BackgroundAuditEvent) -> String {
        let timeStr = Self.timeFormatter.string(from: event.timestamp)
        let stepStr = event.stepNumber.map { "Step \($0)" } ?? L10n.tr("复审", en: "Audit")
        let tokStr = TelemetryCopyFormatter.formatCompactTokens(event.estimatedTokens)
        let reasonStr = event.reasonSummary ?? event.monitorName
        return "\(timeStr) · \(stepStr) · ≈\(tokStr) · \(reasonStr)"
    }
}
