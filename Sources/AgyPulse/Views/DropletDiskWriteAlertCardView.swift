import AgyPulseCore
import SwiftUI

/// 小球上方弹出的 SSD 异常高频写入警示卡（296pt Liquid Glass 卡片，零焦点可点击）
struct DropletDiskWriteAlertCardView: View {
    let summary: DiskWriteAlertSummary
    let isDarkBackdrop: Bool
    let onViewDetails: () -> Void
    let onSnooze: () -> Void

    @Environment(\.liquidGlassIntensity) private var intensity

    var body: some View {
        let cornerRadius: CGFloat = 16
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let isCritical = summary.level == .critical

        VStack(alignment: .leading, spacing: 8) {
            headerRow(isCritical: isCritical)
            metricRow(isCritical: isCritical)
            if let processLine = processBreakdownText {
                Text(verbatim: processLine)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(secondaryTextColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            if let suspect = summary.suspectLog {
                suspectLogRow(suspect)
            }
            adviceLine(isCritical: isCritical)
            actionsRow
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: 312, alignment: .leading)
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

private extension DropletDiskWriteAlertCardView {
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

    var processBreakdownText: String? {
        let top = summary.topProcesses.prefix(2).filter { $0.diskWriteRateBps >= 100_000 }
        guard !top.isEmpty else { return nil }
        return top.map { sample in
            let label = localizedRoleName(sample.roleName)
            let rate = DiskWriteByteFormatter.formatRate(sample.diskWriteRateBps)
            return "\(label) \(rate)"
        }
        .joined(separator: " · ")
    }

    func localizedRoleName(_ role: String) -> String {
        if role == "Antigravity" {
            return L10n.tr("主进程", en: "Main")
        }
        if role == "Antigravity Helper" {
            return L10n.tr("辅助进程", en: "Helper")
        }
        return role
    }

    func headerRow(isCritical: Bool) -> some View {
        let fg = statusColor(isCritical: isCritical)
        let bg = statusTintColor(isCritical: isCritical)
        let badgeTitle = isCritical
            ? L10n.tr("SSD 高危暴写", en: "SSD Write Spike")
            : L10n.tr("SSD 写入异常", en: "High Disk Writes")
        let rightTag = headerTrailingTag

        return HStack(alignment: .center, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: "internaldrive.fill")
                    .font(.system(size: 9.5, weight: .bold))
                Text(badgeTitle)
                    .font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(fg)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule(style: .continuous).fill(bg))

            Spacer(minLength: 8)

            Text(verbatim: rightTag)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(mutedTextColor)
                .lineLimit(1)
        }
    }

    var headerTrailingTag: String {
        let version = summary.hostVersion
        if let ver = version.installedVersion, !ver.isEmpty {
            if version.isAffectedVersion {
                return L10n.tr("v\(ver) · 风险版本", en: "v\(ver) · Affected")
            }
            return "v\(ver)"
        }
        let sec = Int(max(1, summary.sustainedSec.rounded()))
        return L10n.tr("持续 \(sec)s", en: "\(sec)s active")
    }

    func metricRow(isCritical: Bool) -> some View {
        let rateText = DiskWriteByteFormatter.formatRate(summary.currentRateBps)
        let totalText = DiskWriteByteFormatter.formatBytes(summary.totalDiskWrittenBytes)
        let fg = statusColor(isCritical: isCritical)
        let bg = statusTintColor(isCritical: isCritical)
        let rateCopy = L10n.tr("写入 \(rateText)", en: "Writing \(rateText)")
        let totalCopy = L10n.tr("已写 \(totalText)", en: "Total \(totalText)")

        return HStack(alignment: .center, spacing: 8) {
            Text(verbatim: rateCopy)
                .font(.system(size: 13.5, weight: .bold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(primaryTextColor)
                .lineLimit(1)

            Text(verbatim: totalCopy)
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(fg)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(bg))
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    func suspectLogRow(_ suspect: DiskWriteLargeTaskLogInfo) -> some View {
        let sizeText = DiskWriteByteFormatter.formatBytes(suspect.sizeBytes)
        let copy = L10n.tr("大日志：\(suspect.fileName) (\(sizeText))", en: "Log: \(suspect.fileName) (\(sizeText))")
        return Text(verbatim: copy)
            .font(.system(size: 10.5, weight: .regular, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(secondaryTextColor)
            .lineLimit(1)
            .truncationMode(.middle)
    }

    func adviceLine(isCritical: Bool) -> some View {
        let version = summary.hostVersion
        let text: String
        if version.hasFixedUpdateReady, let staged = version.stagedUpdateVersion {
            text = L10n.tr(
                "减少后台写入的 v\(staged) 已就绪，重启 Antigravity 即可升级",
                en: "Update v\(staged) reduces background writes and is ready to apply on restart."
            )
        } else if version.isAffectedVersion {
            text = L10n.tr(
                "当前版本可能持续重写任务日志，建议升级至 2.41.1 或停止长任务",
                en: "Affected build may rewrite task logs continuously. Update to 2.41.1 or stop long tasks."
            )
        } else {
            text = L10n.tr(
                "检测到持续高频磁盘写入，建议检查后台长任务或重启宿主",
                en: "Sustained high disk writes detected. Check background tasks or restart host."
            )
        }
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
                Text(L10n.tr("查看详情", en: "View Details"))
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
            .focusable(false)
            .focusEffectDisabled(true)

            Button(action: onSnooze) {
                Text(L10n.tr("忽略 30 分钟", en: "Ignore 30m"))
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
            .focusable(false)
            .focusEffectDisabled(true)
        }
    }
}
