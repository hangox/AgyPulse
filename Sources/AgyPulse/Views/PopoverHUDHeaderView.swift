import AgyPulseCore
import SwiftUI

/// 展开大面板独立观察域顶栏（唯一消费 0.7s elapsedSec 的组件，不牵连下方时间轴重绘）
struct PopoverHUDHeaderView: View {
    let viewModel: OverlayViewModel
    let isDark: Bool

    var hostID: Int?
    private var current: TelemetrySnapshot { viewModel.snapshot(forHostWindowID: hostID) }

    @State private var isSessionMenuHovered = false

    var body: some View {
        let stats = current.stats
        let isPinned = viewModel.stateMachine.isPinned

        VStack(spacing: 8) {
            if hostID == nil { headerTopBar(stats: stats, isPinned: isPinned) }
            sessionSelectorRow(stats: stats)
        }
    }

    private func headerTopBar(stats: ConversationStatsSnapshot, isPinned: Bool) -> some View {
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

            headerControlButtonsRow(isPinned: isPinned)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func headerControlButtonsRow(isPinned: Bool) -> some View {
        let pinHelp = isPinned
            ? L10n.tr("取消常驻盯屏", en: "Unpin Panel")
            : L10n.tr(
                "常驻盯屏（点亮后移开与点击外部不自动收起）",
                en: "Pin Panel (stay open when moving away or clicking outside)"
            )
        return HStack(spacing: 6) {
            CompanionAppearanceButton(controls: CompanionAppearanceControls(viewModel: viewModel), isDark: isDark)
            HUDHeaderCircleButton(
                symbolName: isPinned ? "pin.fill" : "pin",
                iconColor: isPinned ? SemanticTokens.accent : SemanticTokens.textSecondary,
                isDarkBackdrop: isDark,
                tint: isPinned ? SemanticTokens.accent : nil,
                helpText: pinHelp
            ) {
                viewModel.togglePinned()
            }
        }
    }

    private func sessionSelectorRow(stats: ConversationStatsSnapshot) -> some View {
        let fallback = current.preselectedModelLabel
        let badge = TelemetryCopyFormatter.headerModelBadge(
            stats: stats,
            fallbackModelLabel: fallback
        )
        let modelTooltip = TelemetryCopyFormatter.modelBadgeTooltip(
            stats: stats,
            fallbackModelLabel: fallback
        )

        return HStack(spacing: 4) {
            sessionMenuButton
            sessionContextDivider
            sessionModelTag(badge, tooltip: modelTooltip)
        }
        .padding(3)
        .frame(maxWidth: .infinity)
        .liquidGlassWell(cornerRadius: 12, isDarkBackdrop: isDark)
    }

    private var sessionMenuButton: some View {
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
        .frame(minWidth: hostID == nil ? 140 : 65, maxWidth: .infinity, alignment: .leading)
        .help(L10n.tr("切换监控会话", en: "Switch Monitored Session"))
    }

    private var sessionContextDivider: some View {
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

    private func sessionModelTag(_ badge: HeaderModelBadgeDisplay, tooltip: String) -> some View {
        HUDModelBadgePill(badge: badge, tooltip: tooltip, isDark: isDark)
    }

    @ViewBuilder
    private var sessionMenuContent: some View {
        Button {
            viewModel.selectConversation("auto")
        } label: {
            let autoTitle = L10n.tr("自动跟随最新活跃会话", en: "Auto-follow Latest Active Session")
            if viewModel.selectedConversationId == "auto" {
                Label(autoTitle, systemImage: "checkmark")
            } else {
                Text(autoTitle)
            }
        }

        if !current.recentConversations.isEmpty {
            Divider()
            ForEach(current.recentConversations) { conv in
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

    private var currentDropdownTitle: String {
        if viewModel.selectedConversationId == "auto" {
            let activeTitle = current.conversationTitle
            return activeTitle.isEmpty
                ? L10n.tr("自动跟随最新活跃会话", en: "Auto-follow Latest Active Session")
                : L10n.tr("自动 · \(activeTitle)", en: "Auto · \(activeTitle)")
        }
        return current.conversationTitle
    }

    private func activityDotColor(for state: LiveActivityState) -> Color {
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

/// 活跃模型标签胶囊（经典展开大面板与统一状态条面板共用）
struct HUDModelBadgePill: View {
    let badge: HeaderModelBadgeDisplay
    let tooltip: String
    let isDark: Bool

    var body: some View {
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
}

/// 顶栏 26×26 圆形光学玻璃按钮（全圆热区 + 悬停微高光，消除透明点击死区）
struct HUDHeaderCircleButton: View {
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
