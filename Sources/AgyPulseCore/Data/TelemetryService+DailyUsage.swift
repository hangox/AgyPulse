import Foundation

extension TelemetryService {
    func triggerBackgroundDailyUsageRefreshIfNeeded(
        activeConversationId: String,
        statsFingerprint: String
    ) {
        let needFullScan = dailyUsageTracker.isFullScanStale()
        let needIncremental = !needFullScan && !activeConversationId.isEmpty && syncStateLock.withLock { state in
            state.lastDailyFingerprintByConv[activeConversationId] != statsFingerprint
        }
        guard needFullScan || needIncremental else { return }

        let canStart = syncStateLock.withLock { state -> Bool in
            guard !state.isDailyUsageScanRunning else { return false }
            state.isDailyUsageScanRunning = true
            if needIncremental {
                state.lastDailyFingerprintByConv[activeConversationId] = statsFingerprint
                if state.lastDailyFingerprintByConv.count > 16 {
                    state.lastDailyFingerprintByConv.removeAll()
                    state.lastDailyFingerprintByConv[activeConversationId] = statsFingerprint
                }
            }
            return true
        }
        guard canStart else { return }

        let tracker = dailyUsageTracker
        let lock = syncStateLock
        Task.detached(priority: .utility) { [startedAt] in
            defer {
                lock.withLock { $0.isDailyUsageScanRunning = false }
            }
            if needFullScan {
                try? await Task.sleep(until: startedAt + .seconds(1), clock: .continuous)
                let nextSnapshot = tracker.refreshFullScan()
                let callback = lock.withLock { $0.onDailyUsageRefreshed }
                callback?(nextSnapshot)
            } else if let nextSnapshot = tracker.refreshSingleConversation(conversationId: activeConversationId) {
                let callback = lock.withLock { $0.onDailyUsageRefreshed }
                callback?(nextSnapshot)
            }
        }
    }
}
