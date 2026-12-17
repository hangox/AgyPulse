import Foundation

/// ChatGPT (Codex) 桌面版纯只读遥测聚合服务（整合线程索引、Rollout 增量流式解析、全局最新配额与今日消耗）
public actor CodexTelemetryService {
    public nonisolated let codexDir: URL
    public nonisolated let modelCatalog: CodexModelsCatalogReader
    public nonisolated let stateReader: CodexStateSQLiteReader
    public nonisolated let rolloutParser: CodexRolloutParser
    public nonisolated let dailyUsageTracker: CodexDailyUsageTracker

    private var cachedGlobalQuotas: [QuotaBucket] = []
    private var cachedGlobalQuotaTimestampSec: Double = 0
    private var lastGlobalQuotaScanAtSec: Double = 0
    private var cachedGlobalQuotaSourceStamp: FileStamp?

    public init(
        codexDir: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
    ) {
        let catalog = CodexModelsCatalogReader(codexDir: codexDir)
        let reader = CodexStateSQLiteReader(codexDir: codexDir)
        self.codexDir = codexDir
        self.modelCatalog = catalog
        self.stateReader = reader
        self.rolloutParser = CodexRolloutParser(modelCatalog: catalog)
        self.dailyUsageTracker = CodexDailyUsageTracker(stateReader: reader, modelCatalog: catalog)
    }

    /// 零权限读取 ChatGPT (Codex) 当前外观主题配置
    public func readHostThemeSnapshot() -> AntigravityThemeSnapshot {
        stateReader.readThemeSnapshot()
    }

    /// 采集指定 ChatGPT 窗口对应的实时 TelemetrySnapshot（与 Antigravity 共用统一展示数据契约）
    public func fetchSnapshot(
        windowTitle: String?,
        liveHints: CodexComposerLiveHints? = nil,
        forceRefreshDailyUsage: Bool = false,
        now: Date = Date()
    ) -> TelemetrySnapshot {
        let nowSec = now.timeIntervalSince1970
        let timestampMs = Int64((nowSec * 1000.0).rounded())
        let recentThreads = stateReader.fetchRecentThreads(limit: 80)
        let recentItems = recentThreads.prefix(30).map { thread in
            ConversationListItem(
                id: thread.id,
                title: thread.displayTitle,
                mtimeMs: thread.updatedAtSec * 1000.0
            )
        }

        let resolution = CodexStateSQLiteReader.resolveActiveThread(
            windowTitle: windowTitle,
            liveHints: liveHints,
            recentThreads: recentThreads,
            nowSec: nowSec
        )

        var parsedRollout: CodexRolloutSnapshot?
        if let thread = resolution.thread {
            parsedRollout = rolloutParser.parseRollout(
                threadId: thread.id,
                rolloutPath: thread.rolloutPath,
                fallbackModelSlug: thread.model,
                fallbackEffort: thread.reasoningEffort,
                liveHints: liveHints,
                nowSec: nowSec
            )
        }

        let effectiveQuotas = resolveLatestGlobalQuotas(
            currentRollout: parsedRollout,
            recentThreads: recentThreads,
            nowSec: nowSec
        )
        dailyUsageTracker.recordQuotaObservation(effectiveQuotas, now: now)
        let dailyUsage = dailyUsageTracker.refreshIfNeeded(force: forceRefreshDailyUsage, now: now)
        let cacheTTLProfile = dailyUsageTracker.currentCacheTTLProfile()

        let buildContext = SnapshotBuildContext(
            resolution: resolution,
            recentItems: recentItems,
            liveHints: liveHints,
            quotas: effectiveQuotas,
            cacheTTLProfile: cacheTTLProfile,
            dailyUsage: dailyUsage,
            timestampMs: timestampMs
        )
        if let thread = resolution.thread, let parsed = parsedRollout {
            return buildMatchedSnapshot(thread: thread, parsed: parsed, context: buildContext)
        }
        return buildEmptySnapshot(windowTitle: windowTitle, context: buildContext)
    }
}

private extension CodexTelemetryService {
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
        let blankActivity: LiveActivity = context.liveHints?.isGenerating == true
            ? LiveActivity(state: .thinking, title: L10n.tr("正在深度思考", en: "Thinking"))
            : .waitingForData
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
    /// 聚合账号级最新配额：优先合并当前 rollout 与全局最新活跃线程的 `rate_limits`，避免切看历史旧对话时显示过时配额
    func resolveLatestGlobalQuotas(
        currentRollout: CodexRolloutSnapshot?,
        recentThreads: [CodexThreadRecord],
        nowSec: Double
    ) -> [QuotaBucket] {
        if let current = currentRollout, !current.quotas.isEmpty {
            if current.latestQuotaTimestampSec >= cachedGlobalQuotaTimestampSec || cachedGlobalQuotas.isEmpty {
                cachedGlobalQuotas = current.quotas
                cachedGlobalQuotaTimestampSec = current.latestQuotaTimestampSec
            }
        }

        // 检查全局最近更新的线程是否携带更新的 rate_limits（按文件指纹与 5s 节流避免重复尾扫）
        let freshestThread = recentThreads.first(where: { !$0.rolloutPath.isEmpty })
        if let freshest = freshestThread {
            let stamp = SQLiteDatabaseHelper.fileStamp(atPath: freshest.rolloutPath)
            let stampChanged = stamp != cachedGlobalQuotaSourceStamp
            let throttleDue = lastGlobalQuotaScanAtSec == 0 || (nowSec - lastGlobalQuotaScanAtSec) >= 5.0
            if cachedGlobalQuotas.isEmpty || (stampChanged && throttleDue) {
                lastGlobalQuotaScanAtSec = nowSec
                cachedGlobalQuotaSourceStamp = stamp
                for candidate in recentThreads.prefix(4) where !candidate.rolloutPath.isEmpty {
                    if let tailResult = CodexRolloutParser.readLatestRateLimitsFromTail(rolloutPath: candidate.rolloutPath),
                       !tailResult.quotas.isEmpty {
                        if tailResult.timestampSec >= cachedGlobalQuotaTimestampSec || cachedGlobalQuotas.isEmpty {
                            cachedGlobalQuotas = tailResult.quotas
                            cachedGlobalQuotaTimestampSec = tailResult.timestampSec
                        }
                        break
                    }
                }
            }
        }
        return cachedGlobalQuotas
    }
}
