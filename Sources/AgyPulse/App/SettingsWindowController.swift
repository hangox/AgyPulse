import AgyPulseCore
import AppKit
import Observation
import SwiftUI

/// 设置窗口侧边栏当前激活分栏的可观察导航控制器（支持跨打开位置直达与状态持久化）
@MainActor
@Observable
final class SettingsNavigationController {
    private let store = SettingsNavigationStore()
    var selectedSection: SettingsNavigationSection
    var selectedHostScope: HostPreferenceScope = .globalDefault

    init() {
        self.selectedSection = SettingsNavigationStore().load()
    }

    func select(_ section: SettingsNavigationSection, hostScope: HostPreferenceScope? = nil) {
        selectedSection = section
        if let hostScope {
            selectedHostScope = hostScope
        }
        store.save(section)
    }

    func persist(_ section: SettingsNavigationSection) {
        store.save(section)
    }
}

/// 设置窗口专用子类：支持 Esc 与 ⌘W 快速关闭，适配无主菜单栏的后台伴随应用
private final class SettingsWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) {
        performClose(sender)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// 原生 macOS 设置窗口控制器（适配 macOS 26 Tahoe 全高玻璃侧边栏、动态 Dock/⌘Tab 切回与无 Dock 常驻切换）
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let viewModel: OverlayViewModel
    private let launchAtLoginManager: LaunchAtLoginManager
    private let updateManager: AppUpdateManager
    private let analyticsReporter: InstallAnalyticsReporter
    private let windowSizeStore: SettingsWindowSizeStore
    private let navigationController = SettingsNavigationController()
    private var window: NSWindow?
    private var isApplyingInitialWindowSize = false
    private var lastPersistedSize: SettingsWindowSize?
    var onDidRestoreAccessoryPolicy: (() -> Void)?
    var onDidCloseWindow: (() -> Void)?

    /// 供应用层测试读取当前托管的设置窗口实例
    internal var managedWindow: NSWindow? {
        window
    }

    /// 当前设置窗口是否处于可见或最小化状态
    var isWindowOpen: Bool {
        guard let window else { return false }
        return window.isVisible || window.isMiniaturized
    }

    init(
        viewModel: OverlayViewModel,
        launchAtLoginManager: LaunchAtLoginManager,
        updateManager: AppUpdateManager = .shared,
        analyticsReporter: InstallAnalyticsReporter = .shared,
        windowSizeStore: SettingsWindowSizeStore = SettingsWindowSizeStore()
    ) {
        self.viewModel = viewModel
        self.launchAtLoginManager = launchAtLoginManager
        self.updateManager = updateManager
        self.analyticsReporter = analyticsReporter
        self.windowSizeStore = windowSizeStore
        super.init()
    }

    /// 打开、还原最小化或置前激活设置窗口（可选定位至指定分栏与宿主作用域）
    func showWindow(
        section: SettingsNavigationSection? = nil,
        hostScope: HostPreferenceScope? = nil
    ) {
        if let section {
            navigationController.select(section, hostScope: hostScope)
        } else if let hostScope {
            navigationController.selectedHostScope = hostScope
        }
        launchAtLoginManager.refreshStatus()
        updateManager.refreshSnapshot()
        viewModel.setSettingsWindowVisible(true)
        let targetWindow = window ?? createSettingsWindow()
        refreshLocalizedWindowTitle()
        activateAsRegularApp(bringing: targetWindow)
    }

    /// 刷新设置窗口的本地化标题
    func refreshLocalizedWindowTitle() {
        window?.title = L10n.tr("反反重力条设置", en: "AgyPulse Settings")
    }

    /// 若设置窗口处于打开或最小化状态，将其唤回前台并激活
    func bringForwardIfOpen(includeMinimized: Bool) {
        guard let existing = window,
              existing.isVisible || (includeMinimized && existing.isMiniaturized) else {
            return
        }
        viewModel.setSettingsWindowVisible(true)
        activateAsRegularApp(bringing: existing)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        launchAtLoginManager.refreshStatus()
        updateManager.refreshSnapshot()
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard let targetWindow = notification.object as? NSWindow ?? window else { return }
        persistCurrentWindowSize(of: targetWindow)
    }

    func windowDidResize(_ notification: Notification) {
        guard !isApplyingInitialWindowSize,
              let targetWindow = notification.object as? NSWindow ?? window,
              !targetWindow.inLiveResize else {
            return
        }
        persistCurrentWindowSize(of: targetWindow)
    }

    func windowWillClose(_ notification: Notification) {
        if let targetWindow = notification.object as? NSWindow ?? window {
            persistCurrentWindowSize(of: targetWindow)
        }
        viewModel.setSettingsWindowVisible(false)
        viewModel.endLivePreviewForSettingsIfNeeded()
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isWindowOpen else {
                return
            }
            if let onDidCloseWindow = self.onDidCloseWindow {
                onDidCloseWindow()
            } else {
                if NSApp.activationPolicy() != .accessory {
                    NSApp.setActivationPolicy(.accessory)
                }
                self.onDidRestoreAccessoryPolicy?()
            }
        }
    }

    func windowDidMiniaturize(_ notification: Notification) {
        viewModel.setSettingsWindowVisible(false)
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        viewModel.setSettingsWindowVisible(true)
    }

    private func createSettingsWindow() -> NSWindow {
        let rootView = SettingsView(
            viewModel: viewModel,
            launchAtLoginManager: launchAtLoginManager,
            updateManager: updateManager,
            analyticsReporter: analyticsReporter,
            navigationController: navigationController
        )
        let hostingController = NSHostingController(rootView: rootView)
        // 禁止 NSHostingController 自动回写 preferredContentSize，确保用户调整的尺寸与切语言后保持稳定
        hostingController.sizingOptions = []

        let visibleSize = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame.size
        let initialSize = windowSizeStore.resolvedInitialSize(visibleFrameSize: visibleSize)
        lastPersistedSize = initialSize

        let newWindow = SettingsWindow(
            contentRect: NSRect(origin: .zero, size: initialSize.cgSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        isApplyingInitialWindowSize = true
        defer { isApplyingInitialWindowSize = false }

        newWindow.contentViewController = hostingController
        newWindow.contentMinSize = SettingsWindowSize.minSize.cgSize
        newWindow.contentMaxSize = SettingsWindowSize.maxSize.cgSize
        newWindow.minSize = SettingsWindowSize.minSize.cgSize
        newWindow.maxSize = SettingsWindowSize.maxSize.cgSize
        newWindow.setContentSize(initialSize.cgSize)
        newWindow.title = L10n.tr("反反重力条设置", en: "AgyPulse Settings")
        newWindow.toolbarStyle = .unified
        newWindow.collectionBehavior.insert(.fullScreenNone)
        newWindow.standardWindowButton(.zoomButton)?.isEnabled = false
        newWindow.isReleasedWhenClosed = false
        newWindow.delegate = self
        newWindow.center()
        self.window = newWindow
        return newWindow
    }

    private func persistCurrentWindowSize(of targetWindow: NSWindow) {
        let contentSize = targetWindow.contentRect(forFrameRect: targetWindow.frame).size
        let clamped = SettingsWindowSize.clamp(SettingsWindowSize(cgSize: contentSize))
        guard lastPersistedSize != clamped else { return }
        lastPersistedSize = clamped
        windowSizeStore.save(clamped)
    }

    private func activateAsRegularApp(bringing targetWindow: NSWindow) {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        if targetWindow.isMiniaturized {
            targetWindow.deminiaturize(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        targetWindow.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async {
            guard targetWindow.isVisible else { return }
            NSApp.activate(ignoringOtherApps: true)
            targetWindow.makeKeyAndOrderFront(nil)
        }
    }
}
