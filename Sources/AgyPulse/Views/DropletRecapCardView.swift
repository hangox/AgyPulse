import AgyPulseCore
import SwiftUI

/// 水滴头顶静态会话切换回顾卡片视图（支持版式 A 叙事回顾与版式 C 本地问/答兜底，并按可用宽度自适应）
struct DropletRecapCardView: View {
    let payload: DropletRecapPayload
    let isDarkBackdrop: Bool
    var compactHeader: Bool = false
    var stackedHeader: Bool = false
    var narrativeLineLimit: Int = DropletTaskHintLayoutPlanner.defaultNarrativeLineLimit
    var qaLineLimit: Int = 1
    var headerAndFooterLineLimit: Int = 1
    var onDismiss: (() -> Void)?
    var transitionHint: DropletTaskHint?
    var transitionSpec: DropletTaskHintLayoutSpec = .defaultFull
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isHoveringDismiss = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4.5) {
            headerRow
            // 仅切换正文，保持关闭按钮、命中区和玻璃层连续。
            if let transitionHint {
                TaskHintTimelineContent(
                    hint: transitionHint, spec: transitionSpec, dark: isDarkBackdrop,
                    reduceMotion: reduceMotion, content: bodyContent
                )
            } else {
                bodyContent
            }
            footerRow
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private extension DropletRecapCardView {
    var primaryTextColor: Color {
        SemanticTokens.textPrimarySpec.color(isDark: isDarkBackdrop)
    }

    var secondaryTextColor: Color {
        SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop)
    }

    var mutedTextColor: Color {
        SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)
    }

    var isNarrativeMode: Bool {
        payload.narrativeText != nil
    }

    @ViewBuilder
    var headerRow: some View {
        if stackedHeader {
            VStack(alignment: .leading, spacing: 3.5) {
                HStack(alignment: .center, spacing: 5.5) {
                    badgePill
                    Spacer(minLength: 8)
                    trailingHeaderCluster
                }
                Text(payload.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(primaryTextColor)
                    .lineLimit(headerAndFooterLineLimit)
                    .lineSpacing(1.5)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            HStack(alignment: .center, spacing: 5.5) {
                badgePill
                Text(payload.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(primaryTextColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(0)
                Spacer(minLength: 8)
                trailingHeaderCluster
                    .layoutPriority(2)
            }
        }
    }

    var trailingHeaderCluster: some View {
        HStack(alignment: .center, spacing: 6.5) {
            rightStatusView
            if let onDismiss {
                dismissButton(action: onDismiss)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    func dismissButton(action: @escaping () -> Void) -> some View {
        let iconOpacity = isHoveringDismiss ? 0.92 : 0.48
        let hoverFill = isDarkBackdrop
            ? Color.white.opacity(isHoveringDismiss ? 0.16 : 0.0)
            : Color.black.opacity(isHoveringDismiss ? 0.09 : 0.0)

        return Button(action: action) {
            ZStack {
                Circle()
                    .fill(hoverFill)
                    .frame(width: 16, height: 16)
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(secondaryTextColor.opacity(iconOpacity))
            }
            .frame(width: 22, height: 22)
            .contentShape(Circle())
            .reportInteractiveHitZone(role: .overlay)
        }
        .buttonStyle(.plain)
        .focusable(false)
        .focusEffectDisabled(true)
        .frame(width: 16, height: 16)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.14)) {
                isHoveringDismiss = hovering
            }
        }
        .accessibilityLabel(L10n.tr("关闭回顾", en: "Dismiss Recap"))
    }

    var badgePill: some View {
        let fg: Color
        let bg: Color
        if isNarrativeMode {
            fg = SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)
            bg = SemanticTokens.accentTintSpec.color(isDark: isDarkBackdrop)
        } else if payload.isLoading {
            fg = SemanticTokens.compactingSpec.color(isDark: isDarkBackdrop)
            bg = SemanticTokens.compactingTintSpec.color(isDark: isDarkBackdrop)
        } else {
            fg = secondaryTextColor
            bg = isDarkBackdrop
                ? SemanticTokens.bgSubtleSpec.dark.color.opacity(0.86)
                : Color.black.opacity(0.065)
        }

        return Text(isNarrativeMode ? L10n.tr("回顾", en: "Recap") : L10n.tr("切换", en: "Switch"))
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 1.5)
            .background(Capsule(style: .continuous).fill(bg))
            .fixedSize(horizontal: true, vertical: false)
    }

    /// 紧凑顶栏优先保留最后一段相对时间（如从 "AgyPulse-workspace · 3m前" 提取 "3m前"）
    var resolvedCompactRightMeta: String {
        let raw = payload.rightMeta.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return "" }
        if let separatorRange = raw.range(of: "·", options: .backwards) {
            let tail = raw[separatorRange.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            if !tail.isEmpty {
                return tail
            }
        }
        return raw
    }

    @ViewBuilder
    var rightStatusView: some View {
        let metaText = compactHeader ? resolvedCompactRightMeta : payload.rightMeta
        if payload.isLoading {
            HStack(spacing: 4) {
                RecapSyncPulseDot(color: SemanticTokens.accentSpec.color(isDark: isDarkBackdrop))
                Text(compactHeader ? L10n.tr("整理中…", en: "Syncing…") : L10n.tr("整理回顾中…", en: "Summarizing…"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(secondaryTextColor)
                    .lineLimit(1)
            }
        } else if !metaText.isEmpty {
            Text(metaText)
                .font(.system(size: 10, weight: .regular, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(mutedTextColor)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    var bodyContent: some View {
        if let narrative = payload.narrativeText, !narrative.isEmpty {
            Text(narrative)
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(primaryTextColor)
                .lineLimit(narrativeLineLimit)
                .lineSpacing(2.2)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(alignment: .leading, spacing: 3) {
                if let ask = payload.askText, !ask.isEmpty {
                    askLine(ask)
                }
                if let answer = payload.answerText, !answer.isEmpty {
                    answerLine(answer, badge: payload.answerBadge)
                }
            }
        }
    }

    func askLine(_ ask: String) -> some View {
        HStack(alignment: qaLineLimit > 1 ? .top : .center, spacing: 5.5) {
            smallRoleTag(L10n.tr("问", en: "Q"), fg: secondaryTextColor, bg: subtleTagBackground)
            Text(ask)
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(primaryTextColor)
                .lineLimit(qaLineLimit)
                .lineSpacing(1.5)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    func answerLine(_ answer: String, badge: String?) -> some View {
        HStack(alignment: qaLineLimit > 1 ? .top : .center, spacing: 5.5) {
            smallRoleTag(
                L10n.tr("答", en: "A"),
                fg: SemanticTokens.compactingSpec.color(isDark: isDarkBackdrop),
                bg: SemanticTokens.compactingTintSpec.color(isDark: isDarkBackdrop)
            )
            if let badge, !badge.isEmpty {
                Text(badge)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(SemanticTokens.successSpec.color(isDark: isDarkBackdrop))
                    .padding(.horizontal, 4.5)
                    .padding(.vertical, 0.5)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(SemanticTokens.successTintSpec.color(isDark: isDarkBackdrop))
                    )
                    .fixedSize(horizontal: true, vertical: false)
            }
            Text(answer)
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(primaryTextColor)
                .lineLimit(qaLineLimit)
                .lineSpacing(1.5)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    var subtleTagBackground: Color {
        isDarkBackdrop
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

    var footerRow: some View {
        let prefix = payload.footerPrefix.isEmpty ? "" : "\(payload.footerPrefix) · "
        return (
            Text(prefix)
                .font(.system(size: 10, weight: .regular, design: .monospaced))
                .foregroundStyle(mutedTextColor)
            + Text(payload.contextText)
                .font(.system(size: 10, weight: contextWeight, design: .monospaced))
                .foregroundStyle(contextColor)
        )
        .monospacedDigit()
        .lineLimit(headerAndFooterLineLimit)
        .lineSpacing(1.5)
        .truncationMode(.tail)
        .fixedSize(horizontal: false, vertical: true)
    }

    var contextWeight: Font.Weight {
        switch payload.contextSeverity {
        case .normal:
            return .regular
        case .elevated, .critical:
            return .semibold
        }
    }

    var contextColor: Color {
        switch payload.contextSeverity {
        case .normal:
            return mutedTextColor
        case .elevated:
            return SemanticTokens.warningSpec.color(isDark: isDarkBackdrop)
        case .critical:
            return SemanticTokens.dangerSpec.color(isDark: isDarkBackdrop)
        }
    }
}

/// 回顾生成时只合成圆点图层，不让整张卡片反复参与 SwiftUI 布局。
private struct RecapSyncPulseDot: View {
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RecapPulseLayer(color: color, enabled: !reduceMotion)
            .frame(width: 5.5, height: 5.5)
            .allowsHitTesting(false)
    }
}

private struct RecapPulseLayer: NSViewRepresentable {
    let color: Color
    let enabled: Bool

    func makeNSView(context: Context) -> RecapPulseView { RecapPulseView() }

    func updateNSView(_ view: RecapPulseView, context: Context) {
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor(color).cgColor
        view.layer?.cornerRadius = 2.75
        view.requestsMotion = enabled
    }
}

final class RecapPulseView: OverlayMotionView {
    override func motionChanged() {
        setPulseEnabled(motionEnabled)
    }

    func setPulseEnabled(_ enabled: Bool) {
        guard let layer else { return }
        let key = "recapPulse"
        guard enabled else {
            layer.removeAnimation(forKey: key)
            return
        }
        guard layer.animation(forKey: key) == nil else { return }
        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = 1
        opacity.toValue = 0.35
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 1
        scale.toValue = 0.72
        let pulse = CAAnimationGroup()
        pulse.animations = [opacity, scale]
        pulse.duration = 0.7
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(pulse, forKey: key)
    }
}
