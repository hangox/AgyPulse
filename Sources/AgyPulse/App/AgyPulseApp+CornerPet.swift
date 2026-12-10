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
    public var isSleeping: Bool = false
    public var customCatalogRevision: Int = 0
    public var customSkinIssues: [CustomCornerPetLoadIssue] = []

    static let completionIdleDebounceNs: UInt64 = 1_200_000_000

    @ObservationIgnored let preferencesStore: CornerPetPreferencesStore
    @ObservationIgnored let customCatalogCoordinator = CustomCornerPetCatalogCoordinator()
    @ObservationIgnored weak var viewModel: OverlayViewModel?
    @ObservationIgnored var panelControllers: [Int: CornerPetPanelController] = [:]
    @ObservationIgnored var onOpenCornerPetSettings: (() -> Void)?
    @ObservationIgnored weak var hookedWindowTracker: AntigravityWindowTracker?
    @ObservationIgnored var baseExtraCompanionProvider: (() -> Set<Int>)?
    @ObservationIgnored var windowStateCancellable: AnyCancellable?
    @ObservationIgnored var isObservingViewModel = false
    @ObservationIgnored var wasHostActiveRunning = false
    @ObservationIgnored var isCompletionPulsePending = false
    @ObservationIgnored var completionResetTask: Task<Void, Never>?
    @ObservationIgnored var idleCompletionDebounceTask: Task<Void, Never>?

    public init(preferencesStore: CornerPetPreferencesStore = CornerPetPreferencesStore()) {
        self.preferencesStore = preferencesStore
        self.preferences = preferencesStore.load()
    }

    var activePrimaryController: CornerPetPanelController? {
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

        installWindowTrackerHooks(on: viewModel)
        observeWindowTracker(viewModel.windowTracker)
        startObservingViewModelIfNeeded()
        startCustomCatalogObserverIfNeeded()
        syncAllFromViewModel()
    }

    /// 停止并释放窗口萌宠全部监听器、定时器与多窗悬浮面板池
    public func stop() {
        customCatalogCoordinator.onCatalogChanged = nil
        customCatalogCoordinator.stop()
        isObservingViewModel = false
        idleCompletionDebounceTask?.cancel()
        idleCompletionDebounceTask = nil
        completionResetTask?.cancel()
        completionResetTask = nil
        windowStateCancellable?.cancel()
        windowStateCancellable = nil
        for controller in panelControllers.values {
            controller.tearDown()
        }
        panelControllers.removeAll()
        hookedWindowTracker = nil
        baseExtraCompanionProvider = nil
        viewModel = nil
    }

    // MARK: - 偏好设置与快捷互动接口

    public func setEnabled(_ enabled: Bool) {
        guard preferences.isEnabled != enabled else { return }
        var next = preferences
        next.isEnabled = enabled
        applyPreferences(next)
    }

    public func toggleEnabled() {
        setEnabled(!preferences.isEnabled)
    }

    public func setSelectedPet(_ pet: CornerPetKind) {
        guard preferences.selectedPet != pet else { return }
        var next = preferences
        next.selectedPet = pet
        applyPreferences(next)
    }

    public func setSizePreset(_ preset: CornerPetSizePreset) {
        setScale(preset.scaleFactor, persist: true)
    }

    /// 连续调整 2.5D 窗口萌宠大小（拖拽滑块时传 `persist: false` 实现零延迟实时预览，松手后再落盘）
    public func setScale(_ scale: Double, persist: Bool = true) {
        let clamped = CornerPetPreferences.clampScale(scale)
        let nearestPreset = CornerPetSizePreset.nearest(forScale: clamped)
        guard abs(preferences.scale - clamped) > 0.0005 || preferences.sizePreset != nearestPreset else {
            if persist { preferencesStore.save(preferences) }
            return
        }
        var next = preferences
        next.scale = clamped
        next.sizePreset = nearestPreset
        preferences = next
        if persist { preferencesStore.save(next) }
        broadcastPreferencesToPool(next)
    }

    public func resetScale() {
        setScale(CornerPetPreferences.defaultScale, persist: true)
    }

    public func persistPreferences() {
        preferencesStore.save(preferences)
    }

    public func setAvoidWindowCornerControls(_ avoid: Bool) {
        guard preferences.avoidWindowCornerControls != avoid else { return }
        var next = preferences
        next.avoidWindowCornerControls = avoid
        applyPreferences(next)
    }

    public func setEyeTrackingEnabled(_ enabled: Bool) {
        guard preferences.eyeTrackingEnabled != enabled else { return }
        var next = preferences
        next.eyeTrackingEnabled = enabled
        applyPreferences(next)
    }

    public func setTypingReactionEnabled(_ enabled: Bool) {
        guard preferences.typingReactionEnabled != enabled else { return }
        var next = preferences
        next.typingReactionEnabled = enabled
        applyPreferences(next)
    }

    public func setDockPosition(_ dockPosition: CornerPetDockPosition) {
        guard preferences.dockPosition != dockPosition else { return }
        var next = preferences
        next.dockPosition = dockPosition
        applyPreferences(next)
    }

    public func patHead() {
        activePrimaryController?.engine.triggerPetting()
        isSleeping = activePrimaryController?.engine.isSleeping ?? false
    }

    public func triggerCompletedPatrol() {
        activePrimaryController?.engine.triggerCompletedPatrol()
        isSleeping = activePrimaryController?.engine.isSleeping ?? false
    }

    /// 用户点击去 Star 后切回宿主窗口时，触发窗口大宠物一次轻量庆祝
    public func triggerStarThanksCelebration() {
        guard preferences.isEnabled else { return }
        activePrimaryController?.engine.triggerCelebration()
        isSleeping = activePrimaryController?.engine.isSleeping ?? false
    }

    public func toggleSleep() {
        activePrimaryController?.engine.toggleSleep()
        isSleeping = activePrimaryController?.engine.isSleeping ?? false
    }

    public func resetPreferencesToDefault() {
        let fallback = preferencesStore.resetToDefault()
        preferences = fallback
        broadcastPreferencesToPool(fallback)
        syncAllFromViewModel()
    }
}
