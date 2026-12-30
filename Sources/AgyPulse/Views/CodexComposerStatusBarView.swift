import AgyPulseCore
import SwiftUI

/// ChatGPT (Codex) 输入框正上方 6pt 的动态 Liquid Glass 状态条（直接复用统一渲染内核与一体式抽屉）
struct CodexComposerStatusBarView: View {
    let coordinator: CodexCompanionCoordinator
    let viewModel: OverlayViewModel
    let hostWindowID: Int

    let surface: UnifiedBarSurface

    var body: some View {
        let hostSnapshot = coordinator.snapshot(forHostWindowID: hostWindowID)
        let displayModel = coordinator.statusBarViewState(forHostWindowID: hostWindowID).displayModel
        let drawerModel = coordinator.drawerModel(forHostWindowID: hostWindowID)
        let inlineUpdatePrompt = AppUpdateManager.shared.inlineUpdatePrompt
        let isDrawerExpanded = coordinator.isDrawerExpanded(forHostWindowID: hostWindowID)
        let drawerMetrics = coordinator.drawerMetrics(
            forHostWindowID: hostWindowID,
            hasDiagnostics: drawerModel.hasDiagnostics,
            hasUpdateBanner: inlineUpdatePrompt != nil,
            barHeight: displayModel.computedBarHeight,
            uiScale: displayModel.style.uiScale
        )
        let isDark = coordinator.resolvedDarkBackdrop
        let retreat = surface.enabled && (surface.expanded || surface.popup != nil || surface.isFusedPopupActive)
        let suppressShellBackdrop = surface.enabled && !surface.compact && surface.isFusedPopupActive
        let barPrefs = viewModel.resolvedStatusBarPreferences(for: .codex)

        ComposerStatusBarContentView(
            displayModel: displayModel,
            isDarkBackdrop: isDark,
            motionStyle: barPrefs.statusBarMotionStyle,
            petCompanion: retreat ? .off : barPrefs.statusBarPetCompanion,
            customPet: retreat ? nil : viewModel.activeCustomPet(for: .codex),
            petRenderStyle: barPrefs.statusBarPetRenderStyle,
            celebrationStyle: barPrefs.statusBarPetCelebrationStyle,
            aobaiPullMode: barPrefs.aobaiSleighPullMode,
            petScaleMultiplier: CGFloat(barPrefs.statusBarPetScale),
            sessionSwitchToken: coordinator.sessionSwitchToken,
            conversationId: hostSnapshot.conversationId,
            streamTps: hostSnapshot.stats.summary.latestStreamTps,
            swarmSession: nil,
            swarmPetsEnabled: false,
            showsExternalShadow: coordinator.showsExternalShadow(forHostWindowID: hostWindowID),
            suppressShellBackdrop: suppressShellBackdrop,
            splitGap: coordinator.splitGap(forHostWindowID: hostWindowID),
            totalBarWidth: (surface.enabled && surface.barRect.width > 40)
                ? surface.barRect.width
                : coordinator.availableWidth(forHostWindowID: hostWindowID),
            petInteractionBridge: coordinator.petBridge(forHostWindowID: hostWindowID),
            appearanceControls: CompanionAppearanceControls(viewModel: viewModel, host: .codex),
            drawerModel: drawerModel,
            isDrawerExpanded: !surface.enabled && isDrawerExpanded,
            expandedDrawerHeight: drawerMetrics.expandedHeight,
            needsDrawerScrollFallback: drawerMetrics.needsScrollFallback,
            inlineUpdatePrompt: inlineUpdatePrompt,
            onInstallInlineUpdate: {
                coordinator.dismissDrawer(forHostWindowID: hostWindowID)
                AppCoordinator.shared.checkForUpdates()
            },
            onDismissInlineUpdate: {
                AppUpdateManager.shared.dismissInlineUpdatePrompt()
            },
            onToggleDrawer: surface.enabled ? nil : {
                coordinator.toggleDrawer(forHostWindowID: hostWindowID)
            },
            onTogglePanel: nil
        )
        .modifier(UnifiedBarHost(
            viewModel: viewModel, surface: surface, model: drawerModel, gap: coordinator.splitGap(forHostWindowID: hostWindowID)
        ))
        .environment(\.colorScheme, isDark ? .dark : .light)
        .environment(\.liquidGlassIntensity, barPrefs.glassIntensity)
    }
}
