import AgyPulseCore
import SwiftUI

/// 展开大面板内的后台安检消耗卡片（无事件隐藏；发生即折叠记录，超标时高亮展开并提供明细）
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
    var isAlertLevel: Bool {
        summary.level == .warning || summary.level == .critical
    }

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

    var subtleButtonBg: Color {
        isDarkBackdrop
            ? SemanticTokens.bgSubtleSpec.dark.color
            : SemanticTokens.bgSubtleSpec.light.color
    }

    var statusColor: Color {
        switch summary.level {
        case .critical:
            return SemanticTokens.dangerSpec.color(isDark: isDarkBackdrop)
        case .warning:
            return SemanticTokens.warningSpec.color(isDark: isDarkBackdrop)
        case .none, .silent:
            return secondaryTextColor
        }
    }

    var statusTintColor: Color {
        switch summary.level {
        case .critical:
            return SemanticTokens.dangerTintSpec.color(isDark: isDarkBackdrop)
        case .warning:
            return SemanticTokens.warningTintSpec.color(isDark: isDarkBackdrop)
        case .none, .silent:
            return subtleButtonBg
        }
    }

    var collapsedBar: some View {
        let tokText = TelemetryCopyFormatter.formatCompactTokens(summary.totalEstimatedTokens)
        let durationSuffix = formatDurationSuffix(summary.totalDurationSec)
        let summaryText = L10n.tr(
            "后台安检 \(summary.eventCount) 次 · ≈\(tokText) tok（占 \(summary.sharePercentInt)%）\(durationSuffix)",
            en: "Bg Audit ×\(summary.eventCount) · ≈\(tokText) tok (\(summary.sharePercentInt)%)\(durationSuffix)"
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
        let borderTint = isAlertLevel
            ? statusColor.opacity(isDarkBackdrop ? 0.42 : 0.36)
            : Color.clear

        return VStack(alignment: .leading, spacing: 9) {
            expandedHeaderRow
            compareProgressBar
            legendRow
            if let quotaImpact = summary.quotaImpact {
                quotaImpactRow(quotaImpact)
            }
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
        HStack(spacing: 6) {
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

            if isAlertLevel {
                Button(action: onToggleMute) {
                    Text(summary.isMuted ? L10n.tr("已静音", en: "Muted") : L10n.tr("本会话静音", en: "Mute Session"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(summary.isMuted ? mutedTextColor : secondaryTextColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(subtleButtonBg)
                        )
                }
                .buttonStyle(.plain)
            } else {
                Button(action: onToggleExpand) {
                    Text(L10n.tr("收起", en: "Collapse"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(mutedTextColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(subtleButtonBg)
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }

    var compareProgressBar: some View {
        let auditFraction = min(max(summary.shareRatio, 0.04), 0.96)
        let mainFraction = 1.0 - auditFraction
        let barAuditColor = isAlertLevel ? statusColor : secondaryTextColor.opacity(0.65)

        return GeometryReader { geo in
            let totalWidth = max(0, geo.size.width - 2)
            let mainWidth = max(4, totalWidth * mainFraction)
            let auditWidth = max(4, totalWidth * auditFraction)

            HStack(spacing: 2) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(accentColor)
                    .frame(width: mainWidth, height: 6)
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(barAuditColor)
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
        let durationSuffix = formatDurationSuffix(summary.totalDurationSec)
        let auditLegend = L10n.tr(
            "安检 ≈\(auditText) (\(summary.sharePercentInt)%) · \(summary.eventCount) 次\(durationSuffix)",
            en: "Audit ≈\(auditText) (\(summary.sharePercentInt)%) · ×\(summary.eventCount)\(durationSuffix)"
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

    func quotaImpactRow(_ impact: BackgroundAuditQuotaImpact) -> some View {
        let text = BackgroundAuditQuotaCopyFormatter.hudPrimaryLine(for: impact)
        let highlightColor: Color = (impact.hasNegligibleMeasuredDrop || impact.state == .historicalUnobserved)
            ? secondaryTextColor
            : primaryTextColor

        return Text(verbatim: text)
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(highlightColor)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isDarkBackdrop ? subtleButtonBg.opacity(0.65) : subtleButtonBg)
            )
            .help(BackgroundAuditQuotaCopyFormatter.hudTooltip(for: impact))
    }

    var recentDetailsList: some View {
        let items = summary.recentEvents(limit: 3)

        return VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, event in
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: formatEventPrimaryLine(event))
                        .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(index == 0 ? primaryTextColor : secondaryTextColor)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if let subReason = formatEventReasonSubline(event) {
                        Text(verbatim: subReason)
                            .font(.system(size: 9.5, weight: .regular))
                            .foregroundStyle(mutedTextColor)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .help(eventTooltipText(event))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isDarkBackdrop ? subtleButtonBg.opacity(0.72) : subtleButtonBg)
        )
    }

    var adviceFooterRow: some View {
        let text: String
        let negligibleDrop = summary.quotaImpact?.hasNegligibleMeasuredDrop == true
        switch summary.level {
        case .critical:
            text = negligibleDrop
                ? L10n.tr(
                    "复审频次与耗时偏高，但期间实测配额未见明显扣减",
                    en: "Frequent/slow audits, though measured quota drop remained negligible."
                )
                : L10n.tr(
                    "安检开销已达高危水平，建议拆分短会话或切换工具继续操作",
                    en: "Audit overhead is critical. Consider splitting into a short session or switching tools."
                )
        case .warning:
            text = negligibleDrop
                ? L10n.tr(
                    "复审次数较多，但期间实测配额未见明显扣减",
                    en: "Multiple audits occurred, though measured quota drop was negligible."
                )
                : L10n.tr(
                    "安检上下文消耗已同时超出占比与总量红线，可核对上方对应步骤",
                    en: "Audit usage exceeded both share and token thresholds. Review matched steps above."
                )
        case .none, .silent:
            text = L10n.tr(
                "已记录本会话触发的后台复审（尚未同时达到占比与总量预警红线）",
                en: "Background audits recorded for this session (below combined alert thresholds)."
            )
        }
        let footerColor = (summary.level == .critical && !negligibleDrop) ? statusColor : mutedTextColor
        return Text(text)
            .font(.system(size: 10.5, weight: .regular))
            .foregroundStyle(footerColor)
            .fixedSize(horizontal: false, vertical: true)
    }

    func formatDurationSuffix(_ totalSec: Double) -> String {
        guard totalSec >= 0.1 else { return "" }
        return String(format: " · %.1fs", totalSec)
    }

    func formatEventPrimaryLine(_ event: BackgroundAuditEvent) -> String {
        let timeStr = Self.timeFormatter.string(from: event.timestamp)
        let stepStr = event.displayStepNumber.map { "#\($0)" } ?? L10n.tr("复审", en: "Audit")
        let tokStr = TelemetryCopyFormatter.formatCompactTokens(event.estimatedTokens)
        let durPart = event.durationSec.map { String(format: " · %.1fs", $0) } ?? ""
        let mainDesc = formatEventActionOrReason(event)
        return "\(timeStr) · \(stepStr) · ≈\(tokStr)\(durPart) · \(mainDesc)"
    }

    func formatEventActionOrReason(_ event: BackgroundAuditEvent) -> String {
        if let summary = event.matchedActionSummary, !summary.isEmpty {
            if let badge = event.matchedActionBadge, !badge.isEmpty {
                return "[\(badge)] \(summary)"
            }
            return summary
        }
        return event.reasonSummary ?? event.monitorName
    }

    func formatEventReasonSubline(_ event: BackgroundAuditEvent) -> String? {
        guard let summary = event.matchedActionSummary, !summary.isEmpty,
              let reason = event.reasonSummary, !reason.isEmpty else {
            return nil
        }
        return reason
    }

    func eventTooltipText(_ event: BackgroundAuditEvent) -> String {
        var parts = [formatEventPrimaryLine(event)]
        if let reason = event.reasonSummary, !reason.isEmpty {
            parts.append(reason)
        }
        if let model = event.modelName, !model.isEmpty {
            parts.append("Model: \(model)")
        }
        return parts.joined(separator: "\n")
    }
}
