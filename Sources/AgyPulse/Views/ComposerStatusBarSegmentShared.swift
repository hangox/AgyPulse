import AgyPulseCore
import SwiftUI

/// 输入框状态条与展开抽屉共用的语义色板与分段排版辅助（严格跟随 isDarkBackdrop）
enum ComposerStatusBarSharedStyle {
    static func toneColor(for tone: ComposerStatusBarTone, isDarkBackdrop: Bool) -> Color {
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

    static func severityColor(
        _ severity: ContextRingSeverity,
        hasSteps: Bool,
        isDarkBackdrop: Bool
    ) -> Color {
        guard hasSteps else {
            return SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)
        }
        switch severity {
        case .normal:
            return SemanticTokens.successSpec.color(isDark: isDarkBackdrop)
        case .elevated:
            return SemanticTokens.warningSpec.color(isDark: isDarkBackdrop)
        case .critical:
            return SemanticTokens.dangerSpec.color(isDark: isDarkBackdrop)
        }
    }

    static func dividerColor(isDarkBackdrop: Bool) -> Color {
        SemanticTokens.borderDividerSpec.color(isDark: isDarkBackdrop)
    }

    static func resolvedHexColor(
        _ hex: ComposerStatusBarAdaptiveHex?,
        isDarkBackdrop: Bool
    ) -> Color? {
        guard let hex else { return nil }
        return Color(agypulseHex: hex.resolvedHex(isDark: isDarkBackdrop))
    }
}

/// 折叠状态条与抽屉底缘融合锚点共用的单行遥测段落视图
struct ComposerStatusBarSegmentView: View {
    let segment: ComposerStatusBarSegment
    let style: ComposerStatusBarStyleSpec
    let isDarkBackdrop: Bool

    var body: some View {
        let labelColor = ComposerStatusBarSharedStyle.resolvedHexColor(
            segment.labelColorHex,
            isDarkBackdrop: isDarkBackdrop
        ) ?? SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)
        let valueColor = ComposerStatusBarSharedStyle.resolvedHexColor(
            segment.valueColorHex,
            isDarkBackdrop: isDarkBackdrop
        ) ?? ComposerStatusBarSharedStyle.toneColor(for: segment.tone, isDarkBackdrop: isDarkBackdrop)
        let detailColor = ComposerStatusBarSharedStyle.resolvedHexColor(
            segment.detailColorHex,
            isDarkBackdrop: isDarkBackdrop
        ) ?? SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop)

        HStack(spacing: 3.5 * style.uiScale) {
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
}

/// 折叠状态条与抽屉底缘锚点共用的单行容器视图
struct ComposerStatusBarRowContentView: View {
    let row: ComposerStatusBarRow
    let showDot: Bool
    let activityState: LiveActivityState
    let motionStyle: ComposerStatusBarMotionStyle
    let style: ComposerStatusBarStyleSpec
    let isDarkBackdrop: Bool

    var body: some View {
        let dividerFill = isDarkBackdrop
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.14)
            : Color.black.opacity(0.09)

        HStack(spacing: style.itemSpacing) {
            if showDot {
                ComposerStatusBarActivityDotView(
                    activityState: activityState,
                    motionStyle: motionStyle,
                    isDarkBackdrop: isDarkBackdrop,
                    uiScale: style.uiScale
                )
            }

            ForEach(Array(row.leading.enumerated()), id: \.element.id) { index, segment in
                if index > 0 && style.showDividers {
                    Rectangle()
                        .fill(dividerFill)
                        .frame(width: 0.5, height: 11.0 * style.uiScale)
                }
                ComposerStatusBarSegmentView(
                    segment: segment,
                    style: style,
                    isDarkBackdrop: isDarkBackdrop
                )
            }

            Spacer(minLength: 6)

            ForEach(Array(row.trailing.enumerated()), id: \.element.id) { index, segment in
                if index > 0 && style.showDividers {
                    Rectangle()
                        .fill(dividerFill)
                        .frame(width: 0.5, height: 11.0 * style.uiScale)
                }
                ComposerStatusBarSegmentView(
                    segment: segment,
                    style: style,
                    isDarkBackdrop: isDarkBackdrop
                )
                .layoutPriority(2)
            }
        }
        .frame(height: style.rowHeight)
    }
}

/// 抽屉底缘融合状态条锚点（与折叠态状态条保持像素级语义与交互对齐，点击即收起）
struct ComposerStatusBarDrawerFooterBar: View {
    let displayModel: ComposerStatusBarDisplayModel
    let motionStyle: ComposerStatusBarMotionStyle
    let isDarkBackdrop: Bool
    let onTap: () -> Void

    @State private var isHovered = false

    var body: some View {
        let style = displayModel.style
        let firstRow = displayModel.rows.first ?? ComposerStatusBarRow(id: "row-0", leading: [], trailing: [])
        let hoverTint = isHovered
            ? (isDarkBackdrop ? Color.white.opacity(0.05) : Color.black.opacity(0.035))
            : Color.clear

        ComposerStatusBarRowContentView(
            row: firstRow,
            showDot: style.showActivityDot,
            activityState: displayModel.activityState,
            motionStyle: motionStyle,
            style: style,
            isDarkBackdrop: isDarkBackdrop
        )
        .padding(.horizontal, style.horizontalPadding)
        .frame(height: style.rowHeight)
        .frame(maxWidth: .infinity)
        .background(hoverTint)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }
}
