import Foundation

/// TelemetryService 异步懒加载扩展：配额后台拉取、配额加载态通知与衍生子会话树后台聚合
extension TelemetryService {
    /// 注册后台配额拉取进行中状态回调（仅用于 UI 区分「首次加载中」与「暂无配额数据」）
    public func setBackgroundQuotaLoadingStateHandler(
        _ handler: (@Sendable (Bool) -> Void)?
    ) {
        syncStateLock.withLock { $0.onQuotaLoadingStateChanged = handler }
    }

    /// 注册后台衍生子会话树汇总完成后的回调（避免阻塞首帧与活跃会话切换）
    public func setBackgroundSessionTreeRefreshedHandler(
        _ handler: (@Sendable (String, SessionTreeUsageSnapshot) -> Void)?
    ) {
        syncStateLock.withLock { $0.onSessionTreeUsageRefreshed = handler }
    }

    /// 非阻塞触发后台配额刷新（支持强刷与过期检查，并发去重）
    public func triggerBackgroundQuotaRefresh(force: Bool = false) async {
        let modelStale = await quotaClient.isModelCatalogStale()
        let quotaStale: Bool
        if force {
            quotaStale = true
        } else {
            quotaStale = await quotaClient.isQuotaCacheStale()
        }
        guard modelStale || quotaStale else { return }

        let canStart = syncStateLock.withLock { state -> Bool in
            guard !state.isQuotaSyncRunning else { return false }
            state.isQuotaSyncRunning = true
            return true
        }
        guard canStart else { return }

        let startCallback = syncStateLock.withLock { $0.onQuotaLoadingStateChanged }
        startCallback?(true)

        let client = quotaClient
        let lock = syncStateLock
        let dailyTracker = dailyUsageTracker
        Task.detached(priority: .utility) {
            defer {
                let endCallback = lock.withLock { state -> (@Sendable (Bool) -> Void)? in
                    state.isQuotaSyncRunning = false
                    return state.onQuotaLoadingStateChanged
                }
                endCallback?(false)
            }
            var shouldFetchQuota = quotaStale
            if !shouldFetchQuota {
                shouldFetchQuota = await client.isQuotaCacheStale()
            }
            let refreshed = shouldFetchQuota
                ? await client.fetchQuotaSummary(forceRefresh: force)
                : await client.cachedQuotaSnapshot()
            if !refreshed.isEmpty {
                let callback = lock.withLock { $0.onQuotaRefreshed }
                callback?(refreshed)
                if let dailySnapshot = dailyTracker.recordQuotas(refreshed) {
                    let dailyCallback = lock.withLock { $0.onDailyUsageRefreshed }
                    dailyCallback?(dailySnapshot)
                }
            }
            if modelStale {
                _ = await client.syncModelCatalog()
            }
        }
    }

    func triggerBackgroundSessionTreeRefreshIfNeeded(
        rootConversationId: String,
        summaryStatuses: [String: ConversationSummaryRunStatus],
        swarmSession: SwarmSessionSnapshot?
    ) {
        let now = ProcessInfo.processInfo.systemUptime
        let canStart = syncStateLock.withLock { state -> Bool in
            guard !state.isSessionTreeScanRunning else { return false }
            if let last = state.lastTreeScan, last.root == rootConversationId {
                let elapsed = now - last.uptime
                if elapsed < 3 { return false }
                if elapsed < 12, let previous = sessionTreeUsageTracker.cachedTreeUsage(rootConversationId: rootConversationId),
                   !previous.children.contains(where: { $0.isRunning }), swarmSession == nil,
                   state.lastTreeStatuses == summaryStatuses { return false }
            }
            state.lastTreeStatuses = summaryStatuses
            state.lastTreeScan = (rootConversationId, now)
            state.isSessionTreeScanRunning = true
            return true
        }
        guard canStart else { return }

        let tracker = sessionTreeUsageTracker
        let lock = syncStateLock
        Task.detached(priority: .utility) {
            defer {
                lock.withLock { $0.isSessionTreeScanRunning = false }
            }
            let resolved = tracker.resolveTreeUsage(
                rootConversationId: rootConversationId,
                summaryStatuses: summaryStatuses,
                swarmSession: swarmSession
            )
            let callback = lock.withLock { $0.onSessionTreeUsageRefreshed }
            callback?(rootConversationId, resolved)
        }
    }

    func buildLoadingState(
        quotas: [QuotaBucket],
        dailyUsage: DailyUsageSnapshot,
        hasDescendants: Bool,
        cachedTree: SessionTreeUsageSnapshot?
    ) -> TelemetryLoadingState {
        let flags = syncStateLock.withLock {
            (quota: $0.isQuotaSyncRunning, daily: $0.isDailyUsageScanRunning)
        }
        return TelemetryLoadingState(
            isSessionLoading: false,
            isQuotaLoading: flags.quota && quotas.isEmpty,
            isDailyUsageLoading: flags.daily && !dailyUsage.hasData && dailyUsage.yesterdayBrief == nil,
            isSessionTreeLoading: hasDescendants && cachedTree == nil
        )
    }
}
