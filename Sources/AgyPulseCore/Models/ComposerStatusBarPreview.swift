import CoreGraphics
import Foundation

/// 状态条设置页预览舞台的模拟输入框宽度档位
public enum ComposerStatusBarPreviewWidthPreset: String, CaseIterable, Identifiable, Sendable {
    case narrow
    case medium
    case wide
    case ultrawide

    public var id: String { rawValue }

    /// 模拟输入框逻辑宽度（单位 pt）
    public var width: CGFloat {
        switch self {
        case .narrow:
            return 480
        case .medium:
            return 620
        case .wide:
            return 760
        case .ultrawide:
            return 1040
        }
    }

    /// 面向用户的分段控件标题
    public var displayTitle: String {
        switch self {
        case .narrow:
            return L10n.tr("窄 480", en: "Narrow 480")
        case .medium:
            return L10n.tr("中 620", en: "Medium 620")
        case .wide:
            return L10n.tr("宽 760", en: "Wide 760")
        case .ultrawide:
            return L10n.tr("超宽 1040", en: "Ultrawide 1040")
        }
    }
}

/// 状态条设置页预览舞台的遥测数据来源
public enum ComposerStatusBarPreviewDataSource: String, CaseIterable, Identifiable, Sendable {
    case sample
    case live

    public var id: String { rawValue }

    /// 面向用户的分段控件标题
    public var displayTitle: String {
        switch self {
        case .sample:
            return L10n.tr("示例数据", en: "Sample")
        case .live:
            return L10n.tr("当前会话", en: "Live Session")
        }
    }
}

/// 状态条设置页实时预览所需的通用样例数据工厂（Release 与单元测试通用）
public enum ComposerStatusBarPreviewFixtures {
    /// 生成包含完整上下文、配额、缓存、压缩次数/耗时与指定运行态的预览遥测快照
    public static func makeSampleSnapshot(
        now: Date = Date(),
        activityState: LiveActivityState = .streaming
    ) -> TelemetrySnapshot {
        let tsMs = Int64(now.timeIntervalSince1970 * 1000)
        let title = L10n.tr("AgyPulse 状态条预览", en: "AgyPulse Status Bar Preview")
        return TelemetrySnapshot(
            conversationId: "preview-status-bar",
            conversationTitle: title,
            matchedByWindowTitle: true,
            preselectedModelId: 42,
            preselectedModelLabel: "Gemini 2.5 Pro (High)",
            recentConversations: [
                ConversationListItem(id: "preview-status-bar", title: title, mtimeMs: Double(tsMs)),
            ],
            stats: makeSampleStats(activityState: activityState),
            quotas: makeSampleQuotas(now: now),
            timestampMs: tsMs
        )
    }

    private static func makeSampleQuotas(now: Date) -> [QuotaBucket] {
        [
            QuotaBucket(
                id: "gemini-5h",
                group: "Gemini",
                window: "5h",
                remainingPct: 90,
                resetTime: TelemetryCopyFormatter.formatISO8601String(
                    now.addingTimeInterval(2 * 3600 + 31 * 60)
                )
            ),
            QuotaBucket(
                id: "gemini-weekly",
                group: "Gemini",
                window: "weekly",
                remainingPct: 85,
                resetTime: TelemetryCopyFormatter.formatISO8601String(
                    now.addingTimeInterval(4 * 86400 + 17 * 3600)
                )
            ),
            QuotaBucket(
                id: "claude-5h",
                group: "Claude/GPT",
                window: "5h",
                remainingPct: 96,
                resetTime: TelemetryCopyFormatter.formatISO8601String(
                    now.addingTimeInterval(3 * 3600 + 40 * 60)
                )
            ),
            QuotaBucket(
                id: "claude-weekly",
                group: "Claude/GPT",
                window: "weekly",
                remainingPct: 78,
                resetTime: TelemetryCopyFormatter.formatISO8601String(
                    now.addingTimeInterval(5 * 86400 + 6 * 3600)
                )
            ),
        ]
    }

    private static func makeSampleStats(activityState: LiveActivityState) -> ConversationStatsSnapshot {
        let sampleStep = makeSampleStep()
        let activity = makeSampleLiveActivity(for: activityState)
        return ConversationStatsSnapshot(
            conversationId: "preview-status-bar",
            exists: true,
            activeModel: "Gemini 2.5 Pro (High)",
            modelsUsed: ["Gemini 2.5 Pro (High)"],
            liveActivity: activity,
            steps: [sampleStep],
            trendSteps: [sampleStep],
            totalSteps: 48,
            hasMoreSteps: false,
            cappedByMaxLimit: false,
            appliedLimit: 40,
            maxStepLimit: 2000,
            stepsFingerprint: "preview-status-bar:48:48:273100:2",
            summary: makeSampleSummary(),
            orchestrator: nil
        )
    }

    private static func makeSampleLiveActivity(for state: LiveActivityState) -> LiveActivity {
        switch state {
        case .idle:
            return LiveActivity(state: .idle, stepIdx: 48, title: L10n.tr("当前空闲", en: "Idle"), detail: "", elapsedSec: 0)
        case .thinking:
            return LiveActivity(
                state: .thinking,
                stepIdx: 48,
                title: L10n.tr("正在深度思考", en: "Thinking deeply"),
                detail: L10n.tr("推导渲染管线", en: "Planning render pipeline"),
                elapsedSec: 2.4
            )
        case .tool:
            return LiveActivity(
                state: .tool,
                stepIdx: 48,
                title: L10n.tr("执行工具调用", en: "Running tool"),
                detail: "ComposerStatusBarView.swift",
                elapsedSec: 1.8,
                actionKind: .edit,
                actionTarget: "ComposerStatusBarView.swift"
            )
        case .streaming:
            return LiveActivity(
                state: .streaming,
                stepIdx: 48,
                title: L10n.tr("正在生成回复", en: "Generating reply"),
                detail: "SettingsStatusBarPreviewView.swift",
                elapsedSec: 3.2,
                actionKind: .reply,
                actionTarget: L10n.tr("状态条实时预览", en: "Status bar live preview")
            )
        case .compacting:
            return LiveActivity(
                state: .compacting,
                stepIdx: 48,
                title: L10n.tr("正在压缩上下文", en: "Compacting context"),
                detail: L10n.tr("整理历史消息", en: "Summarizing message history"),
                elapsedSec: 14.0
            )
        }
    }

    private static func makeSampleStep() -> StepMetrics {
        StepMetrics(
            idx: 48,
            modelId: 42,
            modelLabel: "Gemini 2.5 Pro (High)",
            ttftSec: 1.6,
            streamSec: 5.26,
            totalSec: 6.86,
            inputTokens: 820,
            cachedTokens: 272_280,
            contextTokens: 273_100,
            thinkingTokens: 320,
            candidateTokens: 660,
            outputTokens: 980,
            streamTps: 186.4,
            e2eTps: 112.0,
            displayTps: 186.4,
            isOneShot: false,
            actions: [
                ToolAction(
                    kind: .edit,
                    badge: L10n.tr("编辑", en: "Edit"),
                    text: "SettingsStatusBarPreviewView.swift",
                    detail: L10n.tr("状态条预览舞台", en: "Status bar preview stage")
                ),
            ],
            thinkingPreview: L10n.tr("校验状态条双底明暗对比与 3 档宽度折算", en: "Verifying light/dark contrast across 3 width presets")
        )
    }

    private static func makeSampleSummary() -> ConversationSummaryMetrics {
        ConversationSummaryMetrics(
            stepCount: 48,
            latestStreamTps: 186.4,
            latestE2eTps: 112.0,
            latestTtftSec: 1.6,
            latestContextTokens: 273_100,
            latestOutputTokens: 980,
            avgStreamTps: 142.0,
            avgE2eTps: 94.5,
            peakStreamTps: 238.5,
            sumInput: 1_120_000,
            sumCached: 34_480_000,
            sumOutput: 580_000,
            sumThink: 240_000,
            sumCandidate: 340_000,
            cacheHitRate: 96.8,
            totalDurationSec: 1_540,
            compactCount: 2,
            lastCompactDurationSec: 58.0
        )
    }
}
