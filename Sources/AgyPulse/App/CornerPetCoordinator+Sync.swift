import AgyPulseCore
import AppKit
import Combine
import Observation
import SwiftUI

/// CornerPetCoordinator 的多窗实例池同步、偏好全池广播与 AI 遥测状态映射扩展
extension CornerPetCoordinator {
    func applyInteractiveHostPreferences(
        _ next: CornerPetPreferences,
        hostProfile: ComposerHostProfile,
        persist: Bool,
        excludingHostID: Int? = nil
    ) {
        var nextScoped = scopedPreferences
        nextScoped.updateInteractiveHost(hostProfile) { current in
            current = next
        }
        applyScopedPreferences(
            nextScoped,
            persist: persist,
            forceSyncPool: false,
            excludingHostID: excludingHostID
        )
    }

    func broadcastScopedPreferencesToPool(excludingHostID: Int? = nil) {
        for (hostID, controller) in panelControllers where hostID != excludingHostID {
            let hostProfile = sourceIdByHostWindowID[hostID] ?? controller.hostProvider.core.descriptor.id
            controller.updatePreferences(resolvedPreferences(for: hostProfile))
        }
    }

    var orderedHostSources: [any CornerPetHostSource] {
        [ComposerHostProfile.antigravity, .codex].compactMap { hostSources[$0] }
    }

    func registerHostSource(_ source: any CornerPetHostSource) {
        let sourceID = source.id
        hostSources[sourceID] = source
        if aiTrackersByHost[sourceID] == nil {
            aiTrackersByHost[sourceID] = HostAIStateTracker()
        }
        installWindowTrackerHooks(on: source)
        observeWindowTracker(source)
        syncAllFromViewModel()
    }

    func ensurePanelController(
        for hostWindowID: Int,
        source: any CornerPetHostSource
    ) -> CornerPetPanelController {
        if let existing = panelControllers[hostWindowID] {
            sourceIdByHostWindowID[hostWindowID] = source.id
            return existing
        }
        let controller = CornerPetPanelController(
            preferences: resolvedPreferences(for: source.id),
            fixedHostWindowID: hostWindowID,
            hostProvider: source.hostProvider
        )
        configurePanelControllerCallbacks(controller, hostWindowID: hostWindowID, source: source)
        panelControllers[hostWindowID] = controller
        sourceIdByHostWindowID[hostWindowID] = source.id
        return controller
    }

    private func configurePanelControllerCallbacks(
        _ controller: CornerPetPanelController,
        hostWindowID: Int,
        source: any CornerPetHostSource
    ) {
        let hostProfile = source.id
        controller.onPreferencesChanged = { [weak self] nextPrefs in
            self?.applyInteractiveHostPreferences(
                nextPrefs,
                hostProfile: hostProfile,
                persist: true,
                excludingHostID: hostWindowID
            )
        }
        controller.onPreferencesPreviewChanged = { [weak self] nextPrefs in
            self?.applyInteractiveHostPreferences(
                nextPrefs,
                hostProfile: hostProfile,
                persist: false,
                excludingHostID: hostWindowID
            )
        }
        controller.hasHostCustomOverrideProvider = { [weak self] in
            self?.hasCustomOverride(for: hostProfile) ?? false
        }
        controller.onToggleHostCustomOverride = { [weak self] enabled in
            guard let self else { return }
            if enabled {
                self.enableCustomOverride(for: hostProfile)
            } else {
                self.clearCustomOverride(for: hostProfile)
            }
        }
        controller.onOpenSettings = { [weak self] in
            if let customHandler = self?.onOpenCornerPetSettingsForHost {
                customHandler(hostProfile)
            } else {
                self?.onOpenCornerPetSettings?()
            }
        }
        configurePanelOcclusionAndHostCallbacks(controller, hostWindowID: hostWindowID, source: source)
    }

    private func configurePanelOcclusionAndHostCallbacks(
        _ controller: CornerPetPanelController,
        hostWindowID: Int,
        source: any CornerPetHostSource
    ) {
        controller.currentGlassIntensityProvider = { [weak source] in
            source?.glassIntensity ?? .clear
        }
        controller.onHostWindowRefreshRequested = { [weak source] in
            source?.windowTracker.refreshGeometryFromWindowStack()
        }
        controller.onRoofPetGreetEchoRequested = { [weak source] in
            source?.dispatchRoofPetGreetEcho(forHostWindowID: hostWindowID)
        }
        controller.isPointOccludedProvider = { [weak source] point in
            source?.windowTracker.isScreenPointOccludedBeforeHost(point, hostWindowID: hostWindowID) ?? false
        }
        controller.isRectOccludedProvider = { [weak source] rect in
            source?.windowTracker.isScreenRectOccludedBeforeHost(
                rect, hostWindowID: hostWindowID, minOverlapRatio: 0.72,
                safetyPaddingPt: 0, requireCenterHitShortcut: false
            ) ?? false
        }
        controller.isFullyOccludedProvider = { [weak source] rect in
            source?.windowTracker.isScreenRectOccludedBeforeHost(
                rect, hostWindowID: hostWindowID, minOverlapRatio: 0.95,
                safetyPaddingPt: 0, requireCenterHitShortcut: false
            ) ?? false
        }
        controller.composerFrameProvider = { [weak source] in
            source?.composerFrameCocoa(forHostWindowID: hostWindowID)
        }
        controller.hostPIDProvider = { [weak source] in
            source?.windowTracker.currentHostPID ?? 0
        }
        controller.liveHostFrameProvider = { hostID in
            WindowGeometryProbe.liveFrame(windowID: hostID)
        }
    }

    func installWindowTrackerHooks(on source: any CornerPetHostSource) {
        let tracker = source.windowTracker
        let sourceID = source.id
        let baseExtra = tracker.additionalCompanionWindowIDsProvider
        tracker.additionalCompanionWindowIDsProvider = { [weak self] in
            var ids = baseExtra?() ?? []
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
        let prevSingle = tracker.companionWindowIDForHostProvider
        tracker.companionWindowIDForHostProvider = { [weak self] hostID in
            self?.panelControllers[hostID]?.panel.windowNumber ?? prevSingle?(hostID)
        }
        let previousPreemptive = tracker.onPreemptiveElevationRequested
        tracker.onPreemptiveElevationRequested = { [weak self] hostID, mode in
            previousPreemptive?(hostID, mode)
            if self?.sourceIdByHostWindowID[hostID] == sourceID {
                self?.panelControllers[hostID]?.applyPreemptiveElevation(hostWindowID: hostID, mode: mode)
            }
        }
        let previousReorder = tracker.onHostZOrderNeedsReorder
        tracker.onHostZOrderNeedsReorder = { [weak self] hostID in
            previousReorder?(hostID)
            if self?.sourceIdByHostWindowID[hostID] == sourceID {
                self?.panelControllers[hostID]?.reassertOrderAboveHost(windowID: hostID)
            }
        }
        let previousGeometryChange = tracker.onHostGeometryChangeDetected
        tracker.onHostGeometryChangeDetected = { [weak self] hostID in
            previousGeometryChange?(hostID)
            if self?.sourceIdByHostWindowID[hostID] == sourceID {
                self?.panelControllers[hostID]?.handleImmediateHostGeometryNotification()
            }
        }
    }

    func observeWindowTracker(_ source: any CornerPetHostSource) {
        let sourceID = source.id
        windowStateCancellables[sourceID]?.cancel()
        windowStateCancellables[sourceID] = source.windowTracker.$state
            .sink { [weak self, weak source] next in
                MainActor.assumeIsolated {
                    // @Published 在写入前通知，回读旧值会让刚缩进侧栏的桌宠多停留一轮。
                    guard let self, let source else { return }
                    self.syncPool(for: source, tracked: source.acceptsWindowUpdates ? next : .initial)
                    self.isSleeping = self.activePrimaryController?.engine.isSleeping ?? false
                }
            }
    }

    func startObservingViewModelIfNeeded() {
        guard !isObservingViewModel else { return }
        isObservingViewModel = true
        scheduleObservationCycle()
    }

    func scheduleObservationCycle() {
        guard isObservingViewModel else { return }
        withObservationTracking {
            for source in orderedHostSources {
                source.registerObservationDependencies()
            }
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.isObservingViewModel else { return }
                self.syncAllFromViewModel(observationOnly: true)
                self.scheduleObservationCycle()
            }
        }
    }

    func syncAllFromViewModel(observationOnly: Bool = false) {
        for source in orderedHostSources {
            syncPool(for: source, observationOnly: observationOnly)
        }
        isSleeping = activePrimaryController?.engine.isSleeping ?? false
    }

    func syncPool(for source: any CornerPetHostSource, observationOnly: Bool = false, tracked: TrackedWindowState? = nil) {
        let sourceID = source.id
        let existingIDs = Set(
            sourceIdByHostWindowID.compactMap { $0.value == sourceID ? $0.key : nil }
        )
        let aiState = resolveAIState(for: source)
        let hostPrefs = resolvedPreferences(for: sourceID)
        let plan = CornerPetPoolPlanner.planPool(
            tracked: tracked ?? source.trackedWindowState,
            existingPoolHostIDs: existingIDs,
            isPetEnabled: hostPrefs.isEnabled,
            primaryAIState: aiState
        )

        for hostID in plan.windowIDsToTearDown {
            sourceIdByHostWindowID.removeValue(forKey: hostID)
            panelControllers.removeValue(forKey: hostID)?.tearDown()
        }

        for item in plan.items {
            let controller = ensurePanelController(for: item.hostWindowID, source: source)
            controller.setManuallyHidden(source.isManuallyHidden)
            controller.setBackdropAppearance(isDark: source.resolvedDarkBackdrop)
            controller.setHostFocusState(
                isFocused: item.isFocusedHost,
                isTypingInteractive: item.isTypingInteractive,
                isPowerSavingPassive: item.isPowerSavingPassive
            )
            controller.updateAIState(item.aiState)
            controller.applyTrackedWindowState(item.projectedTrackedState, observationOnly: observationOnly)
        }
    }

    func resolveAIState(for source: any CornerPetHostSource) -> CornerPetAIState {
        let sourceID = source.id
        let tracker = aiTrackersByHost[sourceID] ?? HostAIStateTracker()
        aiTrackersByHost[sourceID] = tracker
        let liveState = source.liveActivityState
        if source.isCriticalAlert || liveState == .compacting {
            return .alert
        }
        switch liveState {
        case .thinking:
            tracker.wasHostActiveRunning = true
            tracker.isCompletionPulsePending = false
            tracker.idleCompletionDebounceTask?.cancel()
            tracker.idleCompletionDebounceTask = nil
            return .thinking
        case .streaming, .tool:
            tracker.wasHostActiveRunning = true
            tracker.isCompletionPulsePending = false
            tracker.idleCompletionDebounceTask?.cancel()
            tracker.idleCompletionDebounceTask = nil
            return .coding
        case .compacting:
            tracker.idleCompletionDebounceTask?.cancel()
            tracker.idleCompletionDebounceTask = nil
            return .alert
        case .idle:
            if tracker.wasHostActiveRunning && source.totalSteps > 0 {
                scheduleDebouncedCompletionPulse(for: source, tracker: tracker)
            }
            return tracker.isCompletionPulsePending ? .completed : .idle
        }
    }

    private func scheduleDebouncedCompletionPulse(
        for source: any CornerPetHostSource,
        tracker: HostAIStateTracker
    ) {
        guard tracker.idleCompletionDebounceTask == nil else { return }
        tracker.idleCompletionDebounceTask = Task { @MainActor [weak self, weak source] in
            try? await Task.sleep(nanoseconds: Self.completionIdleDebounceNs)
            guard !Task.isCancelled, let self, let source else { return }
            tracker.idleCompletionDebounceTask = nil
            guard source.liveActivityState == .idle,
                  !source.isCriticalAlert,
                  tracker.wasHostActiveRunning,
                  source.totalSteps > 0 else {
                return
            }
            tracker.wasHostActiveRunning = false
            self.triggerTransientCompletionState(for: source, tracker: tracker)
            self.syncPool(for: source)
        }
    }

    private func triggerTransientCompletionState(
        for source: any CornerPetHostSource,
        tracker: HostAIStateTracker
    ) {
        tracker.isCompletionPulsePending = true
        tracker.completionResetTask?.cancel()
        tracker.completionResetTask = Task { @MainActor [weak self, weak source] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled, let self, let source else { return }
            tracker.isCompletionPulsePending = false
            self.syncPool(for: source)
        }
    }
}
