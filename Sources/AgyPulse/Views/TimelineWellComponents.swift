import AgyPulseCore
import SwiftUI

/// 时间轴切片化玻璃槽底色、开口圆角微边、阶段交接分隔条与底部分页哨兵组件
struct TimelineWellCapBackground: View {
    enum Edge {
        case top
        case bottom
        case full
    }

    @Environment(\.liquidGlassIntensity) private var intensity
    let edge: Edge
    let cornerRadius: CGFloat
    let isDarkBackdrop: Bool

    var body: some View {
        let style = LiquidGlassWellStyle.resolve(intensity: intensity, isDarkBackdrop: isDarkBackdrop)
        switch edge {
        case .full:
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            shape.fill(style.fillColor)
                .overlay {
                    shape.strokeBorder(style.rimGradient, lineWidth: 0.65)
                }
        case .top:
            UnevenRoundedRectangle(
                topLeadingRadius: cornerRadius,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 0,
                topTrailingRadius: cornerRadius,
                style: .continuous
            )
            .fill(style.fillColor)
            .overlay {
                TimelineOpenCapBorderShape(isTop: true, cornerRadius: cornerRadius)
                    .stroke(horizontalCapGradient, lineWidth: 0.65)
            }
        case .bottom:
            UnevenRoundedRectangle(
                topLeadingRadius: 0,
                bottomLeadingRadius: cornerRadius,
                bottomTrailingRadius: cornerRadius,
                topTrailingRadius: 0,
                style: .continuous
            )
            .fill(style.fillColor)
            .overlay {
                TimelineOpenCapBorderShape(isTop: false, cornerRadius: cornerRadius)
                    .stroke(horizontalCapGradient, lineWidth: 0.65)
            }
        }
    }

    private var horizontalCapGradient: LinearGradient {
        let leadingColor = TimelineWellSideColors.leading(isDarkBackdrop: isDarkBackdrop)
        let trailingColor = TimelineWellSideColors.trailing(isDarkBackdrop: isDarkBackdrop)
        return LinearGradient(
            colors: [leadingColor, trailingColor],
            startPoint: .leading,
            endPoint: .trailing
        )
    }
}

struct TimelineWellMiddleBackground: View {
    @Environment(\.liquidGlassIntensity) private var intensity
    let isDarkBackdrop: Bool

    var body: some View {
        let style = LiquidGlassWellStyle.resolve(intensity: intensity, isDarkBackdrop: isDarkBackdrop)
        let leadingColor = TimelineWellSideColors.leading(isDarkBackdrop: isDarkBackdrop)
        let trailingColor = TimelineWellSideColors.trailing(isDarkBackdrop: isDarkBackdrop)

        Rectangle()
            .fill(style.fillColor)
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(leadingColor)
                    .frame(width: 0.65)
            }
            .overlay(alignment: .trailing) {
                Rectangle()
                    .fill(trailingColor)
                    .frame(width: 0.65)
            }
    }
}

private enum TimelineWellSideColors {
    static func leading(isDarkBackdrop: Bool) -> Color {
        isDarkBackdrop
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.13)
            : Color.white.opacity(0.76)
    }

    static func trailing(isDarkBackdrop: Bool) -> Color {
        isDarkBackdrop
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.09)
            : Color.white.opacity(0.54)
    }
}

/// 绘制顶帽（左-顶-右）或底帽（左-底-右）开口圆角微边，消除横向分割接缝
private struct TimelineOpenCapBorderShape: Shape {
    let isTop: Bool
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let inset: CGFloat = 0.325
        let radius = max(0, min(cornerRadius - inset, min(rect.width, rect.height) / 2.0))
        var path = Path()
        if isTop {
            path.move(to: CGPoint(x: inset, y: rect.maxY))
            path.addLine(to: CGPoint(x: inset, y: inset + radius))
            path.addArc(
                center: CGPoint(x: inset + radius, y: inset + radius),
                radius: radius,
                startAngle: .degrees(180),
                endAngle: .degrees(270),
                clockwise: false
            )
            path.addLine(to: CGPoint(x: rect.maxX - inset - radius, y: inset))
            path.addArc(
                center: CGPoint(x: rect.maxX - inset - radius, y: inset + radius),
                radius: radius,
                startAngle: .degrees(270),
                endAngle: .degrees(360),
                clockwise: false
            )
            path.addLine(to: CGPoint(x: rect.maxX - inset, y: rect.maxY))
        } else {
            path.move(to: CGPoint(x: inset, y: rect.minY))
            path.addLine(to: CGPoint(x: inset, y: rect.maxY - inset - radius))
            path.addArc(
                center: CGPoint(x: inset + radius, y: rect.maxY - inset - radius),
                radius: radius,
                startAngle: .degrees(180),
                endAngle: .degrees(90),
                clockwise: true
            )
            path.addLine(to: CGPoint(x: rect.maxX - inset - radius, y: rect.maxY - inset))
            path.addArc(
                center: CGPoint(x: rect.maxX - inset - radius, y: rect.maxY - inset - radius),
                radius: radius,
                startAngle: .degrees(90),
                endAngle: .degrees(0),
                clockwise: true
            )
            path.addLine(to: CGPoint(x: rect.maxX - inset, y: rect.minY))
        }
        return path
    }
}

/// 编排阶段交接或模型切换微分割条（对称渐变细线 + 切换主胶囊 + 缓存命中/从零重算状态微胶囊）
struct TimelineTransitionDivider: View {
    let transition: TimelineTransitionDisplay
    let isDarkBackdrop: Bool

    var body: some View {
        let fgColor = StepModelBadgeStyle.foreground(for: transition.toPhase, isDarkBackdrop: isDarkBackdrop)
        let bgColor = StepModelBadgeStyle.background(for: transition.toPhase, isDarkBackdrop: isDarkBackdrop)
        let trailingLineColor = transition.cacheBadge.map {
            StepModelBadgeStyle.cacheForeground(for: $0.tone, isDarkBackdrop: isDarkBackdrop)
        } ?? fgColor

        HStack(spacing: 5) {
            hairline(color: fgColor, leadingFade: true)

            HStack(spacing: 4) {
                Circle()
                    .fill(fgColor)
                    .frame(width: 4.5, height: 4.5)
                Text(verbatim: transition.primaryLabel)
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(fgColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(Capsule(style: .continuous).fill(bgColor))
            .fixedSize(horizontal: true, vertical: false)

            if let cacheBadge = transition.cacheBadge {
                cacheBadgePill(cacheBadge)
            }

            hairline(color: trailingLineColor, leadingFade: false)
        }
        .padding(.horizontal, SemanticTokens.space8)
        .padding(.vertical, 3)
        .frame(height: TimelineVirtualLayout.transitionDividerHeight)
        .help(transition.tooltip)
    }

    private func cacheBadgePill(_ badge: TimelineTransitionCacheBadge) -> some View {
        let cacheFg = StepModelBadgeStyle.cacheForeground(for: badge.tone, isDarkBackdrop: isDarkBackdrop)
        let cacheBg = StepModelBadgeStyle.cacheBackground(for: badge.tone, isDarkBackdrop: isDarkBackdrop)

        return HStack(spacing: 3) {
            Image(systemName: badge.symbolName)
                .font(.system(size: 7.5, weight: .bold))
                .foregroundStyle(cacheFg)
            Text(verbatim: badge.label)
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(cacheFg)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 1.5)
        .background(Capsule(style: .continuous).fill(cacheBg))
        .fixedSize(horizontal: true, vertical: false)
    }

    private func hairline(color: Color, leadingFade: Bool) -> some View {
        let midOpacity = isDarkBackdrop ? 0.30 : 0.24
        return Rectangle()
            .fill(
                LinearGradient(
                    colors: leadingFade
                        ? [.clear, color.opacity(midOpacity)]
                        : [color.opacity(midOpacity), .clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .frame(height: 0.5)
    }
}

/// 时间轴底部分页哨兵视图（支持滚动可视区监听、加载完成后自动续页及点击直接重试）
public struct TimelinePaginationFooterView: View {
    public let pagination: TimelinePaginationState
    public let isLoadingMore: Bool
    public let isDarkBackdrop: Bool
    public let onLoadMore: (_ userInitiated: Bool) -> Void

    @State private var isSentinelVisible = false
    @State private var isHovered = false

    public init(
        pagination: TimelinePaginationState,
        isLoadingMore: Bool,
        isDarkBackdrop: Bool,
        onLoadMore: @escaping (_ userInitiated: Bool) -> Void
    ) {
        self.pagination = pagination
        self.isLoadingMore = isLoadingMore
        self.isDarkBackdrop = isDarkBackdrop
        self.onLoadMore = onLoadMore
    }

    public init(
        stats: ConversationStatsSnapshot,
        isLoadingMore: Bool,
        isDarkBackdrop: Bool,
        onLoadMore: @escaping (_ userInitiated: Bool) -> Void
    ) {
        self.pagination = TimelinePaginationState(
            loadedCount: stats.steps.count,
            totalSteps: stats.totalSteps,
            hasMoreSteps: stats.hasMoreSteps,
            cappedByMaxLimit: stats.cappedByMaxLimit
        )
        self.isLoadingMore = isLoadingMore
        self.isDarkBackdrop = isDarkBackdrop
        self.onLoadMore = onLoadMore
    }

    public var body: some View {
        if pagination.hasMoreSteps {
            loadMoreButton
                .onPaginationVisibilityChange { visible in
                    isSentinelVisible = visible
                    if visible {
                        onLoadMore(false)
                    }
                }
                .onChange(of: isLoadingMore) { wasLoading, nowLoading in
                    guard wasLoading, !nowLoading, isSentinelVisible, pagination.hasMoreSteps else { return }
                    DispatchQueue.main.async {
                        guard isSentinelVisible, pagination.hasMoreSteps, !isLoadingMore else { return }
                        onLoadMore(false)
                    }
                }
        } else if pagination.cappedByMaxLimit && pagination.totalSteps > pagination.loadedCount {
            let capText = L10n.tr(
                "已达加载上限 (\(pagination.loadedCount) / \(pagination.totalSteps) 步)",
                en: "Load limit reached (\(pagination.loadedCount) / \(pagination.totalSteps) steps)"
            )
            Text(capText)
                .font(.system(size: 10.5))
                .foregroundStyle(SemanticTokens.textMuted)
                .frame(maxWidth: .infinity)
                .padding(.vertical, SemanticTokens.space6)
        }
    }

    private var loadMoreButton: some View {
        let hoverFill = isDarkBackdrop
            ? Color.white.opacity(0.08)
            : Color.black.opacity(0.05)

        return Button {
            onLoadMore(true)
        } label: {
            HStack(spacing: 6) {
                if isLoadingMore {
                    ProgressView()
                        .controlSize(.mini)
                    Text(L10n.tr("正在加载更多历史步骤…", en: "Loading more history steps…"))
                } else {
                    let moreText = L10n.tr(
                        "继续下滑或点击加载更多 (\(pagination.loadedCount) / \(pagination.totalSteps) 步)",
                        en: "Scroll or click to load more (\(pagination.loadedCount) / \(pagination.totalSteps) steps)"
                    )
                    Text(moreText)
                }
            }
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(isHovered && !isLoadingMore ? SemanticTokens.textPrimary : SemanticTokens.textMuted)
            .frame(maxWidth: .infinity)
            .padding(.vertical, SemanticTokens.space8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isHovered && !isLoadingMore ? hoverFill : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isLoadingMore)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.14), value: isHovered)
    }
}

private extension View {
    /// 统一适配 macOS 15+ 滚动可视区变化回调与 macOS 14 回退生命周期监听
    @ViewBuilder
    func onPaginationVisibilityChange(_ handler: @escaping (Bool) -> Void) -> some View {
        if #available(macOS 15.0, *) {
            onScrollVisibilityChange(threshold: 0.01) { visible in
                handler(visible)
            }
        } else {
            onAppear { handler(true) }
                .onDisappear { handler(false) }
        }
    }
}
