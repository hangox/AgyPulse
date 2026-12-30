import AgyPulseCore
import AppKit
import SwiftUI

extension CompanionModePolicy.Tab {
    var title: String {
        switch self {
        case .overview: L10n.tr("概览", en: "Overview")
        case .steps: L10n.tr("步骤详情", en: "Steps")
        }
    }
}

extension UnifiedBarSurface {
    func drawerModel(_ viewModel: OverlayViewModel) -> ComposerStatusBarDrawerModel {
        host == .codex ? CodexCompanionCoordinator.shared.drawerModel(forHostWindowID: id)
            : viewModel.statusBarDrawerModel(forHostWindowID: id)
    }
}

/// 两种承载位置共用内容树，按页订阅。时间轴不读取活动计时与配额。
struct UnifiedPanel: View {
    let viewModel: OverlayViewModel
    let surface: UnifiedBarSurface
    let pinned: Bool
    var panelWidth: CGFloat?
    @State private var headerHeight: CGFloat = 26
    @State private var tooltipHover = DrawerTooltipHoverController()

    private var panelChromeHeight: CGFloat {
        headerHeight + 1 + 18 + (pinned ? 26 : 24) + 4
    }

    var body: some View {
        let baseContent = VStack(spacing: 9) {
            if pinned {
                headerRow
                Divider()
                tabContent
            } else {
                tabContent
                Divider()
                headerRow
            }
        }
        .padding(.horizontal, 13)
        .padding(.top, pinned ? 13 : 14)
        .padding(.bottom, pinned ? 13 : 10)
        .overlay(alignment: .top) {
            if !pinned && (surface.tab == .steps || surface.detail != nil) {
                UnifiedDrawerTopResizeHandleView(surface: surface)
            }
        }

        Group {
            if pinned {
                baseContent.liquidGlassPanel(cornerRadius: 18, isDarkBackdrop: surface.dark)
            } else {
                // 抽屉态使用实时零 .drawingGroup() 轻玻璃壳体，120Hz 伸缩零位图拉伸撕裂
                baseContent.compactUnifiedGlassCard(cornerRadius: 18, isDarkBackdrop: surface.dark)
            }
        }
        // 悬停详情浮层必须挂在玻璃壳体外侧，避免被 tabContent.clipped() 裁切或干扰高度实测
        .overlay {
            UnifiedPanelTooltips(
                model: viewModel, surface: surface, hover: tooltipHover, pinned: pinned, headerHeight: headerHeight
            )
        }
        .onChange(of: surface.tab) { _, next in
            if next != .overview { tooltipHover.reset() }
        }
        .onChange(of: surface.expanded) { _, expanded in
            if !pinned && !expanded { tooltipHover.reset() }
        }
        .onDisappear { tooltipHover.reset() }
        .environment(\.colorScheme, surface.dark ? .dark : .light)
        .environment(\.liquidGlassIntensity, viewModel.resolvedStatusBarPreferences(for: surface.host).glassIntensity)
    }

    private var headerRow: some View {
        UnifiedHeader(viewModel: viewModel, surface: surface, pinned: pinned, panelWidth: panelWidth)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                if abs(headerHeight - height) > 0.5 { headerHeight = height }
            }
    }

    private var tabContent: some View {
        Group {
            switch surface.tab {
            case .overview:
                UnifiedOverview(
                    viewModel: viewModel, surface: surface,
                    pinned: pinned, chromeHeight: panelChromeHeight,
                    tooltipHover: tooltipHover
                )
            case .steps: UnifiedSteps(viewModel: viewModel, surface: surface)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
        .transition(.opacity)
        .animation(.easeInOut(duration: 0.14), value: surface.tab)
    }
}

/// 仅在明细浮层实际可见时订阅抽屉数据，悬停状态变化不重建整块玻璃。
private struct UnifiedPanelTooltips: View {
    let model: OverlayViewModel
    let surface: UnifiedBarSurface
    let hover: DrawerTooltipHoverController
    let pinned: Bool
    let headerHeight: CGFloat

    var body: some View {
        Group {
            if (pinned || surface.expanded) && surface.tab == .overview && hover.activeTooltip != nil {
                Color.clear.allowsHitTesting(false)
                    .applyDrawerTooltipOverlays(
                        drawerModel: surface.drawerModel(model), isPresented: true, isDarkBackdrop: surface.dark,
                        hover: hover.hoverState, insets: .unifiedPanel(pinned: pinned, headerHeight: headerHeight)
                    )
            }
        }
        .animation(.easeOut(duration: 0.14), value: hover.activeTooltip)
        .animation(.easeOut(duration: 0.14), value: hover.hoveredContextCategory)
    }
}

private struct UnifiedHeader: View {
    let viewModel: OverlayViewModel
    let surface: UnifiedBarSurface
    let pinned: Bool
    let panelWidth: CGFloat?
    @State private var start: CGPoint?

    var body: some View {
        let showsTabs = CompanionModePolicy.showsTabSwitcher(for: surface.host)
        let narrow = pinned || (panelWidth.map { $0 < 460 } ?? true)
        VStack(spacing: 5) {
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    let model = surface.drawerModel(viewModel)
                    ComposerStatusBarActivityDotView(
                        activityState: model.header.activityState, motionStyle: .plainLine, isDarkBackdrop: surface.dark, uiScale: 1
                    )
                    Text(model.header.conversationTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(SemanticTokens.textPrimarySpec.color(isDark: surface.dark))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutPriority(0)
                    modelBadge(fallbackLabel: model.header.modelLabel)
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
                .simultaneousGesture(drag)
                HStack(spacing: 6) {
                    if showsTabs && !narrow { tabs }
                    if surface.host == .antigravity && viewModel.recapPreferences.isEnabled {
                        let hostId = viewModel.snapshot(forHostWindowID: surface.id).conversationId
                        let canReplay = viewModel.canReplayLastUnifiedRecap(for: hostId)
                        Button { viewModel.replayLastUnifiedRecap(for: surface) } label: {
                            Image(systemName: "clock.arrow.circlepath").font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(SemanticTokens.textSecondarySpec.color(isDark: surface.dark))
                                .frame(width: 26, height: 26).background(Color.primary.opacity(0.06), in: Circle())
                        }
                        .opacity(canReplay ? 1 : 0.4).disabled(!canReplay).help(L10n.tr("查看上次回顾", en: "Show Last Recap"))
                    }
                    CompanionAppearanceButton(controls: .init(viewModel: viewModel, host: surface.host), isDark: surface.dark)
                    Button { viewModel.toggleUnifiedPin(surface) } label: {
                        Image(systemName: pinned ? "pin.fill" : "pin")
                            .frame(width: 26, height: 26)
                            .background(pinned ? SemanticTokens.accent.opacity(0.22) : Color.primary.opacity(0.06), in: Circle())
                    }
                    .help(pinned ? L10n.tr("取消常驻盯屏", en: "Unpin") : L10n.tr("常驻盯屏", en: "Pin"))
                }
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if showsTabs && narrow {
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    tabs
                }
            }
        }
        .font(.system(size: 12))
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func modelBadge(fallbackLabel: String) -> some View {
        if surface.host == .antigravity {
            let current = viewModel.snapshot(forHostWindowID: surface.id)
            let badge = TelemetryCopyFormatter.headerModelBadge(
                stats: current.stats,
                fallbackModelLabel: current.preselectedModelLabel
            )
            let tooltip = TelemetryCopyFormatter.modelBadgeTooltip(
                stats: current.stats,
                fallbackModelLabel: current.preselectedModelLabel
            )
            HUDModelBadgePill(badge: badge, tooltip: tooltip, isDark: surface.dark)
        } else {
            Text(fallbackLabel)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(SemanticTokens.accentSpec.color(isDark: surface.dark))
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(SemanticTokens.accentSpec.color(isDark: surface.dark).opacity(surface.dark ? 0.14 : 0.08))
                )
        }
    }

    private var tabs: some View {
        HStack(spacing: 1) {
            ForEach(CompanionModePolicy.tabs(for: surface.host), id: \.self) { tab in
                Button {
                    surface.detail = nil
                    surface.tab = tab
                    surface.controller?.updateUnifiedSurface()
                } label: {
                    Text(tab.title).font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(
                            Capsule().fill(tab == surface.tab ? SemanticTokens.accent : .clear)
                        )
                        .foregroundStyle(tab == surface.tab ? Color.white : SemanticTokens.textSecondary)
                }
            }
        }
        .fixedSize()
        .padding(2).background(Color.primary.opacity(0.06), in: Capsule())
        .animation(.easeOut(duration: 0.16), value: surface.tab)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: pinned ? 8 : 24, coordinateSpace: .global).onChanged { _ in
            guard pinned else { return }
            if start == nil {
                start = NSEvent.mouseLocation
                viewModel.beginDrag(forHostWindowID: surface.id)
            }
            viewModel.panelController?.updateAnchorDrag(screenDeltaX: delta.x, screenDeltaY: delta.y)
        }.onEnded { _ in
            if pinned {
                viewModel.panelController?.endAnchorDrag(screenDeltaX: delta.x, screenDeltaY: delta.y, clickCount: 1)
                start = nil
            } else {
                viewModel.toggleUnifiedPin(surface, releasePoint: NSEvent.mouseLocation)
            }
        }
    }

    private var delta: CGPoint {
        let point = NSEvent.mouseLocation
        guard let start else { return .zero }
        return CGPoint(x: point.x - start.x, y: point.y - start.y)
    }
}

private struct UnifiedOverview: View {
    let viewModel: OverlayViewModel
    let surface: UnifiedBarSurface
    let pinned: Bool
    let chromeHeight: CGFloat
    let tooltipHover: DrawerTooltipHoverController
    @State private var measuredContentHeight: CGFloat = 0

    var body: some View {
        let model = surface.drawerModel(viewModel)
        let dark = surface.dark
        let content = overviewContent(model: model, dark: dark)
        if pinned || surface.overviewContentExceedsRoom {
            ScrollView(.vertical, showsIndicators: false) {
                content.enableSmoothWheelScroll()
            }
            .scrollIndicators(.hidden)
        } else {
            content
        }
    }

    private func overviewContent(model: ComposerStatusBarDrawerModel, dark: Bool) -> some View {
        VStack(spacing: 11) {
            if surface.detail == .disk {
                HUDDiskWriteAlertSliceContainer(viewModel: viewModel, isDark: dark)
            } else if surface.detail == .audit {
                HUDAuditAlertSliceContainer(viewModel: viewModel, isDark: dark)
            }
            ComposerStatusBarDrawerContextBand(
                context: model.context, isDarkBackdrop: dark,
                hoveredCategory: tooltipHover.contextCategoryBinding,
                isTrackHovered: tooltipHover.contextTrackBinding
            )
            Divider()
            ComposerStatusBarDrawerSummaryColumns(
                quota5h: model.quota5h, quotaWeekly: model.quotaWeekly, speed: model.speed, session: model.session, today: model.today,
                summaryColumns: .init(shows5hColumn: !model.omits5hQuotaColumn, showsSessionColumn: true, showsTodayColumn: true),
                isDarkBackdrop: dark,
                isSessionHovered: tooltipHover.triggerBinding(for: .session),
                isTodayHovered: tooltipHover.triggerBinding(for: .today),
                isWeeklyHovered: tooltipHover.triggerBinding(for: .weekly),
                adaptiveGrid: true
            )
            if let diagnostics = model.contextDiagnostics {
                Divider()
                ComposerStatusBarDrawerDiagnosticsRow(diagnostics: diagnostics, isDarkBackdrop: dark)
            }
            if let prompt = AppUpdateManager.shared.inlineUpdatePrompt {
                ComposerStatusBarDrawerUpdateRow(
                    prompt: prompt, isDarkBackdrop: dark,
                    onInstall: { viewModel.closeUnifiedPanel(); AppCoordinator.shared.checkForUpdates() },
                    onDismiss: { AppUpdateManager.shared.dismissInlineUpdatePrompt() }
                )
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight in
            measuredContentHeight = contentHeight
            guard !pinned else { return }
            surface.updateMeasuredOverviewHeight(contentHeight + chromeHeight)
        }
        .onChange(of: chromeHeight) { _, nextChrome in
            guard !pinned, measuredContentHeight > 0 else { return }
            surface.updateMeasuredOverviewHeight(measuredContentHeight + nextChrome)
        }
    }
}

private struct UnifiedSteps: View {
    let viewModel: OverlayViewModel
    let surface: UnifiedBarSurface
    @State private var scroll = TimelineScrollHoverCoordinator()

    var body: some View {
        let timeline = viewModel.timelineRenderState
        let trend = viewModel.timelineCache.trend
        if viewModel.timelineCache.loading {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            steps(timeline, trend: trend)
        }
    }

    private func steps(_ timeline: TimelineRenderState, trend: HUDTrendRenderSlice) -> some View {
        VStack(spacing: 10) {
            SpeedTrendChartView(
                trendSteps: trend.trendSteps, modelsUsed: trend.modelsUsed,
                isOrchestrator: trend.isOrchestrator, isDarkBackdrop: surface.dark
            ).equatable()
            ScrollView {
                TimelineSectionView(
                    state: timeline, isLoadingMore: viewModel.isLoadingMoreSteps, isDarkBackdrop: surface.dark,
                    scrollHoverCoordinator: scroll,
                    onCopyPayload: { viewModel.copyStringToPasteboard($0) },
                    onLoadMore: { _ in }
                )
                .enableSmoothWheelScroll { scroll.setScrolling($0) }
            }
            .observeScrollActivity { scroll.setScrolling($0) }
        }
    }
}
