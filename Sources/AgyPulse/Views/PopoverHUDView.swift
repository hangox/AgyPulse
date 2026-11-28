import AgyPulseCore
import SwiftUI

/// 真 macOS 26/27 原生 Liquid Glass 展开详情大面板（380×492：悬浮玻璃顶栏 + Hero 非对称主卡 + 液态光柱趋势 + 玻璃配额 + 通透时间轴）
public struct PopoverHUDView: View {
    public let viewModel: OverlayViewModel

    @State private var isSessionMenuHovered = false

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
            floatingGlassHeader(isDark: isDark)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 10) {
                    HUDHeroMetricsCardView(
                        stats: viewModel.snapshot.stats,
                        miniDisplay: viewModel.miniDotDisplay,
                        isDarkBackdrop: isDark
                    )
                    SpeedTrendChartView(
                        trendSteps: viewModel.snapshot.stats.trendSteps,
                        modelsUsed: viewModel.snapshot.stats.modelsUsed,
                        isOrchestrator: viewModel.snapshot.stats.orchestrator != nil,
                        isDarkBackdrop: isDark
                    )
                    QuotaSectionView(
                        quotas: viewModel.snapshot.quotas,
                        isDarkBackdrop: isDark
                    )
                    TimelineSectionView(
                        stats: viewModel.snapshot.stats,
                        isLoadingMore: viewModel.isLoadingMoreSteps,
                        isDarkBackdrop: isDark,
                        onCopyPayload: { payload in
                            viewModel.copyStringToPasteboard(payload, toastLabel: "Toast · Copied")
                        },
                        onLoadMore: { userInitiated in
                            viewModel.loadMoreStepsIfNeeded(userInitiated: userInitiated)
                        }
                    )
                }
                .padding(.top, 4)
                .padding(.bottom, 16)
            }
            .mask(scrollEdgeFadeMask)
        }
        .padding(14)
        .frame(
            width: baseWidth,
            height: baseHeight
        )
        .overlay(alignment: .bottom) {
            if let toast = viewModel.stateMachine.toastMessage {
                CopiedToastView(message: toast, isDarkBackdrop: isDark)
                    .padding(.bottom, SemanticTokens.space12)
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
            }
        }
        .scaleEffect(hudScale, anchor: .topLeading)
        .frame(width: scaledSize.width, height: scaledSize.height, alignment: .topLeading)
        .liquidGlassPanel(cornerRadius: 26 * hudScale, isDarkBackdrop: isDark)
        .environment(\.liquidGlassIntensity, viewModel.dropletPreferences.glassIntensity)
        .environment(\.colorScheme, isDark ? .dark : .light)
    }
}

// MARK: - 悬浮玻璃顶栏、原生玻璃交互控件与通透时间轴扩展

private extension PopoverHUDView {
    var scrollEdgeFadeMask: some View {
        LinearGradient(
            stops: [
                .init(color: .clear, location: 0.0),
                .init(color: .black, location: 0.025),
                .init(color: .black, location: 0.94),
                .init(color: Color.black.opacity(0.05), location: 1.0),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    func floatingGlassHeader(isDark: Bool) -> some View {
        let stats = viewModel.snapshot.stats
        let isPinned = viewModel.stateMachine.isPinned

        return VStack(spacing: 8) {
            headerTopBar(stats: stats, isPinned: isPinned, isDark: isDark)
            sessionSelectorRow(isDark: isDark)
        }
    }

    func headerTopBar(stats: ConversationStatsSnapshot, isPinned: Bool, isDark: Bool) -> some View {
        let dotColor = activityDotColor(for: stats.liveActivity.state)

        return HStack(spacing: 7) {
            ZStack {
                Circle()
                    .fill(dotColor.opacity(0.32))
                    .frame(width: 12, height: 12)
                Circle()
                    .fill(dotColor)
                    .frame(width: 7, height: 7)
            }

            Text(stats.liveActivity.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(SemanticTokens.textPrimary)
                .lineLimit(1)

            Spacer(minLength: 4)

            if stats.liveActivity.elapsedSec > 0 {
                let timerColor = activityDotColor(for: stats.liveActivity.state)
                Text(String(format: "%.1fs", stats.liveActivity.elapsedSec))
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(timerColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        Capsule(style: .continuous)
                            .fill(timerColor.opacity(isDark ? 0.18 : 0.14))
                    )
                    .fixedSize(horizontal: true, vertical: false)
            }

            headerControlButtonsRow(isPinned: isPinned, isDark: isDark)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    func headerControlButtonsRow(isPinned: Bool, isDark: Bool) -> some View {
        HUDHeaderCircleButton(
            symbolName: isPinned ? "pin.fill" : "pin",
            iconColor: isPinned ? SemanticTokens.accent : SemanticTokens.textSecondary,
            isDarkBackdrop: isDark,
            tint: isPinned ? SemanticTokens.accent : nil,
            helpText: isPinned ? "取消常驻盯屏" : "常驻盯屏（点亮后移开与点击外部不自动收起）"
        ) {
            viewModel.togglePinned()
        }
    }

    func sessionSelectorRow(isDark: Bool) -> some View {
        let stats = viewModel.snapshot.stats
        let fallback = viewModel.snapshot.preselectedModelLabel
        let badge = TelemetryCopyFormatter.headerModelBadge(
            stats: stats,
            fallbackModelLabel: fallback
        )
        let modelTooltip = TelemetryCopyFormatter.modelBadgeTooltip(
            stats: stats,
            fallbackModelLabel: fallback
        )

        return HStack(spacing: 4) {
            sessionMenuButton(isDark: isDark)
            sessionContextDivider(isDark: isDark)
            sessionModelTag(badge, tooltip: modelTooltip, isDark: isDark)
        }
        .padding(3)
        .frame(maxWidth: .infinity)
        .liquidGlassWell(cornerRadius: 12, isDarkBackdrop: isDark)
    }

    func sessionMenuButton(isDark: Bool) -> some View {
        let hoverFill = isDark
            ? SemanticTokens.bgSubtleSpec.dark.color.opacity(0.62)
            : Color.white.opacity(0.46)
        let innerShape = RoundedRectangle(cornerRadius: 9, style: .continuous)

        return Menu {
            sessionMenuContent
        } label: {
            HStack(spacing: 6) {
                Text(currentDropdownTitle)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(SemanticTokens.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(SemanticTokens.textMuted)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(innerShape.fill(isSessionMenuHovered ? hoverFill : Color.clear))
            .contentShape(innerShape)
            .onHover { hovering in
                isSessionMenuHovered = hovering
            }
            .animation(.easeOut(duration: 0.14), value: isSessionMenuHovered)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .frame(minWidth: 140, maxWidth: .infinity, alignment: .leading)
        .help("切换监控会话")
    }

    func sessionContextDivider(isDark: Bool) -> some View {
        let midColor = isDark
            ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.18)
            : Color.black.opacity(0.10)
        return Rectangle()
            .fill(
                LinearGradient(
                    colors: [.clear, midColor, .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .frame(width: 0.5, height: 14)
    }

    func sessionModelTag(_ badge: HeaderModelBadgeDisplay, tooltip: String, isDark: Bool) -> some View {
        let tagShape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let accentColor = SemanticTokens.accentSpec.color(isDark: isDark)
        let execColor = StepModelBadgeStyle.foreground(for: .executing, isDarkBackdrop: isDark)
        let tagFill = badge.activeExecutionModel != nil
            ? StepModelBadgeStyle.background(for: .executing, isDarkBackdrop: isDark)
            : accentColor.opacity(isDark ? 0.14 : 0.08)

        return Group {
            if let execModel = badge.activeExecutionModel {
                HStack(spacing: 4) {
                    Text(badge.primaryText)
                        .foregroundStyle(accentColor)
                        .lineLimit(1)
                    Text("→")
                        .foregroundStyle(SemanticTokens.textMutedSpec.color(isDark: isDark))
                    Circle()
                        .fill(execColor)
                        .frame(width: 5, height: 5)
                    Text(execModel)
                        .foregroundStyle(execColor)
                        .lineLimit(1)
                }
                .font(.system(size: 10.5, weight: .semibold))
            } else {
                Text(badge.primaryText)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(accentColor)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(tagShape.fill(tagFill))
        .layoutPriority(1)
        .help(tooltip)
    }

    @ViewBuilder
    var sessionMenuContent: some View {
        Button {
            viewModel.selectConversation("auto")
        } label: {
            if viewModel.selectedConversationId == "auto" {
                Label("自动跟随最新活跃会话", systemImage: "checkmark")
            } else {
                Text("自动跟随最新活跃会话")
            }
        }

        if !viewModel.snapshot.recentConversations.isEmpty {
            Divider()
            ForEach(viewModel.snapshot.recentConversations) { conv in
                Button {
                    viewModel.selectConversation(conv.id)
                } label: {
                    let itemLabel = "\(conv.title) (\(conv.id.prefix(6)))"
                    if viewModel.selectedConversationId == conv.id {
                        Label(itemLabel, systemImage: "checkmark")
                    } else {
                        Text(itemLabel)
                    }
                }
            }
        }
    }

    var currentDropdownTitle: String {
        if viewModel.selectedConversationId == "auto" {
            let activeTitle = viewModel.snapshot.conversationTitle
            return activeTitle.isEmpty ? "自动跟随最新活跃会话" : "自动 · \(activeTitle)"
        }
        return viewModel.snapshot.conversationTitle
    }

    func activityDotColor(for state: LiveActivityState) -> Color {
        switch state {
        case .idle:
            return SemanticTokens.success
        case .thinking, .streaming:
            return SemanticTokens.accent
        case .tool:
            return SemanticTokens.warning
        case .compacting:
            return SemanticTokens.compacting
        }
    }
}

/// 顶栏 26×26 圆形光学玻璃按钮（全圆热区 + 悬停微高光，消除透明点击死区）
private struct HUDHeaderCircleButton: View {
    let symbolName: String
    let iconColor: Color
    let isDarkBackdrop: Bool
    var tint: Color?
    let helpText: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        let hoverTint = Color.white.opacity(isDarkBackdrop ? 0.08 : 0.32)

        Button(action: action) {
            Image(systemName: symbolName)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(iconColor)
                .frame(width: 26, height: 26)
                .background(Circle().fill(isHovered ? hoverTint : Color.clear))
                .liquidGlassCircleControl(isDarkBackdrop: isDarkBackdrop, tint: tint)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.14), value: isHovered)
        .help(helpText)
    }
}
