import AgyPulseCore
import SwiftUI

/// 小球上方弹出的后台安检高耗警示卡（296pt Liquid Glass 卡片，零焦点可点击）
struct DropletAuditAlertCardView: View {
    let summary: BackgroundAuditSessionSummary
    let isDarkBackdrop: Bool
    let onViewDetails: () -> Void
    let onMuteSession: () -> Void

    @Environment(\.liquidGlassIntensity) private var intensity

    var body: some View {
        let cornerRadius: CGFloat = 16
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let isCritical = summary.level == .critical

        VStack(alignment: .leading, spacing: 8) {
            headerRow(isCritical: isCritical)
            metricRow(isCritical: isCritical)
            if let reason = summary.latestReason, !reason.isEmpty {
                Text("最近触发：\(reason)")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(secondaryTextColor)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
            }
            adviceLine(isCritical: isCritical)
            actionsRow
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: 296, alignment: .leading)
        .background(shape.fill(resolvedFillColor))
        .clipShape(shape)
        .applyCompactCardGlassEffect(cornerRadius: cornerRadius, useRegular: intensity == .regular)
        .overlay {
            shape.strokeBorder(borderColor(isCritical: isCritical), lineWidth: 1)
        }
        .background {
            CompactCardExternalShadowLayer(cornerRadius: cornerRadius, isDarkBackdrop: isDarkBackdrop)
        }
        .environment(\.colorScheme, isDarkBackdrop ? .dark : .light)
    }
}

private extension DropletAuditAlertCardView {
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

    var accentTintColor: Color {
        SemanticTokens.accentTintSpec.color(isDark: isDarkBackdrop)
    }

    var resolvedFillColor: Color {
        CompactGlassCardStyle.fillColor(intensity: intensity, isDarkBackdrop: isDarkBackdrop)
    }

    func statusColor(isCritical: Bool) -> Color {
        isCritical
            ? SemanticTokens.dangerSpec.color(isDark: isDarkBackdrop)
            : SemanticTokens.warningSpec.color(isDark: isDarkBackdrop)
    }

    func statusTintColor(isCritical: Bool) -> Color {
        isCritical
            ? SemanticTokens.dangerTintSpec.color(isDark: isDarkBackdrop)
            : SemanticTokens.warningTintSpec.color(isDark: isDarkBackdrop)
    }

    func borderColor(isCritical: Bool) -> Color {
        statusColor(isCritical: isCritical).opacity(isDarkBackdrop ? 0.44 : 0.38)
    }

    func headerRow(isCritical: Bool) -> some View {
        let fg = statusColor(isCritical: isCritical)
        let bg = statusTintColor(isCritical: isCritical)

        return HStack(alignment: .center, spacing: 6) {
            Text(isCritical ? "持续高耗" : "安检高耗")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(fg)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule(style: .continuous).fill(bg))

            Spacer(minLength: 8)

            Text(verbatim: "复审 \(summary.eventCount) 次")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(mutedTextColor)
        }
    }

    func metricRow(isCritical: Bool) -> some View {
        let tokText = TelemetryCopyFormatter.formatCompactTokens(summary.totalEstimatedTokens)
        let fg = statusColor(isCritical: isCritical)
        let bg = statusTintColor(isCritical: isCritical)

        return HStack(alignment: .center, spacing: 8) {
            Text(verbatim: "额外消耗 ≈ \(tokText) tok")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(primaryTextColor)
                .lineLimit(1)

            Text(verbatim: "占本会话 \(summary.sharePercentInt)%")
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(fg)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(bg))
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    func adviceLine(isCritical: Bool) -> some View {
        let text = isCritical
            ? "安检消耗已超过主对话，强烈建议立即切换工具"
            : "建议：此类任务改用其他工具，或新开短会话"
        let color = isCritical ? statusColor(isCritical: true) : mutedTextColor

        return Text(text)
            .font(.system(size: 10.5, weight: isCritical ? .medium : .regular))
            .foregroundStyle(color)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    var actionsRow: some View {
        let subtleBtnBg = isDarkBackdrop
            ? SemanticTokens.bgSubtleSpec.dark.color
            : SemanticTokens.bgSubtleSpec.light.color

        return HStack(spacing: 8) {
            Button(action: onViewDetails) {
                Text("查看详情")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(accentColor)
                    .frame(maxWidth: .infinity)
                    .frame(height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(accentTintColor)
                    )
            }
            .buttonStyle(.plain)

            Button(action: onMuteSession) {
                Text("本会话不再提醒")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(secondaryTextColor)
                    .frame(maxWidth: .infinity)
                    .frame(height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(subtleBtnBg)
                    )
            }
            .buttonStyle(.plain)
        }
    }
}
