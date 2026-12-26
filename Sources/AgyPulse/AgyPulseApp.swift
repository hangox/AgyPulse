import AgyPulseCore
import AppKit
import Darwin
import SwiftUI

/// 全局单例协调器：统一持有 OverlayViewModel 与 LaunchAtLoginManager，确保菜单栏、右键菜单与浮窗共享单一状态源
@MainActor
final class AppCoordinator {
    static let shared = AppCoordinator()

    let viewModel: OverlayViewModel
    let launchAtLoginManager: LaunchAtLoginManager
    let updateManager: AppUpdateManager
    let analyticsReporter: InstallAnalyticsReporter
    let crashReportCoordinator: CrashReportCoordinator
    private let onboardingStore = OnboardingStore()
    let featureAnnouncementStore = FeatureAnnouncementStore()
    private var hasStartedOverlay = false
    lazy var featureAnnouncementWindowController: FeatureAnnouncementWindowController = {
        makeFeatureAnnouncementWindowController()
    }()
    private lazy var settingsWindowController: SettingsWindowController = {
        let controller = SettingsWindowController(
            viewModel: viewModel,
            launchAtLoginManager: launchAtLoginManager,
            updateManager: updateManager,
            analyticsReporter: analyticsReporter
        )
        controller.onDidCloseWindow = { [weak self] in
            self?.updateActivationPolicyIfNeeded()
        }
        return controller
    }()
    private lazy var onboardingWindowController: OnboardingWindowController = {
        let controller = OnboardingWindowController(
            viewModel: viewModel,
            launchAtLoginManager: launchAtLoginManager,
            onboardingStore: onboardingStore
        )
        controller.onDidFinishOnboarding = { [weak self] _ in
            guard let self else { return }
            self.featureAnnouncementStore.markAllCurrentFeaturesSeen()
            self.startOverlayIfNeeded()
        }
        controller.onDidCloseWindow = { [weak self] in
            self?.updateActivationPolicyIfNeeded()
        }
        return controller
    }()
    private lazy var accessibilityGuideWindowController = AccessibilityGuideWindowController()
    private lazy var menuBarController = MenuBarStatusItemController(
        viewModel: viewModel,
        updateManager: updateManager
    )

    private init() {
        self.viewModel = OverlayViewModel()
        self.launchAtLoginManager = LaunchAtLoginManager.shared
        self.updateManager = AppUpdateManager.shared
        self.analyticsReporter = InstallAnalyticsReporter.shared
        self.crashReportCoordinator = CrashReportCoordinator.shared
        configureUpdateManagerHooks()
    }

    func start() {
        menuBarController.install()
        viewModel.onMenuBarIconNameChanged = { [weak self] symbolName in
            self?.menuBarController.updateIcon(symbolName: symbolName)
        }
        viewModel.onAppLanguageChanged = { [weak self] in
            guard let self else { return }
            self.menuBarController.updateBadgeState(
                hasPendingUpdate: self.updateManager.showsMenuBarUpdateBadge,
                toolTip: self.updateManager.menuBarBadgeToolTip
            )
            self.menuBarController.refreshLocalizedLabels()
            self.settingsWindowController.refreshLocalizedWindowTitle()
            self.onboardingWindowController.refreshLocalizedWindowTitle()
            self.featureAnnouncementWindowController.refreshLocalizedWindowTitle()
        }
        menuBarController.updateIcon(symbolName: viewModel.menuBarIconName)

        launchAtLoginManager.refreshStatus()
        AccessibilityPermissionManager.shared.onTrustGranted = { [weak self] in
            self?.viewModel.windowTracker.refreshWindowStateFromActiveChannel()
            CodexCompanionCoordinator.shared.handleAccessibilityTrustGranted()
        }
        AccessibilityPermissionManager.shared.onScreenCaptureGranted = { [weak self] in
            self?.viewModel.handleScreenCapturePermissionGranted()
            CodexCompanionCoordinator.shared.handleScreenCapturePermissionGranted()
        }

        let arguments = CommandLine.arguments
        if arguments.contains(OnboardingPolicyEvaluator.resetAndShowFlag) {
            onboardingStore.reset()
        }
        let isAccessibilityTrusted = AccessibilityPermissionManager.shared.isTrusted()
        let decision = OnboardingPolicyEvaluator.evaluateLaunch(
            savedState: onboardingStore.load(),
            legacyPresence: onboardingStore.detectLegacyPresence(isAccessibilityTrusted: isAccessibilityTrusted),
            arguments: arguments
        )

        switch decision {
        case .skip(let shouldPersistSilentCompletion):
            if shouldPersistSilentCompletion {
                onboardingStore.save(
                    OnboardingPolicyEvaluator.makeCompletedState(isSkipped: false, lastStep: .ready)
                )
            }
            startOverlayIfNeeded()
            presentFeatureAnnouncementIfNeeded(onboardingDecision: decision, arguments: arguments)
        case .show(let initialStep, let isResumed):
            onboardingWindowController.showWindow(initialStep: initialStep, isResumed: isResumed)
        }

        // 启动流程就绪后，以低优先级异步执行档位 2 匿名安装与升级检查（绝不阻塞首帧 UI）
        analyticsReporter.reportLaunchIfNeeded()
        // 同步扫描系统原生 .ips 崩溃报告（受同一隐私开关保护，零进程内信号拦截开销）
        crashReportCoordinator.scanAndReportOnLaunchIfNeeded(isAnalyticsEnabled: analyticsReporter.isEnabled)
    }

    func openSettings(
        section: SettingsNavigationSection? = nil,
        hostScope: HostPreferenceScope? = nil
    ) {
        settingsWindowController.showWindow(section: section, hostScope: hostScope)
    }

    func openOnboarding(from step: OnboardingStep = .welcome) {
        onboardingWindowController.showWindow(initialStep: step, isResumed: false)
    }

    func handleAppReopen(hasVisibleWindows: Bool) {
        _ = hasVisibleWindows
        if onboardingWindowController.isWindowOpen {
            onboardingWindowController.bringForwardIfOpen(includeMinimized: true)
            return
        }
        if featureAnnouncementWindowController.isWindowOpen {
            featureAnnouncementWindowController.bringForwardIfOpen(includeMinimized: true)
            return
        }
        settingsWindowController.showWindow()
    }

    func handleAppDidBecomeActive() {
        onboardingWindowController.bringForwardIfOpen(includeMinimized: true)
        featureAnnouncementWindowController.bringForwardIfOpen(includeMinimized: true)
        settingsWindowController.bringForwardIfOpen(includeMinimized: true)
    }

    func openPermissionGuide(for kind: SystemPermissionKind) {
        accessibilityGuideWindowController.showCompanion(for: kind, openSystemSettings: true)
    }

    func openAccessibilityGuide() {
        openPermissionGuide(for: .accessibility)
    }

    func stop() {
        analyticsReporter.stop()
        crashReportCoordinator.stop()
        updateManager.stop()
        menuBarController.tearDown()
        onboardingWindowController.closeForTermination()
        featureAnnouncementWindowController.closeForTermination()
        accessibilityGuideWindowController.closeWindow()
        CornerPetCoordinator.shared.stop()
        CodexCompanionCoordinator.shared.stop()
        viewModel.stop()
    }

    func checkForUpdates() {
        updateManager.installPendingOrCheckForUpdates()
    }

    private func startOverlayIfNeeded() {
        guard !hasStartedOverlay else { return }
        hasStartedOverlay = true
        viewModel.configureNavigationCallbacks(
            onOpenSettings: { [weak self] in
                self?.openSettings()
            },
            onRequestAccessibilityPermission: { [weak self] in
                guard let self else { return }
                self.viewModel.setManuallyHidden(false)
                self.viewModel.setShowComposerStatusBar(true)
                self.openAccessibilityGuide()
            }
        )
        viewModel.onOpenStatusBarSettingsForHost = { [weak self] host in
            guard let self else { return }
            let scope: HostPreferenceScope = self.viewModel.hasStatusBarCustomOverride(for: host)
                ? .host(host)
                : .globalDefault
            self.openSettings(section: .statusBar, hostScope: scope)
        }
        viewModel.start()
        CornerPetCoordinator.shared.onOpenCornerPetSettingsForHost = { [weak self] host in
            let scope: HostPreferenceScope = CornerPetCoordinator.shared.hasCustomOverride(for: host)
                ? .host(host)
                : .globalDefault
            self?.openSettings(section: .cornerPet, hostScope: scope)
        }
        CornerPetCoordinator.shared.start(with: viewModel) { [weak self] in
            self?.openSettings(section: .cornerPet)
        }
        CodexCompanionCoordinator.shared.start(with: viewModel)
        CornerPetCoordinator.shared.registerHostSource(
            CodexCornerPetHostSource(coordinator: CodexCompanionCoordinator.shared, viewModel: viewModel)
        )
        updateManager.markOnboardingCompletedAndScheduleStart()
        triggerLaunchDiskWritePreviewIfRequested()
        triggerLaunchUpdatePreviewIfRequested()
    }

    private func configureUpdateManagerHooks() {
        updateManager.onWillPresentUpdateUI = {
            if NSApp.activationPolicy() != .regular {
                NSApp.setActivationPolicy(.regular)
            }
            NSApp.activate(ignoringOtherApps: true)
        }
        updateManager.onDidFinishUpdateUI = { [weak self] in
            self?.updateActivationPolicyIfNeeded()
        }
        updateManager.onBeforeRelaunch = { [weak self] in
            self?.stop()
        }
        updateManager.onMenuBarBadgeStateChanged = { [weak self] in
            guard let self else { return }
            self.menuBarController.updateBadgeState(
                hasPendingUpdate: self.updateManager.showsMenuBarUpdateBadge,
                toolTip: self.updateManager.menuBarBadgeToolTip
            )
            self.viewModel.refreshStatusBarDrawerUpdateBannerLayout()
            CodexCompanionCoordinator.shared.refreshDrawerUpdateBannerLayout()
        }
    }

    func updateActivationPolicyIfNeeded() {
        guard !settingsWindowController.isWindowOpen,
              !onboardingWindowController.isWindowOpen,
              !featureAnnouncementWindowController.isWindowOpen,
              !updateManager.isPresentingUpdateUI else {
            return
        }
        if NSApp.activationPolicy() != .accessory {
            NSApp.setActivationPolicy(.accessory)
        }
        if hasStartedOverlay {
            viewModel.windowTracker.refreshWindowStateFromActiveChannel()
        }
    }
}

private extension AppCoordinator {
    func triggerLaunchDiskWritePreviewIfRequested() {
        let args = CommandLine.arguments
        let level: DiskWriteAlertLevel?
        if args.contains("--preview-disk-write-alert=critical") {
            level = .critical
        } else if args.contains("--preview-disk-write-alert=warning") {
            level = .warning
        } else {
            level = nil
        }
        guard let level else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            self?.viewModel.presentDiskWriteAlertPreview(level: level)
        }
    }

    func triggerLaunchUpdatePreviewIfRequested() {
        let args = CommandLine.arguments
        let readyPrefix = "--preview-update-ready"
        let availPrefix = "--preview-update-available"
        let previewArg: (readyToInstall: Bool, rawArg: String)?
        if let arg = args.first(where: { $0 == readyPrefix || $0.hasPrefix("\(readyPrefix)=") }) {
            previewArg = (true, arg)
        } else if let arg = args.first(where: { $0 == availPrefix || $0.hasPrefix("\(availPrefix)=") }) {
            previewArg = (false, arg)
        } else {
            previewArg = nil
        }
        guard let previewArg else { return }
        let parsedVersion: String = {
            guard let eqIdx = previewArg.rawArg.firstIndex(of: "=") else { return "1.2.2" }
            let afterEq = previewArg.rawArg.index(after: eqIdx)
            let suffix = String(previewArg.rawArg[afterEq...]).trimmingCharacters(in: .whitespacesAndNewlines)
            return suffix.isEmpty ? "1.2.2" : suffix
        }()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            self?.updateManager.presentUpdatePreview(
                shortVersion: parsedVersion,
                buildNumber: "999",
                readyToInstall: previewArg.readyToInstall
            )
        }
    }
}

/// AppKit 应用生命周期代理：在冷启动完成瞬间立即挂载无焦点伴随 NSPanel，并监听 SIGTERM 实现优雅退出
@MainActor
final class AgyPulseAppDelegate: NSObject, NSApplicationDelegate {
    private var sigtermSource: DispatchSourceSignal?
    private var sigintSource: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1" {
            return
        }
        NSApp.setActivationPolicy(.accessory)
        AppCoordinator.shared.start()
        installCleanShutdownSignalHandlers()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        _ = sender
        AppCoordinator.shared.handleAppReopen(hasVisibleWindows: flag)
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        _ = notification
        AppCoordinator.shared.handleAppDidBecomeActive()
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppCoordinator.shared.stop()
    }

    private func installCleanShutdownSignalHandlers() {
        signal(SIGTERM, SIG_IGN)
        let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        termSource.setEventHandler {
            MainActor.assumeIsolated {
                AppCoordinator.shared.stop()
                NSApplication.shared.terminate(nil)
            }
        }
        termSource.resume()
        sigtermSource = termSource

        signal(SIGINT, SIG_IGN)
        let intSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        intSource.setEventHandler {
            MainActor.assumeIsolated {
                AppCoordinator.shared.stop()
                NSApplication.shared.terminate(nil)
            }
        }
        intSource.resume()
        sigintSource = intSource
    }
}

/// AgyPulse 原生 macOS 伴随应用入口
@main
struct AgyPulseApp: App {
    @NSApplicationDelegateAdaptor(AgyPulseAppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}
