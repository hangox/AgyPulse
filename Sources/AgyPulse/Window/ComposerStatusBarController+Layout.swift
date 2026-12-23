import AgyPulseCore
import AppKit
import Foundation

/// ComposerStatusBarController 布局解析与运动门禁判定扩展
extension ComposerStatusBarController {
    func applyResolvedComposerLayout(
        _ outcome: ResolvedComposerOutcome,
        hostWindowID: Int,
        forceFadeReveal: Bool
    ) {
        switch outcome {
        case let .resolved(layout, composerFrame):
            applyResolvedComposerPlacement(
                layout: layout,
                composerFrame: composerFrame,
                hostWindowID: hostWindowID,
                forceFadeReveal: forceFadeReveal
            )
        case .obscuredByPopup:
            cancelRelocationTransition()
            pendingRevealWithFade = false
            fadeOutForPopupAvoidance()
        case .occludedByExternalWindow:
            cancelRelocationTransition()
            hideForExternalWindowOcclusion()
        case .unavailable:
            cancelRelocationTransition()
            isHiddenByPopup = false
            pendingRevealWithFade = false
            currentLayout = nil
            reportComposerFrameIfChanged(nil)
            hidePanelKeepingState()
        }
    }

    private func applyResolvedComposerPlacement(
        layout: ComposerStatusBarLayout,
        composerFrame: CGRect,
        hostWindowID: Int,
        forceFadeReveal: Bool
    ) {
        unavailableRecoveryUntilUptime = 0
        if let prev = lastComposerFrameCocoa, hasSignificantChange(prev, composerFrame) {
            boostHotTracking(duration: Self.composerChangeBoostSec)
        }
        if isRelocatingForComposerJump {
            updatePendingRelocationLayout(layout, composerFrame: composerFrame)
            return
        }
        let previousComposerFrame = lastComposerFrameCocoa
        let previousLayout = currentLayout
        if !isHiddenByPopup, !forceFadeReveal, !pendingRevealWithFade,
           shouldRelocateComposerJump(
               fromComposer: previousComposerFrame,
               toComposer: composerFrame,
               fromLayout: previousLayout,
               toLayout: layout
           ) {
            beginRelocationTransition(to: layout, composerFrame: composerFrame)
            return
        }
        lastComposerFrameCocoa = composerFrame
        reportComposerFrameIfChanged(composerFrame)
        let wasPopupHidden = isHiddenByPopup
        isHiddenByPopup = false
        syncPanelPresentationMode(
            hostWindowID: hostWindowID,
            elevationMode: lastTrackedState.companionElevationMode(isTargetOccluded: false)
        )
        let isPopupRestore = wasPopupHidden && !forceFadeReveal && !pendingRevealWithFade
        pendingRevealWithFade = false
        applyImmediatePlacement(to: layout, isPopupRestore: isPopupRestore)
    }

    func requestComposerLayout(hostWindowID: Int, liveHostFrame: CGRect, forceRebind: Bool, reveal: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        if let occludedLayout, !lastTrackedState.isAntigravityActive,
           !forceRebind, !pendingForceRebind, !reveal, !panel.isVisible,
           now - lastLayoutRequestUptime < 5, isLayoutOccludedByExternalWindow(occludedLayout) { return }
        lastLayoutRequestUptime = now
        let pointer = currentPointerProbeContext()
        let request = ComposerProbeRequest(
            pid: trackedHostPID, windowID: hostWindowID, frame: liveHostFrame,
            active: lastTrackedState.isAntigravityActive, rebind: forceRebind || pendingForceRebind,
            popup: pendingForcePopupCheck, floating: pendingForceFloatingControlCheck, reveal: reveal,
            barHeight: preferredBarHeight, pointer: pointer.pointerQuartz, onBar: pointer.isPointerOnStatusBar
        )
        pendingForceRebind = false
        pendingForcePopupCheck = false
        pendingForceFloatingControlCheck = false
        pipeline.enqueue(request) { [weak self] input, snapshot in
            guard let self, self.isEnabled, !self.isManuallyHidden, !self.isHostWindowTransitioning,
                  self.lastTrackedState.shouldShowOverlay, self.lastTrackedState.isAccessibilityTrusted,
                  self.trackedHostPID == input.pid, self.lastTrackedState.hostWindowID == input.windowID,
                  self.lastTrackedState.isAntigravityActive == input.active,
                  self.stableHostFrameCocoa == input.frame else { return }
            OverlayPerformance.shared.record(\.layouts)
            let outcome = self.resolveComposerLayout(snapshot: snapshot, liveHostFrame: input.frame)
            self.applyResolvedComposerLayout(outcome, hostWindowID: input.windowID, forceFadeReveal: input.reveal)
            self.ensurePollTimerRunning()
        }
    }

    private func resolveComposerLayout(snapshot: ComposerAnchorSnapshot?, liveHostFrame: CGRect) -> ResolvedComposerOutcome {
        guard let snapshot else { return .unavailable }
        if let codexHints = snapshot.codexLiveHints, codexHints != lastReportedCodexLiveHints {
            lastReportedCodexLiveHints = codexHints
            onCodexLiveHintsChanged?(codexHints)
        }
        if snapshot.isObscuredByPopup {
            floatingControlClearDebounceTask?.cancel()
            floatingControlClearDebounceTask = nil
            activeFloatingControlFrameCocoa = nil
            return .obscuredByPopup
        }

        let effectiveFloatingControl = reconcileFloatingControlFrame(snapshot.floatingCenterControlFrameCocoa)
        let visibleScreen = screenContaining(hostFrame: liveHostFrame)?.visibleFrame
        guard let layout = ComposerStatusBarLayoutCalculator.solveLayout(
            composerFrameCocoa: snapshot.composerFrameCocoa, hostFrameCocoa: liveHostFrame,
            visibleScreenFrame: visibleScreen, barHeight: preferredBarHeight, maxBarWidth: preferredMaxBarWidth,
            extraTopBleed: preferredExtraTopBleed,
            floatingControlFrameCocoa: effectiveFloatingControl,
            drawerEnvelope: ComposerStatusBarDrawerEnvelopeConfig(
                uiScale: drawerState.uiScale,
                petRoofHeight: drawerState.petRoofHeight
            ),
            splitWingWidthsProvider: splitWingWidthsProvider
        ) else { return .unavailable }
        if isLayoutOccludedByExternalWindow(layout) {
            occludedLayout = layout
            return .occludedByExternalWindow
        }
        occludedLayout = nil
        return .resolved(layout: layout, composerFrame: snapshot.composerFrameCocoa)
    }

    func evaluateMotionGate(
        hostWindowID: Int,
        fallbackHostFrame: CGRect,
        hostFrameOverride: CGRect?,
        forceFadeReveal: Bool
    ) -> CGRect? {
        let liveHostFrame = hostFrameOverride ?? readLiveHostFrameCocoa(windowID: hostWindowID) ?? fallbackHostFrame
        let hostFrameChanged: Bool
        if let stable = stableHostFrameCocoa {
            hostFrameChanged = hasSignificantChange(stable, liveHostFrame)
        } else {
            stableHostFrameCocoa = liveHostFrame
            hostFrameChanged = false
        }

        let action = ComposerStatusBarMotionPolicy.decide(
            isHostFrameChanged: hostFrameChanged, isInHostTransition: isHostWindowTransitioning, isHostSettledReveal: forceFadeReveal
        )
        switch action {
        case .hideDuringHostTransition:
            if hostFrameChanged {
                stableHostFrameCocoa = liveHostFrame
                beginHostWindowTransition(isMousePressed: Self.isLeftMouseButtonCurrentlyPressed)
                requestHostTrackerSyncAsync()
            }
            return nil
        case .revealAfterHostSettled, .trackRealtimeImmediately:
            stableHostFrameCocoa = liveHostFrame
            return liveHostFrame
        }
    }

    func reconcileFloatingControlFrame(_ detected: CGRect?) -> CGRect? {
        if let detected {
            floatingControlClearDebounceTask?.cancel()
            floatingControlClearDebounceTask = nil
            activeFloatingControlFrameCocoa = detected
            return detected
        }
        guard let existing = activeFloatingControlFrameCocoa else {
            return nil
        }
        if floatingControlClearDebounceTask == nil {
            let delayNs = Self.floatingControlClearDebounceNs
            floatingControlClearDebounceTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: delayNs)
                guard !Task.isCancelled, let self else { return }
                self.floatingControlClearDebounceTask = nil
                self.activeFloatingControlFrameCocoa = nil
                self.pendingForceFloatingControlCheck = true
                if !self.isHostWindowTransitioning {
                    self.refreshComposerPlacement(forceRebind: false)
                }
            }
        }
        return existing
    }

    func hasSignificantLayoutChange(for layout: ComposerStatusBarLayout) -> Bool {
        let referenceFrame = (revealAnimator.isAnimating ? revealTargetFrame : nil) ?? panel.frame
        return hasSignificantChange(referenceFrame, layout.panelEnvelopeFrame)
    }

    func hasSignificantChange(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        hypot(lhs.minX - rhs.minX, lhs.minY - rhs.minY) > 0.5
            || abs(lhs.width - rhs.width) > 0.5
            || abs(lhs.height - rhs.height) > 0.5
    }

    func screenContaining(hostFrame: CGRect) -> NSScreen? {
        let center = CGPoint(x: hostFrame.midX, y: hostFrame.midY)
        return NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main
    }

    func notifyBarScreenFrameChangedIfNeeded(wasVisible: Bool) {
        guard let barFrame = currentBarScreenFrameCocoa else { return }
        let movedSignificantly: Bool = if let previous = lastSampledBarScreenFrame {
            abs(previous.minX - barFrame.minX) > 24.0
                || abs(previous.minY - barFrame.minY) > 24.0
                || abs(previous.width - barFrame.width) > 24.0
                || abs(previous.height - barFrame.height) > 24.0
        } else {
            true
        }
        guard !wasVisible || movedSignificantly else { return }
        lastSampledBarScreenFrame = barFrame
        onBarScreenFrameChanged?()
    }
}
