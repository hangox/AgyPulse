import AgyPulseCore
import SwiftUI

extension SettingsStatusBarPreviewView {
    func celebrationPreviewChip(isDark: Bool) -> some View {
        let accent = SemanticTokens.accentSpec.color(isDark: isDark)
        let chipBg = accent.opacity(isDark ? 0.22 : 0.13)
        let chipBorder = accent.opacity(0.42)

        return Button {
            stageBridge.dispatch(.previewCelebration(.heavy))
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "sparkles")
                    .font(.system(size: 8.5, weight: .semibold))
                Text(L10n.tr("完成庆祝", en: "Celebrate"))
                    .font(.system(size: 9.5, weight: .medium))
            }
            .foregroundStyle(accent)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Capsule(style: .continuous).fill(chipBg))
            .overlay(Capsule(style: .continuous).strokeBorder(chipBorder, lineWidth: 0.6))
        }
        .buttonStyle(.plain)
        .help(
            L10n.tr(
                "预览当前宠物在任务完成时的庆祝动作（重度仪式）",
                en: "Preview completion celebration choreography"
            )
        )
    }

    func swarmDemoPreviewChip(isDark: Bool) -> some View {
        let active = swarmPetsEnabled && simulateSwarmDemo
        let accent = SemanticTokens.accentSpec.color(isDark: isDark)
        let chipBg = active
            ? accent.opacity(isDark ? 0.24 : 0.14)
            : (isDark ? SemanticTokens.bgSubtleSpec.dark.color.opacity(0.86) : Color.white.opacity(0.86))
        let chipFg = active ? accent : SemanticTokens.textPrimarySpec.color(isDark: isDark)
        let chipBorder = active
            ? accent.opacity(0.45)
            : (isDark ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.16) : Color.black.opacity(0.10))

        return Button {
            guard swarmPetsEnabled else { return }
            simulateSwarmDemo.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "paperplane.fill")
                    .font(.system(size: 8.5, weight: .semibold))
                Text(L10n.tr("模拟 Swarm", en: "Swarm Demo"))
                    .font(.system(size: 9.5, weight: .medium))
            }
            .foregroundStyle(chipFg)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Capsule(style: .continuous).fill(chipBg))
            .overlay(Capsule(style: .continuous).strokeBorder(chipBorder, lineWidth: 0.6))
        }
        .buttonStyle(.plain)
        .disabled(!swarmPetsEnabled)
        .opacity(swarmPetsEnabled ? 1.0 : 0.45)
        .help(
            L10n.tr(
                "在预览舞台纯内存演练 Swarm 多宠陪跑、丢纸飞机/传球、碰头与全员呼应（不读写磁盘）",
                en: "Preview multi-pet Swarm companions, paper planes, ball passes, and cheers in memory"
            )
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
