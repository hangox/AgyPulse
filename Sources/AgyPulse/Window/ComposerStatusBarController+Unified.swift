import AgyPulseCore
import AppKit
import Observation

/// 每个窗口独立持有交互状态。坐标以透明包络左下角为原点。
@MainActor @Observable
final class UnifiedBarSurface {
    @ObservationIgnored weak var controller: ComposerStatusBarController?
    @ObservationIgnored weak var model: OverlayViewModel?
    let host: ComposerHostProfile
    let id: Int
    let enabled: Bool
    var tab: CompanionModePolicy.Tab = .overview {
        didSet { if oldValue != tab && host == .antigravity { model?.timelineVisibilityChanged() } }
    }
    var expanded = false {
        didSet { if oldValue != expanded && host == .antigravity { model?.timelineVisibilityChanged() } }
    }
    var detail: AlertOverlayHostRouter.Alert?
    var compact = false
    var needsPermission = false
    var barRect = CGRect.zero
    var overlayRect: CGRect?
    var popup: AlertOverlayHostRouter.Alert?
    var isFusedPopupActive = false
    var measuredPopupHeight: CGFloat?
    var measuredOverviewHeight: CGFloat?
    var overviewContentExceedsRoom = false
    var liveResizeHeight: CGFloat?
    var isResizingDrawerHeight = false
    @ObservationIgnored var base: ComposerStatusBarLayout?
    @ObservationIgnored var isFusedStageMounted = false
    @ObservationIgnored var lastReservedEnvelopeWasPopup = false
    @ObservationIgnored var missing: Task<Void, Never>?
    @ObservationIgnored var trailingStart: CGFloat?
    @ObservationIgnored var dragStart: CGPoint?
    @ObservationIgnored var anchor: DockAnchorPosition?
    @ObservationIgnored let store: DockAnchorStore

    init(model: OverlayViewModel? = nil, host: ComposerHostProfile = .antigravity, id: Int = 0) {
        self.model = model
        self.host = host
        self.id = id
        enabled = model?.isUnified == true
        store = DockAnchorStore(storageKey: "com.agypulse.capsule.\(host)")
    }

    var dark: Bool {
        host == .codex ? CodexCompanionCoordinator.shared.resolvedDarkBackdrop : model?.resolvedDarkBackdrop == true
    }

    var cardHeight: CGFloat {
        if expanded {
            if let liveResizeHeight { return liveResizeHeight }
            let preferred = CGFloat(model?.unifiedDrawerHeight ?? DropletDisplayPreferences.defaultUnifiedDrawerHeight)
            if detail != nil { return measuredOverviewHeight ?? max(480, preferred) }
            switch tab {
            case .overview: return measuredOverviewHeight ?? 378
            case .steps: return preferred
            }
        }
        if let popup {
            if let measured = measuredPopupHeight, measured > 0 {
                return min(max(measured, 48), 180)
            }
            return popup == .recap ? 104 : 76
        }
        return needsPermission ? 62 : 0
    }

    func updateMeasuredPopupHeight(_ height: CGFloat) {
        guard !expanded, popup != nil, height.isFinite, height > 0 else { return }
        let clamped = min(max(ceil(height), 48), 180)
        let currentEffective = measuredPopupHeight ?? cardHeight
        measuredPopupHeight = clamped
        guard abs(currentEffective - clamped) > 1.0 else { return }
        controller?.updateUnifiedSurface()
    }

    func updateMeasuredOverviewHeight(_ totalHeight: CGFloat) {
        guard expanded, tab == .overview, !isResizingDrawerHeight,
              totalHeight.isFinite, totalHeight > 0 else { return }
        let maxRoom = maxAvailableDrawerHeight()
        let exceeds = ceil(totalHeight) > maxRoom + 0.5
        if overviewContentExceedsRoom != exceeds { overviewContentExceedsRoom = exceeds }
        let clamped = min(max(ceil(totalHeight), 220), maxRoom)
        guard abs((measuredOverviewHeight ?? 0) - clamped) > 1.0 else { return }
        measuredOverviewHeight = clamped
        controller?.updateUnifiedSurface()
    }

    var currentDisplayedDrawerHeight: Double {
        if let height = overlayRect?.height, height > 0 { return Double(height) }
        return Double(cardHeight)
    }

    func maxAvailableDrawerHeight() -> CGFloat {
        guard let controller, let base else { return UnifiedBarGeometry.maxDrawerHeight }
        let host = controller.stableHostFrameCocoa ?? controller.lastTrackedState.hostFrameCocoa ?? base.panelEnvelopeFrame
        let safe = host.intersection(controller.screenContaining(hostFrame: host)?.visibleFrame ?? host)
        let effectiveSafe = safe.isEmpty ? host : safe
        let room = effectiveSafe.maxY - base.barFrameCocoa.maxY - 16
        return min(UnifiedBarGeometry.maxDrawerHeight, max(CGFloat(DropletDisplayPreferences.minUnifiedDrawerHeight), room))
    }

    func beginDrawerHeightResize() {
        isResizingDrawerHeight = true
        liveResizeHeight = CGFloat(currentDisplayedDrawerHeight)
    }

    func updateDrawerHeightResize(startHeight: Double, deltaY: CGFloat) {
        let minH = CGFloat(DropletDisplayPreferences.minUnifiedDrawerHeight)
        let maxH = maxAvailableDrawerHeight()
        let clamped = min(max(CGFloat(startHeight) + deltaY, minH), maxH)
        guard abs((liveResizeHeight ?? 0) - clamped) > 0.5 else { return }
        liveResizeHeight = clamped
        controller?.updateUnifiedSurface()
    }

    func endDrawerHeightResize() {
        let finalHeight = Double(liveResizeHeight ?? CGFloat(currentDisplayedDrawerHeight))
        isResizingDrawerHeight = false
        liveResizeHeight = nil
        if tab == .steps || detail != nil {
            model?.setUnifiedDrawerHeight(finalHeight, persist: true)
        }
        controller?.updateUnifiedSurface()
    }

    func resetDrawerHeight() {
        clearDrawerResizeState()
        model?.resetUnifiedDrawerHeight()
    }

    func clearDrawerResizeState() {
        isResizingDrawerHeight = false
        liveResizeHeight = nil
    }

    func resetFusedPopupState() {
        isFusedPopupActive = false
        isFusedStageMounted = false
    }

    func tapThroughReceiver(at point: CGPoint) {
        guard let controller else { return }
        guard enabled else { controller.onToggleDrawer?(); return }
        let x = point.x - (controller.currentLayout?.barFrameCocoa.minX ?? 0)
        let tab = CompanionModePolicy.zone(x: x, trailingStart: trailingStart ?? barRect.width - 93, host: host)
        model?.tapUnifiedZone(self, tab: tab)
    }

    func dismissRecapOnInput() {
        if popup == .recap { model?.dismissUnifiedRecap() }
    }

    func cancelFallback() {
        missing?.cancel()
        missing = nil
        dragStart = nil
    }

    func drag(ended: Bool) {
        guard let controller, compact, let hostFrame = controller.lastTrackedState.hostFrameCocoa,
              let bar = base?.barFrameCocoa else { return }
        let mouse = NSEvent.mouseLocation
        let offset = dragStart ?? CGPoint(x: mouse.x - bar.minX, y: mouse.y - bar.minY)
        dragStart = ended ? nil : offset
        anchor = DockAnchorCalculator.anchorPositionAfterDrag(
            draggedOrigin: CGPoint(x: mouse.x - offset.x, y: mouse.y - offset.y), anchorSize: bar.size, hostFrame: hostFrame
        )
        if ended, let anchor { store.save(anchor) }
        controller.showCapsule(in: hostFrame)
    }
}

extension ComposerStatusBarController {
    func handleMissingComposer() -> Bool {
        guard surface.enabled, let mode = surface.model?.modePolicy,
              let host = stableHostFrameCocoa ?? lastTrackedState.hostFrameCocoa else { return false }
        let trusted = lastTrackedState.isAccessibilityTrusted
        let result = mode.placement(trusted: trusted, found: false, missingFor: surface.compact ? 0.5 : 0)
        if result == .capsule {
            showCapsule(in: host)
        } else if surface.missing == nil {
            surface.missing = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, let self else { return }
                surface.missing = nil
                guard isEnabled, !isManuallyHidden, !isHostWindowTransitioning,
                      lastTrackedState.shouldShowOverlay, stableHostFrameCocoa == host else { return }
                showCapsule(in: host)
            }
        }
        return true
    }

    func showCapsule(in host: CGRect) {
        guard let id = lastTrackedState.hostWindowID else { return }
        if surface.anchor == nil { surface.anchor = surface.store.load() }
        let size = CGSize(width: 166, height: 30)
        let frame = DockAnchorCalculator.solvePanelAndAnchorLayout(
            hostFrame: host, anchorSize: size, panelSize: size, anchor: surface.anchor ?? .defaultPosition
        ).anchorFrame
        let bleed = ComposerStatusBarLayoutCalculator.panelShadowBleed
        let base = ComposerStatusBarLayout(
            barFrameCocoa: frame, panelEnvelopeFrame: frame.insetBy(dx: -bleed, dy: -bleed),
            barRectInPanel: CGRect(origin: CGPoint(x: bleed, y: bleed), size: size), availableWidth: size.width
        )
        if lastTrackedState.isOccludedByFrontWindow && isLayoutOccludedByExternalWindow(base) {
            hideForExternalWindowOcclusion()
            return
        }
        if !surface.compact {
            cancelRelocationTransition()
            resetPathDropState()
            reportComposerFrameIfChanged(nil)
            lastComposerFrameCocoa = nil
            surface.compact = true
            surface.resetFusedPopupState()
        }
        if surface.needsPermission == lastTrackedState.isAccessibilityTrusted {
            surface.needsPermission = !lastTrackedState.isAccessibilityTrusted
        }
        isHiddenByPopup = false
        syncPanelPresentationMode(hostWindowID: id, elevationMode: lastTrackedState.companionElevationMode)
        applyImmediatePlacement(to: unifiedLayout(base))
    }

    func handleUntrustedHost() -> Bool {
        guard surface.enabled, !lastTrackedState.isAccessibilityTrusted, isEnabled, !isManuallyHidden,
              lastTrackedState.shouldShowOverlay, let host = lastTrackedState.hostFrameCocoa,
              let id = lastTrackedState.hostWindowID else { return false }
        if !surface.needsPermission {
            tearDownActiveTrackingAndHide()
            installMonitorsIfNeeded()
        }
        trackedHostWindowID = id
        stableHostFrameCocoa = host
        showCapsule(in: host)
        return true
    }

    func unifiedLayout(_ base: ComposerStatusBarLayout) -> ComposerStatusBarLayout {
        guard surface.enabled else { return base }
        surface.base = base
        let host = stableHostFrameCocoa ?? lastTrackedState.hostFrameCocoa ?? base.panelEnvelopeFrame
        let safe = host.intersection(screenContaining(hostFrame: host)?.visibleFrame ?? host)
        let activePopupMode = !surface.expanded && !drawerState.isExpanded
            && (surface.popup != nil || surface.isFusedPopupActive)
        let reserve = drawerState.isExpanded || drawerCollapse.pending
            || surface.isFusedPopupActive || surface.cardHeight > 0
        if surface.expanded || drawerState.isExpanded {
            surface.lastReservedEnvelopeWasPopup = false
        } else if activePopupMode {
            surface.lastReservedEnvelopeWasPopup = true
        } else if !reserve {
            surface.lastReservedEnvelopeWasPopup = false
        }
        let usePopupEnvelope = activePopupMode
            || (!surface.expanded && !drawerState.isExpanded && drawerCollapse.pending && surface.lastReservedEnvelopeWasPopup)
        let fusedWithBar = activePopupMode && !surface.compact
        let maxReservedHeight: CGFloat? = usePopupEnvelope ? UnifiedBarGeometry.maxPopupEnvelopeHeight : nil
        let result = UnifiedBarGeometry.layout(
            base: base,
            safe: safe.isEmpty ? host : safe,
            compact: surface.compact,
            height: surface.cardHeight,
            reserve: reserve,
            fusedWithBar: fusedWithBar,
            maxReservedHeight: maxReservedHeight
        )
        if surface.barRect != result.layout.barRectInPanel { surface.barRect = result.layout.barRectInPanel }
        if surface.overlayRect != result.card { surface.overlayRect = result.card }
        return result.layout
    }

    func updateUnifiedSurface() {
        guard surface.enabled, let base = surface.base, currentLayout != nil,
              panel.isVisible, !isHostWindowTransitioning, !isHiddenByPopup, !isFadingOutForTransition else { return }
        let layout = unifiedLayout(base)
        syncLayoutHitSurface(layout)
        if revealTargetFrame != nil { revealTargetFrame = layout.panelEnvelopeFrame }
        if panel.frame != layout.panelEnvelopeFrame { panel.applyManagedFrame(layout.panelEnvelopeFrame) }
        syncMousePassthrough(at: NSEvent.mouseLocation)
    }

    func setUnifiedPopup(_ popup: AlertOverlayHostRouter.Alert?) {
        guard surface.enabled, surface.popup != popup else { return }
        surface.popup = popup
        surface.measuredPopupHeight = nil
        if popup != nil {
            dismissDrawerIfExpanded(reason: .outsideMouseDown)
            drawerCollapse.cancel()
            if !surface.compact {
                surface.isFusedPopupActive = true
            }
        } else if !drawerState.isExpanded {
            if surface.isFusedPopupActive && surface.isFusedStageMounted && panel.isVisible {
                // 等待单壳融化归零后再复位 isFusedPopupActive 并由 finishFusedPopupCollapse 收紧包络
            } else {
                surface.resetFusedPopupState()
                scheduleDrawerContraction()
            }
        }
        updateUnifiedSurface()
    }

    /// 单壳融化归零并交还状态条背板后触发包络收紧（留 40ms 提交余量，避免截断背板交接帧）
    func finishFusedPopupCollapse() {
        guard surface.enabled, !drawerState.isExpanded, surface.popup == nil else { return }
        surface.resetFusedPopupState()
        scheduleDrawerContraction(after: 0.04)
    }
}
