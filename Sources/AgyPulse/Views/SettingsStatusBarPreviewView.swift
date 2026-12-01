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
    var petRenderStyle: ComposerStatusBarPetRenderStyle = .emoji3d
    var streamTps: Double = 64.0
    @Binding var previewDarkHost: Bool
    var showsExternalShadow: Bool = true
    var onPetInteractionEvent: ((ComposerStatusBarPetInteractionEvent) -> Void)?

    @State private var stageWidth: CGFloat = 460
    @State private var simulateScrollToBottomBall = false

    var body: some View {
        let isDark = previewDarkHost
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let border = isDark
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.12)
            : Color.black.opacity(0.08)
        let composerWidth = selectedWidth.width
        let scale = resolvedScale(forStageWidth: stageWidth, composerWidth: composerWidth)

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
            .frame(minHeight: petCompanion.isEnabled ? 176 : 144)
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
            .animation(.easeInOut(duration: 0.16), value: previewDarkHost)
            .animation(.easeInOut(duration: 0.16), value: selectedWidth)
            .animation(.easeInOut(duration: 0.16), value: previewResult.displayModel.computedBarHeight)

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
        min(1.0, max(0.45, (width - 28) / max(composerWidth, 1)))
    }

    func scaledComposerStage(composerWidth: CGFloat, scale: CGFloat, isDark: Bool) -> some View {
        let model = previewResult.displayModel
        let effectiveBarWidth = min(composerWidth, model.style.maxWidth)
        let barHeight = model.computedBarHeight
        let petRoofTopSpace: CGFloat = petCompanion.isEnabled ? 42 : 0
        let rawTotalHeight = petRoofTopSpace + barHeight + Self.composerGap + Self.composerMockHeight
        let mockGap = simulateScrollToBottomBall ? resolvedPreviewSplitGap(barWidth: effectiveBarWidth) : nil

        return VStack(spacing: Self.composerGap) {
            ZStack {
                ComposerStatusBarContentView(
                    displayModel: model,
                    isDarkBackdrop: isDark,
                    motionStyle: motionStyle,
                    petCompanion: petCompanion,
                    petRenderStyle: petRenderStyle,
                    streamTps: streamTps > 0 ? streamTps : 64.0,
                    showsExternalShadow: showsExternalShadow,
                    splitGap: mockGap,
                    totalBarWidth: effectiveBarWidth,
                    onPetInteractionEvent: onPetInteractionEvent,
                    onTogglePanel: nil
                )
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

    func resolvedPreviewSplitGap(barWidth: CGFloat) -> ComposerStatusBarSplitGap? {
        let mockBarFrame = CGRect(x: 0, y: 0, width: barWidth, height: 26)
        let mockBallFrame = CGRect(x: barWidth * 0.5 - 17, y: -4, width: 34, height: 34)
        return ComposerStatusBarSplitPlanner.resolveSplitGap(
            obstacleRectCocoa: mockBallFrame,
            barFrameCocoa: mockBarFrame
        )
    }

    func mockScrollToBottomBall(isDark: Bool) -> some View {
        let fill = isDark ? SemanticTokens.bgCardSpec.dark.color : Color.white
        let stroke = isDark ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.22) : Color.black.opacity(0.10)
        let fg = SemanticTokens.textPrimarySpec.color(isDark: isDark)
        return Circle()
            .fill(fill)
            .frame(width: 34, height: 34)
            .overlay(Circle().strokeBorder(stroke, lineWidth: 0.75))
            .shadow(color: Color.black.opacity(isDark ? 0.35 : 0.12), radius: 6, x: 0, y: 2)
            .overlay {
                Image(systemName: "arrow.down")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(fg)
            }
    }

    func stageBackdropLayer(isDark: Bool) -> some View {
        let canvasColor = isDark
            ? Color(red: 0.078, green: 0.086, blue: 0.106)
            : Color(red: 0.960, green: 0.965, blue: 0.975)
        let lineColor = SemanticTokens.textSecondarySpec.color(isDark: isDark).opacity(isDark ? 0.24 : 0.20)
        let accentLine = SemanticTokens.accentSpec.color(isDark: isDark).opacity(isDark ? 0.30 : 0.26)

        return ZStack(alignment: .topLeading) {
            canvasColor

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text("let status = ")
                        .foregroundStyle(accentLine)
                    Text("ComposerStatusBarEvaluator.evaluate(snapshot)")
                        .foregroundStyle(lineColor)
                }
                HStack(spacing: 6) {
                    Text("// ")
                        .foregroundStyle(lineColor)
                    Text(
                        L10n.tr(
                            "实时透明折射下方对话与代码纹理 · 点击状态条可快速展开大面板",
                            en: "Refracts live content beneath · Click status bar to expand panel"
                        )
                    )
                        .foregroundStyle(lineColor)
                }
                Text("swift test --filter ComposerStatusBarTests  # 165 passed")
                    .foregroundStyle(lineColor)
            }
            .font(.system(size: 10, weight: .regular, design: .monospaced))
            .lineLimit(1)
            .padding(.horizontal, 14)
            .padding(.top, 38)
        }
        .allowsHitTesting(false)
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

    func bottomMetaRow(scale: CGFloat, isDark: Bool) -> some View {
        let pct = Int((scale * 100).rounded())
        let textColor = SemanticTokens.textMutedSpec.color(isDark: isDark)
        let gapPt = Int(ComposerStatusBarLayoutCalculator.verticalGap)
        return HStack {
            Text(L10n.tr("上方为 \(gapPt)pt 间距实时随动定位", en: "Tracked \(gapPt)pt above composer"))
                .font(.system(size: 9.5))
                .foregroundStyle(textColor)
            Spacer()
            Text("\(selectedWidth.displayTitle)pt · \(pct)%")
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .foregroundStyle(textColor)
        }
        .allowsHitTesting(false)
    }

    func mockComposerOutline(width: CGFloat, height: CGFloat, isDark: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let fill = isDark
            ? SemanticTokens.bgCardSpec.dark.color.opacity(0.90)
            : Color.white.opacity(0.92)
        let stroke = isDark
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.16)
            : Color.black.opacity(0.10)
        let placeholderColor = SemanticTokens.textMutedSpec.color(isDark: isDark).opacity(0.85)
        let controlColor = SemanticTokens.textSecondarySpec.color(isDark: isDark)

        return VStack(alignment: .leading, spacing: 5) {
            Text("Ask anything, @ to mention, / for actions")
                .font(.system(size: 11))
                .foregroundStyle(placeholderColor)
                .lineLimit(1)

            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "plus").font(.system(size: 10, weight: .medium))
                    Text("Gemini 2.5 Pro ⌄").font(.system(size: 10, weight: .medium))
                }
                .foregroundStyle(controlColor)
                Spacer()
                HStack(spacing: 8) {
                    Text("Turbo ⌄").font(.system(size: 10, weight: .medium)).foregroundStyle(controlColor)
                    Circle()
                        .fill(isDark ? Color.white.opacity(0.86) : Color.black.opacity(0.84))
                        .frame(width: 16, height: 16)
                        .overlay {
                            Image(systemName: "waveform").font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(isDark ? Color.black : Color.white)
                        }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(width: width, height: height, alignment: .leading)
        .background(shape.fill(fill))
        .overlay(shape.strokeBorder(stroke, lineWidth: 0.85))
    }

    func errorBanner(message: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(.orange).padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(message).font(.caption).foregroundStyle(.primary)
                Text(L10n.tr("当前已回退内置默认样式", en: "Fell back to built-in default style"))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(shape.fill(Color.orange.opacity(0.12)))
        .overlay(shape.strokeBorder(Color.orange.opacity(0.32), lineWidth: 0.75))
    }
}
