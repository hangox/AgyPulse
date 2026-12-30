import AgyPulseCore
import SwiftUI

/// 时间轴上下文压缩步骤卡片行：青碧色左侧竖条与淡底色区分压缩事件，支持点击展开摘要预览与一键复制完整摘要
public struct TimelineCompactRowView: View, Equatable {
    public let item: TimelineRenderItem
    public let isDarkBackdrop: Bool
    public let scrollHoverCoordinator: TimelineScrollHoverCoordinator?
    public let onCopyPayload: (String) -> Void

    @State private var isHovered = false
    @State private var isExpanded = false
    @State private var didJustCopy = false
    @State private var copyResetTask: Task<Void, Never>?

    public init(
        item: TimelineRenderItem,
        isDarkBackdrop: Bool = false,
        scrollHoverCoordinator: TimelineScrollHoverCoordinator? = nil,
        onCopyPayload: @escaping (String) -> Void
    ) {
        self.item = item
        self.isDarkBackdrop = isDarkBackdrop
        self.scrollHoverCoordinator = scrollHoverCoordinator
        self.onCopyPayload = onCopyPayload
    }

    nonisolated public static func == (lhs: TimelineCompactRowView, rhs: TimelineCompactRowView) -> Bool {
        lhs.item == rhs.item && lhs.isDarkBackdrop == rhs.isDarkBackdrop
    }

    public var body: some View {
        let display = item.compactDisplay
        let hasExpandableDetail = display?.hasExpandableDetail ?? false
        let accentColor = SemanticTokens.compactingSpec.color(isDark: isDarkBackdrop)
        let tintColor = SemanticTokens.compactingTintSpec.color(isDark: isDarkBackdrop)
        let cardFill = (isHovered || isExpanded)
            ? tintColor.opacity(isDarkBackdrop ? 0.78 : 0.92)
            : tintColor.opacity(isDarkBackdrop ? 0.42 : 0.52)
        let borderColor = accentColor.opacity(isDarkBackdrop ? 0.22 : 0.16)

        let showsSub = display?.showsSubMetadataRow ?? false
        let collapsedHeight = showsSub
            ? TimelineVirtualLayout.modelStepCardHeight
            : TimelineVirtualLayout.singleLineCardHeight

        VStack(alignment: .leading, spacing: SemanticTokens.space4) {
            topMainRow(display: display, accentColor: accentColor, tintColor: tintColor)

            if let display, showsSub {
                subMetadataRow(display: display, accentColor: accentColor, tintColor: tintColor)
            }

            if isExpanded, let display, display.hasExpandableDetail {
                expandedSummaryBox(display: display)
            }
        }
        .padding(.horizontal, SemanticTokens.space8)
        .padding(.vertical, SemanticTokens.space6)
        .frame(height: isExpanded ? nil : collapsedHeight, alignment: .center)
        .background(
            RoundedRectangle(cornerRadius: SemanticTokens.radiusSm, style: .continuous)
                .fill(cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: SemanticTokens.radiusSm, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 0.5)
        )
        .overlay(alignment: .leading) {
            Capsule(style: .continuous)
                .fill(accentColor.opacity(isDarkBackdrop ? 0.88 : 0.82))
                .frame(width: 2.5)
                .padding(.leading, 2.5)
                .padding(.vertical, 5)
        }
        .contentShape(Rectangle())
        .help(display?.detailTooltip ?? "")
        .onTapGesture {
            guard hasExpandableDetail else { return }
            withAnimation(.easeOut(duration: 0.16)) {
                isExpanded.toggle()
            }
        }
        .onHover { hovering in
            if let coordinator = scrollHoverCoordinator {
                coordinator.handleHoverChanged(
                    rowId: item.id,
                    hovering: hovering,
                    activate: { isHovered = true },
                    clear: { isHovered = false }
                )
            } else {
                isHovered = hovering
            }
        }
        .onDisappear {
            copyResetTask?.cancel()
            copyResetTask = nil
            if isHovered {
                isHovered = false
            }
            scrollHoverCoordinator?.unregisterRow(rowId: item.id)
        }
    }

    private func topMainRow(
        display: TimelineCompactDisplay?,
        accentColor: Color,
        tintColor: Color
    ) -> some View {
        let primaryColor = SemanticTokens.textPrimarySpec.color(isDark: isDarkBackdrop)
        let mutedColor = SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)
        let badgeText = display?.badgeText ?? item.primaryBadge
        let headlineText = display?.headlineText ?? item.primaryText
        let durationText = display?.durationText ?? item.rateText

        return HStack(spacing: SemanticTokens.space6) {
            Text(verbatim: "#\(item.stepIdx)")
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(mutedColor)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 38, alignment: .leading)

            Text(verbatim: badgeText)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(accentColor)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(
                    Capsule(style: .continuous)
                        .fill(tintColor)
                )

            Text(verbatim: headlineText)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(primaryColor)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: SemanticTokens.space4)

            trailingDurationOrCopyButton(durationText: durationText, accentColor: accentColor)
        }
    }

    private func trailingDurationOrCopyButton(durationText: String, accentColor: Color) -> some View {
        let showsCopyButton = item.copyPayload != nil && (isHovered || isExpanded || didJustCopy)
        let fallbackWidth: CGFloat = durationText.isEmpty && showsCopyButton ? 58 : 0

        return Text(verbatim: durationText)
            .font(.system(size: 11, weight: .bold, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(accentColor)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .frame(minWidth: fallbackWidth, alignment: .trailing)
            .opacity(showsCopyButton ? 0 : 1)
            .overlay(alignment: .trailing) {
                if showsCopyButton,
                   let copyPayload = item.copyPayload,
                   let buttonLabel = item.copyButtonLabel {
                    let fgColor = didJustCopy
                        ? SemanticTokens.successSpec.color(isDark: isDarkBackdrop)
                        : accentColor
                    let bgColor = didJustCopy
                        ? SemanticTokens.successTintSpec.color(isDark: isDarkBackdrop)
                        : SemanticTokens.compactingTintSpec.color(isDark: isDarkBackdrop)

                    Button {
                        triggerCopy(payload: copyPayload)
                    } label: {
                        Text(didJustCopy ? L10n.tr("✓ 已复制", en: "✓ Copied") : buttonLabel)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(fgColor)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule(style: .continuous).fill(bgColor))
                    }
                    .buttonStyle(.plain)
                }
            }
    }

    private func triggerCopy(payload: String) {
        onCopyPayload(payload)
        withAnimation(.easeOut(duration: 0.15)) {
            didJustCopy = true
        }
        copyResetTask?.cancel()
        copyResetTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.15)) {
                didJustCopy = false
            }
        }
    }
}

private extension TimelineCompactRowView {
    func subMetadataRow(
        display: TimelineCompactDisplay,
        accentColor: Color,
        tintColor: Color
    ) -> some View {
        let mutedColor = SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)

        return HStack(spacing: 4) {
            if let modelTag = display.modelTag {
                Text(verbatim: modelTag)
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(accentColor)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule(style: .continuous).fill(tintColor))
                    .help(display.modelTooltip)
            }

            if !display.metricsText.isEmpty {
                Text(verbatim: display.metricsText)
                    .minimumScaleFactor(0.84)
            }

            Spacer(minLength: 4)

            if let cache = display.cacheDisplay {
                compactCacheTrailingLabel(cache)
            }
        }
        .font(.system(size: 10, weight: .regular, design: .monospaced))
        .monospacedDigit()
        .foregroundStyle(mutedColor)
        .lineLimit(1)
        .padding(.leading, 44)
    }

    func compactCacheTrailingLabel(_ cache: TimelineStepCacheDisplay) -> some View {
        let fgColor: Color
        let fontWeight: Font.Weight
        switch cache.tone {
        case .healthy, .neutral:
            fgColor = SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)
            fontWeight = .medium
        case .warning:
            fgColor = SemanticTokens.warningSpec.color(isDark: isDarkBackdrop)
            fontWeight = .semibold
        case .critical:
            fgColor = SemanticTokens.dangerSpec.color(isDark: isDarkBackdrop)
            fontWeight = .semibold
        }

        return Text(verbatim: cache.label)
            .font(.system(size: 10, weight: fontWeight, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(fgColor)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .help(cache.tooltip)
    }

    func expandedSummaryBox(display: TimelineCompactDisplay) -> some View {
        let wellFill = isDarkBackdrop
            ? SemanticTokens.bgPopoverSpec.dark.color.opacity(0.72)
            : Color.black.opacity(0.045)
        let strokeColor = isDarkBackdrop
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.12)
            : Color.black.opacity(0.08)

        return VStack(alignment: .leading, spacing: 4) {
            if !display.retentionMetaText.isEmpty {
                Text(verbatim: display.retentionMetaText)
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop))
                    .lineLimit(2)
            }
            if !display.summaryPreview.isEmpty {
                Text(verbatim: display.summaryPreview)
                    .font(.system(size: 10.5, weight: .regular))
                    .foregroundStyle(SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop))
                    .lineLimit(8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, SemanticTokens.space8)
        .padding(.vertical, SemanticTokens.space6)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(wellFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(strokeColor, lineWidth: 0.5)
        )
        .padding(.leading, 44)
    }
}

#if DEBUG
#Preview("时间轴压缩步骤 · 浅/深") {
    PreviewDualThemeStack(padding: 18) { isDark in
        VStack(spacing: 6) {
            TimelineCompactRowView(
                item: TimelineRenderItem.build(
                    compactStep: CompactStepEntry(
                        idx: 1083,
                        modelId: 1532,
                        modelLabel: "Gemini 2.5 Pro (High)",
                        isManual: false,
                        durationSec: 42.6,
                        startedAtSec: 1_795_278_560,
                        inputTokens: 528_263,
                        cachedTokens: 0,
                        outputTokens: 6_420,
                        thinkingTokens: 1_120,
                        candidateTokens: 5_300,
                        compactSequence: 2,
                        summaryCharCount: 8_420,
                        summaryPreview: "## 1. Task Overview\n完成时间轴压缩步骤展示，支持查看模型、耗时、缓存命中与摘要预览。",
                        summaryCopyText: "## 1. Task Overview\n完成时间轴压缩步骤展示。",
                        retainedUserMessageCount: 18,
                        retainedArtifactCount: 12,
                        retainedSubagentCount: 6,
                        beforeContextTokens: 528_263,
                        afterContextTokens: 49_608
                    ),
                    allModelsUsed: ["Gemini 2.5 Pro (High)", "Gemini 2.5 Flash (Med)"]
                ),
                isDarkBackdrop: isDark
            ) { _ in }
        }
        .frame(width: 360)
    }
}
#endif
