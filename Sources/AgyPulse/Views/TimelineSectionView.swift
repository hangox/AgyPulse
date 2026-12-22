import AgyPulseCore
import SwiftUI

/// 切片化时间轴玻璃槽容器（保留独立调用入口，同时向 PopoverHUDView 提供扁平 LazyVStack 切片组件）
public struct TimelineSectionView: View {
    public let state: TimelineRenderState
    public let isLoadingMore: Bool
    public let isDarkBackdrop: Bool
    public let scrollHoverCoordinator: TimelineScrollHoverCoordinator?
    public let onCopyPayload: (String) -> Void
    public let onLoadMore: (_ userInitiated: Bool) -> Void

    public init(
        state: TimelineRenderState,
        isLoadingMore: Bool,
        isDarkBackdrop: Bool,
        scrollHoverCoordinator: TimelineScrollHoverCoordinator? = nil,
        onCopyPayload: @escaping (String) -> Void,
        onLoadMore: @escaping (_ userInitiated: Bool) -> Void
    ) {
        self.state = state
        self.isLoadingMore = isLoadingMore
        self.isDarkBackdrop = isDarkBackdrop
        self.scrollHoverCoordinator = scrollHoverCoordinator
        self.onCopyPayload = onCopyPayload
        self.onLoadMore = onLoadMore
    }

    /// 兼容旧版直接传 ConversationStatsSnapshot 的构造器
    public init(
        stats: ConversationStatsSnapshot,
        isLoadingMore: Bool,
        isDarkBackdrop: Bool,
        onCopyPayload: @escaping (String) -> Void,
        onLoadMore: @escaping (_ userInitiated: Bool) -> Void
    ) {
        self.state = TimelineRenderState.build(from: stats)
        self.isLoadingMore = isLoadingMore
        self.isDarkBackdrop = isDarkBackdrop
        self.scrollHoverCoordinator = nil
        self.onCopyPayload = onCopyPayload
        self.onLoadMore = onLoadMore
    }

    public var body: some View {
        LazyVStack(spacing: 0) {
            TimelineWellHeaderSlice(state: state, isDarkBackdrop: isDarkBackdrop)

            if !state.items.isEmpty {
                ForEach(state.items) { item in
                    TimelineWellRowSlice(
                        item: item,
                        showModelTag: state.showModelTag,
                        isDarkBackdrop: isDarkBackdrop,
                        scrollHoverCoordinator: scrollHoverCoordinator,
                        onCopyPayload: onCopyPayload,
                        onLoadMore: onLoadMore
                    )
                }

                TimelineWellFooterSlice(
                    pagination: state.pagination,
                    isLoadingMore: isLoadingMore,
                    isDarkBackdrop: isDarkBackdrop,
                    onLoadMore: onLoadMore
                )
            }
        }
    }
}

/// 时间轴玻璃槽顶部圆角帽（含标题栏；列表为空时自动闭合为完整圆角卡片）
struct TimelineWellHeaderSlice: View, Equatable {
    let state: TimelineRenderState
    let isDarkBackdrop: Bool

    nonisolated static func == (lhs: TimelineWellHeaderSlice, rhs: TimelineWellHeaderSlice) -> Bool {
        lhs.state == rhs.state && lhs.isDarkBackdrop == rhs.isDarkBackdrop
    }

    var body: some View {
        let isEmpty = state.items.isEmpty

        VStack(alignment: .leading, spacing: SemanticTokens.space6) {
            HStack {
                Text(L10n.tr("步骤时间轴", en: "Step Timeline"))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(SemanticTokens.textPrimary)
                Spacer()
                Text(state.subtitleText)
                    .font(.system(size: 10, weight: .regular))
                    .foregroundStyle(SemanticTokens.textMuted)
                    .lineLimit(1)
            }
            .padding(.horizontal, SemanticTokens.space4)

            if isEmpty {
                Text(L10n.tr("暂无已完成的模型响应步骤", en: "No completed model steps yet"))
                    .font(.system(size: 11))
                    .foregroundStyle(SemanticTokens.textMuted)
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .center)
            }
        }
        .padding(.horizontal, SemanticTokens.space8)
        .padding(.top, SemanticTokens.space10)
        .padding(.bottom, isEmpty ? SemanticTokens.space10 : SemanticTokens.space6)
        .background {
            if isEmpty {
                TimelineWellCapBackground(edge: .full, cornerRadius: 16, isDarkBackdrop: isDarkBackdrop)
            } else {
                TimelineWellCapBackground(edge: .top, cornerRadius: 16, isDarkBackdrop: isDarkBackdrop)
            }
        }
    }
}

/// 时间轴玻璃槽单步切片（无上下横边，仅左右 0.65pt 微边，规避数千 pt 超高圆角重绘）
struct TimelineWellRowSlice: View, Equatable {
    let item: TimelineRenderItem
    let showModelTag: Bool
    let isDarkBackdrop: Bool
    let scrollHoverCoordinator: TimelineScrollHoverCoordinator?
    let onCopyPayload: (String) -> Void
    let onLoadMore: (_ userInitiated: Bool) -> Void

    nonisolated static func == (lhs: TimelineWellRowSlice, rhs: TimelineWellRowSlice) -> Bool {
        lhs.item == rhs.item
            && lhs.showModelTag == rhs.showModelTag
            && lhs.isDarkBackdrop == rhs.isDarkBackdrop
    }

    var body: some View {
        VStack(spacing: 2) {
            switch item.kind {
            case .userInput:
                TimelineUserInputRowView(
                    item: item,
                    isDarkBackdrop: isDarkBackdrop,
                    scrollHoverCoordinator: scrollHoverCoordinator,
                    onCopyPayload: onCopyPayload
                )
                .equatable()
                .padding(.vertical, 2)
            case .compactStep:
                TimelineCompactRowView(
                    item: item,
                    isDarkBackdrop: isDarkBackdrop,
                    scrollHoverCoordinator: scrollHoverCoordinator,
                    onCopyPayload: onCopyPayload
                )
                .equatable()
                .padding(.vertical, 2)
            case .modelStep:
                TimelineRowView(
                    item: item,
                    showModelTag: showModelTag,
                    isDarkBackdrop: isDarkBackdrop,
                    scrollHoverCoordinator: scrollHoverCoordinator,
                    onCopyPayload: onCopyPayload
                )
                .equatable()
                .onAppear {
                    if item.isPrefetchTrigger {
                        onLoadMore(false)
                    }
                }
            }

            if let transition = item.transitionAfter {
                TimelineTransitionDivider(
                    transition: transition,
                    isDarkBackdrop: isDarkBackdrop
                )
            }
        }
        .padding(.horizontal, SemanticTokens.space8)
        .padding(.bottom, 2)
        .background {
            TimelineWellMiddleBackground(isDarkBackdrop: isDarkBackdrop)
        }
    }
}

/// 时间轴玻璃槽底部圆角封口帽（承载分页哨兵视图或 10pt 底边留白）
struct TimelineWellFooterSlice: View, Equatable {
    let pagination: TimelinePaginationState
    let isLoadingMore: Bool
    let isDarkBackdrop: Bool
    let onLoadMore: (_ userInitiated: Bool) -> Void

    nonisolated static func == (lhs: TimelineWellFooterSlice, rhs: TimelineWellFooterSlice) -> Bool {
        lhs.pagination == rhs.pagination
            && lhs.isLoadingMore == rhs.isLoadingMore
            && lhs.isDarkBackdrop == rhs.isDarkBackdrop
    }

    var body: some View {
        let showsFooterText = pagination.hasMoreSteps
            || (pagination.cappedByMaxLimit && pagination.totalSteps > pagination.loadedCount)

        Group {
            if showsFooterText {
                TimelinePaginationFooterView(
                    pagination: pagination,
                    isLoadingMore: isLoadingMore,
                    isDarkBackdrop: isDarkBackdrop,
                    onLoadMore: onLoadMore
                )
                .padding(.horizontal, SemanticTokens.space8)
                .padding(.bottom, SemanticTokens.space10)
            } else {
                Color.clear
                    .frame(height: SemanticTokens.space10)
            }
        }
        .frame(maxWidth: .infinity)
        .background {
            TimelineWellCapBackground(edge: .bottom, cornerRadius: 16, isDarkBackdrop: isDarkBackdrop)
        }
    }
}
