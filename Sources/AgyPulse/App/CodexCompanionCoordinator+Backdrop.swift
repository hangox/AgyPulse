import AgyPulseCore
import AppKit
import SwiftUI

/// CodexCompanionCoordinator 的本地主题与外观扩展
extension CodexCompanionCoordinator {
    func installThemeObserver() {
        guard themeObserver == nil else { return }
        let name = Notification.Name("AppleInterfaceThemeChangedNotification")
        themeObserver = DistributedNotificationCenter.default().addObserver(
            forName: name,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.recomputeResolvedBackdrop()
            }
        }
    }

    func refreshHostThemeAsync() {
        Task { [weak self] in
            guard let self else { return }
            let nextTheme = await self.telemetryService.readHostThemeSnapshot()
            guard nextTheme != self.latestHostTheme else { return }
            self.latestHostTheme = nextTheme
            self.recomputeResolvedBackdrop()
        }
    }

    func recomputeResolvedBackdrop() {
        let mode = viewModel?.resolvedStatusBarPreferences(for: .codex).contrastMode ?? .auto
        let sysDark = OverlayViewModel.currentSystemIsDark()
        let nextDark = BackdropContrastEvaluator.resolveDarkBackdrop(
            mode: mode,
            hostTheme: latestHostTheme,
            systemIsDark: sysDark
        )
        for controller in statusBarControllers.values {
            controller.setBackdropAppearance(isDark: nextDark)
        }
        if nextDark != resolvedDarkBackdrop {
            withAnimation(.easeInOut(duration: 0.22)) {
                resolvedDarkBackdrop = nextDark
            }
            refreshAllDisplayModels()
        }
    }

    func tearDownAllControllers() {
        for controller in statusBarControllers.values {
            controller.tearDown(destroyPanel: true)
        }
        statusBarControllers.removeAll()
        petBridgesByHost.removeAll()
        statusBarStatesByHost.removeAll()
        drawerModelsByHost.removeAll()
        drawerMetricsByHost.removeAll()
        availableWidthsByHost.removeAll()
        splitGapsByHost.removeAll()
        composerFramesByHost.removeAll()
        liveHintsByHost.removeAll()
        snapshotsByHost.removeAll()
        lastHostFramesByHost.removeAll()
        lastObservedSessionKeyByHost.removeAll()
        expandedDrawerHostWindowID = nil
    }

    func hasFrameDelta(previous: CGRect?, current: CGRect?) -> Bool {
        switch (previous, current) {
        case let (lhs?, rhs?):
            return abs(lhs.minX - rhs.minX) > 1.0
                || abs(lhs.minY - rhs.minY) > 1.0
                || abs(lhs.width - rhs.width) > 1.0
                || abs(lhs.height - rhs.height) > 1.0
        default:
            return false
        }
    }

    func bindPreferenceAndPetCallbacks(_ controller: ComposerStatusBarController) {
        controller.currentStatusBarScaleProvider = { [weak self] in
            self?.viewModel?.resolvedStatusBarPreferences(for: .codex).statusBarScale
                ?? DropletDisplayPreferences.defaultStatusBarScale
        }
        controller.onSelectStatusBarScale = { [weak self] scale, persist in
            guard let vm = self?.viewModel else { return }
            vm.setStatusBarScale(scale, persist: persist, for: vm.interactiveStatusBarScope(for: .codex))
        }
        controller.currentGlassIntensityProvider = { [weak self] in
            self?.viewModel?.resolvedStatusBarPreferences(for: .codex).glassIntensity ?? .clear
        }
        bindStatusBarPetCallbacks(controller)
    }

    private func bindStatusBarPetCallbacks(_ controller: ComposerStatusBarController) {
        controller.currentPetCompanionProvider = { [weak self] in
            self?.viewModel?.resolvedStatusBarPreferences(for: .codex).statusBarPetCompanion ?? .defaultStyle
        }
        controller.currentPetDailyStatsProvider = { [weak self] in
            self?.viewModel?.petDailyStats ?? .empty(for: ComposerStatusBarPetDailyStats.currentDateKey())
        }
        controller.onTogglePetEnabled = { [weak self] enabled in
            guard let vm = self?.viewModel else { return }
            vm.setStatusBarPetEnabled(enabled, for: vm.interactiveStatusBarScope(for: .codex))
        }
        controller.currentPetSwarmEnabledProvider = { [weak self] in
            self?.viewModel?.resolvedStatusBarPreferences(for: .codex).statusBarPetSwarmEnabled ?? true
        }
        controller.onTogglePetSwarmEnabled = { [weak self] enabled in
            guard let vm = self?.viewModel else { return }
            vm.setStatusBarPetSwarmEnabled(enabled, for: vm.interactiveStatusBarScope(for: .codex))
        }
        controller.onSelectPetCompanion = { [weak self] companion in
            guard let vm = self?.viewModel else { return }
            vm.setStatusBarPetCompanion(companion, for: vm.interactiveStatusBarScope(for: .codex))
        }
        controller.customPetsProvider = { [weak self] in
            self?.viewModel?.customPets ?? []
        }
        controller.currentCustomPetIdProvider = { [weak self] in
            self?.viewModel?.activeCustomPet(for: .codex)?.id
        }
        controller.onSelectCustomPet = { [weak self] petId in
            guard let vm = self?.viewModel else { return }
            vm.selectCustomPet(id: petId, for: vm.interactiveStatusBarScope(for: .codex))
        }
        controller.currentPetScaleProvider = { [weak self] in
            self?.viewModel?.resolvedStatusBarPreferences(for: .codex).statusBarPetScale
                ?? DropletDisplayPreferences.defaultStatusBarPetScale
        }
        controller.onSelectPetScale = { [weak self] scale, persist in
            guard let vm = self?.viewModel else { return }
            vm.setStatusBarPetScale(scale, persist: persist, for: vm.interactiveStatusBarScope(for: .codex))
        }
        controller.currentAobaiPullModeProvider = { [weak self] in
            self?.viewModel?.resolvedStatusBarPreferences(for: .codex).aobaiSleighPullMode ?? .defaultMode
        }
        controller.onSelectAobaiPullMode = { [weak self] mode in
            guard let vm = self?.viewModel else { return }
            vm.setAobaiSleighPullMode(mode, for: vm.interactiveStatusBarScope(for: .codex))
        }
    }
}
