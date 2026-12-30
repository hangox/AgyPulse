import AgyPulseCore
import SwiftUI

extension EnvironmentValues {
    @Entry var measuresUnifiedZones = false
}

struct UnifiedTrailingEdge: PreferenceKey {
    static let defaultValue: CGFloat? = nil
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
        if let next = nextValue() { value = min(value ?? next, next) }
    }
}

struct UnifiedBarHost: ViewModifier {
    let viewModel: OverlayViewModel
    let surface: UnifiedBarSurface
    let model: ComposerStatusBarDrawerModel
    let gap: ComposerStatusBarSplitGap?

    @ViewBuilder
    func body(content: Content) -> some View {
        if surface.enabled {
            let alert = viewModel.unifiedPopup(for: surface)
            let bar = surface.barRect
            ZStack(alignment: .bottomLeading) {
                // 状态条使用 bottomLeading 锚定并禁用隐式动画，防止包络伸缩时上下跳动
                Group {
                    if surface.compact {
                        capsule.frame(width: bar.width, height: bar.height)
                    } else {
                        content
                            .frame(width: bar.width, height: bar.height)
                            .environment(\.measuresUnifiedZones, true)
                            .coordinateSpace(name: "UnifiedBar")
                            .overlayPreferenceValue(UnifiedTrailingEdge.self) { edge in
                                let activeGap = surface.isFusedPopupActive ? nil : gap
                                UnifiedZones(viewModel: viewModel, surface: surface, edge: activeGap?.gapCenterXInBar ?? edge)
                            }
                    }
                }
                .padding(.leading, max(0, bar.minX))
                .padding(.bottom, max(0, bar.minY))
                .transaction { $0.animation = nil }
                .zIndex(2)

                // 浮层与抽屉统一交由 120Hz Animatable 舞台管理，收起期间冻结尺寸与顶栏避免闪跳
                UnifiedOverlayStageView(viewModel: viewModel, surface: surface).equatable()
                    .zIndex(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .onChange(of: alert, initial: true) { _, next in surface.controller?.setUnifiedPopup(next) }
        } else {
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(ComposerStatusBarLayoutCalculator.panelShadowBleed)
        }
    }

    private var capsule: some View {
        let value = model.context.usagePercent
        let tone = ComposerStatusBarSharedStyle.severityColor(
            model.context.severity, hasSteps: model.context.hasSteps, isDarkBackdrop: surface.dark
        )
        return HStack(spacing: 8) {
            Circle().fill(tone).frame(width: 7, height: 7)
            Text("\(value)% · \(model.speed.primaryTpsText) t/s")
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
            if surface.needsPermission { Image(systemName: "lock.fill").foregroundStyle(SemanticTokens.warning) }
        }
        .font(.system(size: 11.5, weight: .semibold))
        .padding(.horizontal, 9).frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottomLeading) {
            Capsule().fill(tone).frame(width: 140 * min(1, max(0, CGFloat(value) / 100)), height: 1.5)
                .padding(.leading, 13).padding(.bottom, 2)
        }
        .compactUnifiedGlassCard(cornerRadius: 15, isDarkBackdrop: surface.dark)
        .contentShape(Capsule())
        .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { _ in surface.drag(ended: false) }
            .onEnded { _ in surface.drag(ended: true) }
            .exclusively(before: TapGesture().onEnded {
                if !surface.expanded { viewModel.openUnified(surface, tab: surface.tab) } else { viewModel.closeUnifiedPanel() }
            }))
    }
}

private struct UnifiedZones: View {
    let viewModel: OverlayViewModel
    let surface: UnifiedBarSurface
    let edge: CGFloat?
    @State private var hover: CompanionModePolicy.Tab?

    var body: some View {
        let width = surface.barRect.width
        let boundary = surface.host == .codex ? width : max(0, min(width, (edge ?? width - 84) - 9))
        HStack(spacing: 0) {
            zone(x: 0, start: boundary).frame(width: boundary)
            if boundary < width { zone(x: boundary, start: boundary).frame(width: width - boundary) }
        }
        .onChange(of: boundary, initial: true) { _, value in surface.trailingStart = value }
    }

    private func zone(x: CGFloat, start: CGFloat) -> some View {
        let tab = CompanionModePolicy.zone(x: x, trailingStart: start, host: surface.host)
        let active = surface.expanded && surface.tab == tab
        return Button {
            viewModel.tapUnifiedZone(surface, tab: tab)
        } label: {
            Capsule().fill(active ? SemanticTokens.accent.opacity(0.16) : Color.primary.opacity(hover == tab ? 0.07 : 0))
                .padding(2).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { if $0 { hover = tab } else if hover == tab { hover = nil } }
        .accessibilityLabel(tab.title)
    }
}

/// 统一模式紧凑浮卡轻玻璃容器（复用紧凑玻璃填充、折射描边与轻 Even-Odd 外部阴影，避免大面板重投影熏脏状态条）
private struct CompactUnifiedGlassCardModifier: ViewModifier {
    @Environment(\.liquidGlassIntensity) private var intensity
    let cornerRadius: CGFloat
    let isDarkBackdrop: Bool
    let borderTint: Color?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(shape.fill(CompactGlassCardStyle.fillColor(intensity: intensity, isDarkBackdrop: isDarkBackdrop)))
            .clipShape(shape)
            .applyCompactCardGlassEffect(cornerRadius: cornerRadius, useRegular: intensity == .regular)
            .overlay {
                shape.strokeBorder(CompactGlassCardStyle.fresnelBorderGradient(isDarkBackdrop: isDarkBackdrop), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
            .overlay {
                if let borderTint {
                    shape.strokeBorder(borderTint.opacity(isDarkBackdrop ? 0.42 : 0.34), lineWidth: 0.8)
                        .allowsHitTesting(false)
                }
            }
            .background {
                CompactCardExternalShadowLayer(
                    cornerRadius: cornerRadius,
                    isDarkBackdrop: isDarkBackdrop,
                    profile: .standard
                )
            }
    }
}

extension View {
    func compactUnifiedGlassCard(
        cornerRadius: CGFloat,
        isDarkBackdrop: Bool,
        borderTint: Color? = nil
    ) -> some View {
        modifier(
            CompactUnifiedGlassCardModifier(
                cornerRadius: cornerRadius,
                isDarkBackdrop: isDarkBackdrop,
                borderTint: borderTint
            )
        )
    }
}
