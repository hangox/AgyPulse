import Foundation
import os

/// ChatGPT (Codex) 桌面版纯只读遥测聚合服务（整合线程索引、Rollout 增量流式解析、全局最新配额与异步今日消耗）
public actor CodexTelemetryService {
    struct BackgroundDailySyncState {
        var isRunning = false
        var pendingForce = false
        var onRefreshed: (@Sendable (DailyUsageSnapshot, CacheTTLProfileSnapshot) -> Void)?
    }

    struct BackgroundLiveQuotaState {
        var isRunning = false
        var pendingForce = false
        var lastAttemptAtSec: Double = 0
        var lastSuccessAtSec: Double = 0
        var onRefreshed: (@Sendable ([QuotaBucket]) -> Void)?
    }

    static let liveQuotaRefreshIntervalSec: Double = 30.0
    static let liveQuotaForceThrottleSec: Double = 3.0

    public nonisolated let codexDir: URL
    public nonisolated let modelCatalog: CodexModelsCatalogReader
    public nonisolated let stateReader: CodexStateSQLiteReader
    public nonisolated let rolloutParser: CodexRolloutParser
    public nonisolated let dailyUsageTracker: CodexDailyUsageTracker
    public nonisolated let liveQuotaClient: any CodexLiveQuotaFetching

    let dailySyncLock = OSAllocatedUnfairLock(initialState: BackgroundDailySyncState())
    let liveQuotaLock = OSAllocatedUnfairLock(initialState: BackgroundLiveQuotaState())
    var cachedGlobalQuotas: [QuotaBucket] = []
    var cachedGlobalQuotaTimestampSec: Double = 0
    var lastGlobalQuotaScanAtSec: Double = 0
    let startedAt = ContinuousClock.now
    var quotaMissAtSec: [String: Double] = [:]
    var cachedGlobalQuotaSourceStamps: [String: FileStamp] = [:]

    public init(
        codexDir: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex"),
        liveQuotaClient: (any CodexLiveQuotaFetching)? = nil
    ) {
        let catalog = CodexModelsCatalogReader(codexDir: codexDir)
        let reader = CodexStateSQLiteReader(codexDir: codexDir)
        self.codexDir = codexDir
        self.modelCatalog = catalog
        self.stateReader = reader
        self.rolloutParser = CodexRolloutParser(modelCatalog: catalog)
        self.dailyUsageTracker = CodexDailyUsageTracker(stateReader: reader, modelCatalog: catalog)
        self.liveQuotaClient = liveQuotaClient ?? CodexAppServerQuotaClient(codexDir: codexDir)
    }

    /// 注册后台异步每日用量刷新完成回调（不阻塞当前活跃会话遥测读取）
    public nonisolated func setBackgroundDailyUsageRefreshedHandler(
        _ handler: (@Sendable (DailyUsageSnapshot, CacheTTLProfileSnapshot) -> Void)?
    ) {
        dailySyncLock.withLock { $0.onRefreshed = handler }
    }

    /// 注册后台实时配额刷新完成回调（拿到 `app-server` 实时余额后立即推送界面更新）
    public nonisolated func setBackgroundQuotaRefreshedHandler(
        _ handler: (@Sendable ([QuotaBucket]) -> Void)?
    ) {
        liveQuotaLock.withLock { $0.onRefreshed = handler }
    }

    /// 零权限读取 ChatGPT (Codex) 当前外观主题配置
    public func readHostThemeSnapshot() -> AntigravityThemeSnapshot {
        stateReader.readThemeSnapshot()
    }

    /// 采集指定 ChatGPT 窗口对应的实时 TelemetrySnapshot（默认零阻塞直出当前会话，配额与 7 日消耗按需异步刷新）
    public func fetchSnapshot(
        windowTitle: String?,
        liveHints: CodexComposerLiveHints? = nil,
        forceRefreshDailyUsage: Bool = false,
        waitForDailyUsage: Bool? = nil,
        now: Date = Date()
    ) -> TelemetrySnapshot {
        let nowSec = now.timeIntervalSince1970
        let recentThreads = stateReader.fetchRecentThreads(limit: 80)
        let recentItems = recentThreads.prefix(30).map {
            ConversationListItem(id: $0.id, title: $0.displayTitle, mtimeMs: $0.updatedAtSec * 1000.0)
        }
        let resolution = resolveThreadWithHistoryFallback(
            windowTitle: windowTitle, liveHints: liveHints, recentThreads: recentThreads, nowSec: nowSec
        )
        let parsedRollout = resolution.thread.flatMap {
            rolloutParser.parseRollout(
                threadId: $0.id, rolloutPath: $0.rolloutPath, fallbackModelSlug: $0.model,
                fallbackEffort: $0.reasoningEffort, liveHints: liveHints, nowSec: nowSec
            )
        }
        let effectiveQuotas = resolveLatestGlobalQuotas(
            currentRollout: parsedRollout, recentThreads: recentThreads, nowSec: nowSec
        )
        triggerBackgroundLiveQuotaRefreshIfNeeded(force: forceRefreshDailyUsage, nowSec: nowSec)
        dailyUsageTracker.recordQuotaObservation(effectiveQuotas, now: now)
        let (dailyUsage, cacheTTLProfile) = resolveDailyUsageAndProfile(
            forceRefreshDailyUsage: forceRefreshDailyUsage, waitForDailyUsage: waitForDailyUsage, now: now
        )
        let context = SnapshotBuildContext(
            resolution: resolution, recentItems: recentItems, liveHints: liveHints,
            quotas: effectiveQuotas, cacheTTLProfile: cacheTTLProfile,
            dailyUsage: dailyUsage, timestampMs: Int64((nowSec * 1000.0).rounded())
        )
        if let thread = resolution.thread, let parsed = parsedRollout {
            return buildMatchedSnapshot(thread: thread, parsed: parsed, context: context)
        }
        return buildEmptySnapshot(windowTitle: windowTitle, context: context)
    }
}

private extension CodexTelemetryService {
    func resolveThreadWithHistoryFallback(
        windowTitle: String?,
        liveHints: CodexComposerLiveHints?,
        recentThreads: [CodexThreadRecord],
        nowSec: Double
    ) -> CodexThreadResolution {
        let primary = CodexStateSQLiteReader.resolveActiveThread(
            windowTitle: windowTitle,
            liveHints: liveHints,
            recentThreads: recentThreads,
            nowSec: nowSec
        )
        guard primary.thread == nil,
              !CodexStateSQLiteReader.isBlankWindowTitle(windowTitle) else {
            return primary
        }
        if let fallbackThread = stateReader.findThreadMatchingWindowTitle(windowTitle) {
            return CodexThreadResolution(
                thread: fallbackThread,
                matchedByWindowTitle: true,
                isBlankNewConversation: false
            )
        }
        if let nonLocalKind = stateReader.findNonLocalConversationKind(matchingWindowTitle: windowTitle) {
            return CodexThreadResolution(
                thread: nil,
                matchedByWindowTitle: false,
                isBlankNewConversation: false,
                nonLocalKind: nonLocalKind
            )
        }
        return primary
    }

    func resolveDailyUsageAndProfile(
        forceRefreshDailyUsage: Bool,
        waitForDailyUsage: Bool?,
        now: Date
    ) -> (DailyUsageSnapshot, CacheTTLProfileSnapshot) {
        let shouldWaitDaily = waitForDailyUsage ?? forceRefreshDailyUsage
        if shouldWaitDaily {
            let daily = dailyUsageTracker.refreshIfNeeded(force: forceRefreshDailyUsage, now: now)
            return (daily, dailyUsageTracker.currentCacheTTLProfile())
        }
        let cachedDaily = dailyUsageTracker.currentSnapshot(now: now)
        let cachedProfile = dailyUsageTracker.currentCacheTTLProfile()
        triggerBackgroundDailyUsageRefreshIfNeeded(force: forceRefreshDailyUsage, now: now)
        return (cachedDaily, cachedProfile)
    }

    struct SnapshotBuildContext {
        let resolution: CodexThreadResolution
        let recentItems: [ConversationListItem]
        let liveHints: CodexComposerLiveHints?
        let quotas: [QuotaBucket]
        let cacheTTLProfile: CacheTTLProfileSnapshot
        let dailyUsage: DailyUsageSnapshot
        let timestampMs: Int64
    }

    func buildMatchedSnapshot(
        thread: CodexThreadRecord,
        parsed: CodexRolloutSnapshot,
        context: SnapshotBuildContext
    ) -> TelemetrySnapshot {
        let preselected = context.liveHints?.selectedModelLabel ?? parsed.stats.activeModel
        return TelemetrySnapshot(
            conversationId: thread.id,
            conversationTitle: thread.displayTitle,
            matchedByWindowTitle: context.resolution.matchedByWindowTitle,
            preselectedModelId: nil,
            preselectedModelLabel: preselected == "-" ? nil : preselected,
            recentConversations: context.recentItems,
            stats: parsed.stats,
            quotas: context.quotas,
            timestampMs: context.timestampMs,
            cacheTTLProfile: context.cacheTTLProfile,
            dailyUsage: context.dailyUsage,
            swarmSession: nil
        )
    }

    func buildEmptySnapshot(
        windowTitle: String?,
        context: SnapshotBuildContext
    ) -> TelemetrySnapshot {
        let preselectedModel = context.liveHints?.selectedModelLabel
        let blankActivity: LiveActivity
        if let nonLocalKind = context.resolution.nonLocalKind {
            switch nonLocalKind {
            case .cloudChatGPT:
                blankActivity = LiveActivity(
                    state: .idle,
                    title: L10n.tr("云端会话 · 仅同步账号额度", en: "Cloud chat · account quota only")
                )
            case .remoteHost:
                blankActivity = LiveActivity(
                    state: .idle,
                    title: L10n.tr("远程会话 · 仅同步账号额度", en: "Remote session · account quota only")
                )
            }
        } else if context.liveHints?.isGenerating == true {
            blankActivity = LiveActivity(state: .thinking, title: L10n.tr("正在深度思考", en: "Thinking"))
        } else {
            blankActivity = .waitingForData
        }
        var emptyStats = ConversationStatsSnapshot.empty()
        emptyStats.activeModel = preselectedModel ?? "-"
        emptyStats.liveActivity = blankActivity
        if let hintSlug = preselectedModel {
            emptyStats.contextWindowTokens = modelCatalog.effectiveContextWindow(forSlugOrDisplayName: hintSlug)
        }
        return TelemetrySnapshot(
            conversationId: "",
            conversationTitle: context.resolution.isBlankNewConversation
                ? L10n.tr("新对话", en: "New Chat")
                : (windowTitle ?? "ChatGPT"),
            matchedByWindowTitle: false,
            preselectedModelId: nil,
            preselectedModelLabel: preselectedModel,
            recentConversations: context.recentItems,
            stats: emptyStats,
            quotas: context.quotas,
            timestampMs: context.timestampMs,
            cacheTTLProfile: context.cacheTTLProfile,
            dailyUsage: context.dailyUsage,
            swarmSession: nil
        )
    }
}
