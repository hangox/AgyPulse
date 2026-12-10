import AgyPulseCore
import SwiftUI

/// 状态条设置页顶部实时预览舞台（复用生产组件 ComposerStatusBarContentView，支持独立浅/深宿主与 3 档宽度缩放）
struct SettingsStatusBarPreviewView: View {
    private static let composerMockHeight: CGFloat = 46
    private static let composerGap: CGFloat = ComposerStatusBarLayoutCalculator.verticalGap

    let previewResult: ComposerStatusBarPreviewResult
    let isBarEnabled: Bool
    let selectedWidth: ComposerStatusBarPreviewWidthPreset
    let glassIntensity: LiquidGlassIntensity
    let motionStyle: ComposerStatusBarMotionStyle
    var petCompanion: ComposerStatusBarPetCompanion = .off
    var customPet: CustomPetDefinition?
    var petRenderStyle: ComposerStatusBarPetRenderStyle = .emoji3d
    var celebrationStyle: ComposerStatusBarPetCelebrationStyle = .tieredCeremony
    var aobaiPullMode: AobaiSleighPullMode = .defaultMode
    var statusBarScale: Double = DropletDisplayPreferences.defaultStatusBarScale
    var petScale: Double = DropletDisplayPreferences.defaultStatusBarPetScale
    var streamTps: Double = 64.0
    var swarmSession: SwarmSessionSnapshot?
    var swarmPetsEnabled: Bool = false
    @Binding var previewDarkHost: Bool
    var showsExternalShadow: Bool = true
    var onPetInteractionEvent: ((ComposerStatusBarPetInteractionEvent) -> Void)?

    @State private var stageWidth: CGFloat = 460
    @State private var simulateScrollToBottomBall = false
    @State var simulateSwarmDemo = false
    @State var stageBridge = ComposerStatusBarPetInteractionBridge()

    private var isPetShown: Bool {
        petCompanion.isEnabled || customPet != nil
    }

    var body: some View {
        let isDark = previewDarkHost
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let border = isDark
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.12)
            : Color.black.opacity(0.08)
        let composerWidth = selectedWidth.width
        let scale = resolvedScale(forStageWidth: stageWidth, composerWidth: composerWidth)
        let model = previewResult.displayModel.withScaledStyle(CGFloat(statusBarScale))
        let effectivePetScale = DropletDisplayPreferences.resolvedEffectivePetScale(
            statusBarScale: Double(model.style.uiScale),
            petScale: petScale
        )
        let petRoofTopSpace: CGFloat = isPetShown
            ? ComposerStatusBarLayoutCalculator.petRoofHeight(forScale: Double(effectivePetScale))
            : 0
        let rawTotalHeight = petRoofTopSpace + model.computedBarHeight + Self.composerGap + Self.composerMockHeight
        let maxStageHeight: CGFloat = isPetShown ? 320 : 240
        let minStageHeight = min(maxStageHeight, max(isPetShown ? 176 : 144, ceil(rawTotalHeight * scale + 68)))

        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                stageBackdropLayer(isDark: isDark)

                VStack(spacing: 0) {
                    topOverlayControls(isDark: isDark)
                        .padding(.horizontal, 10)
                        .padding(.top, 8)

                    Spacer(minLength: 12)

                    scaledComposerStage(
                        composerWidth: composerWidth,
                        scale: scale,
                        isDark: isDark
                    )

                    Spacer(minLength: 8)

                    bottomMetaRow(scale: scale, isDark: isDark)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 7)
                }
            }
            .frame(minHeight: minStageHeight)
            .clipShape(shape)
            .overlay(shape.strokeBorder(border, lineWidth: 0.75))
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { updateStageWidth(proxy.size.width) }
                        .onChange(of: proxy.size.width) { _, newWidth in
                            updateStageWidth(newWidth)
                        }
                }
            }
            .onAppear {
                stageBridge.onInteractionEvent = onPetInteractionEvent
            }
            .onChange(of: isPetShown) { _, shown in
                if !shown { simulateSwarmDemo = false }
            }
            .onChange(of: swarmPetsEnabled) { _, enabled in
                if !enabled { simulateSwarmDemo = false }
            }
            .animation(.easeInOut(duration: 0.16), value: previewDarkHost)
            .animation(.easeInOut(duration: 0.16), value: selectedWidth)

            if let errorHint = previewResult.errorHint, !errorHint.isEmpty {
                errorBanner(message: errorHint)
            }
        }
        .padding(.vertical, 4)
    }
}

private extension SettingsStatusBarPreviewView {
    func updateStageWidth(_ newWidth: CGFloat) {
        guard newWidth > 40, abs(stageWidth - newWidth) > 1.0 else { return }
        stageWidth = newWidth
    }

    func resolvedScale(forStageWidth width: CGFloat, composerWidth: CGFloat) -> CGFloat {
        min(1.0, max(0.38, (width - 28) / max(composerWidth, 1)))
    }

    func scaledComposerStage(composerWidth: CGFloat, scale: CGFloat, isDark: Bool) -> some View {
        let model = previewResult.displayModel.withScaledStyle(CGFloat(statusBarScale))
        let effectiveBarWidth = min(composerWidth, model.style.maxWidth)
        let barHeight = model.computedBarHeight
        let effectivePetScale = DropletDisplayPreferences.resolvedEffectivePetScale(
            statusBarScale: Double(model.style.uiScale),
            petScale: petScale
        )
        let petRoofTopSpace: CGFloat = isPetShown
            ? ComposerStatusBarLayoutCalculator.petRoofHeight(forScale: Double(effectivePetScale))
            : 0
        let rawTotalHeight = petRoofTopSpace + barHeight + Self.composerGap + Self.composerMockHeight
        let mockGap = simulateScrollToBottomBall ? resolvedPreviewSplitGap(barWidth: effectiveBarWidth) : nil

        return VStack(spacing: Self.composerGap) {
            ZStack {
                previewStatusBarContent(model: model, isDark: isDark, mockGap: mockGap, effectiveBarWidth: effectiveBarWidth)
                    .padding(.top, petRoofTopSpace)
                    .frame(width: effectiveBarWidth)
                    .environment(\.colorScheme, isDark ? .dark : .light)
                    .environment(\.liquidGlassIntensity, glassIntensity)
                    .opacity(isBarEnabled ? 1.0 : 0.48)

                if simulateScrollToBottomBall {
                    mockScrollToBottomBall(isDark: isDark)
                        .offset(y: -3.5)
                        .transition(.scale(scale: 0.72).combined(with: .opacity))
                        .allowsHitTesting(false)
                }
            }
            .animation(.spring(duration: 0.36, bounce: 0.30), value: simulateScrollToBottomBall)

            mockComposerOutline(width: composerWidth, height: Self.composerMockHeight, isDark: isDark)
                .allowsHitTesting(false)
        }
        .frame(width: composerWidth, height: rawTotalHeight)
        .scaleEffect(scale, anchor: .center)
        .frame(width: composerWidth * scale, height: rawTotalHeight * scale)
    }

    private func previewStatusBarContent(
        model: ComposerStatusBarDisplayModel,
        isDark: Bool,
        mockGap: ComposerStatusBarSplitGap?,
        effectiveBarWidth: CGFloat
    ) -> some View {
        ComposerStatusBarContentView(
            displayModel: model, isDarkBackdrop: isDark, motionStyle: motionStyle,
            petCompanion: petCompanion, customPet: customPet, petRenderStyle: petRenderStyle,
            celebrationStyle: celebrationStyle, aobaiPullMode: aobaiPullMode,
            petScaleMultiplier: CGFloat(petScale), streamTps: streamTps > 0 ? streamTps : 64.0,
            swarmSession: swarmSession, swarmPetsEnabled: swarmPetsEnabled,
            swarmDemoDirectorEnabled: swarmPetsEnabled && simulateSwarmDemo,
            showsExternalShadow: showsExternalShadow, splitGap: mockGap, totalBarWidth: effectiveBarWidth,
            petInteractionBridge: stageBridge, onPetInteractionEvent: onPetInteractionEvent, onTogglePanel: nil
        )
    }

    func resolvedPreviewSplitGap(barWidth: CGFloat) -> ComposerStatusBarSplitGap? {
        let mockBarFrame = CGRect(x: 0, y: 0, width: barWidth, height: 26)
        let mockBallFrame = CGRect(x: barWidth * 0.5 - 17, y: -4, width: 34, height: 34)
        return ComposerStatusBarSplitPlanner.resolveSplitGap(
            obstacleRectCocoa: mockBallFrame,
            barFrameCocoa: mockBarFrame
        )
    }

    func topOverlayControls(isDark: Bool) -> some View {
        HStack(spacing: 6) {
            modeChip(isDark: isDark)

            if !isBarEnabled {
                Text(L10n.tr("已隐藏", en: "Hidden"))
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(SemanticTokens.textMutedSpec.color(isDark: isDark))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule(style: .continuous)
                            .fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
                    )
            }

            Spacer()

            if isPetShown {
                swarmDemoPreviewChip(isDark: isDark)
                celebrationPreviewChip(isDark: isDark)
            }
            scrollBallToggleChip(isDark: isDark)
            hostBackdropToggleChip(isDark: isDark)
        }
    }

    func scrollBallToggleChip(isDark: Bool) -> some View {
        let active = simulateScrollToBottomBall
        let accent = SemanticTokens.accentSpec.color(isDark: isDark)
        let chipBg = active
            ? accent.opacity(isDark ? 0.24 : 0.14)
            : (isDark ? SemanticTokens.bgSubtleSpec.dark.color.opacity(0.86) : Color.white.opacity(0.86))
        let chipFg = active ? accent : SemanticTokens.textPrimarySpec.color(isDark: isDark)
        let chipBorder = active
            ? accent.opacity(0.45)
            : (isDark ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.16) : Color.black.opacity(0.10))

        return Button {
            simulateScrollToBottomBall.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 8.5, weight: .semibold))
                Text(L10n.tr("回底球避让", en: "Scroll-Ball Split"))
                    .font(.system(size: 9.5, weight: .medium))
            }
            .foregroundStyle(chipFg)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Capsule(style: .continuous).fill(chipBg))
            .overlay(Capsule(style: .continuous).strokeBorder(chipBorder, lineWidth: 0.6))
        }
        .buttonStyle(.plain)
        .help(
            L10n.tr(
                "模拟 Antigravity 向上滚动后出现「↓ 回到底部」圆球时的动态裂开与合体效果",
                en: "Simulate dynamic split & merge around the scroll-to-bottom button"
            )
        )
    }

    func modeChip(isDark: Bool) -> some View {
        let hasError = previewResult.errorHint != nil
        let isCustom = previewResult.isCustomized
        let fgColor: Color = hasError
            ? SemanticTokens.warningSpec.color(isDark: isDark)
            : (isCustom ? SemanticTokens.accentSpec.color(isDark: isDark) : SemanticTokens.textPrimarySpec.color(isDark: isDark))
        let bgColor: Color = hasError
            ? SemanticTokens.warningSpec.color(isDark: isDark).opacity(0.15)
            : (isCustom ? SemanticTokens.accentSpec.color(isDark: isDark).opacity(0.14)
                : (isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)))

        return HStack(spacing: 4) {
            if previewResult.isRunningScript {
                ProgressView()
                    .controlSize(.mini)
            } else {
                Circle()
                    .fill(fgColor)
                    .frame(width: 5.5, height: 5.5)
            }
            Text(previewResult.modeTitle)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(fgColor)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(Capsule(style: .continuous).fill(bgColor))
    }

    func hostBackdropToggleChip(isDark: Bool) -> some View {
        let chipBg = isDark
            ? SemanticTokens.bgSubtleSpec.dark.color.opacity(0.86)
            : Color.white.opacity(0.86)
        let chipFg = SemanticTokens.textPrimarySpec.color(isDark: isDark)
        let chipBorder = isDark
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.16)
            : Color.black.opacity(0.10)

        return Button {
            previewDarkHost.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isDark ? "moon.fill" : "sun.max.fill")
                    .font(.system(size: 8.5, weight: .semibold))
                Text(isDark ? L10n.tr("深底宿主", en: "Dark Host") : L10n.tr("浅底宿主", en: "Light Host"))
                    .font(.system(size: 9.5, weight: .medium))
            }
            .foregroundStyle(chipFg)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Capsule(style: .continuous).fill(chipBg))
            .overlay(Capsule(style: .continuous).strokeBorder(chipBorder, lineWidth: 0.6))
        }
        .buttonStyle(.plain)
        .help(
            L10n.tr(
                "切换预览中的 Antigravity 宿主深浅底色（与 macOS 系统外观独立）",
                en: "Toggle preview host light/dark backdrop (independent of macOS appearance)"
            )
        )
    }
}
