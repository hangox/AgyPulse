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
        style: ComposerStatusBarStyleSpec,
        hiddenMorphSlots: Set<DrawerMorphSlot> = []
    ) -> some View {
        ComposerStatusBarRowContentView(
            row: row,
            showDot: showDot,
            activityState: displayModel.activityState,
            motionStyle: motionStyle,
            style: style,
            isDarkBackdrop: isDarkBackdrop,
            hiddenMorphSlots: hiddenMorphSlots
        )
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
        ComposerStatusBarSegmentView(
            segment: segment,
            style: style,
            isDarkBackdrop: isDarkBackdrop
        )
    }

    func resolvedHexColor(_ hex: ComposerStatusBarAdaptiveHex?) -> Color? {
        ComposerStatusBarSharedStyle.resolvedHexColor(hex, isDarkBackdrop: isDarkBackdrop)
    }

    func toneColor(for tone: ComposerStatusBarTone) -> Color {
        ComposerStatusBarSharedStyle.toneColor(for: tone, isDarkBackdrop: isDarkBackdrop)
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
