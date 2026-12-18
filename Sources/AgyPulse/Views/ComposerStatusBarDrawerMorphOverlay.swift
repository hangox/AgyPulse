import AgyPulseCore
import SwiftUI

/// 底缘状态条起点与抽屉上方终点共享元素锚点载荷
struct DrawerMorphAnchorPayload {
    var sources: [DrawerMorphSlot: Anchor<CGRect>] = [:]
    var targets: [DrawerMorphSlot: Anchor<CGRect>] = [:]
}

/// 收集共享元素几何边界的 PreferenceKey
struct DrawerMorphAnchorKey: PreferenceKey {
    static let defaultValue = DrawerMorphAnchorPayload()

    static func reduce(value: inout DrawerMorphAnchorPayload, nextValue: () -> DrawerMorphAnchorPayload) {
        let next = nextValue()
        value.sources.merge(next.sources) { _, new in new }
        value.targets.merge(next.targets) { _, new in new }
    }
}

extension View {
    @ViewBuilder
    func drawerMorphSourceAnchor(_ slot: DrawerMorphSlot?, enabled: Bool) -> some View {
        if enabled, let slot {
            anchorPreference(key: DrawerMorphAnchorKey.self, value: .bounds) {
                DrawerMorphAnchorPayload(sources: [slot: $0])
            }
        } else {
            self
        }
    }

    func drawerMorphTargetAnchor(_ slot: DrawerMorphSlot) -> some View {
        anchorPreference(key: DrawerMorphAnchorKey.self, value: .bounds) {
            DrawerMorphAnchorPayload(targets: [slot: $0])
        }
    }
}

/// 仅在抽屉存活期间挂载于舞台底部的隐形探针层（与折叠状态条 100% 同源排版，确保收起/打断全程起终点坐标不漂移）
struct ComposerStatusBarMorphSourceProbeView: View {
    let displayModel: ComposerStatusBarDisplayModel
    let isDarkBackdrop: Bool
    let motionStyle: ComposerStatusBarMotionStyle

    var body: some View {
        let style = displayModel.style
        let dotLeadingBleed = style.singleContentLeadingClipBleed
        let outerLeadingPadding = max(0, style.horizontalPadding - dotLeadingBleed)

        VStack(alignment: .leading, spacing: style.rowSpacing) {
            ForEach(Array(displayModel.rows.enumerated()), id: \.element.id) { rowIndex, row in
                ComposerStatusBarRowContentView(
                    row: row,
                    showDot: rowIndex == 0 && style.showActivityDot,
                    activityState: displayModel.activityState,
                    motionStyle: motionStyle,
                    style: style,
                    isDarkBackdrop: isDarkBackdrop,
                    emitMorphSourceAnchors: rowIndex == 0,
                    useLightweightDotPlaceholder: true
                )
            }
        }
        .padding(.leading, dotLeadingBleed)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .padding(.leading, outerLeadingPadding)
        .padding(.trailing, style.horizontalPadding)
        .padding(.vertical, displayModel.rows.count > 1 ? style.verticalPadding : 0)
        .frame(height: displayModel.computedBarHeight)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 120Hz 共享元素飞行覆盖层：在 0 < progress < 1 期间驱使 5 个主角从底缘飞往抽屉上方对应坑位（或反向吸回）
struct ComposerStatusBarDrawerMorphOverlay: View {
    let anchors: DrawerMorphAnchorPayload
    let progress: CGFloat
    let activeSlots: Set<DrawerMorphSlot>
    let displayModel: ComposerStatusBarDisplayModel
    let drawerModel: ComposerStatusBarDrawerModel
    let isDarkBackdrop: Bool

    var body: some View {
        let firstSegments = (displayModel.rows.first?.leading ?? []) + (displayModel.rows.first?.trailing ?? [])

        GeometryReader { proxy in
            ZStack {
                ForEach(DrawerMorphSlot.allCases, id: \.rawValue) { slot in
                    if activeSlots.contains(slot),
                       let srcAnchor = anchors.sources[slot],
                       let dstAnchor = anchors.targets[slot] {
                        let srcRect = proxy[srcAnchor]
                        let dstRect = proxy[dstAnchor]
                        morphItemView(
                            slot: slot,
                            sourceRect: srcRect,
                            targetRect: dstRect,
                            firstSegments: firstSegments
                        )
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func morphItemView(
        slot: DrawerMorphSlot,
        sourceRect: CGRect,
        targetRect: CGRect,
        firstSegments: [ComposerStatusBarSegment]
    ) -> some View {
        switch slot {
        case .activityDot:
            activityDotFlightView(sourceRect: sourceRect, targetRect: targetRect)
        case .context, .quota5h, .quotaWeekly, .speed, .session, .today:
            if let descriptor = resolveTextDescriptor(slot: slot, firstSegments: firstSegments) {
                textFlightView(slot: slot, sourceRect: sourceRect, targetRect: targetRect, descriptor: descriptor)
            }
        }
    }

    private func activityDotFlightView(sourceRect: CGRect, targetRect: CGRect) -> some View {
        let baseDotSize = ComposerStatusBarStyleSpec.activityDotBaseDiameter * displayModel.style.uiScale
        let targetDotSize = ComposerStatusBarStyleSpec.activityDotBaseDiameter * 1.05
        let request = DrawerMorphFlightRequest(
            slot: .activityDot,
            sourceRect: sourceRect,
            targetRect: targetRect,
            sourceFontSize: baseDotSize,
            targetFontSize: targetDotSize,
            textsEqual: true
        )
        let sample = ComposerStatusBarDrawerMorphPlanner.flightSample(
            request: request,
            globalProgress: progress
        )
        let dotColor = ComposerStatusBarOpticalPalette.color(
            for: displayModel.activityState,
            isDark: isDarkBackdrop
        )

        return ZStack {
            if displayModel.activityState != .idle {
                Circle()
                    .fill(dotColor.opacity(isDarkBackdrop ? 0.30 : 0.22))
                    .frame(width: targetDotSize * 1.85, height: targetDotSize * 1.85)
                    .blur(radius: 2)
            }
            Circle()
                .fill(dotColor)
                .frame(width: targetDotSize, height: targetDotSize)
        }
        .scaleEffect(sample.targetScale)
        .position(sample.center)
    }

    private func textFlightView(
        slot: DrawerMorphSlot,
        sourceRect: CGRect,
        targetRect: CGRect,
        descriptor: TextMorphDescriptor
    ) -> some View {
        let request = DrawerMorphFlightRequest(
            slot: slot,
            sourceRect: sourceRect,
            targetRect: targetRect,
            sourceFontSize: displayModel.style.fontSize,
            targetFontSize: descriptor.targetFontSize,
            textsEqual: descriptor.sourceText == descriptor.targetText
        )
        let sample = ComposerStatusBarDrawerMorphPlanner.flightSample(
            request: request,
            globalProgress: progress
        )

        return ZStack {
            if sample.sourceOpacity > 0.01 {
                Text(descriptor.sourceText)
                    .font(.system(size: displayModel.style.fontSize, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(descriptor.sourceColor)
                    .lineLimit(1)
                    .fixedSize()
                    .scaleEffect(sample.sourceScale)
                    .opacity(sample.sourceOpacity)
            }
            if sample.targetOpacity > 0.01 {
                Text(descriptor.targetText)
                    .font(.system(size: descriptor.targetFontSize, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(descriptor.targetColor)
                    .lineLimit(1)
                    .fixedSize()
                    .scaleEffect(sample.targetScale)
                    .opacity(sample.targetOpacity)
            }
        }
        .position(sample.center)
    }
}

private struct TextMorphDescriptor {
    let sourceText: String
    let targetText: String
    let sourceColor: Color
    let targetColor: Color
    let targetFontSize: CGFloat
}

private extension ComposerStatusBarDrawerMorphOverlay {
    func resolveTextDescriptor(
        slot: DrawerMorphSlot,
        firstSegments: [ComposerStatusBarSegment]
    ) -> TextMorphDescriptor? {
        guard let segment = firstSegments.first(where: { DrawerMorphSlot.slot(forSegmentID: $0.id) == slot }) else {
            return nil
        }
        let sourceColor = ComposerStatusBarSharedStyle.resolvedHexColor(
            segment.valueColorHex,
            isDarkBackdrop: isDarkBackdrop
        ) ?? ComposerStatusBarSharedStyle.toneColor(for: segment.tone, isDarkBackdrop: isDarkBackdrop)

        let mutedText = SemanticTokens.textMutedSpec.color(isDark: isDarkBackdrop)
        switch slot {
        case .context:
            return contextDescriptor(sourceText: segment.value, sourceColor: sourceColor)
        case .quota5h:
            return quotaDescriptor(
                drawerModel.quota5h,
                sourceText: segment.value,
                sourceColor: sourceColor,
                mutedText: mutedText
            )
        case .quotaWeekly:
            return quotaDescriptor(
                drawerModel.quotaWeekly,
                sourceText: segment.value,
                sourceColor: sourceColor,
                mutedText: mutedText
            )
        case .speed:
            return speedDescriptor(sourceText: segment.value, sourceColor: sourceColor, mutedText: mutedText)
        case .session:
            return sessionDescriptor(sourceText: segment.value, sourceColor: sourceColor, mutedText: mutedText)
        case .today:
            return todayDescriptor(sourceText: segment.value, sourceColor: sourceColor, mutedText: mutedText)
        case .activityDot:
            return nil
        }
    }

    func contextDescriptor(sourceText: String, sourceColor: Color) -> TextMorphDescriptor {
        let ctx = drawerModel.context
        let targetText = (ctx.isLoading && !ctx.hasSteps) ? "…" : "\(ctx.usagePercent)%"
        let targetColor = ComposerStatusBarSharedStyle.severityColor(
            ctx.severity,
            hasSteps: ctx.hasSteps,
            isDarkBackdrop: isDarkBackdrop
        )
        return TextMorphDescriptor(
            sourceText: sourceText,
            targetText: targetText,
            sourceColor: sourceColor,
            targetColor: targetColor,
            targetFontSize: 27
        )
    }

    func quotaDescriptor(
        _ column: ComposerStatusBarDrawerQuotaColumn,
        sourceText: String,
        sourceColor: Color,
        mutedText: Color
    ) -> TextMorphDescriptor {
        let targetColor = column.hasData
            ? ComposerStatusBarSharedStyle.toneColor(for: column.tone, isDarkBackdrop: isDarkBackdrop)
            : mutedText
        return TextMorphDescriptor(
            sourceText: sourceText,
            targetText: column.percentText,
            sourceColor: sourceColor,
            targetColor: targetColor,
            targetFontSize: 20
        )
    }

    func speedDescriptor(
        sourceText: String,
        sourceColor: Color,
        mutedText: Color
    ) -> TextMorphDescriptor {
        let spd = drawerModel.speed
        let accent = SemanticTokens.accentSpec.color(isDark: isDarkBackdrop)
        return TextMorphDescriptor(
            sourceText: sourceText,
            targetText: spd.primaryTpsText,
            sourceColor: sourceColor,
            targetColor: spd.hasSteps ? accent : mutedText,
            targetFontSize: 20
        )
    }

    func sessionDescriptor(
        sourceText: String,
        sourceColor: Color,
        mutedText: Color
    ) -> TextMorphDescriptor {
        let session = drawerModel.session
        let primaryText = SemanticTokens.textPrimarySpec.color(isDark: isDarkBackdrop)
        return TextMorphDescriptor(
            sourceText: sourceText,
            targetText: session.totalTokensText,
            sourceColor: sourceColor,
            targetColor: session.hasData ? primaryText : mutedText,
            targetFontSize: 20
        )
    }

    func todayDescriptor(
        sourceText: String,
        sourceColor: Color,
        mutedText: Color
    ) -> TextMorphDescriptor {
        let today = drawerModel.today
        let primaryText = SemanticTokens.textPrimarySpec.color(isDark: isDarkBackdrop)
        return TextMorphDescriptor(
            sourceText: sourceText,
            targetText: today.totalTokensText,
            sourceColor: sourceColor,
            targetColor: today.hasData ? primaryText : mutedText,
            targetFontSize: 20
        )
    }
}
