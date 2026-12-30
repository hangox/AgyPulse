import AgyPulseCore
import SwiftUI

/// 真 macOS 26/27 原生 Liquid Glass 展开详情大面板（观察域严格拆分为顶栏 / 滚动切片体 / Toast 浮层，滚动全程零无效重绘）
public struct PopoverHUDView: View {
    public let viewModel: OverlayViewModel

    @State private var scrollHoverCoordinator = TimelineScrollHoverCoordinator()

    public init(viewModel: OverlayViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        let isDark = viewModel.resolvedDarkBackdrop
        let hudScale = CGFloat(viewModel.hudScale)
        let baseWidth = DockAnchorCalculator.expandedHudSize.width
        let baseHeight = CGFloat(DropletDisplayPreferences.clampHudHeight(viewModel.hudHeight))
        let scaledSize = DockAnchorCalculator.scaledHudSize(
            for: viewModel.hudScale,
            baseHeight: viewModel.hudHeight
        )

        VStack(spacing: 12) {
            PopoverHUDHeaderView(viewModel: viewModel, isDark: isDark)

            PopoverHUDScrollBodyView(
                viewModel: viewModel,
                isDark: isDark,
                scrollHoverCoordinator: scrollHoverCoordinator
            )
        }
        .id(viewModel.languageRevision)
        .padding(14)
        .frame(
            width: baseWidth,
            height: baseHeight
        )
        .overlay(alignment: .bottom) {
            PopoverHUDToastOverlay(viewModel: viewModel, isDark: isDark)
        }
        .scaleEffect(hudScale, anchor: .topLeading)
        .frame(width: scaledSize.width, height: scaledSize.height, alignment: .topLeading)
        .liquidGlassPanel(cornerRadius: 26 * hudScale, isDarkBackdrop: isDark)
        .environment(\.liquidGlassIntensity, viewModel.dropletPreferences.glassIntensity)
        .environment(\.colorScheme, isDark ? .dark : .light)
    }
}

// MARK: - 独立观察域滚动体与卡片切片容器

private struct PopoverHUDScrollBodyView: View {
    let viewModel: OverlayViewModel
    let isDark: Bool
    let scrollHoverCoordinator: TimelineScrollHoverCoordinator

    var body: some View {
        if viewModel.timelineCache.loading {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            scrollContent
        }
    }

    private var scrollContent: some View {
        let timeline = viewModel.timelineRenderState

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 0) {
                HUDHeroSliceContainer(viewModel: viewModel, isDark: isDark)
                    .padding(.bottom, 10)

                HUDUpdatePromptSliceContainer(isDark: isDark)

                if viewModel.effectiveDiskWriteSummary.level != .none {
                    HUDDiskWriteAlertSliceContainer(viewModel: viewModel, isDark: isDark)
                        .padding(.bottom, 10)
                }

                if viewModel.effectiveAuditSummary.level != .none {
                    HUDAuditAlertSliceContainer(viewModel: viewModel, isDark: isDark)
                        .padding(.bottom, 10)
                }

                SpeedTrendSliceContainer(viewModel: viewModel, isDark: isDark)
                    .padding(.bottom, 10)

                QuotaSliceContainer(viewModel: viewModel, isDark: isDark)
                    .padding(.bottom, 10)

                TimelineWellHeaderSlice(state: timeline, isDarkBackdrop: isDark)
                    .equatable()

                if !timeline.items.isEmpty {
                    TimelineVirtualRowsView(
                        items: timeline.items,
                        showModelTag: timeline.showModelTag,
                        isDarkBackdrop: isDark,
                        scrollHoverCoordinator: scrollHoverCoordinator,
                        onCopyPayload: { payload in
                            viewModel.copyStringToPasteboard(payload, toastLabel: "Toast · Copied")
                        },
                        onLoadMore: { userInitiated in
                            viewModel.loadMoreStepsIfNeeded(userInitiated: userInitiated)
                        }
                    )

                    TimelinePaginationFooterContainer(
                        viewModel: viewModel,
                        pagination: timeline.pagination,
                        isDark: isDark
                    )
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 16)
            .enableSmoothWheelScroll { scrolling in
                scrollHoverCoordinator.setScrolling(scrolling)
            }
        }
        // 方案 A：使用纯硬件裁剪代替整块渐变 .mask，彻底消除滚动期间每帧全视口离屏合成
        .clipped()
        .observeScrollActivity { scrolling in
            scrollHoverCoordinator.setScrolling(scrolling)
        }
    }
}

private struct HUDHeroSliceContainer: View {
    let viewModel: OverlayViewModel
    let isDark: Bool

    var body: some View {
        HUDHeroMetricsCardView(
            slice: viewModel.hudHeroSlice,
            isDarkBackdrop: isDark
        )
        .equatable()
    }
}

private struct HUDUpdatePromptSliceContainer: View {
    let isDark: Bool

    var body: some View {
        if let prompt = AppUpdateManager.shared.inlineUpdatePrompt {
            HUDUpdatePromptBannerView(
                prompt: prompt,
                isDarkBackdrop: isDark,
                onInstall: { AppCoordinator.shared.checkForUpdates() },
                onDismiss: { AppUpdateManager.shared.dismissInlineUpdatePrompt() }
            )
            .padding(.bottom, 10)
        }
    }
}

struct HUDAuditAlertSliceContainer: View {
    let viewModel: OverlayViewModel
    let isDark: Bool

    var body: some View {
        HUDAuditAlertCardView(
            summary: viewModel.effectiveAuditSummary,
            isExpanded: viewModel.isAuditCardExpandedInHUD,
            isDarkBackdrop: isDark,
            onToggleExpand: { viewModel.toggleAuditCardExpandedInHUD() },
            onToggleMute: { viewModel.toggleMuteAuditAlertForCurrentSession() }
        )
        .equatable()
    }
}

struct HUDDiskWriteAlertSliceContainer: View {
    let viewModel: OverlayViewModel
    let isDark: Bool

    var body: some View {
        HUDDiskWriteAlertCardView(
            summary: viewModel.effectiveDiskWriteSummary,
            isExpanded: viewModel.isDiskWriteCardExpandedInHUD,
            isDarkBackdrop: isDark,
            onToggleExpand: { viewModel.toggleDiskWriteCardExpandedInHUD() },
            onRevealLog: { viewModel.revealSuspectDiskWriteLogInFinder() },
            onSnooze: { viewModel.snoozeDiskWriteAlert() }
        )
        .equatable()
    }
}

struct SpeedTrendSliceContainer: View {
    let viewModel: OverlayViewModel
    let isDark: Bool

    var body: some View {
        let slice = viewModel.hudTrendSlice
        SpeedTrendChartView(
            trendSteps: slice.trendSteps,
            modelsUsed: slice.modelsUsed,
            isOrchestrator: slice.isOrchestrator,
            isDarkBackdrop: isDark
        )
        .equatable()
    }
}

private struct QuotaSliceContainer: View {
    let viewModel: OverlayViewModel
    let isDark: Bool

    var body: some View {
        QuotaSectionView(
            quotas: viewModel.hudQuotas,
            showQuotaDecimals: viewModel.dropletPreferences.showQuotaDecimals,
            isDarkBackdrop: isDark
        )
        .equatable()
    }
}

private struct TimelinePaginationFooterContainer: View {
    let viewModel: OverlayViewModel
    let pagination: TimelinePaginationState
    let isDark: Bool

    var body: some View {
        TimelineWellFooterSlice(
            pagination: pagination,
            isLoadingMore: viewModel.isLoadingMoreSteps,
            isDarkBackdrop: isDark
        ) { userInitiated in
            viewModel.loadMoreStepsIfNeeded(userInitiated: userInitiated)
        }
        .equatable()
    }
}

private struct PopoverHUDToastOverlay: View {
    let viewModel: OverlayViewModel
    let isDark: Bool

    var body: some View {
        if let toast = viewModel.stateMachine.toastMessage {
            CopiedToastView(message: toast, isDarkBackdrop: isDark)
                .padding(.bottom, SemanticTokens.space12)
                .transition(.scale(scale: 0.92).combined(with: .opacity))
        }
    }
}
