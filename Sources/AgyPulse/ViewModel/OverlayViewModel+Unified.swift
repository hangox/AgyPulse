import AgyPulseCore
import AppKit
import Observation
import SwiftUI

@MainActor @Observable
final class UnifiedCompanionState {
    let pinStore = DockAnchorStore(storageKey: "com.agypulse.unified.pin")
    var pinnedSurface: UnifiedBarSurface?
    var pinnedID: Int? { pinnedSurface?.id }
    var recap = UnifiedRecapState()
}

extension OverlayViewModel {
    var isTelemetryWorking: Bool {
        snapshot.stats.liveActivity.state != .idle || (!isUnified && taskHintFeed.hasPendingOrActiveFeed)
    }

    var isUnified: Bool { dropletPreferences.unifiedStatusBarEnabled }
    var unifiedDrawerHeight: Double {
        DropletDisplayPreferences.clampUnifiedDrawerHeight(dropletPreferences.unifiedDrawerHeight)
    }

    func setUnifiedDrawerHeight(_ height: Double, persist: Bool = true) {
        let clamped = DropletDisplayPreferences.clampUnifiedDrawerHeight(height)
        if abs(dropletPreferences.unifiedDrawerHeight - clamped) > 0.5 {
            dropletPreferences.unifiedDrawerHeight = clamped
        }
        if persist {
            preferencesStore.save(dropletPreferences)
        }
    }

    func resetUnifiedDrawerHeight() {
        setUnifiedDrawerHeight(DropletDisplayPreferences.defaultUnifiedDrawerHeight, persist: true)
        unifiedTarget?.controller?.updateUnifiedSurface()
    }
    var availableGlassIntensities: [LiquidGlassIntensity] {
        LiquidGlassIntensity.allCases.filter { !isUnified || $0 != .regular }
    }

    var modePolicy: CompanionModePolicy { CompanionModePolicy(dropletPreferences) }

    func setUnifiedStatusBarEnabled(_ enabled: Bool) {
        guard enabled != isUnified else { return }
        closeUnifiedPanel()
        isTempPinnedForSettingsPreview = false
        toastDismissTask?.cancel()
        recapExtractionTask?.cancel()
        recapGenerationTask?.cancel()
        taskHintFeed = DropletTaskHintFeedCoordinator()
        taskHintWakeTask?.cancel()
        displayedTaskHint = nil
        unified.recap.dismiss()
        if auditPreviewSummary != nil { clearAuditAlertPreview() }
        if diskWritePreviewSummary != nil { clearDiskWriteAlertPreview() }
        // 销毁旧宿主，丢弃避让偏移、过期探针、延迟缩窗与鼠标监听。
        tearDownCompanionPoolsOnStop()
        lastStatusBarHostFramesByHost.removeAll()
        composerStatusBarSplitGap = nil
        activeInteractiveHostWindowID = trackedWindow.hostWindowID
        stateMachine = OverlayStateMachine()
        let codex = CodexCompanionCoordinator.shared
        codex.tearDownAllControllers()
        dropletPreferences.unifiedStatusBarEnabled = enabled
        preferencesStore.save(dropletPreferences)
        recomputeResolvedBackdrop()
        syncCompanionPools(with: trackedWindow)
        codex.syncFeatureActivationFromViewModel()
        syncTaskHintDisplay()
        syncTelemetryRunningState(forceRefreshIfStarted: true)
        notifyMenuBarIconIfNeeded()
    }

    var unifiedTarget: UnifiedBarSurface? {
        let codex = CodexCompanionCoordinator.shared
        if let pinned = unified.pinnedSurface { return pinned }
        if let id = expandedDrawerHostWindowID { return composerStatusBarControllers[id]?.surface }
        if let id = codex.expandedDrawerHostWindowID { return codex.statusBarControllers[id]?.surface }
        if let id = codex.trackedWindow.hostWindowID,
           codex.trackedWindow.isAntigravityActive || composerStatusBarController == nil {
            return codex.statusBarControllers[id]?.surface
        }
        return composerStatusBarController?.surface
    }

    func toggleUnifiedDetails(_ id: Int? = nil) {
        setManuallyHidden(false)
        guard let surface = id.flatMap({ composerStatusBarControllers[$0]?.surface }) ?? unifiedTarget else { return }
        if surface.expanded || unified.pinnedSurface === surface {
            closeUnifiedPanel()
        } else {
            openUnified(surface, tab: surface.tab)
        }
    }

    func closeUnifiedPanel() {
        dismissAllStatusBarDrawers()
        CodexCompanionCoordinator.shared.dismissAllDrawers()
        guard let id = unified.pinnedID else { return }
        panelControllers.removeValue(forKey: id)?.tearDownMonitors()
        unified.pinnedSurface = nil
        stateMachine = OverlayStateMachine()
        hoveredResizeZone = nil
    }

    func tapUnifiedZone(_ surface: UnifiedBarSurface, tab: CompanionModePolicy.Tab) {
        let pinned = unified.pinnedSurface === surface
        let selection = CompanionModePolicy.selection(active: surface.expanded ? surface.tab : nil, tapped: tab, pinned: pinned)
        guard let selection else { closeUnifiedPanel(); return }
        openUnified(surface, tab: selection)
    }

    func openUnified(_ surface: UnifiedBarSurface, tab: CompanionModePolicy.Tab, detail: AlertOverlayHostRouter.Alert? = nil) {
        guard isUnified, let controller = surface.controller else { return }
        if surface.host == .antigravity {
            dismissUnifiedPopup()
        }
        surface.detail = detail
        surface.tab = CompanionModePolicy.tabs(for: surface.host).contains(tab) ? tab : .overview
        if surface.expanded || unified.pinnedSurface === surface {
            controller.updateUnifiedSurface()
            return
        }
        closeUnifiedPanel()
        if surface.host == .codex {
            CodexCompanionCoordinator.shared.toggleDrawer(forHostWindowID: surface.id)
        } else {
            activeInteractiveHostWindowID = surface.id
            expandedDrawerHostWindowID = surface.id
            controller.setDrawerExpanded(true)
            refreshComposerStatusBarDisplayModel(forHostWindowID: surface.id)
            triggerDailyUsageRefreshOnDrawerOpenIfNeeded()
        }
    }

    func toggleUnifiedPin(_ requested: UnifiedBarSurface? = nil, releasePoint: CGPoint? = nil) {
        setManuallyHidden(false)
        guard let surface = requested ?? unifiedTarget, let tracked = surface.controller?.lastTrackedState else { return }
        let wasPinned = unified.pinnedSurface === surface
        closeUnifiedPanel()
        guard !wasPinned else { return }
        if let point = releasePoint, let frame = tracked.hostFrameCocoa {
            let size = DockAnchorCalculator.scaledHudSize(for: hudScale, baseHeight: hudHeight)
            let origin = CGPoint(x: point.x - size.width / 2, y: point.y - size.height + 18)
            unified.pinStore.save(DockAnchorCalculator.anchorPositionAfterDrag(draggedOrigin: origin, anchorSize: size, hostFrame: frame))
        }
        activeInteractiveHostWindowID = surface.id
        unified.pinnedSurface = surface
        stateMachine.setPinned(true)
        timelineVisibilityChanged()
        if surface.host == .antigravity { refreshComposerStatusBarDisplayModel(forHostWindowID: surface.id) }
        syncUnifiedPin(for: surface.host)
    }

    func syncUnifiedPin(for host: ComposerHostProfile) {
        guard let surface = unified.pinnedSurface, surface.host == host else { return }
        guard let bar = surface.controller, !isManuallyHidden else { closeUnifiedPanel(); return }
        let controller = ensureDropletPanelController(for: surface.id)
        controller.isUnifiedPin = true
        controller.isPointOccludedProvider = bar.isPointOccludedProvider
        controller.shouldIgnoreOutsideClickAt = { [weak bar] in bar?.containsInteractiveScreenPoint($0) == true }
        controller.setBackdropAppearance(isDark: surface.dark)
        controller.applyTrackedWindowState(bar.lastTrackedState, isManuallyHidden: false, isDropletEnabled: false)
    }
}
