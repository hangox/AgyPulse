import AgyPulseCore
import SwiftUI

/// 输入框状态条与展开抽屉共用的语义色板与分段排版辅助（严格跟随 isDarkBackdrop）
enum ComposerStatusBarSharedStyle {
    static func toneColor(for tone: ComposerStatusBarTone, isDarkBackdrop: Bool) -> Color {
        switch tone {
        case .neutral:
            return SemanticTokens.textPrimarySpec.color(isDark: isDarkBackdrop)
        case .muted:
            return SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop)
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
    var morphSlot: DrawerMorphSlot?
    var emitMorphSourceAnchor: Bool = false
    var hideValueForMorph: Bool = false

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

            // 常驻栏频繁更新，按字段一次排版。抽屉形变仍使用原有锚点。
            metricText(segment.value, size: style.fontSize, weight: .semibold, color: valueColor)
                .drawerMorphSourceAnchor(morphSlot, enabled: emitMorphSourceAnchor)
                .opacity(hideValueForMorph ? 0 : 1)

            if let detail = segment.detail, !detail.isEmpty {
                metricText(detail, size: style.detailFontSize, weight: .regular, color: detailColor)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func metricText(_ text: String, size: CGFloat, weight: Font.Weight, color: Color) -> some View {
        Text(verbatim: text)
            .font(.system(size: size, weight: weight, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(color)
            .lineLimit(1)
            .contentTransition(.identity)
    }
}

/// 折叠状态条与抽屉底缘隐形探针共用的单行容器视图
struct ComposerStatusBarRowContentView: View {
    let row: ComposerStatusBarRow
    let showDot: Bool
    let activityState: LiveActivityState
    let motionStyle: ComposerStatusBarMotionStyle
    let style: ComposerStatusBarStyleSpec
    let isDarkBackdrop: Bool
    @Environment(\.measuresUnifiedZones) private var measuresZones
    var emitMorphSourceAnchors: Bool = false
    var hiddenMorphSlots: Set<DrawerMorphSlot> = []
    var useLightweightDotPlaceholder: Bool = false

    var body: some View {
        let dividerFill = isDarkBackdrop
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.14)
            : Color.black.opacity(0.09)
        let matchedSlots = resolvedFirstSlotIndices()

        HStack(spacing: style.itemSpacing) {
            if showDot {
                dotView
                    .drawerMorphSourceAnchor(.activityDot, enabled: emitMorphSourceAnchors)
                    .opacity(hiddenMorphSlots.contains(.activityDot) ? 0 : 1)
            }

            ForEach(Array(row.leading.enumerated()), id: \.element.id) { index, segment in
                if index > 0 && style.showDividers {
                    Rectangle()
                        .fill(dividerFill)
                        .frame(width: 0.5, height: 11.0 * style.uiScale)
                }
                segmentItemView(segment, slot: matchedSlots.leading[index])
            }

            Spacer(minLength: 6)

            ForEach(Array(row.trailing.enumerated()), id: \.element.id) { index, segment in
                if index > 0 && style.showDividers {
                    Rectangle()
                        .fill(dividerFill)
                        .frame(width: 0.5, height: 11.0 * style.uiScale)
                }
                segmentItemView(segment, slot: matchedSlots.trailing[index])
                    .background {
                        if measuresZones && index == 0 {
                            GeometryReader { proxy in
                                Color.clear.preference(key: UnifiedTrailingEdge.self, value: proxy.frame(in: .named("UnifiedBar")).minX)
                            }
                        }
                    }
                    .layoutPriority(2)
            }
        }
        .frame(height: style.rowHeight)
    }

    @ViewBuilder
    private var dotView: some View {
        if useLightweightDotPlaceholder {
            let dotDiameter = ComposerStatusBarStyleSpec.activityDotBaseDiameter * style.uiScale
            Color.clear
                .frame(width: dotDiameter, height: dotDiameter)
        } else {
            ComposerStatusBarActivityDotView(
                activityState: activityState,
                motionStyle: motionStyle,
                isDarkBackdrop: isDarkBackdrop,
                uiScale: style.uiScale
            )
        }
    }

    private func segmentItemView(_ segment: ComposerStatusBarSegment, slot: DrawerMorphSlot?) -> some View {
        let isHidden = slot.map { hiddenMorphSlots.contains($0) } ?? false
        return ComposerStatusBarSegmentView(
            segment: segment,
            style: style,
            isDarkBackdrop: isDarkBackdrop,
            morphSlot: slot,
            emitMorphSourceAnchor: emitMorphSourceAnchors && slot != nil,
            hideValueForMorph: isHidden
        )
    }

    private func resolvedFirstSlotIndices() -> (leading: [DrawerMorphSlot?], trailing: [DrawerMorphSlot?]) {
        var seen: Set<DrawerMorphSlot> = []
        let leadingSlots = row.leading.map { segment -> DrawerMorphSlot? in
            guard let slot = DrawerMorphSlot.slot(forSegmentID: segment.id), seen.insert(slot).inserted else {
                return nil
            }
            return slot
        }
        let trailingSlots = row.trailing.map { segment -> DrawerMorphSlot? in
            guard let slot = DrawerMorphSlot.slot(forSegmentID: segment.id), seen.insert(slot).inserted else {
                return nil
            }
            return slot
        }
        return (leadingSlots, trailingSlots)
    }
}

/// 方案 1 展开态底缘 22pt 极简收起微栏（隐藏已上移指标，左侧保留中/窄窗回退补充，居中极淡收起胶囊）
struct ComposerStatusBarDrawerFooterBar: View {
    let displayModel: ComposerStatusBarDisplayModel
    let isDarkBackdrop: Bool
    var showsSessionInSummary: Bool = false
    var showsTodayInSummary: Bool = true
    var fallbackSessionSegment: ComposerStatusBarSegment?
    var fallbackTodaySegment: ComposerStatusBarSegment?
    var onSessionHoverChange: ((Bool) -> Void)?
    var onTodayHoverChange: ((Bool) -> Void)?
    var handleScale: CGFloat = 1.0
    let onTap: () -> Void

    @State private var isHovered = false

    var body: some View {
        let style = displayModel.style
        let footerHeight = ComposerStatusBarDrawerLayoutPlanner.footerBarHeight(forUIScale: style.uiScale)
        let remaining = ComposerStatusBarDrawerMorphPlanner.remainingFooterSegments(
            from: displayModel,
            showsSessionInSummary: showsSessionInSummary,
            showsTodayInSummary: showsTodayInSummary
        )
        let showFallbackSession = !showsSessionInSummary
            && fallbackSessionSegment != nil
            && !remaining.contains(where: { $0.id == "session" })
        let showFallbackToday = !showsTodayInSummary
            && fallbackTodaySegment != nil
            && !remaining.contains(where: { $0.id == "today" })
        let mutedText = SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)
        let secondaryText = SemanticTokens.textSecondarySpec.color(isDark: isDarkBackdrop)
        let hoverTint = isHovered
            ? (isDarkBackdrop ? Color.white.opacity(0.05) : Color.black.opacity(0.035))
            : Color.clear

        ZStack {
            Capsule(style: .continuous)
                .fill(mutedText.opacity(isHovered ? 0.52 : 0.24))
                .frame(width: isHovered ? 34 : 28, height: 3)
                .scaleEffect(x: max(0.01, handleScale), y: 1, anchor: .center)

            HStack(spacing: 8) {
                if !remaining.isEmpty || showFallbackSession || showFallbackToday {
                    HStack(spacing: 8) {
                        ForEach(remaining) { segment in
                            footerSupplementView(segment, mutedText: mutedText, secondaryText: secondaryText)
                                .onHover { hovering in
                                    if segment.id == "session" {
                                        onSessionHoverChange?(hovering)
                                    } else if segment.id == "today" {
                                        onTodayHoverChange?(hovering)
                                    }
                                }
                        }
                        if showFallbackSession, let fallbackSessionSegment {
                            footerSupplementView(
                                fallbackSessionSegment,
                                mutedText: mutedText,
                                secondaryText: secondaryText
                            )
                            .onHover { hovering in
                                onSessionHoverChange?(hovering)
                            }
                        }
                        if showFallbackToday, let fallbackTodaySegment {
                            footerSupplementView(
                                fallbackTodaySegment,
                                mutedText: mutedText,
                                secondaryText: secondaryText
                            )
                            .onHover { hovering in
                                onTodayHoverChange?(hovering)
                            }
                        }
                    }
                }

                Spacer(minLength: 16)

                Text(L10n.tr("收起", en: "Collapse"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(mutedText)
                    .opacity(isHovered ? 0.85 : 0.0)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, style.horizontalPadding)
        .frame(height: footerHeight)
        .frame(maxWidth: .infinity)
        .background(hoverTint)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L10n.tr("收起状态抽屉", en: "Collapse status drawer"))
    }

    private func footerSupplementView(
        _ segment: ComposerStatusBarSegment,
        mutedText: Color,
        secondaryText: Color
    ) -> some View {
        HStack(spacing: 3) {
            if !segment.label.isEmpty {
                Text(segment.label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(mutedText)
                    .lineLimit(1)
            }
            Text(segment.value)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(secondaryText)
                .lineLimit(1)
        }
    }
}
