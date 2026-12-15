import AgyPulseCore
import SwiftUI

/// 展开大面板内的 SSD 异常高频写入守护卡片（折叠摘要 / 展开进程明细与定位日志）
struct HUDDiskWriteAlertCardView: View, Equatable {
    let summary: DiskWriteAlertSummary
    let isExpanded: Bool
    let isDarkBackdrop: Bool
    let onToggleExpand: () -> Void
    let onRevealLog: () -> Void
    let onSnooze: () -> Void

    nonisolated static func == (lhs: HUDDiskWriteAlertCardView, rhs: HUDDiskWriteAlertCardView) -> Bool {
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

private extension HUDDiskWriteAlertCardView {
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

    var subtleButtonBg: Color {
        isDarkBackdrop
            ? SemanticTokens.bgSubtleSpec.dark.color
            : SemanticTokens.bgSubtleSpec.light.color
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
        let rateText = DiskWriteByteFormatter.formatRate(summary.currentRateBps)
        let totalText = DiskWriteByteFormatter.formatBytes(summary.totalDiskWrittenBytes)
        let summaryText = L10n.tr(
            "SSD 异常写入 · \(rateText) · 累计 \(totalText)",
            en: "High Disk Writes · \(rateText) · Total \(totalText)"
        )

        return Button(action: onToggleExpand) {
            HStack(spacing: 8) {
                Image(systemName: "internaldrive.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(statusColor)

                Text(verbatim: summaryText)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .monospacedDigit()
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
        let borderTint = statusColor.opacity(isDarkBackdrop ? 0.42 : 0.36)

        return VStack(alignment: .leading, spacing: 9) {
            expandedHeaderRow
            rateOverviewGrid
            versionStatusBanner
            if !summary.topProcesses.isEmpty {
                processListBox
            }
            if let suspect = summary.suspectLog {
                suspectLogBox(suspect)
            }
            actionsRow
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .liquidGlassWell(cornerRadius: 14, isDarkBackdrop: isDarkBackdrop)
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(borderTint, lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    var expandedHeaderRow: some View {
        let badge = summary.level == .critical
            ? L10n.tr("高危暴写", en: "Critical")
            : L10n.tr("写入预警", en: "Warning")

        return HStack(spacing: 6) {
            Button(action: onToggleExpand) {
                HStack(spacing: 6) {
                    Image(systemName: "internaldrive.fill")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(statusColor)

                    Text(L10n.tr("SSD 异常写入守护", en: "SSD Write Guard"))
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(primaryTextColor)

                    Text(badge)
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

    var rateOverviewGrid: some View {
        let physRate = DiskWriteByteFormatter.formatRate(summary.currentRateBps)
        let logRate = DiskWriteByteFormatter.formatRate(summary.logicalRateBps)
        let totalPhys = DiskWriteByteFormatter.formatBytes(summary.totalDiskWrittenBytes)
        let totalLog = DiskWriteByteFormatter.formatBytes(summary.totalLogicalWrittenBytes)
        let peakRate = DiskWriteByteFormatter.formatRate(summary.peakRateBps)

        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(verbatim: L10n.tr("物理速率 \(physRate)", en: "Disk \(physRate)"))
                    .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(statusColor)

                Spacer(minLength: 6)

                Text(verbatim: L10n.tr("逻辑 \(logRate) · 峰值 \(peakRate)", en: "Logical \(logRate) · Peak \(peakRate)"))
                    .font(.system(size: 10, weight: .regular, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(secondaryTextColor)
            }

            Text(verbatim: L10n.tr(
                "进程组累计物理写入 \(totalPhys)（逻辑写入 \(totalLog)）",
                en: "Process group total: \(totalPhys) physical (\(totalLog) logical)"
            ))
            .font(.system(size: 10, weight: .regular, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(mutedTextColor)
        }
    }

    @ViewBuilder
    var versionStatusBanner: some View {
        let version = summary.hostVersion
        let message: String? = {
            if version.hasFixedUpdateReady, let staged = version.stagedUpdateVersion {
                let current = version.installedVersion ?? "2.x"
                return L10n.tr(
                    "当前 v\(current)（受影响版本）· 修复版 v\(staged) 已下载就绪，重启 Antigravity 即可升级",
                    en: "Running v\(current) (affected) · Fix v\(staged) is ready. Restart Antigravity to apply."
                )
            }
            if version.isAffectedVersion, let current = version.installedVersion {
                return L10n.tr(
                    "当前 v\(current) 处于 2.36–2.40 日志重写已知风险区间，建议升级至 2.41.0+",
                    en: "v\(current) is in the 2.36–2.40 affected range. Upgrade to 2.41.0+."
                )
            }
            return nil
        }()

        if let message {
            Text(verbatim: message)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(version.hasFixedUpdateReady ? accentColor : statusColor)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isDarkBackdrop ? subtleButtonBg.opacity(0.65) : subtleButtonBg)
                )
        }
    }

    var processListBox: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(summary.topProcesses.prefix(3)) { sample in
                let rate = DiskWriteByteFormatter.formatRate(sample.diskWriteRateBps)
                let total = DiskWriteByteFormatter.formatBytes(sample.diskWrittenBytes)
                let line = "\(sample.roleName) (#\(sample.pid)) · \(rate) · \(total)"
                Text(verbatim: line)
                    .font(.system(size: 10, weight: .regular, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(secondaryTextColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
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

    func suspectLogBox(_ suspect: DiskWriteLargeTaskLogInfo) -> some View {
        let sizeText = DiskWriteByteFormatter.formatBytes(suspect.sizeBytes)
        return Text(verbatim: L10n.tr(
            "可疑膨胀日志：\(suspect.fileName)（\(sizeText)）",
            en: "Large active log: \(suspect.fileName) (\(sizeText))"
        ))
        .font(.system(size: 10, weight: .medium, design: .monospaced))
        .monospacedDigit()
        .foregroundStyle(primaryTextColor)
        .lineLimit(1)
        .truncationMode(.middle)
    }

    var actionsRow: some View {
        HStack(spacing: 8) {
            Button(action: onRevealLog) {
                Text(L10n.tr("定位日志", en: "Reveal Log"))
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

            Button(action: onSnooze) {
                Text(summary.isSnoozed ? L10n.tr("已忽略 30 分钟", en: "Ignored 30m") : L10n.tr("忽略 30 分钟", en: "Ignore 30m"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(summary.isSnoozed ? mutedTextColor : secondaryTextColor)
                    .frame(maxWidth: .infinity)
                    .frame(height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(subtleButtonBg)
                    )
            }
            .buttonStyle(.plain)
        }
    }
}
