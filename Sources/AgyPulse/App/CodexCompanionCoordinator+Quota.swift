import AgyPulseCore
import Foundation

/// CodexCompanionCoordinator 的后台每日消耗与实时配额刷新回调扩展
extension CodexCompanionCoordinator {
    func installBackgroundDailyUsageHandler() {
        telemetryService.setBackgroundDailyUsageRefreshedHandler { [weak self] dailyUsage, cacheTTLProfile in
            Task { @MainActor [weak self] in
                self?.applyBackgroundDailyUsageRefresh(
                    dailyUsage: dailyUsage,
                    cacheTTLProfile: cacheTTLProfile
                )
            }
        }
    }

    func installBackgroundQuotaHandler() {
        telemetryService.setBackgroundQuotaRefreshedHandler { [weak self] quotas in
            Task { @MainActor [weak self] in
                self?.applyBackgroundQuotaRefresh(quotas)
            }
        }
    }

    func applyBackgroundQuotaRefresh(_ quotas: [QuotaBucket]) {
        guard !quotas.isEmpty else { return }
        var anyUpdated = false
        for hostID in snapshotsByHost.keys {
            guard var current = snapshotsByHost[hostID], current.quotas != quotas else {
                continue
            }
            current.quotas = quotas
            snapshotsByHost[hostID] = current
            anyUpdated = true
        }
        if anyUpdated {
            lastDisplayRefreshUptime = ProcessInfo.processInfo.systemUptime
            refreshAllDisplayModels()
        }
    }

    func applyBackgroundDailyUsageRefresh(
        dailyUsage: DailyUsageSnapshot,
        cacheTTLProfile: CacheTTLProfileSnapshot
    ) {
        var anyUpdated = false
        for hostID in snapshotsByHost.keys {
            guard var current = snapshotsByHost[hostID] else { continue }
            guard current.dailyUsage != dailyUsage || current.cacheTTLProfile != cacheTTLProfile else {
                continue
            }
            current.dailyUsage = dailyUsage
            current.cacheTTLProfile = cacheTTLProfile
            snapshotsByHost[hostID] = current
            anyUpdated = true
        }
        if anyUpdated {
            lastDisplayRefreshUptime = ProcessInfo.processInfo.systemUptime
            refreshAllDisplayModels()
        }
    }
}
