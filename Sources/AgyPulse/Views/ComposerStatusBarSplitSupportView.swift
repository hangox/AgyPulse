import AgyPulseCore
import Foundation
import SwiftUI

/// 输入框顶部状态条段落排版、颜色解析与预览扩展（控制单文件行数在 400 行内）
extension ComposerStatusBarContentView {
    func wingRowsView(
        _ rows: [(id: String, segments: [ComposerStatusBarSegment])],
        showLeadingDotOnFirstRow: Bool,
        alignTrailing: Bool,
        style: ComposerStatusBarStyleSpec
    ) -> some View {
        VStack(alignment: alignTrailing ? .trailing : .leading, spacing: style.rowSpacing) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { rowIndex, row in
                HStack(spacing: style.itemSpacing) {
                    if alignTrailing {
                        Spacer(minLength: 0)
                    } else if rowIndex == 0 && showLeadingDotOnFirstRow {
                        activityPulseDot
                    }

                    ForEach(Array(row.segments.enumerated()), id: \.element.id) { index, segment in
                        if index > 0 && style.showDividers {
                            segmentDivider
                        }
                        segmentView(segment, style: style)
                    }

                    if !alignTrailing {
                        Spacer(minLength: 0)
                    }
                }
                .frame(height: style.rowHeight)
            }
        }
    }

    func rowView(
        _ row: ComposerStatusBarRow,
        showDot: Bool,
        style: ComposerStatusBarStyleSpec
    ) -> some View {
        HStack(spacing: style.itemSpacing) {
            if showDot {
                activityPulseDot
            }

            ForEach(Array(row.leading.enumerated()), id: \.element.id) { index, segment in
                if index > 0 && style.showDividers {
                    segmentDivider
                }
                segmentView(segment, style: style)
            }

            Spacer(minLength: 6)

            ForEach(Array(row.trailing.enumerated()), id: \.element.id) { index, segment in
                if index > 0 && style.showDividers {
                    segmentDivider
                }
                segmentView(segment, style: style)
                    .layoutPriority(2)
            }
        }
        .frame(height: style.rowHeight)
    }

    var activityPulseDot: some View {
        ComposerStatusBarActivityDotView(
            activityState: displayModel.activityState,
            motionStyle: motionStyle,
            isDarkBackdrop: isDarkBackdrop,
            uiScale: displayModel.style.uiScale
        )
    }

    var segmentDivider: some View {
        let dividerColor = isDarkBackdrop
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.14)
            : Color.black.opacity(0.09)
        return Rectangle()
            .fill(dividerColor)
            .frame(width: 0.5, height: 11.0 * displayModel.style.uiScale)
    }

    func segmentView(
        _ segment: ComposerStatusBarSegment,
        style: ComposerStatusBarStyleSpec
    ) -> some View {
        let labelColor = resolvedHexColor(segment.labelColorHex)
            ?? SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)
        let valueColor = resolvedHexColor(segment.valueColorHex)
            ?? toneColor(for: segment.tone)
        let detailColor = resolvedHexColor(segment.detailColorHex)
            ?? SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop)

        return HStack(spacing: 3.5 * style.uiScale) {
            if !segment.label.isEmpty {
                Text(segment.label)
                    .font(.system(size: style.labelFontSize, weight: .medium))
                    .foregroundStyle(labelColor)
                    .lineLimit(1)
            }

            // 使用零内存泄漏的按位滚轮视图替代系统 .numericText()，规避 CGFontCache 无界增长
            RollingDigitText(
                text: segment.value,
                font: .system(size: style.fontSize, weight: .semibold, design: .monospaced),
                fontSize: style.fontSize,
                color: valueColor
            )

            if let detail = segment.detail, !detail.isEmpty {
                RollingDigitText(
                    text: detail,
                    font: .system(size: style.detailFontSize, weight: .regular, design: .monospaced),
                    fontSize: style.detailFontSize,
                    color: detailColor
                )
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    func resolvedHexColor(_ hex: ComposerStatusBarAdaptiveHex?) -> Color? {
        guard let hex else { return nil }
        return Color(agypulseHex: hex.resolvedHex(isDark: isDarkBackdrop))
    }

    func toneColor(for tone: ComposerStatusBarTone) -> Color {
        switch tone {
        case .neutral:
            return SemanticTokens.textPrimarySpec.color(isDark: isDarkBackdrop)
        case .accent:
            return SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)
        case .healthy:
            return SemanticTokens.successSpec.color(isDark: isDarkBackdrop)
        case .warning:
            return SemanticTokens.warningSpec.color(isDark: isDarkBackdrop)
        case .critical:
            return SemanticTokens.dangerSpec.color(isDark: isDarkBackdrop)
        case .compacting:
            return SemanticTokens.compactingSpec.color(isDark: isDarkBackdrop)
        }
    }
}

extension Color {
    init?(agypulseHex raw: String) {
        var hex = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if hex.hasPrefix("#") {
            hex.removeFirst()
        }
        guard hex.count == 6 || hex.count == 8, let value = UInt64(hex, radix: 16) else {
            return nil
        }
        if hex.count == 6 {
            let r = Double((value >> 16) & 0xFF) / 255.0
            let g = Double((value >> 8) & 0xFF) / 255.0
            let b = Double(value & 0xFF) / 255.0
            self.init(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
        } else {
            let r = Double((value >> 24) & 0xFF) / 255.0
            let g = Double((value >> 16) & 0xFF) / 255.0
            let b = Double((value >> 8) & 0xFF) / 255.0
            let a = Double(value & 0xFF) / 255.0
            self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
        }
    }
}

#if DEBUG
#Preview("输入框顶部状态条 · 浅/深") {
    let stats = AgyPulsePreviewFixtures.makeSampleStats()
    let snapshot = TelemetrySnapshot(
        conversationId: "preview-conv",
        conversationTitle: "动态定位可行性咨询",
        preselectedModelLabel: "Gemini 2.5 Pro (High)",
        recentConversations: AgyPulsePreviewFixtures.sampleRecentConversations,
        stats: stats,
        quotas: AgyPulsePreviewFixtures.sampleQuotas,
        timestampMs: 0
    )
    let model = ComposerStatusBarEvaluator.evaluate(
        snapshot: snapshot,
        preferences: .defaultPreferences,
        availableWidth: 756
    )

    PreviewDualThemeStack(padding: 20) { isDark in
        ComposerStatusBarContentView(
            displayModel: model,
            isDarkBackdrop: isDark
        )
        .frame(width: 756)
    }
}
#endif
