import AgyPulseCore
import AppKit
import Foundation
import Observation

/// 原生 `.ips` 崩溃日志扫描、脱敏摘要管理与 PostHog 匿名上报协调器
@MainActor
@Observable
final class CrashReportCoordinator {
    static let shared = CrashReportCoordinator()

    private(set) var recentCrashes: [SanitizedCrashSummary] = []
    private(set) var isScanning = false
    var latestCrash: SanitizedCrashSummary? { recentCrashes.first }

    @ObservationIgnored private let analyticsStore: InstallAnalyticsStore
    @ObservationIgnored private let crashStore: CrashReportStore
    @ObservationIgnored private let bundle: Bundle
    @ObservationIgnored private let diagnosticDirectories: [URL]
    @ObservationIgnored private let isDebugBuild: Bool
    @ObservationIgnored private let isPreviewProcess: Bool
    @ObservationIgnored private let sendRequest: InstallAnalyticsSendAction
    @ObservationIgnored private var activeTask: Task<Void, Never>?
    @ObservationIgnored private var isWorkingInFlight = false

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
        analyticsStore: InstallAnalyticsStore = InstallAnalyticsStore(),
        crashStore: CrashReportStore = CrashReportStore(),
        bundle: Bundle = .main,
        diagnosticDirectories: [URL]? = nil,
        isDebugBuild: Bool = InstallAnalyticsConfiguration.defaultIsDebugBuild,
        isPreviewProcess: Bool = ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1",
        sendRequest: InstallAnalyticsSendAction? = nil
    ) {
        self.analyticsStore = analyticsStore
        self.crashStore = crashStore
        self.bundle = bundle
        self.diagnosticDirectories = diagnosticDirectories ?? Self.defaultDiagnosticDirectories()
        self.isDebugBuild = isDebugBuild
        self.isPreviewProcess = isPreviewProcess
        self.sendRequest = sendRequest ?? Self.defaultSendRequest
    }

    /// 启动后低优先级后台扫描 `.ips`；满足统计开关与非 Debug 保护时静默上报未发送的崩溃摘要
    func scanAndReportOnLaunchIfNeeded(isAnalyticsEnabled: Bool) {
        guard !isWorkingInFlight else { return }
        let configuration = currentConfiguration(isUserEnabled: isAnalyticsEnabled)
        let directories = diagnosticDirectories
        let targetAnalyticsStore = analyticsStore
        let targetCrashStore = crashStore
        let runtime = InstallAnalyticsRuntimeContext.current(bundle: bundle)
        let sender = sendRequest

        isWorkingInFlight = true
        isScanning = true
        activeTask = Task.detached(priority: .utility) { [weak self] in
            let summaries = IPSReportParser.scanDiagnosticDirectories(directories)
            await MainActor.run { [weak self] in
                self?.recentCrashes = summaries
                self?.isScanning = false
            }

            guard !Task.isCancelled, configuration.canReport, !summaries.isEmpty else {
                await MainActor.run { [weak self] in
                    self?.isWorkingInFlight = false
                    self?.activeTask = nil
                }
                return
            }

            let deliveredIds = await CrashReportSubmissionPolicy.submitPendingReports(
                summaries: summaries,
                configuration: configuration,
                analyticsStore: targetAnalyticsStore,
                crashStore: targetCrashStore,
                runtime: runtime,
                sendRequest: sender
            )

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isWorkingInFlight = false
                self.activeTask = nil
                if !deliveredIds.isEmpty {
                    let fingerprints = summaries
                        .filter { deliveredIds.contains($0.incidentId) }
                        .map(\.fingerprint)
                        .joined(separator: ",")
                    AgyPulseLog.crash.notice(
                        "脱敏崩溃摘要已匿名送达 count=\(deliveredIds.count) fp=\(fingerprints, privacy: .public)"
                    )
                }
            }
        }
    }

    /// 手动或进入设置页时异步刷新最近 14 天内的脱敏崩溃列表（纯本地只读，不发网络请求）
    func refreshRecentCrashes() async {
        guard !isScanning else { return }
        isScanning = true
        let directories = diagnosticDirectories
        let summaries = await Task.detached(priority: .utility) {
            IPSReportParser.scanDiagnosticDirectories(directories)
        }.value
        recentCrashes = summaries
        isScanning = false
    }

    /// 构造单个崩溃摘要的脱敏 JSON、Markdown 与预填 GitHub Issue URL
    func buildDiagnosticArtifacts(for summary: SanitizedCrashSummary) -> CrashDiagnosticArtifacts {
        CrashDiagnosticReportBuilder.build(summary: summary)
    }

    /// 复制脱敏崩溃 Markdown 摘要到系统剪贴板
    @discardableResult
    func copyCrashSummary(_ summary: SanitizedCrashSummary) -> CrashDiagnosticArtifacts {
        let artifacts = buildDiagnosticArtifacts(for: summary)
        writeTextToGeneralPasteboard(artifacts.markdownSummary)
        return artifacts
    }

    /// 复制完整脱敏 Markdown 至剪贴板并打开预填 GitHub Issue 页面
    @discardableResult
    func openGitHubIssue(for summary: SanitizedCrashSummary) -> CrashDiagnosticArtifacts {
        let artifacts = buildDiagnosticArtifacts(for: summary)
        writeTextToGeneralPasteboard(artifacts.markdownSummary)
        NSWorkspace.shared.open(artifacts.githubIssueURL)
        return artifacts
    }

    /// 退出应用时取消后台扫描/上报任务
    func stop() {
        activeTask?.cancel()
        activeTask = nil
        isWorkingInFlight = false
        isScanning = false
    }

    private func currentConfiguration(isUserEnabled: Bool) -> InstallAnalyticsConfiguration {
        InstallAnalyticsConfiguration.fromBundle(
            bundle,
            isUserEnabled: isUserEnabled,
            isDebugBuild: isDebugBuild,
            isPreviewProcess: isPreviewProcess
        )
    }

    private func writeTextToGeneralPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private static func defaultDiagnosticDirectories() -> [URL] {
        let reportsDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/DiagnosticReports", isDirectory: true)
        return [
            reportsDir,
            reportsDir.appendingPathComponent("Retired", isDirectory: true),
        ]
    }

    private static let defaultSendRequest: InstallAnalyticsSendAction = { request in
        let (_, response) = try await ephemeralSession.data(for: request)
        return response as? HTTPURLResponse
    }
}
