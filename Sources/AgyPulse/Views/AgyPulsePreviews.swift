#if DEBUG
import AgyPulseCore
import SwiftUI

/// Xcode Canvas 预览共用样本数据与 Liquid Glass 背景舞台工厂
@MainActor
enum AgyPulsePreviewFixtures {
    private struct PreviewStepSpec {
        let idx: Int
        let model: String
        let tps: Double
        let output: Int
        let context: Int
        let action: ToolAction
        let phase: OrchestratorPhase?
    }

    static let sampleQuotas: [QuotaBucket] = [
        QuotaBucket(id: "gemini-weekly", group: "Gemini", window: "weekly", remainingPct: 98, resetTime: "6d 21h"),
        QuotaBucket(id: "gemini-5h", group: "Gemini", window: "5h", remainingPct: 94, resetTime: "2h 7m"),
        QuotaBucket(id: "claude-weekly", group: "Claude/GPT", window: "weekly", remainingPct: 83, resetTime: "3d 11h"),
        QuotaBucket(id: "claude-5h", group: "Claude/GPT", window: "5h", remainingPct: 100, resetTime: "4h 58m"),
    ]

    static let sampleRecentConversations: [ConversationListItem] = [
        ConversationListItem(id: "preview-conv", title: "自动 · Agy 主要开发", mtimeMs: 1_795_278_000_000),
        ConversationListItem(id: "preview-conv-2", title: "Liquid Glass 光学层对比", mtimeMs: 1_795_260_000_000),
    ]

    static func makeStep(
        idx: Int,
        modelLabel: String = "Gemini 2.5 Flash (Med)",
        tps: Double,
        outputTokens: Int,
        contextTokens: Int,
        action: ToolAction,
        orchestratorPhase: OrchestratorPhase? = nil
    ) -> StepMetrics {
        StepMetrics(
            idx: idx,
            modelId: 42,
            modelLabel: modelLabel,
            ttftSec: 2.1,
            streamSec: max(0.8, Double(outputTokens) / max(1, tps)),
            totalSec: 4.5 + Double(outputTokens) / max(1, tps),
            inputTokens: 1_420,
            cachedTokens: max(0, contextTokens - 1_420),
            contextTokens: contextTokens,
            thinkingTokens: outputTokens / 3,
            candidateTokens: outputTokens - (outputTokens / 3),
            outputTokens: outputTokens,
            streamTps: tps,
            e2eTps: tps * 0.68,
            displayTps: tps,
            isOneShot: false,
            actions: [action],
            thinkingPreview: "比对目标视图排版密度与 Liquid Glass 边缘折射参数",
            orchestratorPhase: orchestratorPhase
        )
    }

    static func makeSampleSteps() -> [StepMetrics] {
        let cmdText = "swift test && swiftlint --strict"
        let specs: [PreviewStepSpec] = [
            PreviewStepSpec(
                idx: 1076, model: "Gemini 2.5 Pro (High)", tps: 112.4, output: 1_430, context: 201_900,
                action: ToolAction(kind: .think, badge: "思考", text: "评估预览数据工厂在 Debug 下的隔离边界", detail: "防护"),
                phase: .planning
            ),
            PreviewStepSpec(
                idx: 1077, model: "Gemini 2.5 Pro (High)", tps: 118.6, output: 960, context: 208_500,
                action: ToolAction(kind: .web, badge: "搜索", text: "Xcode 27.2 xcproj JSON ENABLE_PREVIEWS", detail: "检索"),
                phase: .planning
            ),
            PreviewStepSpec(
                idx: 1078, model: "Gemini 2.5 Flash (Med)", tps: 248.0, output: 512, context: 214_200,
                action: ToolAction(kind: .read, badge: "读取", text: "DropletTaskHintEvaluator.swift", detail: "预算"),
                phase: .executing
            ),
            PreviewStepSpec(
                idx: 1079, model: "Gemini 2.5 Flash (Med)", tps: 292.4, output: 840, context: 219_800,
                action: ToolAction(kind: .edit, badge: "编辑", text: "DropletTaskHintPillView.swift · 三段式卡片", detail: "视图"),
                phase: .executing
            ),
            PreviewStepSpec(
                idx: 1080, model: "Gemini 2.5 Flash (Med)", tps: 264.3, output: 620, context: 226_100,
                action: ToolAction(kind: .cmd, badge: "终端", text: cmdText, detail: "单测", count: 2, copyPayload: cmdText),
                phase: .executing
            ),
            PreviewStepSpec(
                idx: 1081, model: "Gemini 2.5 Flash (Med)", tps: 308.7, output: 1_198, context: 230_400,
                action: ToolAction(kind: .reply, badge: "回复", text: "已将头部时间轴卡扩宽至 360pt 并改为双行摘要", detail: "布局"),
                phase: .executing
            ),
        ]
        return specs.map {
            makeStep(
                idx: $0.idx,
                modelLabel: $0.model,
                tps: $0.tps,
                outputTokens: $0.output,
                contextTokens: $0.context,
                action: $0.action,
                orchestratorPhase: $0.phase
            )
        }
    }

    static func makeSampleSummary() -> ConversationSummaryMetrics {
        ConversationSummaryMetrics(
            stepCount: 314,
            latestStreamTps: 208.7,
            latestE2eTps: 113.3,
            latestTtftSec: 4.5,
            latestContextTokens: 230_400,
            latestOutputTokens: 1_198,
            avgStreamTps: 170.1,
            avgE2eTps: 98.4,
            peakStreamTps: 245.8,
            sumInput: 128_400,
            sumCached: 4_820_000,
            sumOutput: 532_100,
            sumThink: 223_000,
            sumCandidate: 309_100,
            cacheHitRate: 86.2
        )
    }

    static func makeSampleStats(liveActivity: LiveActivity = .idleWaiting) -> ConversationStatsSnapshot {
        let steps = makeSampleSteps()
        var stats = ConversationStatsSnapshot.empty(conversationId: "preview-conv")
        stats.exists = true
        stats.activeModel = "Gemini 2.5 Flash (Med)"
        stats.modelsUsed = ["Gemini 2.5 Pro (High)", "Gemini 2.5 Flash (Med)"]
        stats.liveActivity = liveActivity
        stats.steps = steps
        stats.trendSteps = steps
        stats.totalSteps = 314
        stats.hasMoreSteps = true
        stats.stepsFingerprint = "preview-conv:314"
        stats.summary = makeSampleSummary()
        stats.orchestrator = OrchestratorSessionInfo(
            phase: .executing, primaryModelLabel: "Gemini 2.5 Pro (High)",
            currentStepModelLabel: "Gemini 2.5 Flash (Med)"
        )
        stats.userInputs = [
            UserInputEntry(
                idx: 1078, timestampSec: 1_795_278_420,
                previewText: "把水滴头顶卡片改成双行摘要并对齐时间轴格式",
                fullText: "把水滴头顶卡片改成双行摘要并对齐时间轴格式", attachmentCount: 1
            ),
            UserInputEntry(
                idx: 1082, timestampSec: 1_795_278_540,
                previewText: "/compact 保留当前设计约束", fullText: "/compact 保留当前设计约束", isManualCompact: true
            ),
        ]
        stats.compactSteps = [
            CompactStepEntry(
                idx: 1083, modelId: 1532, modelLabel: "Gemini 2.5 Pro (High)", isManual: true,
                durationSec: 42.6, startedAtSec: 1_795_278_542, inputTokens: 486_200, cachedTokens: 0,
                outputTokens: 6_420, thinkingTokens: 1_120, candidateTokens: 5_300, compactSequence: 1,
                summaryCharCount: 8_420, summaryPreview: "## 1. Task Overview\n保留设计约束，压缩历史工具输出。",
                summaryCopyText: "## 1. Task Overview\n保留设计约束，压缩历史工具输出。",
                retainedUserMessageCount: 16, retainedArtifactCount: 8, retainedSubagentCount: 4,
                beforeContextTokens: 486_200, afterContextTokens: 46_800
            ),
        ]
        return stats
    }

    static func makeSampleViewModel(
        isDark: Bool,
        liveActivity: LiveActivity = .idleWaiting
    ) -> OverlayViewModel {
        let viewModel = OverlayViewModel()
        viewModel.resolvedDarkBackdrop = isDark
        viewModel.displayedTaskHint = sampleLongTimelineHint
        viewModel.snapshot = TelemetrySnapshot(
            conversationId: "preview-conv",
            conversationTitle: "自动 · Agy 主要开发",
            matchedByWindowTitle: true,
            recentConversations: sampleRecentConversations,
            stats: makeSampleStats(liveActivity: liveActivity),
            quotas: sampleQuotas,
            timestampMs: 1_795_278_600_000
        )
        return viewModel
    }
}

extension AgyPulsePreviewFixtures {
    static let sampleMiniDisplayIdle = MiniDotRingDisplay(
        contextRatio: 0.46,
        contextCapTokens: 500_000,
        severity: .normal,
        primaryText: "209",
        unitText: "t/s",
        activityState: .idle,
        isAnimatedPulse: false
    )

    static let sampleMiniDisplayStreaming = MiniDotRingDisplay(
        contextRatio: 0.58,
        contextCapTokens: 500_000,
        severity: .normal,
        primaryText: "148",
        unitText: "t/s",
        activityState: .streaming,
        isAnimatedPulse: true
    )

    static let sampleMiniDisplayThinking = MiniDotRingDisplay(
        contextRatio: 0.76,
        contextCapTokens: 500_000,
        severity: .elevated,
        primaryText: "118",
        unitText: "t/s",
        activityState: .thinking,
        isAnimatedPulse: true
    )

    static let sampleMiniDisplayCritical = MiniDotRingDisplay(
        contextRatio: 0.92,
        contextCapTokens: 500_000,
        severity: .critical,
        primaryText: "96",
        unitText: "t/s",
        activityState: .tool,
        isAnimatedPulse: true
    )

    static let sampleMiniDisplayCompacting = MiniDotRingDisplay(
        contextRatio: 0.88,
        contextCapTokens: 500_000,
        severity: .critical,
        primaryText: "24s",
        unitText: "压缩",
        activityState: .compacting,
        isAnimatedPulse: true
    )

    static let sampleLongTimelineHint = DropletTaskHint(
        symbolName: "magnifyingglass",
        stepLabel: "#1079",
        actionKind: .web,
        badge: "网页搜索",
        text: "Xcode 27.2 project.xcproj JSON format & SwiftUI #Preview macro validation across macOS targets",
        countBadge: "×2",
        trailingMetric: "120.4 tok/s",
        isStreamingSpeed: true,
        isRunningTool: false,
        metaLine: "2.5 Pro · 输出 620 · 上下文 460.4k · 耗时 15.3s",
        semanticKey: "preview-1079-web"
    )

    static let sampleRunningToolHint = DropletTaskHint(
        symbolName: "terminal",
        stepLabel: "#1080",
        actionKind: .cmd,
        badge: "终端",
        text: "xcodebuild -project AgyPulse.xcodeproj -scheme AgyPulse build",
        countBadge: nil,
        trailingMetric: "运行 4.2s",
        isStreamingSpeed: false,
        isRunningTool: true,
        metaLine: "2.5 Flash · 上下文 230.4k · 实时执行中",
        semanticKey: "preview-1080-cmd"
    )

    static let sampleCompactHint = DropletTaskHint(
        symbolName: "pencil",
        text: "DropletTaskHintPillView.swift",
        semanticKey: "preview-compact"
    )
}

/// 模拟 IDE 明/暗背景纹理舞台，便于在 Xcode Canvas 中直接观测 Liquid Glass 折射与边缘光影
struct PreviewGlassStage<Content: View>: View {
    let isDark: Bool
    var padding: CGFloat = 28
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            backgroundSurface
            decorativeBackdropLines
            content()
                .padding(padding)
        }
        .environment(\.colorScheme, isDark ? .dark : .light)
    }

    private var backgroundSurface: some View {
        LinearGradient(
            colors: isDark
                ? [Color(red: 0.08, green: 0.10, blue: 0.14), Color(red: 0.12, green: 0.15, blue: 0.21)]
                : [Color(red: 0.94, green: 0.96, blue: 0.99), Color(red: 0.87, green: 0.91, blue: 0.97)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var decorativeBackdropLines: some View {
        let tint = isDark ? Color.white.opacity(0.06) : Color.blue.opacity(0.07)
        return VStack(alignment: .leading, spacing: 14) {
            ForEach(0..<10, id: \.self) { index in
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(tint)
                    .frame(width: CGFloat(140 + ((index * 53) % 180)), height: 10)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
    }
}

/// 浅色/深色双联对比预览容器，供各基础组件一行复用
struct PreviewDualThemeStack<Content: View>: View {
    var padding: CGFloat = 20
    @ViewBuilder let content: (_ isDark: Bool) -> Content

    var body: some View {
        VStack(spacing: 0) {
            PreviewGlassStage(isDark: false, padding: padding) {
                content(false)
            }
            PreviewGlassStage(isDark: true, padding: padding) {
                content(true)
            }
        }
    }
}

#Preview("展开大面板 · 浅色") {
    PreviewGlassStage(isDark: false, padding: 28) {
        PopoverHUDView(viewModel: AgyPulsePreviewFixtures.makeSampleViewModel(isDark: false))
    }
}

#Preview("展开大面板 · 深色") {
    PreviewGlassStage(isDark: true, padding: 28) {
        PopoverHUDView(viewModel: AgyPulsePreviewFixtures.makeSampleViewModel(isDark: true))
    }
}

#Preview("水滴 + 双行时间轴卡") {
    PreviewDualThemeStack(padding: 24) { isDark in
        VStack(alignment: .trailing, spacing: 10) {
            DropletTaskHintPillView(
                hint: isDark
                    ? AgyPulsePreviewFixtures.sampleRunningToolHint
                    : AgyPulsePreviewFixtures.sampleLongTimelineHint,
                isDarkBackdrop: isDark
            )
            MiniDotView(
                display: isDark
                    ? AgyPulsePreviewFixtures.sampleMiniDisplayCritical
                    : AgyPulsePreviewFixtures.sampleMiniDisplayIdle,
                isDarkBackdrop: isDark
            )
        }
    }
}

#Preview("3D 液态水滴多状态") {
    PreviewDualThemeStack(padding: 22) { isDark in
        HStack(spacing: 24) {
            MiniDotView(display: AgyPulsePreviewFixtures.sampleMiniDisplayIdle, isDarkBackdrop: isDark)
            MiniDotView(display: AgyPulsePreviewFixtures.sampleMiniDisplayStreaming, isDarkBackdrop: isDark)
            MiniDotView(display: AgyPulsePreviewFixtures.sampleMiniDisplayThinking, isDarkBackdrop: isDark)
            MiniDotView(display: AgyPulsePreviewFixtures.sampleMiniDisplayCritical, isDarkBackdrop: isDark)
        }
    }
}

#Preview("菜单栏控制中心") {
    MenuBarControlCenterView(
        viewModel: AgyPulsePreviewFixtures.makeSampleViewModel(isDark: false)
    )
    .padding(12)
}

#Preview("设置窗口") {
    SettingsView(
        viewModel: AgyPulsePreviewFixtures.makeSampleViewModel(isDark: false),
        launchAtLoginManager: .shared,
        navigationController: SettingsNavigationController()
    )
    .frame(width: 760, height: 540)
}
#endif
