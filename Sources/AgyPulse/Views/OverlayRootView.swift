import AgyPulseCore
import AppKit
import SwiftUI

/// SwiftUI 命名空间内测得的单个可见可交互区块
struct MeasuredHitZone: Equatable {
    enum Role: Equatable {
        case anchor
        case overlay
    }

    let role: Role
    let swiftUIRect: CGRect
}

/// 汇总固定包络内所有可见交互矩形的 PreferenceKey
private struct InteractiveHitZonesPreferenceKey: PreferenceKey {
    static let defaultValue: [MeasuredHitZone] = []

    static func reduce(value: inout [MeasuredHitZone], nextValue: () -> [MeasuredHitZone]) {
        value.append(contentsOf: nextValue())
    }
}

/// 上报水滴头顶浮层卡片在 OverlayRoot 坐标系中的实时矩形（用于窄屏鼠标靠近自动淡出避让）
private struct TaskHintFramePreferenceKey: PreferenceKey {
    static let defaultValue: CGRect? = nil

    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        if let next = nextValue() {
            value = next
        }
    }
}

extension View {
    /// 采集当前视图在 `"OverlayRoot"` 坐标系（左上角原点）下的矩形并上报给穿透层
    func reportInteractiveHitZone(role: MeasuredHitZone.Role) -> some View {
        background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: InteractiveHitZonesPreferenceKey.self,
                    value: [
                        MeasuredHitZone(
                            role: role,
                            swiftUIRect: proxy.frame(in: .named(OverlayRootView.coordinateSpaceName))
                        ),
                    ]
                )
            }
        )
    }
}

private extension View {
    /// 为支持的系统绑定原生 Liquid Glass 同容器形变 ID
    @ViewBuilder
    func applyMorphGlassID(_ id: String, in namespace: Namespace.ID) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffectID(id, in: namespace)
        } else {
            self
        }
    }
}

/// 固定 `440×600` 包络内的纯水滴直达大块根视图（负责象限翻转对齐、120Hz 物理弹簧与原生 Liquid Glass 同容器形变）
public struct OverlayRootView: View {
    public static let coordinateSpaceName = "OverlayRoot"
    private static let hoverBridgeHeight: CGFloat = 8

    public let viewModel: OverlayViewModel
    public let hostWindowID: Int?
    @ObservedObject private var panelController: FloatingPanelController

    @Namespace private var morphNamespace
    @State private var dragStartMouseScreenPoint: CGPoint?
    @State private var lastDragScreenDelta: CGPoint = .zero

    public init(
        viewModel: OverlayViewModel,
        hostWindowID: Int? = nil,
        panelController: FloatingPanelController? = nil
    ) {
        self.viewModel = viewModel
        self.hostWindowID = hostWindowID
        self.panelController = panelController
            ?? hostWindowID.flatMap { viewModel.panelControllers[$0] }
            ?? viewModel.panelController
            ?? FloatingPanelController(anchorStore: viewModel.anchorStore, initialState: viewModel.stateMachine) {
                EmptyView()
            }
    }

    public var body: some View {
        let hudScale = viewModel.hudScale
        let hudHeight = viewModel.hudHeight
        let envelopeSize = DockAnchorCalculator.panelEnvelopeSize(forHudScale: hudScale, hudHeight: hudHeight)
        let direction = viewModel.expandDirection

        ZStack(alignment: stackAlignment(for: direction)) {
            Color.clear
            morphingContainerContent(direction: direction)
            taskHintOverlay(direction: direction)
            auditAlertOverlay(direction: direction)
        }
        .environment(\.liquidGlassIntensity, viewModel.dropletPreferences.glassIntensity)
        .environment(\.colorScheme, viewModel.resolvedDarkBackdrop ? .dark : .light)
        .focusEffectDisabled(true)
        .frame(width: envelopeSize.width, height: envelopeSize.height)
        .coordinateSpace(name: Self.coordinateSpaceName)
        .onPreferenceChange(InteractiveHitZonesPreferenceKey.self) { zones in
            let allSwiftUIRects = zones.map(\.swiftUIRect)
            let anchorRect = zones.first { $0.role == .anchor }?.swiftUIRect
            viewModel.updateMeasuredSwiftUIHitRects(
                interactiveSwiftUIRects: allSwiftUIRects,
                anchorSwiftUIRect: anchorRect,
                containerHeight: envelopeSize.height,
                forHostWindowID: hostWindowID
            )
        }
        .onPreferenceChange(TaskHintFramePreferenceKey.self) { taskHintRect in
            viewModel.updateMeasuredTaskHintSwiftUIRect(
                taskHintRect,
                containerHeight: envelopeSize.height
            )
        }
    }

    @ViewBuilder
    private func morphingContainerContent(direction: HUDExpandDirection) -> some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 16) {
                layoutColumn(direction: direction)
            }
        } else {
            layoutColumn(direction: direction)
        }
    }

    private func layoutColumn(direction: HUDExpandDirection) -> some View {
        VStack(alignment: horizontalAlignment(for: direction), spacing: 0) {
            if growsUpward(direction) {
                toastSlot
                floatingCardSlot(direction: direction)
                hoverBridgeSlot
                anchorBarSlot
            } else {
                anchorBarSlot
                hoverBridgeSlot
                floatingCardSlot(direction: direction)
                toastSlot
            }
        }
        .padding(DockAnchorCalculator.panelShadowBleed)
    }

    // MARK: - 水滴头顶极简任务微条浮层（独立于 GlassEffectContainer 避免粘连且全穿透）

    @ViewBuilder
    private func taskHintOverlay(direction: HUDExpandDirection) -> some View {
        if !panelController.stateMachine.isExpanded,
           viewModel.isInteractiveHost(forHostWindowID: hostWindowID),
           !viewModel.shouldShowDropletAuditPopup,
           panelController.stateMachine.toastMessage == nil,
           let hint = viewModel.displayedTaskHint {
            let upward = growsUpward(direction)
            let anchorTrailing = horizontalAlignment(for: direction) == .trailing
            let bleed = DockAnchorCalculator.panelShadowBleed
            let verticalOffset = bleed + DockAnchorCalculator.miniDotSize.height + 6

            let hasRecapPayload = hint.recapPayload != nil

            DropletTaskHintPillView(
                hint: hint,
                isDarkBackdrop: viewModel.resolvedDarkBackdrop,
                layoutSpec: viewModel.taskHintLayoutSpec,
                isGhosted: viewModel.shouldGhostTaskHint,
                onDismissRecap: hasRecapPayload ? { viewModel.dismissDisplayedRecapHint() } : nil
            )
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: TaskHintFramePreferenceKey.self,
                        value: proxy.frame(in: .named(OverlayRootView.coordinateSpaceName))
                    )
                }
            )
            .padding(.leading, anchorTrailing ? 0 : bleed)
            .padding(.trailing, anchorTrailing ? bleed : 0)
            .padding(.top, upward ? 0 : verticalOffset)
            .padding(.bottom, upward ? verticalOffset : 0)
            .transition(.opacity.combined(with: .offset(y: upward ? 3 : -3)))
            .allowsHitTesting(hasRecapPayload)
        }
    }

    // MARK: - 水滴上方后台安检高耗警示卡（零焦点可点击，周围空白穿透）

    @ViewBuilder
    private func auditAlertOverlay(direction: HUDExpandDirection) -> some View {
        if viewModel.isInteractiveHost(forHostWindowID: hostWindowID),
           viewModel.shouldShowDropletAuditPopup,
           panelController.stateMachine.toastMessage == nil {
            let upward = growsUpward(direction)
            let anchorTrailing = horizontalAlignment(for: direction) == .trailing
            let bleed = DockAnchorCalculator.panelShadowBleed
            let verticalOffset = bleed + DockAnchorCalculator.miniDotSize.height + 10

            DropletAuditAlertCardView(
                summary: viewModel.effectiveAuditSummary,
                isDarkBackdrop: viewModel.resolvedDarkBackdrop,
                onViewDetails: { viewModel.openAuditDetailsFromDropletPopup() },
                onMuteSession: { viewModel.muteAuditAlertForCurrentSession() }
            )
            .reportInteractiveHitZone(role: .overlay)
            .padding(.leading, anchorTrailing ? 0 : bleed)
            .padding(.trailing, anchorTrailing ? bleed : 0)
            .padding(.top, upward ? 0 : verticalOffset)
            .padding(.bottom, upward ? verticalOffset : 0)
            .transition(.scale(scale: 0.96).combined(with: .opacity))
        }
    }

    // MARK: - 3 态子槽位组装（Toast / 完整详情大面板 / Hover Bridge / 42×42 3D 水滴）

    @ViewBuilder
    private var toastSlot: some View {
        // 展开态下 Toast 已作为 PopoverHUDView 内部底部浮层展示，不额外撑高外层 VStack 防止溢出裁切
        if !panelController.stateMachine.isExpanded, let toast = panelController.stateMachine.toastMessage {
            CopiedToastView(message: toast, isDarkBackdrop: viewModel.resolvedDarkBackdrop)
                .reportInteractiveHitZone(role: .overlay)
                .padding(.vertical, SemanticTokens.space6)
                .transition(.scale(scale: 0.92).combined(with: .opacity))
        }
    }

    @ViewBuilder
    private func floatingCardSlot(direction: HUDExpandDirection) -> some View {
        let anchorUnit = OverlayAnimationPolicy.scaleAnchor(for: direction)
        let hudScale = viewModel.hudScale
        let hudHeight = viewModel.hudHeight
        let scaledHud = DockAnchorCalculator.scaledHudSize(for: hudScale, baseHeight: hudHeight)
        switch panelController.stateMachine.phase {
        case .miniDot:
            EmptyView()
        case .expandedTransient, .expandedPinned:
            PopoverHUDView(viewModel: viewModel)
                .frame(width: scaledHud.width, height: scaledHud.height)
                .overlay {
                    hudResizeOverlays(direction: direction, hudScale: hudScale, hudHeight: hudHeight)
                }
                .matchedGeometryEffect(id: "hudCardSurface", in: morphNamespace)
                .applyMorphGlassID("hudCardSurface", in: morphNamespace)
                .reportInteractiveHitZone(role: .overlay)
                .transition(
                    .scale(scale: 0.94, anchor: anchorUnit).combined(with: .opacity)
                )
        }
    }

    private func hudResizeOverlays(
        direction: HUDExpandDirection,
        hudScale: Double,
        hudHeight: Double
    ) -> some View {
        ZStack {
            HudCornerResizeHandleView(
                direction: direction,
                isDarkBackdrop: viewModel.resolvedDarkBackdrop,
                currentScale: hudScale,
                isExternallyHovered: viewModel.hoveredResizeZone == .corner(direction),
                callbacks: HudCornerResizeCallbacks(
                    onBeginResize: { viewModel.beginHudResize(zone: .corner(direction)) },
                    onUpdateResize: { startScale, delta in
                        viewModel.updateHudResize(startScale: startScale, screenDelta: delta)
                    },
                    onEndResize: { viewModel.endHudResize() },
                    onResetScale: { viewModel.resetHudScale() }
                )
            )
            HudVerticalResizeHandleView(
                direction: direction,
                isDarkBackdrop: viewModel.resolvedDarkBackdrop,
                currentHeight: hudHeight,
                isExternallyHovered: viewModel.hoveredResizeZone == .verticalEdge(direction),
                callbacks: HudVerticalResizeCallbacks(
                    onBeginResize: { viewModel.beginHudResize(zone: .verticalEdge(direction)) },
                    onUpdateResize: { startHeight, deltaY in
                        viewModel.updateHudHeightResize(startHeight: startHeight, screenDeltaY: deltaY)
                    },
                    onEndResize: { viewModel.endHudResize() },
                    onResetHeight: { viewModel.resetHudHeight() }
                )
            )
        }
    }

    /// 位于水滴与上方/下方大面板之间的透明可命中悬停桥接区，杜绝鼠标跨越 8pt 间隙时误判移出闪烁
    @ViewBuilder
    private var hoverBridgeSlot: some View {
        if panelController.stateMachine.isExpanded {
            let scaledHud = DockAnchorCalculator.scaledHudSize(
                for: viewModel.hudScale,
                baseHeight: viewModel.hudHeight
            )
            Color.clear
                .contentShape(Rectangle())
                .frame(
                    width: scaledHud.width,
                    height: Self.hoverBridgeHeight
                )
                .reportInteractiveHitZone(role: .overlay)
        }
    }

    @ViewBuilder
    private var anchorBarSlot: some View {
        // 防呆铁律：严禁在此对 MiniDotView 挂 .id(conversationId)，否则切会话会销毁并重建 macOS 27 SDFLayer 造成闪白/闪黑
        MiniDotView(
            display: viewModel.miniDotDisplay,
            isDarkBackdrop: viewModel.resolvedDarkBackdrop,
            hairlineWidth: CGFloat(viewModel.dropletPreferences.outerHairlineWidth),
            ringGlowStyle: viewModel.dropletPreferences.ringGlowStyle,
            switchAnimationStyle: viewModel.dropletPreferences.sessionSwitchAnimationStyle,
            sessionSwitchToken: viewModel.sessionSwitchToken
        )
        .matchedGeometryEffect(id: "anchorPillMorph", in: morphNamespace)
        .applyMorphGlassID("anchorPillMorph", in: morphNamespace)
        .contentShape(Circle())
        .reportInteractiveHitZone(role: .anchor)
        .gesture(anchorDragAndClickGesture)
    }
}

private extension OverlayRootView {
    // MARK: - 基于全局屏幕鼠标坐标的零回授抖动拖拽与单击手势

    var anchorDragAndClickGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { _ in
                let mouseScreen = NSEvent.mouseLocation
                if dragStartMouseScreenPoint == nil {
                    dragStartMouseScreenPoint = mouseScreen
                    lastDragScreenDelta = .zero
                    viewModel.beginDrag(forHostWindowID: hostWindowID)
                }
                guard let startScreen = dragStartMouseScreenPoint else { return }
                let delta = CGPoint(
                    x: mouseScreen.x - startScreen.x,
                    y: mouseScreen.y - startScreen.y
                )
                lastDragScreenDelta = delta
                viewModel.updateDrag(screenDelta: delta, forHostWindowID: hostWindowID)
            }
            .onEnded { _ in
                // 仅沿用最后一次 .onChanged 的拖拽位移结算，避免三指拖移延迟 leftMouseUp 或松手甩鼠标时光标已移开导致球被拉走
                let finalDelta = lastDragScreenDelta
                let currentEvent = NSApp.currentEvent
                let clickCount = currentEvent?.type == .leftMouseUp ? currentEvent?.clickCount : nil
                dragStartMouseScreenPoint = nil
                lastDragScreenDelta = .zero
                viewModel.endDrag(screenDelta: finalDelta, clickCount: clickCount, forHostWindowID: hostWindowID)
            }
    }
    // MARK: - 四角生长方向布局对齐映射

    func growsUpward(_ direction: HUDExpandDirection) -> Bool {
        direction == .topLeft || direction == .topRight
    }

    func stackAlignment(for direction: HUDExpandDirection) -> Alignment {
        switch direction {
        case .topLeft:
            return .bottomTrailing
        case .topRight:
            return .bottomLeading
        case .bottomLeft:
            return .topTrailing
        case .bottomRight:
            return .topLeading
        }
    }

    func horizontalAlignment(for direction: HUDExpandDirection) -> HorizontalAlignment {
        switch direction {
        case .topLeft, .bottomLeft:
            return .trailing
        case .topRight, .bottomRight:
            return .leading
        }
    }
}
