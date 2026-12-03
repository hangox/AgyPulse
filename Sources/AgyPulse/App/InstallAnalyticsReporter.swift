import AgyPulseCore
import Foundation
import Observation

/// 档位 2 匿名安装与版本升级上报器（零第三方依赖，原生 URLSession 异步低优先级短超时发送）
@MainActor
@Observable
final class InstallAnalyticsReporter {
    static let shared = InstallAnalyticsReporter()

    private(set) var isEnabled: Bool
    private(set) var hasJustResetDistinctId = false

    @ObservationIgnored private let store: InstallAnalyticsStore
    @ObservationIgnored private let bundle: Bundle
    @ObservationIgnored private let isDebugBuild: Bool
    @ObservationIgnored private let isPreviewProcess: Bool
    @ObservationIgnored private let sendRequest: InstallAnalyticsSendAction
    @ObservationIgnored private var isReportingInFlight = false
    @ObservationIgnored private var activeReportTask: Task<Void, Never>?

    private static let ephemeralSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = InstallAnalyticsPolicy.requestTimeoutSeconds
        config.timeoutIntervalForResource = InstallAnalyticsPolicy.resourceTimeoutSeconds
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    init(
        store: InstallAnalyticsStore = InstallAnalyticsStore(),
        bundle: Bundle = .main,
        isDebugBuild: Bool = InstallAnalyticsConfiguration.defaultIsDebugBuild,
        isPreviewProcess: Bool = ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1",
        sendRequest: InstallAnalyticsSendAction? = nil
    ) {
        self.store = store
        self.bundle = bundle
        self.isDebugBuild = isDebugBuild
        self.isPreviewProcess = isPreviewProcess
        self.isEnabled = store.isEnabled
        self.sendRequest = sendRequest ?? Self.defaultSendRequest
    }

    /// 启动完成后异步低优先级执行档位 2 上报检查；同版本重启、Debug、关闭开关或空配置时立即静音退出
    func reportLaunchIfNeeded() {
        guard !isReportingInFlight else { return }
        let configuration = currentConfiguration()
        guard configuration.canReport else { return }

        let distinctId = store.loadOrCreateDistinctId()
        let runtime = InstallAnalyticsRuntimeContext.current(bundle: bundle)
        let reportedVersion = store.loadReportedInstallVersion()
        guard InstallAnalyticsPolicy.evaluate(
            configuration: configuration,
            reportedInstallVersion: reportedVersion,
            distinctId: distinctId,
            runtime: runtime
        ) != nil else {
            return
        }

        isReportingInFlight = true
        let targetStore = store
        let sender = sendRequest
        activeReportTask = Task.detached(priority: .utility) { [weak self] in
            let sentEvent = await InstallAnalyticsPolicy.submitIfNeeded(
                configuration: configuration,
                store: targetStore,
                runtime: runtime,
                sendRequest: sender
            )
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isReportingInFlight = false
                self.activeReportTask = nil
                if let sentEvent {
                    AgyPulseLog.analytics.notice("匿名安装统计已送达 event=\(sentEvent.rawValue, privacy: .public)")
                }
            }
        }
    }

    /// 切换「发送匿名安装与版本统计」开关（默认开启；关闭后取消在途请求）
    func setEnabled(_ enabled: Bool) {
        guard isEnabled != enabled else { return }
        isEnabled = enabled
        store.setEnabled(enabled)
        if !enabled {
            stop()
        } else {
            reportLaunchIfNeeded()
        }
    }

    /// 一键重置本地随机匿名统计 ID（UUID v4）
    @discardableResult
    func resetDistinctId() -> String {
        let regenerated = store.resetDistinctId()
        hasJustResetDistinctId = true
        AgyPulseLog.analytics.notice("已重置本地匿名统计 ID")
        return regenerated
    }

    /// 清除设置页面内「已重置」瞬态提示
    func clearResetNotice() {
        hasJustResetDistinctId = false
    }

    /// 退出应用或关闭开关时取消在途后台上报任务
    func stop() {
        activeReportTask?.cancel()
        activeReportTask = nil
        isReportingInFlight = false
    }

    private func currentConfiguration() -> InstallAnalyticsConfiguration {
        InstallAnalyticsConfiguration.fromBundle(
            bundle,
            isUserEnabled: isEnabled,
            isDebugBuild: isDebugBuild,
            isPreviewProcess: isPreviewProcess
        )
    }

    private static let defaultSendRequest: InstallAnalyticsSendAction = { request in
        let (_, response) = try await ephemeralSession.data(for: request)
        return response as? HTTPURLResponse
    }
}
