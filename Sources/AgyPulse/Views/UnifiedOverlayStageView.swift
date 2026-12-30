import AgyPulseCore
import SwiftUI

/// 合一模式浮层唯一呈现类别（收起退场期间冻结该状态，防止子树提前卸载或顶栏换行）
enum UnifiedPresentedOverlayKind: Equatable {
    case drawer
    case popup(AlertOverlayHostRouter.Alert)
    case fusedPopup(AlertOverlayHostRouter.Alert)
    case permission

    var isFusedPopup: Bool {
        if case .fusedPopup = self { return true }
        return false
    }
}

/// 驱动抽屉 120Hz 逐帧高度伸缩的刚体外壳：底边锚定不变，顶边随真实高度平滑升降
struct UnifiedAnimatedHeightShell<Content: View>: View, @MainActor Animatable {
    let width: CGFloat
    var height: CGFloat
    @ViewBuilder let content: () -> Content

    nonisolated var animatableData: CGFloat {
        get { MainActor.assumeIsolated { height } }
        set { MainActor.assumeIsolated { height = newValue } }
    }

    var body: some View {
        content()
            .frame(width: width, height: max(1, height), alignment: .top)
    }
}

/// 状态条 + 浮卡单壳融合生长与融化回收容器（单玻璃、单描边、单 Even-Odd 阴影，圆角 10pt ↔ 14pt 随高度平滑插值）
struct UnifiedFusedPopupShell<Content: View>: View, @MainActor Animatable {
    let width: CGFloat
    let barHeight: CGFloat
    var fusedHeight: CGFloat
    let isDarkBackdrop: Bool
    let borderTint: Color
    let contentOpacity: Double
    @ViewBuilder let content: () -> Content

    nonisolated var animatableData: CGFloat {
        get { MainActor.assumeIsolated { fusedHeight } }
        set { MainActor.assumeIsolated { fusedHeight = newValue } }
    }

    var body: some View {
        let clampedFused = max(0, fusedHeight)
        let cornerProgress = min(1, clampedFused / 34)
        let cornerRadius = 10 + 4 * cornerProgress
        let tintProgress = min(1.0, Double(clampedFused) / 24.0)
        let dividerColor = isDarkBackdrop
            ? Color.white.opacity(0.09 * tintProgress)
            : Color.black.opacity(0.07 * tintProgress)

        VStack(spacing: 0) {
            if clampedFused > 0.5 {
                content()
                    .opacity(contentOpacity)
                    .frame(width: width, height: clampedFused, alignment: .top)
                    .clipped()
                    .overlay(alignment: .bottom) {
                        Rectangle()
                            .fill(dividerColor)
                            .frame(height: 0.5)
                            .allowsHitTesting(false)
                    }
            }
            Color.clear
                .frame(width: width, height: barHeight)
                .allowsHitTesting(false)
        }
        .frame(width: width, height: barHeight + clampedFused, alignment: .bottom)
        .compactUnifiedGlassCard(
            cornerRadius: cornerRadius,
            isDarkBackdrop: isDarkBackdrop,
            borderTint: tintProgress > 0.01 ? borderTint.opacity(tintProgress) : nil
        )
    }
}

/// 合一模式浮层（抽屉 / 单壳融合浮卡 / 独立小胶囊浮卡 / 无权限提示）统一动画舞台
struct UnifiedOverlayStageView: View, @MainActor Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.viewModel === rhs.viewModel && lhs.surface === rhs.surface
    }

    let viewModel: OverlayViewModel
    let surface: UnifiedBarSurface
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    @State var presentedKind: UnifiedPresentedOverlayKind?
    @State var frozenRect: CGRect = .zero
    @State var frozenBarRect: CGRect = .zero
    @State var frozenRecapEntry: UnifiedRecapState.Entry?
    @State var animatedHeight: CGFloat = 0
    @State var animatedFusedHeight: CGFloat = 0
    @State var fusedContentOpacity: Double = 0
    @State var revealOpacity: Double = 0
    @State var revealOffsetY: CGFloat = 0
    @State var collapseTask: Task<Void, Never>?
    @State var revealTask: Task<Void, Never>?
    @State var openedUptime: TimeInterval = 0

    var targetKind: UnifiedPresentedOverlayKind? {
        guard surface.overlayRect != nil else { return nil }
        if surface.expanded { return .drawer }
        if let popup = surface.popup {
            return surface.compact ? .popup(popup) : .fusedPopup(popup)
        }
        if surface.needsPermission { return .permission }
        return nil
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if case .fusedPopup(let alert) = presentedKind {
                let bar = surface.barRect.width > 0 ? surface.barRect : frozenBarRect
                if bar.width > 0 && bar.height > 0 {
                    fusedStageView(alert: alert, bar: bar)
                        .padding(.leading, max(0, bar.minX))
                        .padding(.bottom, max(0, bar.minY))
                }
            } else if let presentedKind, frozenRect.width > 0 {
                stageContent(for: presentedKind)
                    .opacity(revealOpacity)
                    .offset(y: revealOffsetY)
                    .padding(.leading, max(0, frozenRect.minX))
                    .padding(.bottom, max(0, frozenRect.minY))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .onChange(of: targetKind, initial: true) { _, next in
            syncPresentation(targetKind: next, targetRect: surface.overlayRect)
        }
        .onChange(of: surface.overlayRect) { _, nextRect in
            syncPresentation(targetKind: targetKind, targetRect: nextRect)
        }
        .onChange(of: viewModel.unified.recap.visible?.id) { _, _ in
            if let visible = viewModel.unified.recap.visible {
                frozenRecapEntry = visible
            }
        }
        .onDisappear {
            collapseTask?.cancel()
            collapseTask = nil
            revealTask?.cancel()
            revealTask = nil
            surface.isFusedStageMounted = false
            if surface.popup == nil && surface.isFusedPopupActive {
                surface.isFusedPopupActive = false
                surface.controller?.finishFusedPopupCollapse()
            }
        }
    }

    private func fusedStageView(alert: AlertOverlayHostRouter.Alert, bar: CGRect) -> some View {
        let tint: Color = switch alert {
        case .recap: SemanticTokens.accent
        case .disk: SemanticTokens.danger
        case .audit: SemanticTokens.warning
        }
        return UnifiedFusedPopupShell(
            width: bar.width,
            barHeight: bar.height,
            fusedHeight: animatedFusedHeight,
            isDarkBackdrop: surface.dark,
            borderTint: tint,
            contentOpacity: fusedContentOpacity
        ) {
            UnifiedPopup(
                viewModel: viewModel,
                surface: surface,
                alert: alert,
                isFused: true,
                frozenRecapEntry: frozenRecapEntry
            )
        }
    }

    @ViewBuilder
    private func stageContent(for kind: UnifiedPresentedOverlayKind) -> some View {
        switch kind {
        case .drawer:
            UnifiedAnimatedHeightShell(width: frozenRect.width, height: animatedHeight) {
                UnifiedPanel(
                    viewModel: viewModel,
                    surface: surface,
                    pinned: false,
                    panelWidth: frozenRect.width
                )
            }
        case .popup(let alert):
            UnifiedPopup(
                viewModel: viewModel,
                surface: surface,
                alert: alert,
                isFused: false,
                frozenRecapEntry: frozenRecapEntry
            )
            .frame(width: frozenRect.width, alignment: .leading)
            .frame(maxHeight: max(1, animatedHeight), alignment: .bottom)
        case .permission:
            permissionCard
                .frame(width: frozenRect.width, alignment: .leading)
                .frame(maxHeight: max(1, animatedHeight), alignment: .bottom)
        case .fusedPopup:
            EmptyView()
        }
    }

    private var permissionCard: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(L10n.tr("未授辅助功能权限 · 暂停贴框", en: "Accessibility permission required")).bold()
                Text(L10n.tr("授权后自动拉长贴回输入框上方", en: "Attach above the composer after granting access."))
            }
            Spacer()
            Button(L10n.tr("去授权", en: "Grant Access")) { AppCoordinator.shared.openAccessibilityGuide() }
                .buttonStyle(.plain).foregroundStyle(SemanticTokens.accent)
        }
        .font(.system(size: 12))
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        .compactUnifiedGlassCard(cornerRadius: 14, isDarkBackdrop: surface.dark)
    }
}
