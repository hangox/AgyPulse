import AgyPulseCore
import AppKit
import Observation
import SwiftUI

struct DrawerTooltipHoverState {
    let activeTooltip: DrawerTooltipKind?
    let hoveredContextCategory: ContextCompositionCategory?
    let onCardHover: (DrawerTooltipKind, Bool) -> Void
}

/// 抽屉四类悬停明细浮层的安全偏移配置（避让顶栏或底栏）
struct DrawerTooltipOverlayInsets: Equatable {
    let contextTop: CGFloat
    let weeklyBottom: CGFloat
    let sessionTopCompact: CGFloat
    let sessionTopWithDerived: CGFloat
    let todayTop: CGFloat

    static let classicDrawer = DrawerTooltipOverlayInsets(
        contextTop: 110,
        weeklyBottom: 34,
        sessionTopCompact: 12,
        sessionTopWithDerived: 8,
        todayTop: 12
    )

    static func unifiedPanel(pinned: Bool, headerHeight: CGFloat) -> DrawerTooltipOverlayInsets {
        if pinned {
            let belowHeader = max(44, headerHeight + 24)
            return DrawerTooltipOverlayInsets(
                contextTop: belowHeader + 78,
                weeklyBottom: 14,
                sessionTopCompact: belowHeader,
                sessionTopWithDerived: belowHeader,
                todayTop: belowHeader
            )
        }
        return DrawerTooltipOverlayInsets(
            contextTop: 94,
            weeklyBottom: max(46, headerHeight + 22),
            sessionTopCompact: 12,
            sessionTopWithDerived: 8,
            todayTop: 12
        )
    }
}

/// 抽屉明细浮层共用的悬停状态控制器（供经典抽屉与合一面板复用，零轮询 Timer）
@MainActor @Observable
final class DrawerTooltipHoverController {
    var hoveredContextCategory: ContextCompositionCategory?
    var isContextTrackHovered = false
    private(set) var machine = DrawerTooltipHoverStateMachine()
    @ObservationIgnored private var dismissTask: Task<Void, Never>?

    var activeTooltip: DrawerTooltipKind? { machine.activeTooltip }

    var hoverState: DrawerTooltipHoverState {
        DrawerTooltipHoverState(
            activeTooltip: machine.activeTooltip,
            hoveredContextCategory: hoveredContextCategory,
            onCardHover: { [weak self] kind, isHovered in
                self?.handleCardHover(kind, isHovered: isHovered)
            }
        )
    }

    var contextCategoryBinding: Binding<ContextCompositionCategory?> {
        Binding(
            get: { [weak self] in self?.hoveredContextCategory },
            set: { [weak self] next in
                guard let self else { return }
                self.hoveredContextCategory = next
                self.syncContextTriggerHover()
            }
        )
    }

    var contextTrackBinding: Binding<Bool> {
        Binding(
            get: { [weak self] in self?.isContextTrackHovered ?? false },
            set: { [weak self] next in
                guard let self else { return }
                self.isContextTrackHovered = next
                self.syncContextTriggerHover()
            }
        )
    }

    func triggerBinding(for kind: DrawerTooltipKind) -> Binding<Bool> {
        Binding(
            get: { [weak self] in self?.machine.activeTooltip == kind },
            set: { [weak self] isHovered in self?.handleTriggerHover(kind, isHovered: isHovered) }
        )
    }

    func handleTriggerHover(_ kind: DrawerTooltipKind, isHovered: Bool) {
        applyCommand(machine.setTriggerHovered(kind, isHovered: isHovered))
    }

    func handleCardHover(_ kind: DrawerTooltipKind, isHovered: Bool) {
        applyCommand(machine.setCardHovered(kind, isHovered: isHovered))
    }

    func reset() {
        dismissTask?.cancel()
        dismissTask = nil
        isContextTrackHovered = false
        hoveredContextCategory = nil
        machine.reset()
    }

    private func syncContextTriggerHover() {
        handleTriggerHover(.context, isHovered: isContextTrackHovered || hoveredContextCategory != nil)
    }

    private func applyCommand(_ command: DrawerTooltipHoverCommand) {
        switch command {
        case .none:
            break
        case .cancelPendingDismiss:
            dismissTask?.cancel()
            dismissTask = nil
        case let .scheduleDismiss(generation, delaySec):
            dismissTask?.cancel()
            dismissTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(delaySec * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                _ = self.machine.fireScheduledDismiss(generation: generation)
            }
        }
    }
}

/// 抽屉内部四类悬停明细玻璃浮层与玻璃壳体修饰扩展
extension View {
    func applyDrawerTooltipOverlays(
        drawerModel: ComposerStatusBarDrawerModel,
        isPresented: Bool,
        isDarkBackdrop: Bool,
        hover: DrawerTooltipHoverState,
        insets: DrawerTooltipOverlayInsets = .classicDrawer
    ) -> some View {
        self
            .overlay(alignment: .topLeading) {
                contextTooltipOverlay(
                    drawerModel: drawerModel,
                    isPresented: isPresented,
                    isDarkBackdrop: isDarkBackdrop,
                    hover: hover,
                    topInset: insets.contextTop
                )
            }
            .overlay(alignment: .bottomLeading) {
                weeklyTooltipOverlay(
                    drawerModel: drawerModel,
                    isPresented: isPresented,
                    isDarkBackdrop: isDarkBackdrop,
                    hover: hover,
                    bottomInset: insets.weeklyBottom
                )
            }
            .overlay(alignment: .topTrailing) {
                sessionTooltipOverlay(
                    drawerModel: drawerModel,
                    isPresented: isPresented,
                    isDarkBackdrop: isDarkBackdrop,
                    hover: hover,
                    insets: insets
                )
            }
            .overlay(alignment: .topTrailing) {
                todayTooltipOverlay(
                    drawerModel: drawerModel,
                    isPresented: isPresented,
                    isDarkBackdrop: isDarkBackdrop,
                    hover: hover,
                    topInset: insets.todayTop
                )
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

    private func interactiveTooltipCard<Card: View>(
        kind: DrawerTooltipKind,
        onCardHover: @escaping (DrawerTooltipKind, Bool) -> Void,
        @ViewBuilder content: () -> Card
    ) -> some View {
        content()
            .background(DrawerTooltipCardHoverTracker { hovering in
                onCardHover(kind, hovering)
            })
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .onTapGesture {}
    }

    @ViewBuilder
    private func contextTooltipOverlay(
        drawerModel: ComposerStatusBarDrawerModel,
        isPresented: Bool,
        isDarkBackdrop: Bool,
        hover: DrawerTooltipHoverState,
        topInset: CGFloat
    ) -> some View {
        if isPresented,
           drawerModel.context.hasComposition,
           hover.activeTooltip == .context {
            interactiveTooltipCard(kind: .context, onCardHover: hover.onCardHover) {
                ComposerStatusBarContextTooltipCard(
                    context: drawerModel.context,
                    hoveredCategory: hover.hoveredContextCategory,
                    isDarkBackdrop: isDarkBackdrop
                )
            }
            .padding(.top, topInset)
            .padding(.horizontal, 14)
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private func weeklyTooltipOverlay(
        drawerModel: ComposerStatusBarDrawerModel,
        isPresented: Bool,
        isDarkBackdrop: Bool,
        hover: DrawerTooltipHoverState,
        bottomInset: CGFloat
    ) -> some View {
        if isPresented,
           let weeklyCycle = drawerModel.quotaWeekly.weeklyCycle,
           hover.activeTooltip == .weekly {
            interactiveTooltipCard(kind: .weekly, onCardHover: hover.onCardHover) {
                ComposerStatusBarWeeklyTooltipCard(
                    cycle: weeklyCycle,
                    tone: drawerModel.quotaWeekly.tone,
                    hasNo5hLimit: drawerModel.omits5hQuotaColumn,
                    isDarkBackdrop: isDarkBackdrop
                )
            }
            .padding(.bottom, bottomInset)
            .padding(.leading, 14)
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private func sessionTooltipOverlay(
        drawerModel: ComposerStatusBarDrawerModel,
        isPresented: Bool,
        isDarkBackdrop: Bool,
        hover: DrawerTooltipHoverState,
        insets: DrawerTooltipOverlayInsets
    ) -> some View {
        if isPresented, drawerModel.session.hasData, hover.activeTooltip == .session {
            let hasDerived = drawerModel.session.hasDerivedChildren
            let maxVisible = drawerModel.contextDiagnostics != nil ? 5 : 3
            interactiveTooltipCard(kind: .session, onCardHover: hover.onCardHover) {
                ComposerStatusBarSessionTooltipCard(
                    session: drawerModel.session,
                    isDarkBackdrop: isDarkBackdrop,
                    maxVisibleDerivedCount: maxVisible
                )
            }
            .padding(.top, hasDerived ? insets.sessionTopWithDerived : insets.sessionTopCompact)
            .padding(.trailing, 14)
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private func todayTooltipOverlay(
        drawerModel: ComposerStatusBarDrawerModel,
        isPresented: Bool,
        isDarkBackdrop: Bool,
        hover: DrawerTooltipHoverState,
        topInset: CGFloat
    ) -> some View {
        if isPresented, drawerModel.today.hasAnyDisplayData, hover.activeTooltip == .today {
            interactiveTooltipCard(kind: .today, onCardHover: hover.onCardHover) {
                ComposerStatusBarTodayTooltipCard(
                    today: drawerModel.today,
                    isDarkBackdrop: isDarkBackdrop
                )
            }
            .padding(.top, topInset)
            .padding(.trailing, 14)
            .transition(.opacity)
        }
    }
}

/// 弥补 SwiftUI `.onHover` 在浮窗刚盖住静止鼠标时不自动触发进入事件的缺陷，确保大浮窗内部移动及悬停稳定不误关
private struct DrawerTooltipCardHoverTracker: NSViewRepresentable {
    let onHoverChange: (Bool) -> Void

    func makeNSView(context: Context) -> TrackingNSView {
        let view = TrackingNSView()
        view.onHoverChange = onHoverChange
        return view
    }

    func updateNSView(_ nsView: TrackingNSView, context: Context) {
        nsView.onHoverChange = onHoverChange
        nsView.syncCurrentPointerPresence(asyncNotify: true)
    }

    final class TrackingNSView: NSView {
        var onHoverChange: ((Bool) -> Void)?
        private var trackingArea: NSTrackingArea?
        private var lastReportedHover: Bool?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil {
                syncCurrentPointerPresence(asyncNotify: true)
            }
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingArea {
                removeTrackingArea(trackingArea)
            }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingArea = area
            syncCurrentPointerPresence(asyncNotify: true)
        }

        override func mouseEntered(with event: NSEvent) {
            super.mouseEntered(with: event)
            reportHover(true)
        }

        override func mouseExited(with event: NSEvent) {
            super.mouseExited(with: event)
            reportHover(false)
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        func syncCurrentPointerPresence(asyncNotify: Bool) {
            guard let window, window.isVisible else { return }
            let localPoint = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            // 仅在指针已处于浮窗范围内时主动补报 true；离开由 mouseExited 精确触发避免闪跳
            guard bounds.contains(localPoint) else { return }
            guard lastReportedHover != true else { return }
            lastReportedHover = true
            let callback = onHoverChange
            if asyncNotify {
                DispatchQueue.main.async {
                    callback?(true)
                }
            } else {
                callback?(true)
            }
        }

        private func reportHover(_ hovered: Bool) {
            guard lastReportedHover != hovered else { return }
            lastReportedHover = hovered
            onHoverChange?(hovered)
        }
    }
}
