import AgyPulseCore
import SwiftUI

/// 时间轴整段视图（标题栏 + 懒加载步骤行 + 编排阶段交接微分割线 + 分页预加载与底部分页哨兵）
public struct TimelineSectionView: View {
    public let stats: ConversationStatsSnapshot
    public let isLoadingMore: Bool
    public let isDarkBackdrop: Bool
    public let onCopyPayload: (String) -> Void
    public let onLoadMore: (_ userInitiated: Bool) -> Void

    public var body: some View {
        let reversedSteps = Array(stats.steps.reversed())
        let showModelTag = stats.modelsUsed.count > 1 || stats.orchestrator != nil
        let prefetchIdx = TimelinePaginationPlanner.prefetchTriggerStepIdx(
            inReversedSteps: reversedSteps,
            hasMoreSteps: stats.hasMoreSteps
        )

        VStack(alignment: .leading, spacing: SemanticTokens.space6) {
            HStack {
                Text("步骤时间轴")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(SemanticTokens.textPrimary)
                Spacer()
                Text(subtitleText)
                    .font(.system(size: 10, weight: .regular))
                    .foregroundStyle(SemanticTokens.textMuted)
                    .lineLimit(1)
            }
            .padding(.horizontal, SemanticTokens.space4)

            if reversedSteps.isEmpty {
                Text("暂无已完成的模型响应步骤")
                    .font(.system(size: 11))
                    .foregroundStyle(SemanticTokens.textMuted)
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .center)
            } else {
                LazyVStack(spacing: 2) {
                    ForEach(Array(reversedSteps.enumerated()), id: \.element.id) { index, step in
                        TimelineRowView(
                            step: step,
                            showModelTag: showModelTag,
                            allModelsUsed: stats.modelsUsed,
                            isDarkBackdrop: isDarkBackdrop,
                            onCopyPayload: onCopyPayload
                        )
                        .onAppear {
                            if step.idx == prefetchIdx {
                                onLoadMore(false)
                            }
                        }

                        if let transitionPhase = phaseTransitionAfter(index: index, in: reversedSteps) {
                            TimelinePhaseTransitionDivider(
                                toPhase: transitionPhase,
                                modelLabel: step.modelLabel,
                                allModelsUsed: stats.modelsUsed,
                                isDarkBackdrop: isDarkBackdrop
                            )
                        }
                    }
                    TimelinePaginationFooterView(
                        stats: stats,
                        isLoadingMore: isLoadingMore,
                        isDarkBackdrop: isDarkBackdrop,
                        onLoadMore: onLoadMore
                    )
                }
            }
        }
        .padding(.horizontal, SemanticTokens.space8)
        .padding(.vertical, SemanticTokens.space10)
        .liquidGlassWell(cornerRadius: 16, isDarkBackdrop: isDarkBackdrop)
    }

    /// 倒序列表中检查当前较新步与下方较旧步之间是否发生规划/执行阶段切换
    private func phaseTransitionAfter(index: Int, in reversedSteps: [StepMetrics]) -> OrchestratorPhase? {
        guard index + 1 < reversedSteps.count else { return nil }
        guard let currentPhase = reversedSteps[index].orchestratorPhase,
              let previousPhase = reversedSteps[index + 1].orchestratorPhase,
              currentPhase != previousPhase else {
            return nil
        }
        return currentPhase
    }

    private var subtitleText: String {
        let countDesc = stats.totalSteps > stats.steps.count
            ? "最近 \(stats.steps.count)/\(stats.totalSteps) 步"
            : "共 \(stats.totalSteps) 步"
        if stats.modelsUsed.count > 1 {
            if stats.orchestrator != nil {
                let modelDesc = stats.modelsUsed.count == 2 ? "编排双模型" : "编排 \(stats.modelsUsed.count) 模型"
                return "\(modelDesc) · \(countDesc)"
            }
            return "切换 \(stats.modelsUsed.count) 模型 · \(countDesc)"
        }
        if stats.orchestrator != nil {
            return "编排模式 · \(countDesc)"
        }
        return countDesc
    }
}

/// 编排规划与执行阶段交接时的极细分隔提示条（对称渐变细线 + 语义色点微胶囊）
private struct TimelinePhaseTransitionDivider: View {
    let toPhase: OrchestratorPhase
    let modelLabel: String
    let allModelsUsed: [String]
    let isDarkBackdrop: Bool

    var body: some View {
        let fgColor = StepModelBadgeStyle.foreground(for: toPhase, isDarkBackdrop: isDarkBackdrop)
        let bgColor = StepModelBadgeStyle.background(for: toPhase, isDarkBackdrop: isDarkBackdrop)
        let label = TelemetryCopyFormatter.phaseTransitionLabel(
            to: toPhase,
            modelLabel: modelLabel,
            in: allModelsUsed
        )

        HStack(spacing: 6) {
            hairline(color: fgColor, leadingFade: true)

            HStack(spacing: 4) {
                Circle()
                    .fill(fgColor)
                    .frame(width: 4.5, height: 4.5)
                Text(verbatim: label)
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(fgColor)
                    .lineLimit(1)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(Capsule(style: .continuous).fill(bgColor))
            .fixedSize(horizontal: true, vertical: false)

            hairline(color: fgColor, leadingFade: false)
        }
        .padding(.horizontal, SemanticTokens.space8)
        .padding(.vertical, 3)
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
    public let stats: ConversationStatsSnapshot
    public let isLoadingMore: Bool
    public let isDarkBackdrop: Bool
    public let onLoadMore: (_ userInitiated: Bool) -> Void

    @State private var isSentinelVisible = false
    @State private var isHovered = false

    public var body: some View {
        if stats.hasMoreSteps {
            loadMoreButton
                .onPaginationVisibilityChange { visible in
                    isSentinelVisible = visible
                    if visible {
                        onLoadMore(false)
                    }
                }
                .onChange(of: isLoadingMore) { wasLoading, nowLoading in
                    guard wasLoading, !nowLoading, isSentinelVisible, stats.hasMoreSteps else { return }
                    DispatchQueue.main.async {
                        guard isSentinelVisible, stats.hasMoreSteps, !isLoadingMore else { return }
                        onLoadMore(false)
                    }
                }
        } else if stats.cappedByMaxLimit && stats.totalSteps > stats.steps.count {
            Text("已达加载上限 (\(stats.steps.count) / \(stats.totalSteps) 步)")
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
                    Text("正在加载更多历史步骤…")
                } else {
                    Text("继续下滑或点击加载更多 (\(stats.steps.count) / \(stats.totalSteps) 步)")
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
