import AgyPulseCore
import SwiftUI

/// UnifiedPopup 回顾完整内容区块与告警内容渲染扩展
extension UnifiedPopup {

    func recapHeader(entry: UnifiedRecapState.Entry) -> some View {
        let payload = entry.payload
        return HStack(spacing: 6) {
            recapStatusBadge(payload: payload)
            Text(payload.title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(primaryTextColor)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(0)
            Spacer(minLength: 8)
            if payload.isLoading {
                HStack(spacing: 4) {
                    RecapSyncPulseDot(color: SemanticTokens.accentSpec.color(isDark: surface.dark))
                    Text(L10n.tr("整理回顾中…", en: "Summarizing…"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(secondaryTextColor)
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)
            } else if !payload.rightMeta.isEmpty {
                Text(payload.rightMeta)
                    .font(.system(size: 10, weight: .regular, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(mutedTextColor)
                    .lineLimit(1)
            }
            if !payload.unifiedSummary.isEmpty {
                let copyLabel = copied ? L10n.tr("已复制", en: "Copied") : L10n.tr("复制回顾", en: "Copy Recap")
                Button {
                    viewModel.copyStringToPasteboard(payload.unifiedSummary)
                    copied = true
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(copied ? SemanticTokens.accentSpec.color(isDark: surface.dark) : secondaryTextColor)
                        .padding(3)
                        .contentShape(Rectangle())
                }
                .help(copyLabel)
                .accessibilityLabel(copyLabel)
            }
            UnifiedRecapCountdownCloseButton(
                recap: recap,
                isDark: surface.dark,
                iconColor: secondaryTextColor
            ) {
                viewModel.dismissUnifiedPopup()
            }
        }
        .lineLimit(1)
    }

    func recapStatusBadge(payload: DropletRecapPayload) -> some View {
        let fg: Color
        let bg: Color
        let title: String
        if let narrative = payload.narrativeText, !narrative.isEmpty {
            fg = SemanticTokens.accentSpec.color(isDark: surface.dark)
            bg = SemanticTokens.accentTintSpec.color(isDark: surface.dark)
            title = L10n.tr("回顾", en: "Recap")
        } else if payload.isLoading {
            fg = SemanticTokens.compactingSpec.color(isDark: surface.dark)
            bg = SemanticTokens.compactingTintSpec.color(isDark: surface.dark)
            title = L10n.tr("整理中", en: "Syncing")
        } else {
            fg = secondaryTextColor
            bg = surface.dark
                ? SemanticTokens.bgSubtleSpec.dark.color.opacity(0.86)
                : Color.black.opacity(0.065)
            title = L10n.tr("切换", en: "Switch")
        }
        return Text(title)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 1.5)
            .background(Capsule(style: .continuous).fill(bg))
            .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    func recapBody(payload: DropletRecapPayload) -> some View {
        if let narrative = payload.narrativeText, !narrative.isEmpty {
            Text(narrative)
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(primaryTextColor)
                .lineLimit(3)
                .lineSpacing(2)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            recapQABody(payload: payload)
        }
    }

    @ViewBuilder
    func recapQABody(payload: DropletRecapPayload) -> some View {
        let ask = payload.askText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let answer = payload.answerText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !ask.isEmpty || !answer.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                if !ask.isEmpty {
                    HStack(alignment: .center, spacing: 5.5) {
                        smallRoleTag(L10n.tr("问", en: "Q"), fg: secondaryTextColor, bg: subtleTagBackground)
                        Text(ask)
                            .font(.system(size: 11.5, weight: .regular))
                            .foregroundStyle(primaryTextColor)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !answer.isEmpty {
                    recapAnswerRow(answer: answer, badge: payload.answerBadge)
                }
            }
        }
    }

    func recapAnswerRow(answer: String, badge: String?) -> some View {
        HStack(alignment: .top, spacing: 5.5) {
            smallRoleTag(
                L10n.tr("答", en: "A"),
                fg: SemanticTokens.compactingSpec.color(isDark: surface.dark),
                bg: SemanticTokens.compactingTintSpec.color(isDark: surface.dark)
            )
            if let badge, !badge.isEmpty {
                Text(badge)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(SemanticTokens.successSpec.color(isDark: surface.dark))
                    .padding(.horizontal, 4.5)
                    .padding(.vertical, 0.5)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(SemanticTokens.successTintSpec.color(isDark: surface.dark))
                    )
                    .fixedSize(horizontal: true, vertical: false)
            }
            Text(answer)
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(primaryTextColor)
                .lineLimit(2)
                .lineSpacing(1.5)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    func recapFooter(payload: DropletRecapPayload) -> some View {
        let contextColor: Color = switch payload.contextSeverity {
        case .normal: mutedTextColor
        case .elevated: SemanticTokens.warningSpec.color(isDark: surface.dark)
        case .critical: SemanticTokens.dangerSpec.color(isDark: surface.dark)
        }
        let contextWeight: Font.Weight = payload.contextSeverity == .normal ? .regular : .semibold
        let hasPrefix = !payload.footerPrefix.isEmpty
        let hasContext = !payload.contextText.isEmpty
        let rightHint = resolvedRightHint(payload: payload)
        return HStack(spacing: 8) {
            Group {
                if hasPrefix && hasContext {
                    Text(payload.footerPrefix + " · ")
                        .foregroundStyle(mutedTextColor)
                    + Text(payload.contextText)
                        .fontWeight(contextWeight)
                        .foregroundStyle(contextColor)
                } else if hasPrefix {
                    Text(payload.footerPrefix)
                        .foregroundStyle(mutedTextColor)
                } else if hasContext {
                    Text(payload.contextText)
                        .fontWeight(contextWeight)
                        .foregroundStyle(contextColor)
                }
            }
            .font(.system(size: 10, design: .monospaced))
            .monospacedDigit()
            .lineLimit(1)
            .truncationMode(.tail)
            Spacer(minLength: 6)
            Text(rightHint)
                .font(.system(size: 10))
                .foregroundStyle(mutedTextColor)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    func resolvedRightHint(payload: DropletRecapPayload) -> String {
        if payload.isLoading {
            return L10n.tr("生成后计时 · 打字让位", en: "Timer starts when ready · Typing hides")
        }
        if recap.duration != nil {
            return recap.paused
                ? L10n.tr("已暂停倒计时", en: "Paused")
                : L10n.tr("悬停暂停 · 打字让位", en: "Hover to pause")
        }
        return L10n.tr("打字让位", en: "Typing hides")
    }

    var subtleTagBackground: Color {
        surface.dark
            ? SemanticTokens.bgSubtleSpec.dark.color.opacity(0.90)
            : Color.black.opacity(0.065)
    }

    func smallRoleTag(_ label: String, fg: Color, bg: Color) -> some View {
        Text(label)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 4.5)
            .padding(.vertical, 0.5)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(bg))
            .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    func warningContent(color: Color) -> some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 7, height: 7)
            warningActions
            Button { viewModel.dismissUnifiedPopup() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(secondaryTextColor)
                    .padding(3)
            }
        }
        .lineLimit(1)
        if alert == .audit {
            let audit = viewModel.effectiveAuditSummary
            Text(L10n.tr(
                "累计估算消耗 \(audit.totalEstimatedTokens) tokens，占本会话 \(Int(audit.shareRatio * 100))%",
                en: "Estimated usage \(audit.totalEstimatedTokens) tokens (\(Int(audit.shareRatio * 100))%)"
            ))
            .foregroundStyle(primaryTextColor)
        } else if alert == .disk {
            let rate = String(format: "%.1f MB/s", viewModel.effectiveDiskWriteSummary.currentRateBps / 1_000_000)
            Text(L10n.tr("检测到宿主持续高频写入 \(rate)", en: "Sustained host writes at \(rate)"))
                .foregroundStyle(primaryTextColor)
        }
    }

    @ViewBuilder var warningActions: some View {
        let disk = alert == .disk
        Text(disk ? L10n.tr("SSD 异常写入预警", en: "SSD Write Alert") : L10n.tr("后台安检高耗提醒", en: "Background Audit Alert"))
            .bold()
        Spacer(minLength: 0)
        Button(L10n.tr("查看详情", en: "Details")) {
            if disk { viewModel.diskWriteAlertState.isCardExpandedInHUD = true } else { viewModel.isAuditCardExpandedInHUD = true }
            viewModel.openUnified(surface, tab: .overview, detail: alert)
        }
        if disk {
            Button(L10n.tr("定位日志", en: "Locate Log")) { viewModel.revealSuspectDiskWriteLogInFinder() }
            Button(L10n.tr("稍后", en: "Later")) { viewModel.snoozeDiskWriteAlert() }
        } else {
            Button(L10n.tr("静音", en: "Mute")) { viewModel.muteAuditAlertForCurrentSession() }
        }
    }
}
