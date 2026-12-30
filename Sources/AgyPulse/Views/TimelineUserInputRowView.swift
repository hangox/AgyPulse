import AgyPulseCore
import SwiftUI

/// 时间轴用户输入轮次锚点行：默认单行展示 + 淡底色与左侧竖条分隔，点击展开完整输入并支持悬停复制
public struct TimelineUserInputRowView: View, Equatable {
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

    nonisolated public static func == (lhs: TimelineUserInputRowView, rhs: TimelineUserInputRowView) -> Bool {
        lhs.item == rhs.item && lhs.isDarkBackdrop == rhs.isDarkBackdrop
    }

    public var body: some View {
        let hasExpandableText = item.copyPayload.map { !$0.isEmpty } ?? false
        let accentColor = resolvedAccentColor
        let tintColor = resolvedTintColor
        let cardFill = (isHovered || isExpanded)
            ? tintColor.opacity(isDarkBackdrop ? 0.82 : 0.95)
            : tintColor.opacity(isDarkBackdrop ? 0.45 : 0.55)
        let borderColor = accentColor.opacity(isDarkBackdrop ? 0.18 : 0.14)

        VStack(alignment: .leading, spacing: SemanticTokens.space4) {
            mainSingleRow(accentColor: accentColor, tintColor: tintColor)

            if isExpanded, let fullText = item.copyPayload, !fullText.isEmpty {
                expandedTextBox(fullText)
            }
        }
        .padding(.horizontal, SemanticTokens.space8)
        .padding(.vertical, SemanticTokens.space6)
        .frame(height: isExpanded ? nil : TimelineVirtualLayout.singleLineCardHeight, alignment: .center)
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
                .fill(accentColor.opacity(isDarkBackdrop ? 0.85 : 0.78))
                .frame(width: 2.5)
                .padding(.leading, 2.5)
                .padding(.vertical, 5)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard hasExpandableText else { return }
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

    private var resolvedAccentColor: Color {
        item.isManualCompact
            ? SemanticTokens.compactingSpec.color(isDark: isDarkBackdrop)
            : SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)
    }

    private var resolvedTintColor: Color {
        item.isManualCompact
            ? SemanticTokens.compactingTintSpec.color(isDark: isDarkBackdrop)
            : SemanticTokens.accentTintSpec.color(isDark: isDarkBackdrop)
    }

    private func mainSingleRow(accentColor: Color, tintColor: Color) -> some View {
        let primaryColor = SemanticTokens.textPrimarySpec.color(isDark: isDarkBackdrop)
        let mutedColor = SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)
        let showsAttachmentBadge = item.attachmentCount > 0 && !(item.copyPayload ?? "").isEmpty

        return HStack(spacing: SemanticTokens.space6) {
            Text(verbatim: "#\(item.stepIdx)")
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(mutedColor)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 38, alignment: .leading)

            Text(item.primaryBadge)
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

            Text(item.primaryText)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(primaryColor)
                .lineLimit(1)
                .truncationMode(.tail)

            if showsAttachmentBadge {
                attachmentBadge(mutedColor: mutedColor)
            }

            Spacer(minLength: SemanticTokens.space4)

            trailingTimestampOrCopyButton(mutedColor: mutedColor)
        }
    }

    private func attachmentBadge(mutedColor: Color) -> some View {
        let chipBg = isDarkBackdrop
            ? SemanticTokens.bgSubtleSpec.dark.color.opacity(0.78)
            : Color.black.opacity(0.055)

        return HStack(spacing: 2) {
            Image(systemName: "paperclip")
                .font(.system(size: 8.5, weight: .semibold))
            Text(verbatim: "\(item.attachmentCount)")
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .monospacedDigit()
        }
        .foregroundStyle(mutedColor)
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 5)
        .padding(.vertical, 1)
        .background(Capsule(style: .continuous).fill(chipBg))
    }

    @ViewBuilder
    private func trailingTimestampOrCopyButton(mutedColor: Color) -> some View {
        let showsCopyButton = item.copyPayload != nil && (isHovered || isExpanded || didJustCopy)
        if showsCopyButton,
           let copyPayload = item.copyPayload,
           let buttonLabel = item.copyButtonLabel {
            let fgColor = didJustCopy
                ? SemanticTokens.successSpec.color(isDark: isDarkBackdrop)
                : SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)
            let bgColor = didJustCopy
                ? SemanticTokens.successTintSpec.color(isDark: isDarkBackdrop)
                : SemanticTokens.accentTintSpec.color(isDark: isDarkBackdrop)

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
        } else if let timestampText = item.timestampText {
            Text(verbatim: timestampText)
                .font(.system(size: 10, weight: .regular, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(mutedColor)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func expandedTextBox(_ fullText: String) -> some View {
        let wellFill = isDarkBackdrop
            ? SemanticTokens.bgPopoverSpec.dark.color.opacity(0.72)
            : Color.black.opacity(0.045)
        let strokeColor = isDarkBackdrop
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.12)
            : Color.black.opacity(0.08)

        return Text(fullText)
            .font(.system(size: 10.5, weight: .regular))
            .foregroundStyle(SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop))
            .lineLimit(6)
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

#if DEBUG
#Preview("用户输入轮次行 · 浅/深") {
    PreviewDualThemeStack(padding: 18) { isDark in
        VStack(spacing: 6) {
            TimelineUserInputRowView(
                item: TimelineRenderItem.build(
                    userInput: UserInputEntry(
                        idx: 444,
                        timestampSec: 1_795_934_033,
                        previewText: "这里感觉就是少了显示用户输入内容，支持一下点击展开原文",
                        fullText: "这里感觉就是少了显示用户输入内容，支持一下点击展开原文，默认单行加上淡底色和左侧竖条区分轮次。",
                        attachmentCount: 1,
                        isManualCompact: false
                    )
                ),
                isDarkBackdrop: isDark
            ) { _ in }

            TimelineUserInputRowView(
                item: TimelineRenderItem.build(
                    userInput: UserInputEntry(
                        idx: 440,
                        timestampSec: 1_795_933_500,
                        previewText: "/compact 保留时间轴架构约束",
                        fullText: "/compact 保留时间轴架构约束",
                        attachmentCount: 0,
                        isManualCompact: true
                    )
                ),
                isDarkBackdrop: isDark
            ) { _ in }
        }
        .frame(width: 360)
    }
}
#endif
