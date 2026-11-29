import Foundation
import os

/// AgyPulse 核心遥测门面服务：聚合模型目录同步、活跃会话解析、SQLite 增量统计与异步 LS 配额拉取
public final class TelemetryService: Sendable {
    private struct BackgroundSyncState {
        var isQuotaSyncRunning: Bool = false
        var onQuotaRefreshed: (@Sendable ([QuotaBucket]) -> Void)?
    }

    public let sqliteReader: ConversationSQLiteReader
    public let sessionResolver: ActiveSessionResolver
    public let quotaClient: LanguageServerQuotaClient
    public let modelCatalog: ModelCatalog
    private let nowProvider: @Sendable () -> Date
    private let syncStateLock = OSAllocatedUnfairLock(initialState: BackgroundSyncState())

    public init(
        antigravityDir: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity"),
        modelCatalog: ModelCatalog = .shared,
        sqliteReader: ConversationSQLiteReader? = nil,
        sessionResolver: ActiveSessionResolver? = nil,
        quotaClient: LanguageServerQuotaClient? = nil,
        nowProvider: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.modelCatalog = modelCatalog
        self.nowProvider = nowProvider
        self.sqliteReader = sqliteReader ?? ConversationSQLiteReader(
            antigravityDir: antigravityDir,
            modelCatalog: modelCatalog,
            nowProvider: nowProvider
        )
        self.sessionResolver = sessionResolver ?? ActiveSessionResolver(
            antigravityDir: antigravityDir
        )
        self.quotaClient = quotaClient ?? LanguageServerQuotaClient(
            modelCatalog: modelCatalog,
            daemonDirectory: antigravityDir.appendingPathComponent("daemon"),
            nowProvider: nowProvider
        )
    }

    /// 注册后台异步配额刷新完成后的回调（不阻塞本地会话与 SQLite 主读取）
    public func setBackgroundQuotaRefreshedHandler(
        _ handler: (@Sendable ([QuotaBucket]) -> Void)?
    ) {
        syncStateLock.withLock { $0.onQuotaRefreshed = handler }
    }

    /// 异步拉取完整遥测快照（默认热路径零阻塞本地直出，过期配额改由后台异步同步）
    public func fetchSnapshot(
        conversationId: String? = nil,
        windowTitle: String? = nil,
        routeSignal: HostRouteSignal? = nil,
        stepLimit: Int = ConversationSQLiteReader.defaultStepLimit,
        waitForRemoteQuota: Bool = false,
        forceRefreshRecentList: Bool = false
    ) async -> TelemetrySnapshot {
        if waitForRemoteQuota {
            _ = await quotaClient.syncModelCatalog()
        }

        let recentConversations = sqliteReader.getRecentConversations(
            limit: 20,
            forceRefresh: forceRefreshRecentList
        )
        let normalizedLimit = ConversationSQLiteReader.normalizeStepLimit(stepLimit)
        let trimmedReq = conversationId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if (trimmedReq.isEmpty || trimmedReq == "auto") && routeSignal == .blankNewConversation {
            return await makeBlankNewSessionSnapshot(
                recentConversations: recentConversations,
                appliedLimit: normalizedLimit,
                waitForRemoteQuota: waitForRemoteQuota
            )
        }

        let resolvedSession = sessionResolver.resolveActiveConversation(
            windowTitle: windowTitle,
            routeSignal: routeSignal
        )
        let preselectedModelId = resolvedSession?.preselectedModelId
            ?? sessionResolver.readPreselectedModelId()
        let target = resolveTargetSession(
            requestedConversationId: conversationId,
            resolvedSession: resolvedSession,
            recentConversations: recentConversations
        )
        let stats = loadStatsSnapshot(
            targetId: target.id,
            resolvedSession: resolvedSession,
            limit: normalizedLimit
        )
        let quotas = await resolveQuotas(waitForRemoteQuota: waitForRemoteQuota)

        return TelemetrySnapshot(
            conversationId: target.id,
            conversationTitle: resolveDisplayTitle(
                targetId: target.id,
                resolvedSession: resolvedSession,
                recentConversations: recentConversations
            ),
            matchedByWindowTitle: target.matchedByWindow,
            preselectedModelId: preselectedModelId,
            preselectedModelLabel: preselectedModelId.map { modelCatalog.label(for: $0) },
            recentConversations: recentConversations,
            stats: stats,
            quotas: quotas,
            timestampMs: Int64((nowProvider().timeIntervalSince1970 * 1000.0).rounded())
        )
    }

    private func makeBlankNewSessionSnapshot(
        recentConversations: [ConversationListItem],
        appliedLimit: Int,
        waitForRemoteQuota: Bool
    ) async -> TelemetrySnapshot {
        let preselectedModelId = sessionResolver.readPreselectedModelId()
        let preselectedModelLabel = preselectedModelId.map { modelCatalog.label(for: $0) }
        let quotas = await resolveQuotas(waitForRemoteQuota: waitForRemoteQuota)
        var emptyStats = ConversationStatsSnapshot.empty(
            conversationId: "",
            appliedLimit: appliedLimit,
            maxStepLimit: ConversationSQLiteReader.maxStepLimit
        )
        emptyStats.liveActivity = LiveActivity(
            state: .idle,
            title: L10n.tr("新会话 · 等待输入", en: "New Session · Ready"),
            elapsedSec: 0
        )
        let timestampMs = Int64((nowProvider().timeIntervalSince1970 * 1000.0).rounded())
        return TelemetrySnapshot(
            conversationId: "",
            conversationTitle: L10n.tr("新会话", en: "New Session"),
            matchedByWindowTitle: true,
            preselectedModelId: preselectedModelId,
            preselectedModelLabel: preselectedModelLabel,
            recentConversations: recentConversations,
            stats: emptyStats,
            quotas: quotas,
            timestampMs: timestampMs
        )
    }

    private func resolveTargetSession(
        requestedConversationId: String?,
        resolvedSession: ResolvedActiveSession?,
        recentConversations: [ConversationListItem]
    ) -> (id: String, matchedByWindow: Bool) {
        let trimmed = requestedConversationId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty || trimmed == "auto" {
            return (
                resolvedSession?.conversationId ?? recentConversations.first?.id ?? "",
                resolvedSession?.matchedByWindowTitle ?? false
            )
        }
        return (trimmed, false)
    }

    private func resolveAnnotationPlanExecute(
        targetId: String,
        resolvedSession: ResolvedActiveSession?
    ) -> Bool {
        guard !targetId.isEmpty else { return false }
        if let resolvedSession, resolvedSession.conversationId == targetId {
            return resolvedSession.isPlanExecute
        }
        return sessionResolver.isPlanExecute(for: targetId)
    }

    private func loadStatsSnapshot(
        targetId: String,
        resolvedSession: ResolvedActiveSession?,
        limit: Int
    ) -> ConversationStatsSnapshot {
        guard !targetId.isEmpty else {
            return .empty(
                conversationId: "",
                appliedLimit: limit,
                maxStepLimit: ConversationSQLiteReader.maxStepLimit
            )
        }
        let annotationPlanExecute = resolveAnnotationPlanExecute(
            targetId: targetId,
            resolvedSession: resolvedSession
        )
        return sqliteReader.parseConversationStats(
            conversationId: targetId,
            stepLimit: limit,
            annotationPlanExecute: annotationPlanExecute
        )
    }

    private func resolveQuotas(waitForRemoteQuota: Bool) async -> [QuotaBucket] {
        if waitForRemoteQuota {
            return await quotaClient.fetchQuotaSummary()
        }
        let cached = await quotaClient.cachedQuotaSnapshot()
        await triggerBackgroundQuotaRefreshIfNeeded()
        return cached
    }

    private func triggerBackgroundQuotaRefreshIfNeeded() async {
        let modelStale = await quotaClient.isModelCatalogStale()
        let quotaStale = await quotaClient.isQuotaCacheStale()
        guard modelStale || quotaStale else { return }

        let canStart = syncStateLock.withLock { state -> Bool in
            guard !state.isQuotaSyncRunning else { return false }
            state.isQuotaSyncRunning = true
            return true
        }
        guard canStart else { return }

        let client = quotaClient
        let lock = syncStateLock
        Task.detached(priority: .utility) {
            defer {
                lock.withLock { $0.isQuotaSyncRunning = false }
            }
            if modelStale {
                _ = await client.syncModelCatalog()
            }
            let refreshed: [QuotaBucket]
            if await client.isQuotaCacheStale() {
                refreshed = await client.fetchQuotaSummary()
            } else {
                refreshed = await client.cachedQuotaSnapshot()
            }
            if !refreshed.isEmpty {
                let callback = lock.withLock { $0.onQuotaRefreshed }
                callback?(refreshed)
            }
        }
    }

    private func resolveDisplayTitle(
        targetId: String,
        resolvedSession: ResolvedActiveSession?,
        recentConversations: [ConversationListItem]
    ) -> String {
        guard !targetId.isEmpty else { return L10n.tr("暂无活跃会话", en: "No active session") }
        if let found = recentConversations.first(where: { $0.id == targetId }) {
            return found.title
        }
        if let resolvedSession, resolvedSession.conversationId == targetId {
            return resolvedSession.title
        }
        return String(targetId.prefix(8))
    }
}
