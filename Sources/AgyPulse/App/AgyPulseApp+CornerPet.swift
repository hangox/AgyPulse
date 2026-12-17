import AgyPulseCore
import AppKit
import Combine
import Observation
import SwiftUI

/// 窗口右上角 2.5D 交互萌宠协调器：按 hostWindowID 管理多窗面板池，桥接 WindowTracker 与 AI 遥测状态
@MainActor
@Observable
public final class CornerPetCoordinator {
    public static let shared = CornerPetCoordinator()

    public var preferences: CornerPetPreferences
    public var scopedPreferences: CornerPetScopedPreferences
    public var isSleeping: Bool = false
    public var customCatalogRevision: Int = 0
    public var customSkinIssues: [CustomCornerPetLoadIssue] = []

    static let completionIdleDebounceNs: UInt64 = 1_200_000_000

    @ObservationIgnored let preferencesStore: CornerPetPreferencesStore
    @ObservationIgnored let customCatalogCoordinator = CustomCornerPetCatalogCoordinator()
    @ObservationIgnored weak var viewModel: OverlayViewModel?
    @ObservationIgnored var panelControllers: [Int: CornerPetPanelController] = [:]
    @ObservationIgnored var sourceIdByHostWindowID: [Int: ComposerHostProfile] = [:]
    @ObservationIgnored var onOpenCornerPetSettings: (() -> Void)?
    @ObservationIgnored var onOpenCornerPetSettingsForHost: ((ComposerHostProfile) -> Void)?
    @ObservationIgnored var hostSources: [ComposerHostProfile: any CornerPetHostSource] = [:]
    @ObservationIgnored var windowStateCancellables: [ComposerHostProfile: AnyCancellable] = [:]
    @ObservationIgnored var isObservingViewModel = false
    @ObservationIgnored var aiTrackersByHost: [ComposerHostProfile: HostAIStateTracker] = [:]

    final class HostAIStateTracker {
        var wasHostActiveRunning = false
        var isCompletionPulsePending = false
        var completionResetTask: Task<Void, Never>?
        var idleCompletionDebounceTask: Task<Void, Never>?

        func cancelTasks() {
            idleCompletionDebounceTask?.cancel()
            idleCompletionDebounceTask = nil
            completionResetTask?.cancel()
            completionResetTask = nil
        }
    }

    public init(preferencesStore: CornerPetPreferencesStore = CornerPetPreferencesStore()) {
        self.preferencesStore = preferencesStore
        let loadedScoped = preferencesStore.loadScoped()
        self.scopedPreferences = loadedScoped
        self.preferences = loadedScoped.globalDefault
    }

    var activePrimaryController: CornerPetPanelController? {
        for source in orderedHostSources {
            if let primaryID = source.trackedWindowState.hostWindowID,
               source.trackedWindowState.isAntigravityActive,
               let matched = panelControllers[primaryID] {
                return matched
            }
        }
        if let primaryID = viewModel?.windowTracker.state.hostWindowID,
           let matched = panelControllers[primaryID] {
            return matched
        }
        return panelControllers.keys.sorted().first.flatMap { panelControllers[$0] }
    }

    /// 当前主目标窗口对应的萌宠面板窗口号
    public var panelWindowNumber: Int? {
        activePrimaryController?.panel.windowNumber
    }

    /// 当前活跃池内所有萌宠面板及缩放预览微胶囊窗口号集合
    public var allCompanionWindowNumbers: Set<Int> {
        var ids: Set<Int> = []
        for controller in panelControllers.values {
            for winNum in controller.companionWindowNumbers where winNum > 0 {
                ids.insert(winNum)
            }
        }
        return ids
    }

    /// 当前多窗面板池中挂起的萌宠实例数量
    public var activePanelCount: Int {
        panelControllers.count
    }

    /// 绑定 OverlayViewModel 并启动多窗口萌宠面板池与追踪桥接
    public func start(with viewModel: OverlayViewModel, onOpenCornerPetSettings: (() -> Void)? = nil) {
        self.viewModel = viewModel
        if let onOpenCornerPetSettings {
            self.onOpenCornerPetSettings = onOpenCornerPetSettings
            for controller in panelControllers.values {
                controller.onOpenSettings = onOpenCornerPetSettings
            }
        }

        registerHostSource(AntigravityCornerPetHostSource(viewModel: viewModel))
        startObservingViewModelIfNeeded()
        startCustomCatalogObserverIfNeeded()
        syncAllFromViewModel()
    }

    /// 停止并释放窗口萌宠全部监听器、定时器与多窗悬浮面板池
    public func stop() {
        customCatalogCoordinator.onCatalogChanged = nil
        customCatalogCoordinator.stop()
        isObservingViewModel = false
        for tracker in aiTrackersByHost.values {
            tracker.cancelTasks()
        }
        aiTrackersByHost.removeAll()
        for cancellable in windowStateCancellables.values {
            cancellable.cancel()
        }
        windowStateCancellables.removeAll()
        for controller in panelControllers.values {
            controller.tearDown()
        }
        panelControllers.removeAll()
        sourceIdByHostWindowID.removeAll()
        hostSources.removeAll()
        viewModel = nil
    }

    // MARK: - 偏好设置与快捷互动接口

    public func toggleEnabled() {
        setEnabled(!preferences.isEnabled, for: .globalDefault)
    }

    public func persistPreferences() {
        preferencesStore.saveScoped(scopedPreferences)
    }

    /// 用户点击去 Star 后切回宿主窗口时，触发窗口大宠物一次轻量庆祝
    public func triggerStarThanksCelebration() {
        guard let target = activePrimaryController else { return }
        let targetHost = target.trackedHostWindowID.flatMap { sourceIdByHostWindowID[$0] }
            ?? target.hostProvider.core.descriptor.id
        guard resolvedPreferences(for: targetHost).isEnabled else { return }
        target.engine.triggerCelebration()
        isSleeping = target.engine.isSleeping
    }

    public func resetPreferencesToDefault() {
        let fallback = preferencesStore.resetScopedToDefault()
        scopedPreferences = fallback
        preferences = fallback.globalDefault
        broadcastScopedPreferencesToPool()
        syncAllFromViewModel()
    }
}
