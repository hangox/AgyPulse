import AgyPulseCore
import SwiftUI

/// 时间轴单步明细行组件：通透玻璃悬停高亮、展开等宽命令/路径预览与一键写入剪贴板反馈
public struct TimelineRowView: View {
    public let step: StepMetrics
    public let showModelTag: Bool
    public let allModelsUsed: [String]
    public let isDarkBackdrop: Bool
    public let onCopyPayload: (String) -> Void

    @State private var isHovered = false
    @State private var didJustCopy = false

    public init(
        step: StepMetrics,
        showModelTag: Bool,
        allModelsUsed: [String] = [],
        isDarkBackdrop: Bool = false,
        onCopyPayload: @escaping (String) -> Void
    ) {
        self.step = step
        self.showModelTag = showModelTag
        self.allModelsUsed = allModelsUsed
        self.isDarkBackdrop = isDarkBackdrop
        self.onCopyPayload = onCopyPayload
    }

    public var body: some View {
        let primary = primaryAction
        let copyPayload = copyableAction?.copyPayload
        let hoverFill = isDarkBackdrop
            ? SemanticTokens.bgSubtleSpec.dark.color.opacity(0.72)
            : Color.white.opacity(0.32)

        VStack(alignment: .leading, spacing: SemanticTokens.space4) {
            topMainRow(primary: primary, copyPayload: copyPayload)
            subMetadataRow

            if isHovered, let copyPayload, !copyPayload.isEmpty {
                codePreviewBox(copyPayload)
            }
        }
        .padding(.horizontal, SemanticTokens.space8)
        .padding(.vertical, SemanticTokens.space6)
        .background(
            RoundedRectangle(cornerRadius: SemanticTokens.radiusSm, style: .continuous)
                .fill(isHovered ? hoverFill : Color.clear)
        )
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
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

    private func topMainRow(primary: ToolAction, copyPayload: String?) -> some View {
        HStack(spacing: SemanticTokens.space6) {
            Text(verbatim: "#\(step.idx)")
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(SemanticTokens.textMuted)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 38, alignment: .leading)

            Text(primary.badge)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(ToolActionBadgeStyle.foreground(for: primary.kind, isDarkBackdrop: isDarkBackdrop))
                .lineLimit(1)
                .truncationMode(.tail)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(
                    Capsule(style: .continuous)
                        .fill(ToolActionBadgeStyle.background(for: primary.kind, isDarkBackdrop: isDarkBackdrop))
                )

            Text(primary.text)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(SemanticTokens.textPrimary)
                .lineLimit(1)

            if extraActionCount > 0 {
                Text("+\(extraActionCount)")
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

            trailingSpeedOrCopyButton(copyPayload: copyPayload)
        }
    }

    @ViewBuilder
    private func trailingSpeedOrCopyButton(copyPayload: String?) -> some View {
        if let copyPayload, isHovered || didJustCopy, let targetAction = copyableAction {
            Button {
                onCopyPayload(copyPayload)
                withAnimation(.easeOut(duration: 0.15)) {
                    didJustCopy = true
                }
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    withAnimation(.easeOut(duration: 0.15)) {
                        didJustCopy = false
                    }
                }
            } label: {
                let buttonTitle = didJustCopy
                    ? "✓ 已复制"
                    : TelemetryCopyFormatter.copyButtonLabel(for: targetAction)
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
        } else if let streamTps = step.streamTps {
            Text(String(format: "%.1f tok/s", streamTps))
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(SemanticTokens.accent)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        } else {
            Text(String(format: "%.1f tok/s", step.e2eTps))
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(SemanticTokens.textSecondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    private var subMetadataRow: some View {
        let ctxText = TelemetryCopyFormatter.formatCompactTokens(step.contextTokens)
        let compactTimeText = String(format: "%.1fs (首 %.1fs)", step.totalSec, step.ttftSec)
        return HStack(spacing: 4) {
            if showModelTag {
                stepModelCapsule
                Text(verbatim: "出 \(step.outputTokens) · Ctx \(ctxText) · \(compactTimeText)")
                    .minimumScaleFactor(0.84)
            } else {
                Text(verbatim: "输出 \(step.outputTokens)")
                Text("·")
                    .foregroundStyle(SemanticTokens.textMuted.opacity(0.6))
                Text("上下文 \(ctxText)")
                Text("·")
                    .foregroundStyle(SemanticTokens.textMuted.opacity(0.6))
                Text(String(format: "耗时 %.1fs (TTFT %.1fs)", step.totalSec, step.ttftSec))
            }
        }
        .font(.system(size: 10, weight: .regular, design: .monospaced))
        .monospacedDigit()
        .foregroundStyle(SemanticTokens.textMuted)
        .lineLimit(1)
        .padding(.leading, 44)
    }

    private var stepModelCapsule: some View {
        let modelTag = TelemetryCopyFormatter.stepModelTag(step.modelLabel, in: allModelsUsed)
        let prefix = StepModelBadgeStyle.phasePrefix(for: step.orchestratorPhase)
        let badgeText = prefix.map { "\($0) \(modelTag)" } ?? modelTag
        let fgColor = StepModelBadgeStyle.foreground(for: step.orchestratorPhase, isDarkBackdrop: isDarkBackdrop)
        let bgColor = StepModelBadgeStyle.background(for: step.orchestratorPhase, isDarkBackdrop: isDarkBackdrop)

        return Text(verbatim: badgeText)
            .font(.system(size: 9, weight: .semibold, design: .monospaced))
            .foregroundStyle(fgColor)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule(style: .continuous).fill(bgColor))
            .help(TelemetryCopyFormatter.stepModelTooltip(for: step))
    }

    private var primaryAction: ToolAction {
        step.actions.first ?? ToolAction(
            kind: .think,
            badge: "推理",
            text: "思考与规划",
            detail: step.thinkingPreview
        )
    }

    private var copyableAction: ToolAction? {
        step.actions.first { $0.copyPayload?.isEmpty == false }
    }

    private var extraActionCount: Int {
        let total = step.actions.reduce(0) { $0 + max(1, $1.count) }
        return max(0, total - 1)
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
