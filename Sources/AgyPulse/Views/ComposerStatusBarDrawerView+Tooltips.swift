import AgyPulseCore
import SwiftUI

struct DrawerTooltipHoverState {
    let isContextTrackHovered: Bool
    let hoveredContextCategory: ContextCompositionCategory?
    let isWeeklyHovered: Bool
    let isSessionHovered: Bool
    let isTodayHovered: Bool
}

/// 抽屉内部四类悬停明细玻璃浮层与玻璃壳体修饰扩展
extension View {
    func applyDrawerTooltipOverlays(
        drawerModel: ComposerStatusBarDrawerModel,
        isPresented: Bool,
        isDarkBackdrop: Bool,
        hover: DrawerTooltipHoverState
    ) -> some View {
        self
            .overlay(alignment: .topLeading) {
                contextTooltipOverlay(drawerModel: drawerModel, isPresented: isPresented, isDarkBackdrop: isDarkBackdrop, hover: hover)
            }
            .overlay(alignment: .bottomLeading) {
                weeklyTooltipOverlay(drawerModel: drawerModel, isPresented: isPresented, isDarkBackdrop: isDarkBackdrop, hover: hover)
            }
            .overlay(alignment: .topTrailing) {
                sessionTooltipOverlay(drawerModel: drawerModel, isPresented: isPresented, isDarkBackdrop: isDarkBackdrop, hover: hover)
            }
            .overlay(alignment: .topTrailing) {
                todayTooltipOverlay(drawerModel: drawerModel, isPresented: isPresented, isDarkBackdrop: isDarkBackdrop, hover: hover)
            }
    }

    @ViewBuilder
    func applyDrawerSingleClearGlass(cornerRadius: CGFloat) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(
                .clear,
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
        } else {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            self.background(.ultraThinMaterial, in: shape)
        }
    }

    @ViewBuilder
    private func contextTooltipOverlay(
        drawerModel: ComposerStatusBarDrawerModel,
        isPresented: Bool,
        isDarkBackdrop: Bool,
        hover: DrawerTooltipHoverState
    ) -> some View {
        if isPresented,
           drawerModel.context.hasComposition,
           hover.isContextTrackHovered || hover.hoveredContextCategory != nil {
            ComposerStatusBarContextTooltipCard(
                context: drawerModel.context,
                hoveredCategory: hover.hoveredContextCategory,
                isDarkBackdrop: isDarkBackdrop
            )
            .padding(.top, 110)
            .padding(.horizontal, 14)
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private func weeklyTooltipOverlay(
        drawerModel: ComposerStatusBarDrawerModel,
        isPresented: Bool,
        isDarkBackdrop: Bool,
        hover: DrawerTooltipHoverState
    ) -> some View {
        if isPresented, let weeklyCycle = drawerModel.quotaWeekly.weeklyCycle, hover.isWeeklyHovered {
            ComposerStatusBarWeeklyTooltipCard(
                cycle: weeklyCycle,
                tone: drawerModel.quotaWeekly.tone,
                isDarkBackdrop: isDarkBackdrop
            )
            .padding(.bottom, 34)
            .padding(.leading, 14)
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private func sessionTooltipOverlay(
        drawerModel: ComposerStatusBarDrawerModel,
        isPresented: Bool,
        isDarkBackdrop: Bool,
        hover: DrawerTooltipHoverState
    ) -> some View {
        if isPresented, drawerModel.session.hasData, hover.isSessionHovered {
            let hasDerived = drawerModel.session.hasDerivedChildren
            let maxVisible = drawerModel.contextDiagnostics != nil ? 5 : 3
            ComposerStatusBarSessionTooltipCard(
                session: drawerModel.session,
                isDarkBackdrop: isDarkBackdrop,
                maxVisibleDerivedCount: maxVisible
            )
            .padding(.top, hasDerived ? 8 : 12)
            .padding(.trailing, 14)
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private func todayTooltipOverlay(
        drawerModel: ComposerStatusBarDrawerModel,
        isPresented: Bool,
        isDarkBackdrop: Bool,
        hover: DrawerTooltipHoverState
    ) -> some View {
        if isPresented, drawerModel.today.hasAnyDisplayData, hover.isTodayHovered {
            ComposerStatusBarTodayTooltipCard(
                today: drawerModel.today,
                isDarkBackdrop: isDarkBackdrop
            )
            .padding(.top, 12)
            .padding(.trailing, 14)
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }
}
