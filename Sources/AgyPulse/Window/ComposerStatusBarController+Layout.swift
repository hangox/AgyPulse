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
        if case .unavailable = outcome {
            if handleMissingComposer() { return }
        } else { surface.cancelFallback() }
        switch outcome {
        case let .resolved(layout, composerFrame):
            surface.compact = false
            surface.needsPermission = false
            applyResolvedComposerPlacement(
                layout: unifiedLayout(layout),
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
        if let previousComposerFrame, hasSignificantChange(previousComposerFrame, composerFrame) {
            boostHotTracking(duration: Self.composerChangeBoostSec)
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
            barHeight: preferredBarHeight, pointer: pointer.pointerQuartz, onBar: pointer.isPointerOnStatusBar,
            needsWindowList: isRectOccludedBeforeHostProvider != nil, popupIntent: pendingPopupIntent
        )
        pendingForceRebind = false
        pendingForcePopupCheck = false
        pendingPopupIntent = .routine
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

        if ComposerStatusBarRelocationPlanner.changedComposerColumn(lastComposerFrameCocoa, snapshot.composerFrameCocoa) {
            floatingControlClearDebounceTask?.cancel()
            floatingControlClearDebounceTask = nil
            activeFloatingControlFrameCocoa = nil
        }
        let effectiveFloatingControl = reconcileFloatingControlFrame(snapshot.floatingCenterControlFrameCocoa)
        let visibleScreen = screenContaining(hostFrame: liveHostFrame)?.visibleFrame
        guard let layout = ComposerStatusBarLayoutCalculator.solveLayout(
            composerFrameCocoa: snapshot.composerFrameCocoa, hostFrameCocoa: liveHostFrame,
            visibleScreenFrame: visibleScreen, barHeight: preferredBarHeight, maxBarWidth: preferredMaxBarWidth,
            extraTopBleed: preferredExtraTopBleed,
            floatingControlFrameCocoa: effectiveFloatingControl,
            drawerEnvelope: surface.enabled ? nil : drawerEnvelopeConfig,
            splitWingWidthsProvider: splitWingWidthsProvider
        ) else { return .unavailable }
        if isLayoutOccludedByExternalWindow(layout) {
            occludedLayout = layout
            return .occludedByExternalWindow
        }
        occludedLayout = nil
        return .resolved(layout: layout, composerFrame: snapshot.composerFrameCocoa)
    }

    /// 当前宿主与最近实测几何一致时，键鼠与 AX 布局回调共享一次窗口栈轮询周期内的外框。
    /// 拖动、转场、切窗与实际位移通知仍走实时读取。输入框位置由独立 AX 探针核实。
    func reusableHostFrame(for windowID: Int, tracked: CGRect, reveal: Bool, now: TimeInterval) -> CGRect? {
        guard trackedHostWindowID == windowID, stableHostFrameCocoa == tracked,
              !reveal, !isHostWindowTransitioning, !hostPressStarted, !pendingRevealWithFade,
              lastGeometryReadUptime > 0, now >= lastGeometryReadUptime,
              now - lastGeometryReadUptime < AntigravityWindowTracker.occlusionPollInterval else { return nil }
        return tracked
    }

    func evaluateMotionGate(
        hostWindowID: Int,
        fallbackHostFrame: CGRect,
        hostFrameOverride: CGRect?,
        forceFadeReveal: Bool
    ) -> CGRect? {
        // 连续的按键、布局与滚轮补查共享已有宿主几何。移动通知、拖动和松手确认仍直接取实时窗口。
        let now = ProcessInfo.processInfo.systemUptime
        let stable = reusableHostFrame(for: hostWindowID, tracked: fallbackHostFrame, reveal: forceFadeReveal, now: now)
        if hostFrameOverride != nil || stable == nil { lastGeometryReadUptime = now }
        let liveHostFrame = hostFrameOverride ?? stable ?? readLiveHostFrameCocoa(windowID: hostWindowID) ?? fallbackHostFrame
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
}
