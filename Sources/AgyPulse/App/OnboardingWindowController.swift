import AgyPulseCore
import AppKit
import Observation
import SwiftUI

/// 引导向导流程响应式状态容器（负责步进流转与重启续接落盘）
@MainActor
@Observable
final class OnboardingFlowState {
    var currentStep: OnboardingStep
    let isResumedFromRelaunch: Bool
    private let onboardingStore: OnboardingStore

    init(
        initialStep: OnboardingStep = .welcome,
        isResumedFromRelaunch: Bool = false,
        onboardingStore: OnboardingStore = OnboardingStore()
    ) {
        self.currentStep = initialStep
        self.isResumedFromRelaunch = isResumedFromRelaunch
        self.onboardingStore = onboardingStore
    }

    /// 切换并持久化当前进度，确保录屏权限引发重启后回到原步骤
    func move(to step: OnboardingStep) {
        currentStep = step
        onboardingStore.save(OnboardingPolicyEvaluator.makeInProgressState(step: step))
    }

    func goPrevious() {
        guard let previous = currentStep.previous else { return }
        move(to: previous)
    }

    func goNext() {
        guard let next = currentStep.next else { return }
        move(to: next)
    }

    /// 落盘最终完成或跳过状态
    func markFinished(isSkipped: Bool) {
        let finalState = OnboardingPolicyEvaluator.makeCompletedState(
            isSkipped: isSkipped,
            lastStep: currentStep
        )
        onboardingStore.save(finalState)
    }
}

/// 首次启动引导专用原生窗口：支持 Esc 与 ⌘W 快速关闭，禁用放大以维持 560×604 比例
private final class OnboardingWindow: NSWindow {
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

/// macOS 原生首次启动引导窗口控制器（固定 560×604，与设置窗共享 AppCoordinator 激活策略仲裁）
@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    static let windowSize = NSSize(width: 560, height: 604)

    private let viewModel: OverlayViewModel
    private let launchAtLoginManager: LaunchAtLoginManager
    private let onboardingStore: OnboardingStore
    private var flowState = OnboardingFlowState()
    private var window: NSWindow?
    private var didFinishProgrammatically = false

    /// 引导结束（完成、跳过或用户关闭窗口）时回调，参数表示是否为跳过
    var onDidFinishOnboarding: ((_ isSkipped: Bool) -> Void)?
    /// 窗口实际关闭后回调，供 AppCoordinator 仲裁是否恢复 .accessory 后台态
    var onDidCloseWindow: (() -> Void)?

    /// 当前引导窗口是否处于打开或最小化状态
    var isWindowOpen: Bool {
        guard let window else { return false }
        return window.isVisible || window.isMiniaturized
    }

    init(
        viewModel: OverlayViewModel,
        launchAtLoginManager: LaunchAtLoginManager,
        onboardingStore: OnboardingStore = OnboardingStore()
    ) {
        self.viewModel = viewModel
        self.launchAtLoginManager = launchAtLoginManager
        self.onboardingStore = onboardingStore
        super.init()
    }

    /// 打开或置前激活引导窗口，并定位到指定初始步骤
    func showWindow(initialStep: OnboardingStep = .welcome, isResumed: Bool = false) {
        didFinishProgrammatically = false
        flowState = OnboardingFlowState(
            initialStep: initialStep,
            isResumedFromRelaunch: isResumed,
            onboardingStore: onboardingStore
        )
        onboardingStore.save(OnboardingPolicyEvaluator.makeInProgressState(step: initialStep))
        launchAtLoginManager.refreshStatus()

        if let existing = window {
            let rootView = makeRootView()
            if let hosting = existing.contentViewController as? NSHostingController<OnboardingWizardView> {
                hosting.rootView = rootView
            } else {
                existing.contentViewController = NSHostingController(rootView: rootView)
            }
            activateAsRegularApp(bringing: existing)
            return
        }

        let created = createOnboardingWindow()
        activateAsRegularApp(bringing: created)
    }

    /// 若引导窗口处于打开或最小化状态，将其唤回前台
    func bringForwardIfOpen(includeMinimized: Bool) {
        guard let existing = window,
              existing.isVisible || (includeMinimized && existing.isMiniaturized) else {
            return
        }
        refreshLocalizedWindowTitle()
        activateAsRegularApp(bringing: existing)
    }

    /// 刷新引导窗口的本地化标题
    func refreshLocalizedWindowTitle() {
        window?.title = L10n.tr("欢迎使用 AgyPulse", en: "Welcome to AgyPulse")
    }

    /// 进程退出时程序化收起窗口，保留当前持久化状态以便重启续接
    func closeForTermination() {
        didFinishProgrammatically = true
        window?.close()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        _ = notification
        launchAtLoginManager.refreshStatus()
        AccessibilityPermissionManager.shared.refreshAllStatuses()
    }

    func windowWillClose(_ notification: Notification) {
        _ = notification
        let shouldCompleteAsSkipped = !didFinishProgrammatically
        didFinishProgrammatically = false
        if shouldCompleteAsSkipped {
            flowState.markFinished(isSkipped: true)
            onDidFinishOnboarding?(true)
        }
        DispatchQueue.main.async { [weak self] in
            self?.onDidCloseWindow?()
        }
    }

    private func completeOnboarding(isSkipped: Bool) {
        didFinishProgrammatically = true
        flowState.markFinished(isSkipped: isSkipped)
        onDidFinishOnboarding?(isSkipped)
        window?.close()
    }

    private func makeRootView() -> OnboardingWizardView {
        OnboardingWizardView(
            viewModel: viewModel,
            launchAtLoginManager: launchAtLoginManager,
            flowState: flowState,
            onSkip: { [weak self] in
                self?.completeOnboarding(isSkipped: true)
            },
            onFinish: { [weak self] in
                self?.completeOnboarding(isSkipped: false)
            }
        )
    }

    private func createOnboardingWindow() -> NSWindow {
        let hostingController = NSHostingController(rootView: makeRootView())
        let newWindow = OnboardingWindow(
            contentRect: NSRect(origin: .zero, size: Self.windowSize),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        newWindow.contentViewController = hostingController
        newWindow.setContentSize(Self.windowSize)
        newWindow.minSize = Self.windowSize
        newWindow.maxSize = Self.windowSize
        newWindow.title = L10n.tr("欢迎使用 AgyPulse", en: "Welcome to AgyPulse")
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
