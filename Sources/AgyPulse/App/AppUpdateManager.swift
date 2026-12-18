import AgyPulseCore
import AppKit
import Foundation
import Observation
import Sparkle

/// 基于 Sparkle 2 的正式版自动更新管理器（适配 LSUIElement 后台伴随应用：温柔提醒 + 弹窗自动置前 + 重启前优雅释放）
@MainActor
@Observable
final class AppUpdateManager: NSObject {
    static let shared = AppUpdateManager()

    private(set) var status: AppUpdateStatus = .idle
    private(set) var isUpdateSupported = false
    private(set) var canCheckForUpdates = false
    private(set) var automaticallyChecksForUpdates = true
    private(set) var automaticallyDownloadsUpdates = false
    private(set) var checkFrequency: AppUpdateCheckFrequency = .daily
    private(set) var lastCheckedAt: Date?
    private(set) var isPresentingUpdateUI = false
    private(set) var unavailableReason: String?
    private(set) var dismissedInlineUpdateVersionKey: String?

    /// 即将展示 Sparkle 交互弹窗时回调（用于临时切为 .regular 激活前台，避免被下层窗口遮挡）
    @ObservationIgnored var onWillPresentUpdateUI: (() -> Void)?
    /// Sparkle 交互弹窗结束时回调（用于评估是否切回 .accessory 无 Dock 模式）
    @ObservationIgnored var onDidFinishUpdateUI: (() -> Void)?
    /// Sparkle 即将重启替换应用包前回调（用于释放事件监听、SQLite 句柄与伴随浮窗）
    @ObservationIgnored var onBeforeRelaunch: (() -> Void)?
    /// 菜单栏角标或主界面内嵌更新状态变化时回调（用于同步状态栏圆点、Tooltip 与抽屉预留高度）
    @ObservationIgnored var onMenuBarBadgeStateChanged: (() -> Void)?

    @ObservationIgnored private let hostBundle: Bundle
    @ObservationIgnored private let userDefaults: UserDefaults
    @ObservationIgnored private var updaterController: SPUStandardUpdaterController?
    @ObservationIgnored private var canCheckObservation: NSKeyValueObservation?
    @ObservationIgnored private var delayedStartupTask: Task<Void, Never>?
    @ObservationIgnored private var hasStartedUpdater = false
    @ObservationIgnored private var isOnboardingCompleted = false
    @ObservationIgnored private var pendingImmediateInstallHandler: (() -> Void)?
    @ObservationIgnored private var isPreviewingUpdate = false

    init(hostBundle: Bundle = .main, userDefaults: UserDefaults = .standard) {
        self.hostBundle = hostBundle
        self.userDefaults = userDefaults
        self.dismissedInlineUpdateVersionKey = userDefaults.string(
            forKey: SparkleUserDefaultsKeys.dismissedInlineUpdateVersion
        )
        super.init()
        evaluateInitialEnvironment()
    }

    /// 首次启动引导完成（或跳过）后调用：冷启动延迟 20 秒启动 Sparkle 调度器，避开窗口挂载高峰
    func markOnboardingCompletedAndScheduleStart() {
        isOnboardingCompleted = true
        guard isUpdateSupported, !hasStartedUpdater else {
            return
        }
        delayedStartupTask?.cancel()
        delayedStartupTask = Task { [weak self] in
            let delayNanoseconds = UInt64(AppUpdatePolicyEvaluator.startupCheckDelaySeconds * 1_000_000_000)
            try? await Task.sleep(nanoseconds: delayNanoseconds)
            guard !Task.isCancelled else { return }
            self?.ensureUpdaterStarted(triggerLaunchCheckIfNeeded: true)
        }
    }

    var showsMenuBarUpdateBadge: Bool {
        AppUpdateInlinePromptPolicy.shouldShowMenuBarBadge(
            status: status,
            automaticallyDownloadsUpdates: automaticallyDownloadsUpdates
        )
    }

    var menuBarBadgeToolTip: String? {
        AppUpdateInlinePromptPolicy.menuBarToolTip(
            status: status,
            automaticallyDownloadsUpdates: automaticallyDownloadsUpdates
        )
    }

    var inlineUpdatePrompt: AppUpdateInlinePromptSnapshot? {
        AppUpdateInlinePromptPolicy.resolveInlinePrompt(
            status: status,
            automaticallyDownloadsUpdates: automaticallyDownloadsUpdates,
            dismissedVersionKey: dismissedInlineUpdateVersionKey
        )
    }

    /// 优先直接触发已下载就绪更新的即时重启安装；否则回退标准检查更新交互流程
    func installPendingOrCheckForUpdates() {
        if case .readyToInstall = status, let handler = pendingImmediateInstallHandler {
            pendingImmediateInstallHandler = nil
            handler()
            return
        }
        checkForUpdatesManually()
    }

    /// 用户点击「×」暂不显示当前版本的内嵌提示（菜单栏静默圆点与设置页入口仍保留）
    func dismissInlineUpdatePrompt() {
        guard let available = status.availableUpdate else {
            return
        }
        let key = AppUpdateInlinePromptPolicy.versionKey(for: available)
        dismissedInlineUpdateVersionKey = key
        if !isPreviewingUpdate {
            userDefaults.set(key, forKey: SparkleUserDefaultsKeys.dismissedInlineUpdateVersion)
        }
        onMenuBarBadgeStateChanged?()
    }

    /// 供 QA 零侵入预览更新提示全链路 UI（不写入 UserDefaults，退出即复原）
    func presentUpdatePreview(shortVersion: String, buildNumber: String, readyToInstall: Bool) {
        isPreviewingUpdate = true
        let info = AvailableUpdateInfo(shortVersion: shortVersion, buildNumber: buildNumber)
        let key = AppUpdateInlinePromptPolicy.versionKey(for: info)
        if dismissedInlineUpdateVersionKey == key {
            dismissedInlineUpdateVersionKey = nil
        }
        setStatus(readyToInstall ? .readyToInstall(info) : .updateAvailable(info))
    }

    /// 用户主动点击「检查更新…」或点击新版本提醒横幅：立即激活前景并展示 Sparkle 标准交互窗口
    func checkForUpdatesManually() {
        guard isUpdateSupported else {
            let reason = unavailableReason ?? L10n.tr(
                "当前开发运行环境不支持自动更新",
                en: "Auto-update is not supported in this development environment"
            )
            status = .unavailableInDevMode(reason: reason)
            return
        }
        delayedStartupTask?.cancel()
        ensureUpdaterStarted(triggerLaunchCheckIfNeeded: false)
        guard let controller = updaterController else {
            return
        }
        if !status.hasPendingUpdate {
            status = .checking
        }
        beginPresentingUpdateUI()
        controller.checkForUpdates(nil)
    }

    /// 切换「自动检查更新」开关（由 Sparkle 自身持久化至标准 UserDefaults）
    func setAutomaticallyChecksForUpdates(_ enabled: Bool) {
        automaticallyChecksForUpdates = enabled
        guard isUpdateSupported else { return }
        delayedStartupTask?.cancel()
        ensureUpdaterStarted(triggerLaunchCheckIfNeeded: false)
        updaterController?.updater.automaticallyChecksForUpdates = enabled
        if !enabled {
            automaticallyDownloadsUpdates = false
            updaterController?.updater.automaticallyDownloadsUpdates = false
        }
        syncSettingsFromUpdater()
    }

    /// 切换「检查频率」档位（同步更新 Sparkle 周期并持久化每次启动检查标志）
    func setCheckFrequency(_ frequency: AppUpdateCheckFrequency) {
        checkFrequency = frequency
        userDefaults.set(frequency.checksOnEveryLaunch, forKey: SparkleUserDefaultsKeys.checkOnEveryLaunch)
        guard isUpdateSupported else { return }
        delayedStartupTask?.cancel()
        ensureUpdaterStarted(triggerLaunchCheckIfNeeded: false)
        updaterController?.updater.updateCheckInterval = frequency.sparkleCheckIntervalSeconds
        syncSettingsFromUpdater()
    }

    /// 切换「后台自动下载更新」开关
    func setAutomaticallyDownloadsUpdates(_ enabled: Bool) {
        automaticallyDownloadsUpdates = enabled
        guard isUpdateSupported else { return }
        delayedStartupTask?.cancel()
        ensureUpdaterStarted(triggerLaunchCheckIfNeeded: false)
        updaterController?.updater.automaticallyDownloadsUpdates = enabled
        syncSettingsFromUpdater()
    }

    /// 刷新上次检查时间与配置开关（冷启动前 20 秒直接预读 UserDefaults，不提前拉起 Sparkle 调度器）
    func refreshSnapshot() {
        guard isUpdateSupported else { return }
        if hasStartedUpdater {
            syncSettingsFromUpdater()
        } else {
            preloadPreferencesFromDefaults()
        }
    }

    /// 应用退出前取消尚未触发的延迟启动任务
    func stop() {
        delayedStartupTask?.cancel()
        delayedStartupTask = nil
    }
}

// MARK: - 跨文件代理协同内部接口

extension AppUpdateManager {
    var isOnboardingCompletedFlag: Bool {
        isOnboardingCompleted
    }

    func setStatus(_ newStatus: AppUpdateStatus) {
        if case .readyToInstall = newStatus {
        } else {
            pendingImmediateInstallHandler = nil
        }
        status = newStatus
        onMenuBarBadgeStateChanged?()
    }

    func storeImmediateInstallHandler(_ handler: (() -> Void)?) {
        pendingImmediateInstallHandler = handler
    }

    func setLastCheckedAt(_ date: Date?) {
        lastCheckedAt = date
    }

    func syncSettingsFromUpdater() {
        guard let updater = updaterController?.updater else {
            return
        }
        automaticallyChecksForUpdates = updater.automaticallyChecksForUpdates
        automaticallyDownloadsUpdates = updater.automaticallyDownloadsUpdates
        canCheckForUpdates = updater.canCheckForUpdates
        lastCheckedAt = updater.lastUpdateCheckDate
        checkFrequency = AppUpdateCheckFrequency.resolve(
            checkOnEveryLaunch: AppUpdatePreferencesReader.resolvedCheckOnEveryLaunch(
                userDefaults: userDefaults,
                infoDictionary: hostBundle.infoDictionary
            ),
            intervalSeconds: updater.updateCheckInterval
        )
        onMenuBarBadgeStateChanged?()
    }

    func beginPresentingUpdateUI() {
        isPresentingUpdateUI = true
        onWillPresentUpdateUI?()
    }

    func endPresentingUpdateUI() {
        guard isPresentingUpdateUI else { return }
        isPresentingUpdateUI = false
        onDidFinishUpdateUI?()
    }

    func makeUpdateInfo(from item: SUAppcastItem) -> AvailableUpdateInfo {
        AvailableUpdateInfo(
            shortVersion: item.displayVersionString,
            buildNumber: item.versionString,
            releaseNotesSummary: item.title,
            publishedAt: item.date
        )
    }

    func localizedErrorMessage(for error: NSError) -> String {
        if error.domain == SUSparkleErrorDomain {
            switch error.code {
            case Int(SUError.signatureError.rawValue):
                return L10n.tr(
                    "更新包数字签名校验失败，已阻止安装",
                    en: "Update signature verification failed; installation blocked"
                )
            case Int(SUError.appcastError.rawValue), Int(SUError.appcastParseError.rawValue):
                return L10n.tr(
                    "无法读取更新源信息，请稍后重试",
                    en: "Unable to read update feed. Please try again later."
                )
            case Int(SUError.downloadError.rawValue):
                return L10n.tr(
                    "下载更新包失败，请检查网络连接",
                    en: "Failed to download update. Please check your network connection."
                )
            case Int(SUError.runningFromDiskImageError.rawValue), Int(SUError.runningTranslocated.rawValue):
                return L10n.tr(
                    "请先将 AgyPulse.app 移至「应用程序」文件夹后再更新",
                    en: "Please move AgyPulse.app to the Applications folder before updating"
                )
            case Int(SUError.installationWriteNoPermissionError.rawValue):
                return L10n.tr(
                    "没有应用目录写入权限，无法自动替换更新",
                    en: "No write permission to the Applications folder for automatic update"
                )
            default:
                break
            }
        }
        return error.localizedDescription
    }
}

// MARK: - 内部初始化与预读

private extension AppUpdateManager {
    func buildEnvironmentSnapshot() -> AppUpdateEnvironment {
        let isPreview = ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
        return AppUpdateEnvironment(
            bundleURL: hostBundle.bundleURL,
            bundleIdentifier: hostBundle.bundleIdentifier,
            feedURLString: hostBundle.object(forInfoDictionaryKey: "SUFeedURL") as? String,
            publicEDKey: hostBundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
            isPreviewProcess: isPreview,
            isOnboardingCompleted: isOnboardingCompleted
        )
    }

    func evaluateInitialEnvironment() {
        let capability = AppUpdatePolicyEvaluator.evaluateCapability(environment: buildEnvironmentSnapshot())
        switch capability {
        case .enabled:
            isUpdateSupported = true
            unavailableReason = nil
            status = .idle
            canCheckForUpdates = true
            preloadPreferencesFromDefaults()
        case .unavailable(let reason):
            isUpdateSupported = false
            unavailableReason = reason
            status = .unavailableInDevMode(reason: reason)
            canCheckForUpdates = false
            automaticallyChecksForUpdates = false
            automaticallyDownloadsUpdates = false
            checkFrequency = .daily
            lastCheckedAt = nil
        }
    }

    func preloadPreferencesFromDefaults() {
        let preloaded = AppUpdatePreferencesReader.readPreloadedSnapshot(
            userDefaults: userDefaults,
            infoDictionary: hostBundle.infoDictionary
        )
        automaticallyChecksForUpdates = preloaded.automaticallyChecksForUpdates
        automaticallyDownloadsUpdates = preloaded.automaticallyDownloadsUpdates
        checkFrequency = preloaded.checkFrequency
        lastCheckedAt = preloaded.lastCheckedAt
    }

    func ensureUpdaterStarted(triggerLaunchCheckIfNeeded: Bool) {
        guard isUpdateSupported, !hasStartedUpdater else {
            return
        }
        let controller = SPUStandardUpdaterController(
            startingUpdater: false,
            updaterDelegate: self,
            userDriverDelegate: self
        )
        updaterController = controller
        canCheckObservation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] _, change in
            let canCheck = change.newValue ?? false
            Task { @MainActor [weak self] in
                self?.canCheckForUpdates = canCheck
            }
        }
        controller.startUpdater()
        hasStartedUpdater = true
        syncSettingsFromUpdater()

        if AppUpdatePreferencesReader.shouldTriggerLaunchBackgroundCheck(
            isUpdateSupported: isUpdateSupported,
            isOnboardingCompleted: isOnboardingCompleted,
            automaticallyChecksForUpdates: controller.updater.automaticallyChecksForUpdates,
            checkFrequency: checkFrequency,
            triggerLaunchCheckIfNeeded: triggerLaunchCheckIfNeeded
        ) {
            controller.updater.checkForUpdatesInBackground()
        }
    }
}
