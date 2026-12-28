import AgyPulseCore
import Combine
import Foundation
import Observation

/// 窗口边缘大宠物（CornerPet）的多宿主数据源抽象契约
@MainActor
protocol CornerPetHostSource: AnyObject {
    var id: ComposerHostProfile { get }
    var hostProvider: any HostWindowProvider { get }
    var windowTracker: AntigravityWindowTracker { get }
    var trackedWindowState: TrackedWindowState { get }
    var acceptsWindowUpdates: Bool { get }
    var isManuallyHidden: Bool { get }
    var resolvedDarkBackdrop: Bool { get }
    var glassIntensity: LiquidGlassIntensity { get }
    var liveActivityState: LiveActivityState { get }
    var totalSteps: Int { get }
    var isCriticalAlert: Bool { get }
    func composerFrameCocoa(forHostWindowID hostWindowID: Int) -> CGRect?
    func dispatchRoofPetGreetEcho(forHostWindowID hostWindowID: Int)
    func registerObservationDependencies()
}

/// Antigravity 宿主大宠物数据源（桥接 OverlayViewModel）
@MainActor
final class AntigravityCornerPetHostSource: CornerPetHostSource {
    let id: ComposerHostProfile = .antigravity
    let acceptsWindowUpdates = true
    let hostProvider: any HostWindowProvider = AntigravityWindowProvider.shared
    private weak var viewModel: OverlayViewModel?

    init(viewModel: OverlayViewModel) {
        self.viewModel = viewModel
    }

    var windowTracker: AntigravityWindowTracker {
        viewModel?.windowTracker ?? AntigravityWindowTracker(hostProvider: hostProvider)
    }

    var trackedWindowState: TrackedWindowState {
        viewModel?.windowTracker.state ?? .initial
    }

    var isManuallyHidden: Bool {
        viewModel?.isManuallyHidden ?? false
    }

    var resolvedDarkBackdrop: Bool {
        viewModel?.resolvedDarkBackdrop ?? false
    }

    var glassIntensity: LiquidGlassIntensity {
        viewModel?.resolvedStatusBarPreferences(for: .antigravity).glassIntensity ?? .clear
    }

    var liveActivityState: LiveActivityState {
        viewModel?.snapshot.stats.liveActivity.state ?? .idle
    }

    var totalSteps: Int {
        viewModel?.snapshot.stats.totalSteps ?? 0
    }

    var isCriticalAlert: Bool {
        viewModel?.effectiveAuditSummary.level == .critical
    }

    func composerFrameCocoa(forHostWindowID hostWindowID: Int) -> CGRect? {
        viewModel?.composerFramesByHost[hostWindowID]
    }

    func dispatchRoofPetGreetEcho(forHostWindowID hostWindowID: Int) {
        _ = hostWindowID
        viewModel?.petInteractionBridge.dispatch(.previewCelebration(.light))
    }

    func registerObservationDependencies() {
        guard let vm = viewModel else { return }
        _ = vm.snapshot.stats.liveActivity.state
        _ = vm.snapshot.stats.totalSteps
        _ = vm.isManuallyHidden
        _ = vm.resolvedDarkBackdrop
        _ = vm.dropletPreferences
        _ = CornerPetCoordinator.shared.scopedPreferences
        _ = vm.effectiveAuditSummary.level
        _ = vm.composerFramesByHost
    }
}

/// ChatGPT (Codex) 宿主大宠物数据源（桥接 CodexCompanionCoordinator + 全局隐藏/玻璃强度）
@MainActor
final class CodexCornerPetHostSource: CornerPetHostSource {
    let id: ComposerHostProfile = .codex
    let hostProvider: any HostWindowProvider = CodexWindowProvider.shared
    private weak var coordinator: CodexCompanionCoordinator?
    private weak var viewModel: OverlayViewModel?

    init(coordinator: CodexCompanionCoordinator, viewModel: OverlayViewModel) {
        self.coordinator = coordinator
        self.viewModel = viewModel
    }

    var windowTracker: AntigravityWindowTracker {
        coordinator?.windowTracker ?? AntigravityWindowTracker(hostProvider: hostProvider)
    }

    var acceptsWindowUpdates: Bool { viewModel?.dropletPreferences.enableCodexStatusBar ?? true }

    var trackedWindowState: TrackedWindowState {
        guard acceptsWindowUpdates, let tracked = coordinator?.trackedWindow else {
            return .initial
        }
        return tracked
    }

    var isManuallyHidden: Bool {
        viewModel?.isManuallyHidden ?? false
    }

    var resolvedDarkBackdrop: Bool {
        coordinator?.resolvedDarkBackdrop ?? (viewModel?.resolvedDarkBackdrop ?? false)
    }

    var glassIntensity: LiquidGlassIntensity {
        viewModel?.resolvedStatusBarPreferences(for: .codex).glassIntensity ?? .clear
    }

    var liveActivityState: LiveActivityState {
        guard let coord = coordinator else { return .idle }
        return coord.snapshot(forHostWindowID: coord.trackedWindow.hostWindowID).stats.liveActivity.state
    }

    var totalSteps: Int {
        guard let coord = coordinator else { return 0 }
        return coord.snapshot(forHostWindowID: coord.trackedWindow.hostWindowID).stats.totalSteps
    }

    var isCriticalAlert: Bool { false }

    func composerFrameCocoa(forHostWindowID hostWindowID: Int) -> CGRect? {
        coordinator?.composerFramesByHost[hostWindowID]
    }

    func dispatchRoofPetGreetEcho(forHostWindowID hostWindowID: Int) {
        coordinator?.petBridgesByHost[hostWindowID]?.dispatch(.previewCelebration(.light))
    }

    func registerObservationDependencies() {
        if let vm = viewModel {
            _ = vm.isManuallyHidden
            _ = vm.dropletPreferences
            _ = CornerPetCoordinator.shared.scopedPreferences
        }
        if let coord = coordinator {
            _ = coord.trackedWindow
            _ = coord.resolvedDarkBackdrop
            _ = coord.snapshotsByHost
            _ = coord.composerFramesByHost
        }
    }
}
