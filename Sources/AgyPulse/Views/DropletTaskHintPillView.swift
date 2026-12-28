import AgyPulseCore
import SwiftUI

/// 方案 2 · 策略 α：水滴头顶三段式双行迷你时间轴液态玻璃卡（支持窄屏离散档位缩宽、等容量增高、交叉淡化与全穿透）
struct DropletTaskHintPillView: View {
    private static let slideAnimation = Animation.spring(response: 0.36, dampingFraction: 0.88)
    private static let widthAnimation = Animation.spring(response: 0.28, dampingFraction: 0.96)
    private static let reflowCrossFadeAnimation = Animation.easeInOut(duration: 0.16)
    private static let ghostOpacity: Double = 0.14

    let hint: DropletTaskHint
    let isDarkBackdrop: Bool
    var layoutSpec: DropletTaskHintLayoutSpec = .defaultFull
    var isGhosted: Bool = false
    var onDismissRecap: (() -> Void)?

    @Environment(\.liquidGlassIntensity) private var intensity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isCompactSingleLine = hint.metaLine == nil && hint.recapPayload == nil
        let cornerRadius: CGFloat = isCompactSingleLine ? 10 : 13
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let widthTierKey = Int(layoutSpec.cardWidth)

        ZStack(alignment: .topLeading) {
            if hint.isTimelineCard {
                TaskHintTimelineContent(
                    hint: hint, spec: layoutSpec, dark: isDarkBackdrop,
                    reduceMotion: reduceMotion, content: fullTimelineCard(for: hint)
                )
            } else if hint.recapPayload != nil {
                cardContent(for: hint)
            } else {
                ZStack(alignment: .topLeading) {
                    compactSingleLineRow(for: hint)
                        .id(widthTierKey)
                        .transition(.opacity)
                }
                .animation(reduceMotion ? nil : Self.reflowCrossFadeAnimation, value: widthTierKey)
                .id(hint.semanticKey)
                .transition(slideTransition)
            }
        }
        .padding(.horizontal, isCompactSingleLine ? 8 : 11)
        .padding(.vertical, isCompactSingleLine ? 4.5 : 7.5)
        .frame(
            minWidth: isCompactSingleLine ? nil : layoutSpec.cardWidth,
            maxWidth: isCompactSingleLine ? layoutSpec.compactPillMaxWidth : layoutSpec.cardWidth,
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
        .opacity(isGhosted ? Self.ghostOpacity : 1.0)
        .animation(Self.slideAnimation, value: isCompactSingleLine ? hint.semanticKey : nil)
        .animation(reduceMotion ? nil : Self.widthAnimation, value: layoutSpec)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: isGhosted)
        .environment(\.colorScheme, isDarkBackdrop ? .dark : .light)
        .allowsHitTesting(onDismissRecap != nil && hint.recapPayload != nil)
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
    private func cardContent(for item: DropletTaskHint) -> some View {
        if let recap = item.recapPayload {
            DropletRecapCardView(
                payload: recap,
                isDarkBackdrop: isDarkBackdrop,
                compactHeader: layoutSpec.compactHeader,
                stackedHeader: layoutSpec.stackedHeader,
                narrativeLineLimit: layoutSpec.narrativeLineLimit,
                qaLineLimit: layoutSpec.qaLineLimit,
                headerAndFooterLineLimit: layoutSpec.headerAndFooterLineLimit,
                onDismiss: onDismissRecap, transitionHint: item, transitionSpec: layoutSpec
            )
        }
    }

    @ViewBuilder
    private func fullTimelineCard(for item: DropletTaskHint) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            timelineHeaderBar(for: item)
            Text(item.text)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(primaryTextColor)
                .lineLimit(layoutSpec.timelineBodyLineLimit)
                .lineSpacing(1.5)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
            if let metaLine = item.metaLine, !metaLine.isEmpty {
                Text(metaLine)
                    .font(.system(size: 10, weight: .regular, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(mutedTextColor)
                    .lineLimit(layoutSpec.headerAndFooterLineLimit)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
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
