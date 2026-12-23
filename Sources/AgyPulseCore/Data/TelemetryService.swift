import Foundation
import os

/// AgyPulse 核心遥测门面服务：聚合模型目录同步、活跃会话解析、SQLite 增量统计与异步 LS 配额拉取
public final class TelemetryService: Sendable {
    struct BackgroundSyncState {
        var isQuotaSyncRunning: Bool = false
        var onQuotaRefreshed: (@Sendable ([QuotaBucket]) -> Void)?
        var onQuotaLoadingStateChanged: (@Sendable (Bool) -> Void)?
        var isCacheTTLScanRunning: Bool = false
        var lastIncrementalFingerprintByConv: [String: String] = [:]
        var onCacheTTLRefreshed: (@Sendable (CacheTTLProfileSnapshot) -> Void)?
        var isDailyUsageScanRunning: Bool = false
        var lastDailyFingerprintByConv: [String: String] = [:]
        var onDailyUsageRefreshed: (@Sendable (DailyUsageSnapshot) -> Void)?
        var isSessionTreeScanRunning: Bool = false
        var lastTreeStatuses: [String: ConversationSummaryRunStatus]?
        var lastTreeScan: (root: String, uptime: TimeInterval)?
        var onSessionTreeUsageRefreshed: (@Sendable (String, SessionTreeUsageSnapshot) -> Void)?
    }

    public let sqliteReader: ConversationSQLiteReader
    public let sessionResolver: ActiveSessionResolver
    public let quotaClient: LanguageServerQuotaClient
    public let modelCatalog: ModelCatalog
    public let cacheTTLTracker: CacheTTLProfileTracker
    public let dailyUsageTracker: DailyUsageTracker
    let antigravityDir: URL
    private let swarmDetector = SwarmSessionDetector()
    let sessionTreeUsageTracker: SessionTreeUsageTracker
    private let nowProvider: @Sendable () -> Date
    let startedAt = ContinuousClock.now
    let syncStateLock = OSAllocatedUnfairLock(initialState: BackgroundSyncState())

    public init(
        antigravityDir: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity"),
        modelCatalog: ModelCatalog = .shared,
        sqliteReader: ConversationSQLiteReader? = nil,
        sessionResolver: ActiveSessionResolver? = nil,
        quotaClient: LanguageServerQuotaClient? = nil,
        cacheTTLTracker: CacheTTLProfileTracker? = nil,
        dailyUsageTracker: DailyUsageTracker? = nil,
        nowProvider: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.antigravityDir = antigravityDir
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
        self.cacheTTLTracker = cacheTTLTracker ?? CacheTTLProfileTracker(
            antigravityDir: antigravityDir,
            nowProvider: nowProvider
        )
        self.dailyUsageTracker = dailyUsageTracker ?? DailyUsageTracker(
            antigravityDir: antigravityDir,
            modelCatalog: modelCatalog,
            nowProvider: nowProvider
        )
        self.sessionTreeUsageTracker = SessionTreeUsageTracker(antigravityDir: antigravityDir)
    }

    /// 注册后台异步配额刷新完成后的回调（不阻塞本地会话与 SQLite 主读取）
    public func setBackgroundQuotaRefreshedHandler(
        _ handler: (@Sendable ([QuotaBucket]) -> Void)?
    ) {
        syncStateLock.withLock { $0.onQuotaRefreshed = handler }
    }

    /// 注册后台动态缓存 TTL 画像刷新完成后的回调
    public func setBackgroundCacheTTLRefreshedHandler(
        _ handler: (@Sendable (CacheTTLProfileSnapshot) -> Void)?
    ) {
        syncStateLock.withLock { $0.onCacheTTLRefreshed = handler }
    }

    /// 注册后台今日消耗快照刷新完成后的回调
    public func setBackgroundDailyUsageRefreshedHandler(
        _ handler: (@Sendable (DailyUsageSnapshot) -> Void)?
    ) {
        syncStateLock.withLock { $0.onDailyUsageRefreshed = handler }
    }

    /// 异步拉取完整遥测快照（默认热路径零阻塞本地直出，过期配额改由后台异步同步；支持强制刷新配额）
    public func fetchSnapshot(
        conversationId: String? = nil,
        windowTitle: String? = nil,
        routeSignal: HostRouteSignal? = nil,
        stepLimit: Int = ConversationSQLiteReader.defaultStepLimit,
        waitForRemoteQuota: Bool = false,
        forceRefreshRecentList: Bool = false,
        forceRefreshQuota: Bool = false
    ) async -> TelemetrySnapshot {
        if waitForRemoteQuota {
            _ = await quotaClient.syncModelCatalog()
        } else if !forceRefreshQuota {
            await triggerBackgroundQuotaRefreshIfNeeded()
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
                waitForRemoteQuota: waitForRemoteQuota,
                forceRefreshQuota: forceRefreshQuota
            )
        }

        let resolvedSession = sessionResolver.resolveActiveConversation(
            windowTitle: windowTitle,
            routeSignal: routeSignal
        )
        let target = resolveTargetSession(
            requestedConversationId: conversationId,
            resolvedSession: resolvedSession,
            recentConversations: recentConversations
        )
        let request = ActiveSessionSnapshotRequest(
            target: target,
            resolvedSession: resolvedSession,
            recentConversations: recentConversations,
            limit: normalizedLimit,
            waitForRemoteQuota: waitForRemoteQuota,
            forceRefreshQuota: forceRefreshQuota
        )
        let snapshot = await buildActiveSessionSnapshot(request)
        triggerBackgroundCacheTTLRefreshIfNeeded(
            activeConversationId: snapshot.conversationId,
            statsFingerprint: snapshot.stats.stepsFingerprint
        )
        triggerBackgroundDailyUsageRefreshIfNeeded(
            activeConversationId: snapshot.conversationId,
            statsFingerprint: snapshot.stats.stepsFingerprint
        )
        return snapshot
    }
}

private extension TelemetryService {
    struct ActiveSessionSnapshotRequest {
        let target: (id: String, matchedByWindow: Bool)
        let resolvedSession: ResolvedActiveSession?
        let recentConversations: [ConversationListItem]
        let limit: Int
        let waitForRemoteQuota: Bool
        let forceRefreshQuota: Bool
    }

    func buildActiveSessionSnapshot(_ request: ActiveSessionSnapshotRequest) async -> TelemetrySnapshot {
        let preselectedModelId = request.resolvedSession?.preselectedModelId
            ?? sessionResolver.readPreselectedModelId()
        let summaryStatuses = sqliteReader.resolveAllSummaryRunStatuses()
        let stats = loadStatsSnapshot(
            summaryStatuses: summaryStatuses,
            targetId: request.target.id,
            resolvedSession: request.resolvedSession,
            limit: request.limit
        )
        let quotas = await resolveQuotas(waitForRemoteQuota: request.waitForRemoteQuota, forceRefreshQuota: request.forceRefreshQuota)
        let swarmSession = swarmDetector.detectEnriched(
            antigravityDir: antigravityDir, targetId: request.target.id,
            liveActivity: stats.liveActivity, summaryStatuses: summaryStatuses, sqliteReader: sqliteReader
        )
        let cachedTree = sessionTreeUsageTracker.cachedTreeUsage(rootConversationId: request.target.id)
        let hasDescendants = sessionTreeUsageTracker.hasPotentialDescendants(
            rootConversationId: request.target.id, summaryStatuses: summaryStatuses, swarmSession: swarmSession
        )
        if hasDescendants {
            triggerBackgroundSessionTreeRefreshIfNeeded(
                rootConversationId: request.target.id, summaryStatuses: summaryStatuses, swarmSession: swarmSession
            )
        }
        let dailySnapshot = dailyUsageTracker.currentSnapshot()
        let loadingState = buildLoadingState(
            quotas: quotas, dailyUsage: dailySnapshot, hasDescendants: hasDescendants, cachedTree: cachedTree
        )
        return TelemetrySnapshot(
            conversationId: request.target.id,
            conversationTitle: resolveDisplayTitle(
                targetId: request.target.id, resolvedSession: request.resolvedSession, recentConversations: request.recentConversations
            ),
            matchedByWindowTitle: request.target.matchedByWindow,
            preselectedModelId: preselectedModelId,
            preselectedModelLabel: preselectedModelId.map { modelCatalog.label(for: $0) },
            recentConversations: request.recentConversations,
            stats: stats,
            quotas: quotas,
            timestampMs: Int64((nowProvider().timeIntervalSince1970 * 1000.0).rounded()),
            cacheTTLProfile: cacheTTLTracker.currentProfile(),
            dailyUsage: dailySnapshot,
            swarmSession: swarmSession,
            sessionTreeUsage: cachedTree ?? .empty,
            loadingState: loadingState
        )
    }
    func makeBlankNewSessionSnapshot(
        recentConversations: [ConversationListItem],
        appliedLimit: Int,
        waitForRemoteQuota: Bool,
        forceRefreshQuota: Bool
    ) async -> TelemetrySnapshot {
        let preselectedModelId = sessionResolver.readPreselectedModelId()
        let preselectedModelLabel = preselectedModelId.map { modelCatalog.label(for: $0) }
        let quotas = await resolveQuotas(
            waitForRemoteQuota: waitForRemoteQuota,
            forceRefreshQuota: forceRefreshQuota
        )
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
        let dailySnapshot = dailyUsageTracker.currentSnapshot()
        let loadingState = buildLoadingState(
            quotas: quotas,
            dailyUsage: dailySnapshot,
            hasDescendants: false,
            cachedTree: nil
        )
        return TelemetrySnapshot(
            conversationId: "",
            conversationTitle: L10n.tr("新会话", en: "New Session"),
            matchedByWindowTitle: true,
            preselectedModelId: preselectedModelId,
            preselectedModelLabel: preselectedModelLabel,
            recentConversations: recentConversations,
            stats: emptyStats,
            quotas: quotas,
            timestampMs: timestampMs,
            cacheTTLProfile: cacheTTLTracker.currentProfile(),
            dailyUsage: dailySnapshot,
            loadingState: loadingState
        )
    }

    func resolveTargetSession(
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

    func resolveAnnotationPlanExecute(
        targetId: String,
        resolvedSession: ResolvedActiveSession?
    ) -> Bool {
        guard !targetId.isEmpty else { return false }
        if let resolvedSession, resolvedSession.conversationId == targetId {
            return resolvedSession.isPlanExecute
        }
        return sessionResolver.isPlanExecute(for: targetId)
    }

    func loadStatsSnapshot(
        summaryStatuses: [String: ConversationSummaryRunStatus],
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
            annotationPlanExecute: annotationPlanExecute, summaryStatuses: summaryStatuses
        )
    }

    func resolveQuotas(waitForRemoteQuota: Bool, forceRefreshQuota: Bool) async -> [QuotaBucket] {
        let quotas: [QuotaBucket]
        if forceRefreshQuota {
            quotas = await quotaClient.fetchQuotaSummary(forceRefresh: true)
            if await quotaClient.isModelCatalogStale() {
                _ = await quotaClient.syncModelCatalog()
            }
        } else if waitForRemoteQuota {
            quotas = await quotaClient.fetchQuotaSummary()
        } else {
            quotas = await quotaClient.cachedQuotaSnapshot()
        }
        if !quotas.isEmpty {
            _ = dailyUsageTracker.recordQuotas(quotas)
        }
        return quotas
    }

    func triggerBackgroundQuotaRefreshIfNeeded() async {
        await triggerBackgroundQuotaRefresh(force: false)
    }

    func triggerBackgroundCacheTTLRefreshIfNeeded(
        activeConversationId: String,
        statsFingerprint: String
    ) {
        let needFullScan = cacheTTLTracker.isFullScanStale()
        let needIncremental = !needFullScan && !activeConversationId.isEmpty && syncStateLock.withLock { state in
            state.lastIncrementalFingerprintByConv[activeConversationId] != statsFingerprint
        }
        guard needFullScan || needIncremental else { return }

        let canStart = syncStateLock.withLock { state -> Bool in
            guard !state.isCacheTTLScanRunning else { return false }
            state.isCacheTTLScanRunning = true
            if needIncremental {
                state.lastIncrementalFingerprintByConv[activeConversationId] = statsFingerprint
                if state.lastIncrementalFingerprintByConv.count > 16 {
                    state.lastIncrementalFingerprintByConv.removeAll()
                    state.lastIncrementalFingerprintByConv[activeConversationId] = statsFingerprint
                }
            }
            return true
        }
        guard canStart else { return }

        let tracker = cacheTTLTracker
        let lock = syncStateLock
        Task.detached(priority: .utility) { [startedAt] in
            if needFullScan { try? await Task.sleep(until: startedAt + .seconds(3), clock: .continuous) }
            defer {
                lock.withLock { $0.isCacheTTLScanRunning = false }
            }
            if needFullScan {
                let profile = tracker.refreshFullScan()
                let callback = lock.withLock { $0.onCacheTTLRefreshed }
                callback?(profile)
            } else if let profile = tracker.refreshSingleConversation(conversationId: activeConversationId) {
                let callback = lock.withLock { $0.onCacheTTLRefreshed }
                callback?(profile)
            }
        }
    }

    func resolveDisplayTitle(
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
