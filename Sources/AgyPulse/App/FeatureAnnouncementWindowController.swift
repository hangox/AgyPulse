import AgyPulseCore
import AppKit
import SwiftUI

/// 新功能提示专用原生窗口：支持 Esc 与 ⌘W 快速关闭，固定尺寸保持视觉协调
private final class FeatureAnnouncementWindow: NSWindow {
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

/// 面向老用户升级的新功能提示窗口控制器（固定 480×392，接入 AppCoordinator 激活策略仲裁）
@MainActor
final class FeatureAnnouncementWindowController: NSObject, NSWindowDelegate {
    static let windowSize = NSSize(width: 480, height: 392)

    private let viewModel: OverlayViewModel
    private var window: NSWindow?
    private var didDismissForCurrentPresentation = false

    /// 确认、点击前往设置或手动关闭窗口时触发一次（用于标记已读并解除待确认暂缓）
    var onDidDismiss: (() -> Void)?
    /// 点击「前往设置…」按钮后触发
    var onOpenSettings: (() -> Void)?
    /// 窗口关闭完成后触发，供 AppCoordinator 恢复 `.accessory` 策略
    var onDidCloseWindow: (() -> Void)?

    /// 当前新功能提示窗口是否处于打开或最小化状态
    var isWindowOpen: Bool {
        guard let window else { return false }
        return window.isVisible || window.isMiniaturized
    }

    init(viewModel: OverlayViewModel) {
        self.viewModel = viewModel
        super.init()
    }

    /// 打开或置前展示新功能提示窗口
    func showWindow() {
        didDismissForCurrentPresentation = false
        if let existing = window {
            let rootView = makeRootView()
            if let hosting = existing.contentViewController as? NSHostingController<FeatureAnnouncementView> {
                hosting.rootView = rootView
            } else {
                existing.contentViewController = NSHostingController(rootView: rootView)
            }
            activateAsRegularApp(bringing: existing)
            return
        }

        let created = createWindow()
        activateAsRegularApp(bringing: created)
    }

    /// 若窗口处于打开或最小化状态，将其唤回前台
    func bringForwardIfOpen(includeMinimized: Bool) {
        guard let existing = window,
              existing.isVisible || (includeMinimized && existing.isMiniaturized) else {
            return
        }
        refreshLocalizedWindowTitle()
        activateAsRegularApp(bringing: existing)
    }

    /// 刷新窗口本地化标题
    func refreshLocalizedWindowTitle() {
        window?.title = L10n.tr("反反重力条新功能", en: "What's New in AgyPulse")
    }

    /// 进程退出时程序化关闭窗口（不主动标记已读，以便下次启动重新提示）
    func closeForTermination() {
        didDismissForCurrentPresentation = true
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        _ = notification
        if !didDismissForCurrentPresentation {
            didDismissForCurrentPresentation = true
            onDidDismiss?()
        }
        DispatchQueue.main.async { [weak self] in
            self?.onDidCloseWindow?()
        }
    }

    private func handleConfirm() {
        notifyDismissOnce()
        window?.close()
    }

    private func handleOpenSettings() {
        notifyDismissOnce()
        window?.close()
        onOpenSettings?()
    }

    private func notifyDismissOnce() {
        guard !didDismissForCurrentPresentation else { return }
        didDismissForCurrentPresentation = true
        onDidDismiss?()
    }

    private func makeRootView() -> FeatureAnnouncementView {
        FeatureAnnouncementView(
            viewModel: viewModel,
            onOpenSettings: { [weak self] in
                self?.handleOpenSettings()
            },
            onConfirm: { [weak self] in
                self?.handleConfirm()
            }
        )
    }

    private func createWindow() -> NSWindow {
        let hostingController = NSHostingController(rootView: makeRootView())
        let newWindow = FeatureAnnouncementWindow(
            contentRect: NSRect(origin: .zero, size: Self.windowSize),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        newWindow.contentViewController = hostingController
        newWindow.setContentSize(Self.windowSize)
        newWindow.minSize = Self.windowSize
        newWindow.maxSize = Self.windowSize
        newWindow.title = L10n.tr("反反重力条新功能", en: "What's New in AgyPulse")
        newWindow.titleVisibility = .hidden
        newWindow.titlebarAppearsTransparent = true
        newWindow.collectionBehavior.insert(.fullScreenNone)
        newWindow.standardWindowButton(.zoomButton)?.isEnabled = false
        newWindow.isReleasedWhenClosed = false
        newWindow.delegate = self
        newWindow.center()
        self.window = newWindow
        return newWindow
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
