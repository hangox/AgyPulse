import AgyPulseCore
import SwiftUI

/// 方案 2 · 策略 α：水滴头顶三段式双行迷你时间轴液态玻璃卡（头部栏 + 双行正文 + 底部元信息 + 垂直滚动切换 + 全穿透）
struct DropletTaskHintPillView: View {
    private static let timelineCardWidth: CGFloat = 360
    private static let compactPreviewMaxWidth: CGFloat = 240
    private static let slideAnimation = Animation.spring(response: 0.36, dampingFraction: 0.88)

    let hint: DropletTaskHint
    let isDarkBackdrop: Bool

    @Environment(\.liquidGlassIntensity) private var intensity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isCompactSingleLine = hint.metaLine == nil && hint.recapPayload == nil
        let cornerRadius: CGFloat = isCompactSingleLine ? 10 : 13
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        ZStack(alignment: .leading) {
            cardContent(for: hint, isCompactSingleLine: isCompactSingleLine)
                .id(hint.semanticKey)
                .transition(slideTransition)
        }
        .padding(.horizontal, isCompactSingleLine ? 8 : 11)
        .padding(.vertical, isCompactSingleLine ? 4.5 : 7.5)
        .frame(
            minWidth: isCompactSingleLine ? nil : Self.timelineCardWidth,
            maxWidth: isCompactSingleLine ? Self.compactPreviewMaxWidth : Self.timelineCardWidth,
            alignment: .leading
        )
        .background(shape.fill(resolvedFillColor))
        .clipShape(shape)
        .applyCompactCardGlassEffect(cornerRadius: cornerRadius, useRegular: intensity == .regular)
        .overlay {
            shape.strokeBorder(fresnelBorderGradient, lineWidth: 0.5)
        }
        .background {
            CompactCardExternalShadowLayer(cornerRadius: cornerRadius, isDarkBackdrop: isDarkBackdrop)
        }
        .animation(Self.slideAnimation, value: hint.semanticKey)
        .environment(\.colorScheme, isDarkBackdrop ? .dark : .light)
        .allowsHitTesting(false)
    }

    private var slideTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        return .asymmetric(
            insertion: .move(edge: .bottom).combined(with: .opacity),
            removal: .move(edge: .top).combined(with: .opacity)
        )
    }

    @ViewBuilder
    private func cardContent(for item: DropletTaskHint, isCompactSingleLine: Bool) -> some View {
        if let recap = item.recapPayload {
            DropletRecapCardView(payload: recap, isDarkBackdrop: isDarkBackdrop)
        } else if isCompactSingleLine {
            compactSingleLineRow(for: item)
        } else {
            fullTimelineCard(for: item)
        }
    }

    @ViewBuilder
    private func fullTimelineCard(for item: DropletTaskHint) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            timelineHeaderBar(for: item)
            Text(item.text)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(primaryTextColor)
                .lineLimit(2)
                .lineSpacing(1.5)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
            if let metaLine = item.metaLine, !metaLine.isEmpty {
                Text(metaLine)
                    .font(.system(size: 10, weight: .regular, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(mutedTextColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func timelineHeaderBar(for item: DropletTaskHint) -> some View {
        HStack(spacing: 5.5) {
            if let stepLabel = item.stepLabel {
                stepLabelView(stepLabel)
            }
            actionBadgePill(for: item)
            if let countBadge = item.countBadge {
                countBadgePill(countBadge)
            }
            Spacer(minLength: 8)
            if let trailingMetric = item.trailingMetric {
                trailingMetricLabel(trailingMetric, for: item)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
    }

    @ViewBuilder
    private func compactSingleLineRow(for item: DropletTaskHint) -> some View {
        HStack(spacing: 5.5) {
            if let stepLabel = item.stepLabel {
                stepLabelView(stepLabel)
                    .layoutPriority(2)
            }
            actionBadgePill(for: item)
                .layoutPriority(2)
            Text(item.text)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(primaryTextColor)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(0)
            if let countBadge = item.countBadge {
                countBadgePill(countBadge)
                    .layoutPriority(1)
            }
            if let trailingMetric = item.trailingMetric {
                trailingMetricLabel(trailingMetric, for: item)
                    .padding(.leading, 4)
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(2)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func stepLabelView(_ stepLabel: String) -> some View {
        Text(verbatim: stepLabel)
            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(mutedTextColor)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }

    private func actionBadgePill(for item: DropletTaskHint) -> some View {
        Text(item.badge)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(
                ToolActionBadgeStyle.foreground(
                    for: item.actionKind,
                    isDarkBackdrop: isDarkBackdrop,
                    isCompacting: item.isCompacting,
                    isSessionSwitch: item.isSessionSwitch
                )
            )
            .padding(.horizontal, 5.5)
            .padding(.vertical, 1.5)
            .background(
                Capsule(style: .continuous)
                    .fill(
                        ToolActionBadgeStyle.background(
                            for: item.actionKind,
                            isDarkBackdrop: isDarkBackdrop,
                            isCompacting: item.isCompacting,
                            isSessionSwitch: item.isSessionSwitch
                        )
                    )
            )
            .fixedSize(horizontal: true, vertical: false)
    }

    private func countBadgePill(_ countBadge: String) -> some View {
        Text(countBadge)
            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
            .foregroundStyle(mutedTextColor)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(
                Capsule(style: .continuous)
                    .fill(
                        isDarkBackdrop
                            ? SemanticTokens.bgSubtleSpec.dark.color.opacity(0.72)
                            : Color.black.opacity(0.055)
                    )
            )
            .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    private func trailingMetricLabel(_ value: String, for item: DropletTaskHint) -> some View {
        let fontWeight: Font.Weight = item.isStreamingSpeed ? .bold : .semibold
        Text(value)
            .font(.system(size: 10.5, weight: fontWeight, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(trailingMetricColor(for: item))
            .lineLimit(1)
    }
}

// MARK: - 双行卡片自适应高对比色彩、液态玻璃材质与 Even-Odd 外部阴影扩展

private extension DropletTaskHintPillView {
    var primaryTextColor: Color {
        SemanticTokens.textPrimarySpec.color(isDark: isDarkBackdrop)
    }

    var mutedTextColor: Color {
        SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)
    }

    func trailingMetricColor(for item: DropletTaskHint) -> Color {
        if item.isCompacting {
            return SemanticTokens.compactingSpec.color(isDark: isDarkBackdrop)
        }
        if item.isRunningTool {
            return SemanticTokens.warningSpec.color(isDark: isDarkBackdrop)
        }
        if item.isStreamingSpeed {
            return SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)
        }
        return SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop)
    }

    var resolvedFillColor: Color {
        CompactGlassCardStyle.fillColor(intensity: intensity, isDarkBackdrop: isDarkBackdrop)
    }

    var fresnelBorderGradient: LinearGradient {
        CompactGlassCardStyle.fresnelBorderGradient(isDarkBackdrop: isDarkBackdrop)
    }
}

#if DEBUG
#Preview("双行时间轴卡 · 浅/深") {
    PreviewDualThemeStack(padding: 20) { isDark in
        DropletTaskHintPillView(
            hint: isDark
                ? AgyPulsePreviewFixtures.sampleRunningToolHint
                : AgyPulsePreviewFixtures.sampleLongTimelineHint,
            isDarkBackdrop: isDark
        )
    }
}

#Preview("紧凑单行预览") {
    PreviewDualThemeStack(padding: 18) { isDark in
        DropletTaskHintPillView(
            hint: AgyPulsePreviewFixtures.sampleCompactHint,
            isDarkBackdrop: isDark
        )
    }
}
#endif
