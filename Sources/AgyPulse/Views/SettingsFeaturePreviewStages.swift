import AgyPulseCore
import SwiftUI

/// 设置页「静态会话回顾（Recap）」分组内嵌实时预览舞台（复用生产组件）
struct SettingsRecapPreviewStageView: View {
    let preferences: DropletDisplayPreferences

    @Environment(\.colorScheme) private var systemColorScheme
    @State private var useDarkCanvasOverride: Bool?

    var body: some View {
        let isDarkCanvas = useDarkCanvasOverride ?? (systemColorScheme == .dark)
        let resolvedDark = resolveBackdropIsDark(preferences: preferences, forDarkCanvas: isDarkCanvas)
        let recapHint = makeSampleRecapHint()
        let layoutSpec = DropletTaskHintLayoutSpec(
            cardWidth: 320,
            compactHeader: false,
            stackedHeader: false,
            narrativeLineLimit: 3,
            mayOverlapContent: false,
            availableGutterWidth: nil
        )
        let display = MiniDotRingDisplay(
            contextRatio: 0.24,
            contextCapTokens: 500_000,
            severity: .normal,
            primaryText: "137",
            unitText: preferences.showSpeedUnit ? "t/s" : nil,
            activityState: .idle,
            isAnimatedPulse: false
        )

        SettingsFeatureStageShell(
            title: L10n.tr("效果预览", en: "Live Preview"),
            isDarkCanvas: isDarkCanvas,
            stageHeight: 196,
            onToggleTheme: { useDarkCanvasOverride = !isDarkCanvas },
            leadingToolbar: { EmptyView() },
            content: {
                VStack(alignment: .trailing, spacing: 6) {
                    DropletTaskHintPillView(
                        hint: recapHint,
                        isDarkBackdrop: resolvedDark,
                        layoutSpec: layoutSpec
                    )
                    .allowsHitTesting(false)

                    SettingsFeatureAnchor(preferences: preferences, display: display, dark: resolvedDark)
                }
            }
        )
        .environment(\.liquidGlassIntensity, preferences.glassIntensity)
    }

    private func makeSampleRecapHint() -> DropletTaskHint {
        let payload = DropletRecapPayload(
            title: L10n.tr("当前项目功能介绍", en: "Project Feature Overview"),
            rightMeta: L10n.tr("AgyPulse · 昨天", en: "AgyPulse · Yesterday"),
            isLoading: false,
            narrativeText: L10n.tr(
                "已完成水滴悬浮球与大面板双主题适配；下一步建议确认视觉细节或进行打包验收。",
                en: "Completed dual-theme adaptation for droplet and panel; ready for visual polish or QA."
            ),
            footerPrefix: L10n.tr("双相 · 3 步", en: "Dual · 3 steps"),
            contextText: L10n.tr("上下文 38.3k (8%)", en: "Context 38.3k (8%)"),
            contextSeverity: .normal
        )
        return DropletTaskHint(
            symbolName: "sparkles",
            stepLabel: nil,
            actionKind: .reply,
            badge: L10n.tr("回顾", en: "Recap"),
            text: payload.title,
            metaLine: nil,
            semanticKey: "settings:preview:recap",
            recapPayload: payload
        )
    }
}

/// 设置页「后台安检消耗提醒」分组内嵌实时预览舞台（支持琥珀预警 / 珊瑚高危与浅深底切换）
struct SettingsAuditAlertPreviewStageView: View {
    let preferences: DropletDisplayPreferences

    @Environment(\.colorScheme) private var systemColorScheme
    @State private var useDarkCanvasOverride: Bool?
    @State private var previewLevel: BackgroundAuditAlertLevel = .warning

    var body: some View {
        let isDarkCanvas = useDarkCanvasOverride ?? (systemColorScheme == .dark)
        let resolvedDark = resolveBackdropIsDark(preferences: preferences, forDarkCanvas: isDarkCanvas)
        let isCritical = previewLevel == .critical
        let summary = OverlayViewModel.makePreviewSummary(level: previewLevel)
        let display = MiniDotRingDisplay(
            contextRatio: isCritical ? 0.88 : 0.76,
            contextCapTokens: 500_000,
            severity: isCritical ? .critical : .elevated,
            primaryText: isCritical ? "58%" : "34%",
            unitText: nil,
            activityState: .idle,
            isAnimatedPulse: false
        )

        SettingsFeatureStageShell(
            title: L10n.tr("效果预览", en: "Live Preview"),
            isDarkCanvas: isDarkCanvas,
            stageHeight: 248,
            onToggleTheme: { useDarkCanvasOverride = !isDarkCanvas },
            leadingToolbar: {
                levelToolbar(isCritical: isCritical, isDarkCanvas: isDarkCanvas)
            },
            content: {
                VStack(alignment: .trailing, spacing: 8) {
                    DropletAuditAlertCardView(
                        summary: summary,
                        isDarkBackdrop: resolvedDark,
                        onViewDetails: {},
                        onMuteSession: {}
                    )
                    .allowsHitTesting(false)

                    SettingsFeatureAnchor(preferences: preferences, display: display, dark: resolvedDark)
                }
            }
        )
        .environment(\.liquidGlassIntensity, preferences.glassIntensity)
    }

    private func levelToolbar(isCritical: Bool, isDarkCanvas: Bool) -> some View {
        HStack(spacing: 4) {
            stageModePill(
                title: L10n.tr("琥珀预警", en: "Amber Alert"),
                isSelected: !isCritical,
                isDarkCanvas: isDarkCanvas
            ) {
                previewLevel = .warning
            }
            stageModePill(
                title: L10n.tr("珊瑚高危", en: "Critical Alert"),
                isSelected: isCritical,
                isDarkCanvas: isDarkCanvas
            ) {
                previewLevel = .critical
            }
        }
    }

    private func stageModePill(
        title: String,
        isSelected: Bool,
        isDarkCanvas: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let fg: Color = isSelected
            ? (isDarkCanvas ? Color.white : Color.black)
            : (isDarkCanvas ? Color.white.opacity(0.62) : Color.black.opacity(0.50))
        let bg: Color = isSelected
            ? (isDarkCanvas ? Color.white.opacity(0.18) : Color.black.opacity(0.10))
            : (isDarkCanvas ? Color.white.opacity(0.06) : Color.black.opacity(0.04))

        return Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(fg)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(Capsule(style: .continuous).fill(bg))
        }
        .buttonStyle(.plain)
    }
}

/// 设置页「SSD 异常写入守护」分组内嵌实时预览舞台（支持琥珀预警 / 珊瑚高危与浅深底切换）
struct SettingsDiskWriteAlertPreviewStageView: View {
    let preferences: DropletDisplayPreferences

    @Environment(\.colorScheme) private var systemColorScheme
    @State private var useDarkCanvasOverride: Bool?
    @State private var previewLevel: DiskWriteAlertLevel = .critical

    var body: some View {
        let isDarkCanvas = useDarkCanvasOverride ?? (systemColorScheme == .dark)
        let resolvedDark = resolveBackdropIsDark(preferences: preferences, forDarkCanvas: isDarkCanvas)
        let isCritical = previewLevel == .critical
        let summary = OverlayViewModel.makeDiskWritePreviewSummary(level: previewLevel)
        let display = MiniDotRingDisplay(
            contextRatio: isCritical ? 0.88 : 0.74,
            contextCapTokens: 500_000,
            severity: isCritical ? .critical : .elevated,
            primaryText: isCritical ? "186M" : "29M",
            unitText: "B/s",
            activityState: .streaming,
            isAnimatedPulse: false
        )

        SettingsFeatureStageShell(
            title: L10n.tr("效果预览", en: "Live Preview"),
            isDarkCanvas: isDarkCanvas,
            stageHeight: 248,
            onToggleTheme: { useDarkCanvasOverride = !isDarkCanvas },
            leadingToolbar: {
                levelToolbar(isCritical: isCritical, isDarkCanvas: isDarkCanvas)
            },
            content: {
                VStack(alignment: .trailing, spacing: 8) {
                    DropletDiskWriteAlertCardView(
                        summary: summary,
                        isDarkBackdrop: resolvedDark,
                        onViewDetails: {},
                        onSnooze: {}
                    )
                    .allowsHitTesting(false)

                    SettingsFeatureAnchor(preferences: preferences, display: display, dark: resolvedDark)
                }
            }
        )
        .environment(\.liquidGlassIntensity, preferences.glassIntensity)
    }

    private func levelToolbar(isCritical: Bool, isDarkCanvas: Bool) -> some View {
        HStack(spacing: 4) {
            stageAlertPill(
                title: L10n.tr("琥珀预警", en: "Amber Alert"),
                isSelected: !isCritical,
                isDarkCanvas: isDarkCanvas
            ) {
                previewLevel = .warning
            }
            stageAlertPill(
                title: L10n.tr("珊瑚高危", en: "Critical Alert"),
                isSelected: isCritical,
                isDarkCanvas: isDarkCanvas
            ) {
                previewLevel = .critical
            }
        }
    }
}

@MainActor
private func stageAlertPill(
    title: String,
    isSelected: Bool,
    isDarkCanvas: Bool,
    action: @escaping () -> Void
) -> some View {
    let fg: Color = isSelected
        ? (isDarkCanvas ? Color.white : Color.black)
        : (isDarkCanvas ? Color.white.opacity(0.62) : Color.black.opacity(0.50))
    let bg: Color = isSelected
        ? (isDarkCanvas ? Color.white.opacity(0.18) : Color.black.opacity(0.10))
        : (isDarkCanvas ? Color.white.opacity(0.06) : Color.black.opacity(0.04))

    return Button(action: action) {
        Text(title)
            .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
            .foregroundStyle(fg)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Capsule(style: .continuous).fill(bg))
    }
    .buttonStyle(.plain)
}

/// 共用设置页内嵌预览舞台外壳（提供纯色宿主画布、极淡代码纹理与深浅背景切换）
private struct SettingsFeatureStageShell<LeadingToolbar: View, Content: View>: View {
    let title: String
    let isDarkCanvas: Bool
    let stageHeight: CGFloat
    let onToggleTheme: () -> Void
    @ViewBuilder let leadingToolbar: () -> LeadingToolbar
    @ViewBuilder let content: () -> Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let canvasColor = isDarkCanvas
            ? Color(red: 0.078, green: 0.086, blue: 0.106)
            : Color(red: 0.965, green: 0.973, blue: 0.988)
        let strokeColor = isDarkCanvas
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.12)
            : Color.black.opacity(0.08)

        ZStack {
            codeBackdropTexture(isDarkCanvas: isDarkCanvas)

            VStack {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(isDarkCanvas ? Color.white.opacity(0.56) : Color.black.opacity(0.45))

                    leadingToolbar()
                    Spacer()

                    Button(action: onToggleTheme) {
                        Text(isDarkCanvas ? L10n.tr("深底宿主", en: "Dark Host") : L10n.tr("浅底宿主", en: "Light Host"))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(isDarkCanvas ? Color.white.opacity(0.76) : Color.black.opacity(0.62))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(isDarkCanvas ? Color.white.opacity(0.10) : Color.black.opacity(0.06))
                            )
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(9)

            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, 14)
                .padding(.bottom, 10)
        }
        .frame(height: stageHeight)
        .background(canvasColor)
        .clipShape(shape)
        .overlay(shape.strokeBorder(strokeColor, lineWidth: 0.75))
        .padding(.vertical, 2)
    }

    private func codeBackdropTexture(isDarkCanvas: Bool) -> some View {
        let codeColor = isDarkCanvas ? Color.white.opacity(0.15) : Color.black.opacity(0.12)
        return VStack(alignment: .leading, spacing: 3.5) {
            Text("func syncTelemetrySnapshot() async {")
            Text("  let stats = await reader.loadRecent()")
            Text("  if summary.shouldShowDropletPopup {")
            Text("    overlay.presentWarningCard()")
            Text("  }")
            Text("}")
        }
        .font(.system(size: 9, weight: .regular, design: .monospaced))
        .foregroundStyle(codeColor)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.top, 34)
        .padding(.horizontal, 12)
        .allowsHitTesting(false)
    }
}

private func resolveBackdropIsDark(
    preferences: DropletDisplayPreferences,
    forDarkCanvas: Bool
) -> Bool {
    switch preferences.contrastMode {
    case .auto:
        return forDarkCanvas
    case .darkBackdrop:
        return true
    case .lightBackdrop:
        return false
    }
}

private struct SettingsFeatureAnchor: View {
    let preferences: DropletDisplayPreferences
    let display: MiniDotRingDisplay
    let dark: Bool

    var body: some View {
        Group {
            if preferences.unifiedStatusBarEnabled {
                ComposerStatusBarContentView(
                    displayModel: ComposerStatusBarEvaluator.evaluate(
                        snapshot: ComposerStatusBarPreviewFixtures.makeSampleSnapshot(), preferences: preferences, availableWidth: 320
                    ),
                    isDarkBackdrop: dark, totalBarWidth: 320
                )
            } else {
                MiniDotView(
                    display: display, isDarkBackdrop: dark,
                    hairlineWidth: CGFloat(preferences.outerHairlineWidth), ringGlowStyle: preferences.ringGlowStyle
                )
            }
        }
        .allowsHitTesting(false)
    }
}
