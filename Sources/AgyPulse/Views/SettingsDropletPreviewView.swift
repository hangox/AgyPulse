import AgyPulseCore
import SwiftUI

/// 设置页内嵌的水滴悬浮球与头顶任务微条双底实时预览舞台（直接复用生产组件）
struct SettingsDropletPreviewView: View {
    let preferences: DropletDisplayPreferences
    var previewSwitchToken: Int = 0

    @State private var isShowingSwitchHint = false
    @State private var previewSwitchHintTask: Task<Void, Never>?

    var body: some View {
        let isOddSwitch = previewSwitchToken % 2 == 1
        let lightHint = isShowingSwitchHint
            ? makeSwitchPreviewHint(text: L10n.tr("AgyPulse 架构重构", en: "AgyPulse Refactor"), suffix: "light")
            : DropletTaskHint(symbolName: "terminal", text: "swift test", semanticKey: "preview:cmd")
        let darkHint = isShowingSwitchHint
            ? makeSwitchPreviewHint(text: L10n.tr("Liquid Glass 光学层", en: "Liquid Glass Layer"), suffix: "dark")
            : DropletTaskHint(symbolName: "doc.text", text: "MiniDotView.swift", semanticKey: "preview:read")

        HStack(spacing: 10) {
            previewStage(
                label: L10n.tr("浅底编辑器", en: "Light Editor"),
                isDarkCanvas: false,
                hint: lightHint,
                display: MiniDotRingDisplay(
                    contextRatio: 0.42,
                    contextCapTokens: 500_000,
                    severity: .normal,
                    primaryText: isOddSwitch ? "198" : "244",
                    unitText: preferences.showSpeedUnit ? "t/s" : nil,
                    activityState: .tool,
                    isAnimatedPulse: false
                )
            )

            previewStage(
                label: L10n.tr("深底编辑器", en: "Dark Editor"),
                isDarkCanvas: true,
                hint: darkHint,
                display: MiniDotRingDisplay(
                    contextRatio: 0.78,
                    contextCapTokens: 500_000,
                    severity: .elevated,
                    primaryText: isOddSwitch ? "208" : "152",
                    unitText: preferences.showSpeedUnit ? "t/s" : nil,
                    activityState: .tool,
                    isAnimatedPulse: false
                )
            )
        }
        .environment(\.liquidGlassIntensity, preferences.glassIntensity)
        .padding(.vertical, 4)
        .onChange(of: previewSwitchToken) { _, nextToken in
            triggerSwitchHintPreview(nextToken: nextToken)
        }
    }
}

/// 外环光晕样式 3 卡横向可视化选择器（预览即选择）
struct SettingsRingGlowPickerGrid: View {
    let selectedStyle: RingGlowStyle
    let hairlineWidth: Double
    let onSelect: (RingGlowStyle) -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 10) {
            ForEach(RingGlowStyle.allCases, id: \.self) { style in
                glowCard(for: style)
            }
        }
        .padding(.vertical, 4)
    }

    private func glowCard(for style: RingGlowStyle) -> some View {
        let isSelected = selectedStyle == style
        let isDarkUI = colorScheme == .dark
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let strokeColor = isSelected ? Color.accentColor : Color.primary.opacity(0.08)
        let fillColor = isSelected ? Color.accentColor.opacity(0.11) : Color.primary.opacity(0.03)
        let previewDisplay = MiniDotRingDisplay(
            contextRatio: 0.62,
            contextCapTokens: 500_000,
            severity: .normal,
            primaryText: "244",
            unitText: nil,
            activityState: .tool,
            isAnimatedPulse: false
        )

        return Button {
            onSelect(style)
        } label: {
            VStack(spacing: 7) {
                MiniDotView(
                    display: previewDisplay,
                    isDarkBackdrop: isDarkUI,
                    hairlineWidth: CGFloat(style == .none ? hairlineWidth : 1.0),
                    ringGlowStyle: style
                )
                .allowsHitTesting(false)

                Text(style.displayTitle)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.accentColor : .primary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(shape.fill(fillColor))
            .overlay(shape.strokeBorder(strokeColor, lineWidth: isSelected ? 1.5 : 0.75))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
    }
}

private extension SettingsDropletPreviewView {
    func resolvedBackdropIsDark(forDarkCanvas: Bool) -> Bool {
        switch preferences.contrastMode {
        case .auto:
            return forDarkCanvas
        case .darkBackdrop:
            return true
        case .lightBackdrop:
            return false
        }
    }

    @ViewBuilder
    func previewStage(
        label: String,
        isDarkCanvas: Bool,
        hint: DropletTaskHint,
        display: MiniDotRingDisplay
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let resolvedDark = resolvedBackdropIsDark(forDarkCanvas: isDarkCanvas)
        let canvasColor = isDarkCanvas
            ? Color(red: 0.078, green: 0.086, blue: 0.106)
            : Color(red: 0.965, green: 0.973, blue: 0.988)
        let strokeColor = isDarkCanvas
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.12)
            : Color.black.opacity(0.08)

        ZStack {
            codeBackdropTexture(isDarkCanvas: isDarkCanvas)

            VStack {
                HStack {
                    stageBadge(label: label, isDarkCanvas: isDarkCanvas)
                    Spacer()
                    if !preferences.showDroplet {
                        stageBadge(label: L10n.tr("已关闭", en: "Off"), isDarkCanvas: isDarkCanvas)
                    }
                }
                Spacer()
            }
            .padding(8)

            VStack(alignment: .trailing, spacing: 6) {
                if preferences.showTaskHintPill {
                    DropletTaskHintPillView(hint: hint, isDarkBackdrop: resolvedDark)
                }
                MiniDotView(
                    display: display,
                    isDarkBackdrop: resolvedDark,
                    hairlineWidth: CGFloat(preferences.outerHairlineWidth),
                    ringGlowStyle: preferences.ringGlowStyle,
                    switchAnimationStyle: preferences.sessionSwitchAnimationStyle,
                    sessionSwitchToken: previewSwitchToken
                )
            }
            .opacity(preferences.showDroplet ? 1.0 : 0.32)
            .saturation(preferences.showDroplet ? 1.0 : 0.45)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .padding(.trailing, 12)
            .padding(.bottom, 10)
        }
        .frame(height: 108)
        .background(canvasColor)
        .clipShape(shape)
        .overlay(shape.strokeBorder(strokeColor, lineWidth: 0.75))
    }

    func makeSwitchPreviewHint(text: String, suffix: String) -> DropletTaskHint {
        DropletTaskHint(
            symbolName: "arrow.triangle.2.circlepath",
            stepLabel: nil,
            actionKind: .reply,
            badge: L10n.tr("切换", en: "Switch"),
            text: text,
            countBadge: nil,
            trailingMetric: nil,
            isStreamingSpeed: false,
            isRunningTool: false,
            isCompacting: false,
            isSessionSwitch: true,
            metaLine: nil,
            semanticKey: "preview:switch:\(suffix):\(previewSwitchToken)"
        )
    }

    func triggerSwitchHintPreview(nextToken: Int) {
        previewSwitchHintTask?.cancel()
        previewSwitchHintTask = nil
        guard nextToken > 0 else {
            isShowingSwitchHint = false
            return
        }
        withAnimation(.spring(response: 0.36, dampingFraction: 0.88)) {
            isShowingSwitchHint = true
        }
        previewSwitchHintTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.22)) {
                isShowingSwitchHint = false
            }
        }
    }

    func stageBadge(label: String, isDarkCanvas: Bool) -> some View {
        Text(label)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(isDarkCanvas ? Color.white.opacity(0.72) : Color.black.opacity(0.58))
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(
                Capsule(style: .continuous)
                    .fill(isDarkCanvas ? Color.white.opacity(0.09) : Color.black.opacity(0.06))
            )
    }

    func codeBackdropTexture(isDarkCanvas: Bool) -> some View {
        let codeColor = isDarkCanvas ? Color.white.opacity(0.20) : Color.black.opacity(0.16)
        return VStack(alignment: .leading, spacing: 3.5) {
            Text("struct MiniDotView: View {")
            Text("  let display: MiniDotRingDisplay")
            Text("  var resolvedArcColor: Color {")
            Text("    DropletVisualTokens.arcColor(...)")
            Text("  }")
            Text("}")
        }
        .font(.system(size: 8.5, weight: .regular, design: .monospaced))
        .foregroundStyle(codeColor)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.top, 26)
        .padding(.horizontal, 10)
        .allowsHitTesting(false)
    }
}
