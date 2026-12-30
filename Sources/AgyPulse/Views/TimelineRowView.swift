import AgyPulseCore
import SwiftUI

/// 时间轴单步明细行组件：直接消费预计算渲染条目，滚动期间屏蔽 Hover 动画风暴，稳态悬停零重排叠出复制按钮
public struct TimelineRowView: View, Equatable {
    public let item: TimelineRenderItem
    public let showModelTag: Bool
    public let isDarkBackdrop: Bool
    public let scrollHoverCoordinator: TimelineScrollHoverCoordinator?
    public let onCopyPayload: (String) -> Void

    @State private var isHovered = false
    @State private var isExpanded = false
    @State private var didJustCopy = false
    @State private var copyResetTask: Task<Void, Never>?

    public init(
        item: TimelineRenderItem,
        showModelTag: Bool,
        isDarkBackdrop: Bool = false,
        scrollHoverCoordinator: TimelineScrollHoverCoordinator? = nil,
        onCopyPayload: @escaping (String) -> Void
    ) {
        self.item = item
        self.showModelTag = showModelTag
        self.isDarkBackdrop = isDarkBackdrop
        self.scrollHoverCoordinator = scrollHoverCoordinator
        self.onCopyPayload = onCopyPayload
    }

    /// 兼容原始 StepMetrics 入参的便捷构造器（供独立预览或单组件调试使用）
    public init(
        step: StepMetrics,
        showModelTag: Bool,
        allModelsUsed: [String] = [],
        isDarkBackdrop: Bool = false,
        onCopyPayload: @escaping (String) -> Void
    ) {
        self.item = TimelineRenderItem.build(
            step: step,
            showModelTag: showModelTag,
            allModelsUsed: allModelsUsed
        )
        self.showModelTag = showModelTag
        self.isDarkBackdrop = isDarkBackdrop
        self.scrollHoverCoordinator = nil
        self.onCopyPayload = onCopyPayload
    }

    nonisolated public static func == (lhs: TimelineRowView, rhs: TimelineRowView) -> Bool {
        lhs.item == rhs.item
            && lhs.showModelTag == rhs.showModelTag
            && lhs.isDarkBackdrop == rhs.isDarkBackdrop
    }

    public var body: some View {
        let hasExpandableDetail = item.copyPayload.map { !$0.isEmpty } ?? false
        let hoverFill = isDarkBackdrop
            ? SemanticTokens.bgSubtleSpec.dark.color.opacity(0.72)
            : Color.white.opacity(0.32)

        VStack(alignment: .leading, spacing: SemanticTokens.space4) {
            topMainRow
            subMetadataRow

            if isExpanded, let copyPayload = item.copyPayload, !copyPayload.isEmpty {
                codePreviewBox(copyPayload)
            }
        }
        .padding(.horizontal, SemanticTokens.space8)
        .padding(.vertical, SemanticTokens.space6)
        .frame(height: isExpanded ? nil : TimelineVirtualLayout.modelStepCardHeight, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: SemanticTokens.radiusSm, style: .continuous)
                .fill(isHovered || isExpanded ? hoverFill : Color.clear)
        )
        .contentShape(Rectangle())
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

    private func codePreviewBox(_ payload: String) -> some View {
        let wellFill = isDarkBackdrop
            ? SemanticTokens.bgPopoverSpec.dark.color.opacity(0.72)
            : Color.black.opacity(0.045)
        let strokeColor = isDarkBackdrop
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.12)
            : Color.black.opacity(0.08)
        return Text(payload)
            .font(.system(size: 10, weight: .regular, design: .monospaced))
            .foregroundStyle(SemanticTokens.textSecondary)
            .lineLimit(3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, SemanticTokens.space8)
            .padding(.vertical, SemanticTokens.space4)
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

    private var topMainRow: some View {
        HStack(spacing: SemanticTokens.space6) {
            Text(verbatim: "#\(item.stepIdx)")
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(SemanticTokens.textMuted)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 38, alignment: .leading)

            Text(item.primaryBadge)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(ToolActionBadgeStyle.foreground(for: item.primaryKind, isDarkBackdrop: isDarkBackdrop))
                .lineLimit(1)
                .truncationMode(.tail)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(
                    Capsule(style: .continuous)
                        .fill(ToolActionBadgeStyle.background(for: item.primaryKind, isDarkBackdrop: isDarkBackdrop))
                )

            Text(item.primaryText)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(SemanticTokens.textPrimary)
                .lineLimit(1)

            if item.extraActionCount > 0 {
                Text("+\(item.extraActionCount)")
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(SemanticTokens.textMuted)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(
                        Capsule(style: .continuous)
                            .fill(
                                isDarkBackdrop
                                    ? SemanticTokens.bgSubtleSpec.dark.color.opacity(0.78)
                                    : Color.black.opacity(0.05)
                            )
                    )
            }

            Spacer(minLength: SemanticTokens.space4)

            trailingSpeedOrCopyButton
        }
    }

    private var trailingSpeedOrCopyButton: some View {
        let showsCopyButton = item.copyPayload != nil && (isHovered || isExpanded || didJustCopy)

        return Text(item.rateText)
            .font(.system(size: 11, weight: item.isStreamRate ? .bold : .semibold, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(item.isStreamRate ? SemanticTokens.accent : SemanticTokens.textSecondary)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .opacity(showsCopyButton ? 0 : 1)
            .overlay(alignment: .trailing) {
                if showsCopyButton,
                   let copyPayload = item.copyPayload,
                   let buttonLabel = item.copyButtonLabel {
                    Button {
                        triggerCopy(payload: copyPayload)
                    } label: {
                        let buttonTitle = didJustCopy ? L10n.tr("✓ 已复制", en: "✓ Copied") : buttonLabel
                        Text(buttonTitle)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(didJustCopy ? SemanticTokens.success : SemanticTokens.accent)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(didJustCopy ? SemanticTokens.successTint : SemanticTokens.accentTint)
                            )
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

private extension TimelineRowView {
    var subMetadataRow: some View {
        HStack(spacing: 4) {
            if showModelTag, let badgeText = item.modelBadgeText {
                stepModelCapsule(badgeText: badgeText)
                Text(
                    verbatim: L10n.tr(
                        "出 \(item.outputTokens) · \(item.contextText) · \(item.shortDurationText)",
                        en: "Out \(item.outputTokens) · \(item.contextText) · \(item.shortDurationText)"
                    )
                )
                .minimumScaleFactor(0.84)
            } else {
                Text(
                    verbatim: L10n.tr(
                        "出 \(item.outputTokens) · \(item.contextText) · \(item.compactTimeText)",
                        en: "Out \(item.outputTokens) · \(item.contextText) · \(item.compactTimeText)"
                    )
                )
                .minimumScaleFactor(0.84)
            }

            Spacer(minLength: 4)

            if let stepCache = item.stepCache {
                stepCacheTrailingLabel(stepCache)
            }
        }
        .font(.system(size: 10, weight: .regular, design: .monospaced))
        .monospacedDigit()
        .foregroundStyle(SemanticTokens.textMuted)
        .lineLimit(1)
        .padding(.leading, 44)
        .help(item.subMetadataTooltip ?? "")
    }

    func stepCacheTrailingLabel(_ cache: TimelineStepCacheDisplay) -> some View {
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

    func stepModelCapsule(badgeText: String) -> some View {
        let fgColor = StepModelBadgeStyle.foreground(for: item.orchestratorPhase, isDarkBackdrop: isDarkBackdrop)
        let bgColor = StepModelBadgeStyle.background(for: item.orchestratorPhase, isDarkBackdrop: isDarkBackdrop)

        return Text(verbatim: badgeText)
            .font(.system(size: 9, weight: .semibold, design: .monospaced))
            .foregroundStyle(fgColor)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule(style: .continuous).fill(bgColor))
            .help(item.modelTooltip)
    }
}

#if DEBUG
#Preview("时间轴单步明细 · 浅/深") {
    PreviewDualThemeStack(padding: 18) { isDark in
        VStack(spacing: 8) {
            ForEach(Array(AgyPulsePreviewFixtures.makeSampleSteps().prefix(2))) { step in
                TimelineRowView(
                    step: step,
                    showModelTag: true,
                    allModelsUsed: ["Gemini 2.5 Pro (High)", "Gemini 2.5 Flash (Med)"],
                    isDarkBackdrop: isDark
                ) { _ in }
            }
        }
        .frame(width: 360)
    }
}
#endif
