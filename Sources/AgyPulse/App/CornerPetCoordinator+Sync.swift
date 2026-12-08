import AgyPulseCore
import AppKit
import Combine
import Observation
import SwiftUI

/// CornerPetCoordinator 的多窗实例池同步、偏好全池广播与 AI 遥测状态映射扩展
extension CornerPetCoordinator {
    func applyPreferences(_ next: CornerPetPreferences, excludingHostID: Int? = nil) {
        let enabledChanged = preferences.isEnabled != next.isEnabled
        preferences = next
        preferencesStore.save(next)
        broadcastPreferencesToPool(next, excludingHostID: excludingHostID)
        if enabledChanged || (next.isEnabled && panelControllers.isEmpty) {
            syncAllFromViewModel()
        }
    }

    func broadcastPreferencesToPool(_ next: CornerPetPreferences, excludingHostID: Int? = nil) {
        for (hostID, controller) in panelControllers where hostID != excludingHostID {
            controller.updatePreferences(next)
        }
    }

    func ensurePanelController(for hostWindowID: Int) -> CornerPetPanelController {
        if let existing = panelControllers[hostWindowID] {
            return existing
        }
        let controller = CornerPetPanelController(
            preferences: preferences,
            fixedHostWindowID: hostWindowID
        )
        configurePanelControllerCallbacks(controller, hostWindowID: hostWindowID)
        panelControllers[hostWindowID] = controller
        return controller
    }

    private func configurePanelControllerCallbacks(
        _ controller: CornerPetPanelController,
        hostWindowID: Int
    ) {
        controller.onPreferencesChanged = { [weak self] nextPrefs in
            self?.applyPreferences(nextPrefs, excludingHostID: hostWindowID)
        }
        controller.onPreferencesPreviewChanged = { [weak self] nextPrefs in
            guard let self else { return }
            self.preferences = nextPrefs
            self.broadcastPreferencesToPool(nextPrefs, excludingHostID: hostWindowID)
        }
        controller.currentGlassIntensityProvider = { [weak self] in
            self?.viewModel?.dropletPreferences.glassIntensity ?? .clear
        }
        controller.onHostWindowRefreshRequested = { [weak self] in
            self?.viewModel?.windowTracker.refreshWindowStateFromActiveChannel()
        }
        controller.onRoofPetGreetEchoRequested = { [weak self] in
            self?.viewModel?.petInteractionBridge.dispatch(.previewCelebration(.light))
        }
        controller.isPointOccludedProvider = { [weak self] point in
            self?.viewModel?.windowTracker.isScreenPointOccludedBeforeHost(point, hostWindowID: hostWindowID) ?? false
        }
        controller.isRectOccludedProvider = { [weak self] rect in
            self?.viewModel?.windowTracker.isScreenRectOccludedBeforeHost(
                rect, hostWindowID: hostWindowID, minOverlapRatio: 0.72,
                safetyPaddingPt: 0, requireCenterHitShortcut: false
            ) ?? false
        }
        controller.isFullyOccludedProvider = { [weak self] rect in
            self?.viewModel?.windowTracker.isScreenRectOccludedBeforeHost(
                rect, hostWindowID: hostWindowID, minOverlapRatio: 0.95,
                safetyPaddingPt: 0, requireCenterHitShortcut: false
            ) ?? false
        }
        controller.composerFrameProvider = { [weak self] in
            self?.viewModel?.composerFramesByHost[hostWindowID]
        }
        controller.hostPIDProvider = { [weak self] in
            self?.viewModel?.windowTracker.currentHostPID ?? 0
        }
        controller.liveHostFrameProvider = { hostID in
            Self.readLiveHostFrameCocoa(hostID: hostID)
        }
        controller.onOpenSettings = onOpenCornerPetSettings
    }

    private static func readLiveHostFrameCocoa(hostID: Int) -> CGRect? {
        guard hostID > 0 else { return nil }
        let windows = WindowGeometryProbe.readOnScreenWindowsFrontToBack(maxAgeNs: 0)
        guard let entry = windows.first(where: { $0.windowID == hostID }) else { return nil }
        return ScreenCoordinateConverter.quartzToCocoa(
            rect: entry.boundsQuartz,
            primaryScreenHeight: WindowGeometryProbe.primaryScreenHeight()
        )
    }

    func installWindowTrackerHooks(on viewModel: OverlayViewModel) {
        let tracker = viewModel.windowTracker
        guard hookedWindowTracker !== tracker else { return }
        hookedWindowTracker = tracker
        baseExtraCompanionProvider = tracker.additionalCompanionWindowIDsProvider
        tracker.additionalCompanionWindowIDsProvider = { [weak self] in
            var ids = self?.baseExtraCompanionProvider?() ?? []
            if let self {
                ids.formUnion(self.allCompanionWindowNumbers)
            }
            return ids
        }
        let previousCompanionIDsForHost = tracker.companionWindowIDsForHostProvider
        tracker.companionWindowIDsForHostProvider = { [weak self] hostID in
            var ids = previousCompanionIDsForHost?(hostID) ?? []
            if let petNums = self?.panelControllers[hostID]?.companionWindowNumbers {
                ids.append(contentsOf: petNums)
            }
            return ids
        }
        tracker.companionWindowIDForHostProvider = { [weak self] hostID in
            self?.panelControllers[hostID]?.panel.windowNumber
        }

        let previousPreemptive = tracker.onPreemptiveElevationRequested
        tracker.onPreemptiveElevationRequested = { [weak self] hostID, mode in
            previousPreemptive?(hostID, mode)
            self?.panelControllers[hostID]?.applyPreemptiveElevation(hostWindowID: hostID, mode: mode)
        }

        let previousReorder = tracker.onHostZOrderNeedsReorder
        tracker.onHostZOrderNeedsReorder = { [weak self] hostID in
            previousReorder?(hostID)
            self?.panelControllers[hostID]?.reassertOrderAboveHost(windowID: hostID)
        }

        let previousGeometryChange = tracker.onHostGeometryChangeDetected
        tracker.onHostGeometryChangeDetected = { [weak self] hostID in
            previousGeometryChange?(hostID)
            self?.panelControllers[hostID]?.handleImmediateHostGeometryNotification()
        }
    }

    func observeWindowTracker(_ tracker: AntigravityWindowTracker) {
        windowStateCancellable?.cancel()
        windowStateCancellable = tracker.$state
            .sink { [weak self] nextState in
                MainActor.assumeIsolated {
                    self?.syncPool(with: nextState)
                }
            }
    }

    func startObservingViewModelIfNeeded() {
        guard !isObservingViewModel else { return }
        isObservingViewModel = true
        scheduleObservationCycle()
    }

    func scheduleObservationCycle() {
        guard isObservingViewModel, let viewModel else { return }
        withObservationTracking {
            _ = viewModel.snapshot.stats.liveActivity.state
            _ = viewModel.snapshot.stats.totalSteps
            _ = viewModel.isManuallyHidden
            _ = viewModel.resolvedDarkBackdrop
            _ = viewModel.effectiveAuditSummary.level
            _ = viewModel.composerFramesByHost
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.isObservingViewModel else { return }
                self.syncAllFromViewModel()
                self.scheduleObservationCycle()
            }
        }
    }

    func syncAllFromViewModel() {
        guard let viewModel else { return }
        syncPool(with: viewModel.windowTracker.state)
    }

    func syncPool(with tracked: TrackedWindowState) {
        guard let viewModel else { return }
        let aiState = resolveAIState(from: viewModel)
        let plan = CornerPetPoolPlanner.planPool(
            tracked: tracked,
            existingPoolHostIDs: Set(panelControllers.keys),
            isPetEnabled: preferences.isEnabled,
            primaryAIState: aiState
        )

        for hostID in plan.windowIDsToTearDown {
            panelControllers.removeValue(forKey: hostID)?.tearDown()
        }

        for item in plan.items {
            let controller = ensurePanelController(for: item.hostWindowID)
            controller.setManuallyHidden(viewModel.isManuallyHidden)
            controller.setBackdropAppearance(isDark: viewModel.resolvedDarkBackdrop)
            controller.setHostFocusState(
                isFocused: item.isFocusedHost,
                isTypingInteractive: item.isTypingInteractive,
                isPowerSavingPassive: item.isPowerSavingPassive
            )
            controller.updateAIState(item.aiState)
            controller.applyTrackedWindowState(item.projectedTrackedState)
        }
        isSleeping = activePrimaryController?.engine.isSleeping ?? false
    }

    func resolveAIState(from viewModel: OverlayViewModel) -> CornerPetAIState {
        let liveState = viewModel.snapshot.stats.liveActivity.state
        if viewModel.effectiveAuditSummary.level == .critical || liveState == .compacting {
            return .alert
        }
        switch liveState {
        case .thinking:
            wasHostActiveRunning = true
            isCompletionPulsePending = false
            idleCompletionDebounceTask?.cancel()
            idleCompletionDebounceTask = nil
            return .thinking
        case .streaming, .tool:
            wasHostActiveRunning = true
            isCompletionPulsePending = false
            idleCompletionDebounceTask?.cancel()
            idleCompletionDebounceTask = nil
            return .coding
        case .compacting:
            idleCompletionDebounceTask?.cancel()
            idleCompletionDebounceTask = nil
            return .alert
        case .idle:
            if wasHostActiveRunning && viewModel.snapshot.stats.totalSteps > 0 {
                scheduleDebouncedCompletionPulse()
            }
            return isCompletionPulsePending ? .completed : .idle
        }
    }

    private func scheduleDebouncedCompletionPulse() {
        guard idleCompletionDebounceTask == nil else { return }
        idleCompletionDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.completionIdleDebounceNs)
            guard !Task.isCancelled, let self else { return }
            self.idleCompletionDebounceTask = nil
            guard let viewModel = self.viewModel,
                  viewModel.snapshot.stats.liveActivity.state == .idle,
                  viewModel.effectiveAuditSummary.level != .critical,
                  self.wasHostActiveRunning,
                  viewModel.snapshot.stats.totalSteps > 0 else {
                return
            }
            self.wasHostActiveRunning = false
            self.triggerTransientCompletionState()
            self.activePrimaryController?.updateAIState(.completed)
        }
    }

    private func triggerTransientCompletionState() {
        isCompletionPulsePending = true
        completionResetTask?.cancel()
        completionResetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled, let self else { return }
            self.isCompletionPulsePending = false
            self.activePrimaryController?.updateAIState(
                self.viewModel.map(self.resolveAIState(from:)) ?? .idle
            )
        }
    }
}
