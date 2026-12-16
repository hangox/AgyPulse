import AgyPulseCore
import SwiftUI

/// 第 3 步：高频形态、停靠位置与液态玻璃质感选配（顶部域 A 双底预览 + 下方原生表单控件）
struct OnboardingCustomizeStepView: View {
    let viewModel: OverlayViewModel
    @State private var previewDarkHost: Bool
    @State private var permissionManager = AccessibilityPermissionManager.shared

    init(viewModel: OverlayViewModel) {
        self.viewModel = viewModel
        self._previewDarkHost = State(initialValue: viewModel.resolvedDarkBackdrop)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerBlock
            hostPreviewStage
            styleGroupedSection
            togglesGroupedSection
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 28)
        .padding(.top, 4)
        .padding(.bottom, 10)
    }
}

private extension OnboardingCustomizeStepView {
    var headerBlock: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.tr("定制伴随形态与质感", en: "Customize Companion & Glass"))
                    .font(.system(size: 17.5, weight: .bold))
                    .foregroundStyle(.primary)

                Text(
                    L10n.tr(
                        "挑选第一眼外观与常用组件，细节随时可在设置中微调。",
                        en: "Pick your initial look and modules. Fine-tune anytime in Settings."
                    )
                )
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            hostToggleButton
        }
    }

    var hostToggleButton: some View {
        Button {
            previewDarkHost.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: previewDarkHost ? "moon.fill" : "sun.max.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                Text(
                    previewDarkHost
                        ? L10n.tr("深底宿主", en: "Dark Host")
                        : L10n.tr("浅底宿主", en: "Light Host")
                )
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule(style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(Capsule(style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75))
        }
        .buttonStyle(.plain)
    }

    var hostPreviewStage: some View {
        let isDark = previewDarkHost
        let corner = viewModel.anchorPosition.corner
        let dropletOnRight = corner == .topRight || corner == .bottomRight
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let canvasColor = isDark
            ? Color(red: 0.078, green: 0.086, blue: 0.106)
            : Color(red: 0.955, green: 0.962, blue: 0.976)
        let border = isDark
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.12)
            : Color.black.opacity(0.08)

        return ZStack {
            codeBackdropTexture(isDark: isDark)
            miniGlassHudCard(isDark: isDark, dropletOnRight: dropletOnRight)
            composerBarPreview(isDark: isDark, dropletOnRight: dropletOnRight)
            dropletOverlayCluster(isDark: isDark, corner: corner, dropletOnRight: dropletOnRight)
        }
        .frame(height: 106)
        .frame(maxWidth: .infinity)
        .background(canvasColor)
        .clipShape(shape)
        .overlay(shape.strokeBorder(border, lineWidth: 0.75))
        .environment(\.liquidGlassIntensity, viewModel.dropletPreferences.glassIntensity)
        .environment(\.colorScheme, isDark ? .dark : .light)
    }

    func codeBackdropTexture(isDark: Bool) -> some View {
        let textColor = isDark ? Color.white.opacity(0.22) : Color.black.opacity(0.18)
        return VStack(alignment: .leading, spacing: 2.5) {
            Text("struct PopoverHUDView: View {")
            Text("  let intensity = \"\(viewModel.dropletPreferences.glassIntensity.shortTitle)\"")
            Text("  var body: some View { LiquidGlass() }")
            Text("}")
        }
        .font(.system(size: 8.5, weight: .regular, design: .monospaced))
        .foregroundStyle(textColor)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.leading, 12)
        .padding(.top, 10)
        .allowsHitTesting(false)
    }

    func miniGlassHudCard(isDark: Bool, dropletOnRight: Bool) -> some View {
        let spec = SettingsGlassCardSpec.resolve(for: viewModel.dropletPreferences.glassIntensity)
        let cardShape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let accent = SemanticTokens.accentSpec.color(isDark: isDark)
        let success = SemanticTokens.successSpec.color(isDark: isDark)
        let secondary = SemanticTokens.textSecondarySpec.color(isDark: isDark)
        let alignment: Alignment = dropletOnRight ? .topLeading : .topTrailing

        return VStack(alignment: .leading, spacing: 3) {
            Text("\(AgyPulseCoreInfo.localizedDisplayName) · \(viewModel.dropletPreferences.glassIntensity.shortTitle)")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(secondary)
                .lineLimit(1)
            Text("244 tok/s · 42%")
                .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(accent)
            Capsule(style: .continuous)
                .fill(success)
                .frame(height: 3)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(width: 156)
        .background(cardShape.fill(spec.surfaceColor(isDark: isDark)))
        .overlay(cardShape.strokeBorder(spec.borderColor(isDark: isDark), lineWidth: 0.75))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    func composerBarPreview(isDark: Bool, dropletOnRight: Bool) -> some View {
        if viewModel.dropletPreferences.showComposerStatusBar {
            let fill = isDark
                ? SemanticTokens.bgCardSpec.dark.color.opacity(0.84)
                : Color.white.opacity(0.90)
            let border = SemanticTokens.accentSpec.color(isDark: isDark).opacity(0.38)
            let textColor = SemanticTokens.textPrimarySpec.color(isDark: isDark)
            let alignment: Alignment = dropletOnRight ? .bottomLeading : .bottomTrailing

            HStack(spacing: 4) {
                Text("Gemini · 42% · 244 t/s")
                    .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(textColor)
            }
            .padding(.horizontal, 7)
            .frame(height: 17)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(border, lineWidth: 0.7))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
            .allowsHitTesting(false)
        }
    }

    func dropletOverlayCluster(isDark: Bool, corner: AnchorCorner, dropletOnRight: Bool) -> some View {
        let alignment = stageAlignment(for: corner)

        return HStack(spacing: 6) {
            if dropletOnRight {
                previewTaskHintPill(isDark: isDark)
                previewDroplet(isDark: isDark)
            } else {
                previewDroplet(isDark: isDark)
                previewTaskHintPill(isDark: isDark)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    func previewTaskHintPill(isDark: Bool) -> some View {
        if viewModel.dropletPreferences.showTaskHintPill {
            let hint = DropletTaskHint(
                symbolName: "terminal",
                text: "swift test",
                semanticKey: "onboarding:preview"
            )
            DropletTaskHintPillView(hint: hint, isDarkBackdrop: isDark)
                .fixedSize(horizontal: true, vertical: true)
        }
    }

    func previewDroplet(isDark: Bool) -> some View {
        let display = MiniDotRingDisplay(
            contextRatio: 0.42,
            contextCapTokens: 500_000,
            severity: .normal,
            primaryText: "244",
            unitText: viewModel.dropletPreferences.showSpeedUnit ? "t/s" : nil,
            activityState: .tool,
            isAnimatedPulse: false
        )
        return MiniDotView(
            display: display,
            isDarkBackdrop: isDark,
            hairlineWidth: CGFloat(viewModel.dropletPreferences.outerHairlineWidth),
            ringGlowStyle: viewModel.dropletPreferences.ringGlowStyle
        )
    }

    var styleGroupedSection: some View {
        OnboardingGroupedSection {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.tr("液态玻璃质感", en: "Liquid Glass Style"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)

                SettingsGlassIntensityCardGrid(
                    selectedIntensity: viewModel.dropletPreferences.glassIntensity,
                    isDarkHost: previewDarkHost
                ) { intensity in
                    viewModel.setGlassIntensity(intensity)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 9)
            .padding(.bottom, 5)

            HStack {
                Text(L10n.tr("默认停靠角落", en: "Default Corner"))
                    .font(.system(size: 12, weight: .medium))
                Spacer(minLength: 8)
                Picker("", selection: cornerBinding) {
                    ForEach(AnchorCorner.allCases, id: \.self) { corner in
                        Text(shortCornerTitle(corner)).tag(corner)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .frame(maxWidth: 224)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

            HStack {
                Text(L10n.tr("水滴外环扩散", en: "Droplet Outer Glow"))
                    .font(.system(size: 12, weight: .medium))
                Spacer(minLength: 8)
                Picker("", selection: ringGlowBinding) {
                    ForEach(RingGlowStyle.allCases, id: \.self) { style in
                        Text(style.displayTitle).tag(style)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .frame(maxWidth: 224)
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .padding(.bottom, 9)
        }
    }

    var togglesGroupedSection: some View {
        let missingAccessibility = !permissionManager.isAccessibilityTrusted
        return OnboardingGroupedSection {
            VStack(spacing: 0) {
                toggleRow(
                    title: L10n.tr("输入框顶部状态条", en: "Composer Status Bar"),
                    subtitle: missingAccessibility
                        ? L10n.tr("需开启「辅助功能」后方可在桌面显示", en: "Requires Accessibility permission to appear")
                        : nil,
                    isOn: composerStatusBarBinding
                )
                toggleRow(
                    title: L10n.tr("工作态头顶任务微条", en: "Working Task Hint Pill"),
                    isOn: taskHintPillBinding
                )
                toggleRow(
                    title: L10n.tr("切会话静态回顾气泡 (Recap)", en: "Session Switch Recap Card"),
                    isOn: recapEnabledBinding
                )
            }
            .padding(.vertical, 3)
        }
        .onAppear { permissionManager.refreshAllStatuses() }
    }

    func toggleRow(title: String, subtitle: String? = nil, isOn: Binding<Bool>) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(SemanticTokens.warning)
                }
            }
            Spacer(minLength: 8)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    func stageAlignment(for corner: AnchorCorner) -> Alignment {
        switch corner {
        case .topLeft:
            return .topLeading
        case .topRight:
            return .topTrailing
        case .bottomLeft:
            return .bottomLeading
        case .bottomRight:
            return .bottomTrailing
        }
    }

    func shortCornerTitle(_ corner: AnchorCorner) -> String {
        switch corner {
        case .topLeft:
            return L10n.tr("左上", en: "Top L")
        case .topRight:
            return L10n.tr("右上", en: "Top R")
        case .bottomLeft:
            return L10n.tr("左下", en: "Bot L")
        case .bottomRight:
            return L10n.tr("右下", en: "Bot R")
        }
    }

    var cornerBinding: Binding<AnchorCorner> {
        Binding(
            get: { viewModel.anchorPosition.corner },
            set: { viewModel.setAnchorCorner($0) }
        )
    }

    var ringGlowBinding: Binding<RingGlowStyle> {
        Binding(
            get: { viewModel.dropletPreferences.ringGlowStyle },
            set: { viewModel.setRingGlowStyle($0) }
        )
    }

    var composerStatusBarBinding: Binding<Bool> {
        Binding(
            get: { viewModel.dropletPreferences.showComposerStatusBar },
            set: { viewModel.setShowComposerStatusBar($0) }
        )
    }

    var taskHintPillBinding: Binding<Bool> {
        Binding(
            get: { viewModel.dropletPreferences.showTaskHintPill },
            set: { viewModel.setShowTaskHintPill($0) }
        )
    }

    var recapEnabledBinding: Binding<Bool> {
        Binding(
            get: { viewModel.recapPreferences.isEnabled },
            set: { viewModel.setRecapEnabled($0) }
        )
    }
}
