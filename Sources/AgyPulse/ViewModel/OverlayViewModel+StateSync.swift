import AgyPulseCore
import SwiftUI

/// OverlayViewModel 状态机同步与轻量 Toast 弹窗辅助扩展
extension OverlayViewModel {
    func applyStateMutation(_ mutate: @escaping (inout OverlayStateMachine) -> Void) {
        if let panelController {
            panelController.mutateState(mutate)
        } else {
            let prevPhase = stateMachine.phase
            var copy = stateMachine
            mutate(&copy)
            let anim = OverlayAnimationPolicy.animation(from: prevPhase, to: copy.phase)
            withAnimation(anim) {
                stateMachine = copy
            }
            syncTaskHintDisplay()
        }
    }

    func syncFromPanelController(
        fromHostWindowID hostWindowID: Int,
        nextState: OverlayStateMachine,
        nextAnchor: DockAnchorPosition
    ) {
        let prevPhase = stateMachine.phase
        if isUnified && !nextState.isExpanded { closeUnifiedPanel(); return }
        if !isUnified && anchorPosition != nextAnchor {
            anchorPosition = nextAnchor
            broadcastAnchorPositionToPool(nextAnchor, excludingHostID: hostWindowID)
            scheduleTaskHintLayoutRefresh(immediate: false)
        }
        if nextState.isExpanded {
            activeInteractiveHostWindowID = hostWindowID
            collapseOtherDropletPanels(exceptHostID: hostWindowID)
        }
        guard isInteractiveHost(forHostWindowID: hostWindowID) || nextState.isExpanded else { return }
        guard stateMachine != nextState else { return }
        let expansionChanged = stateMachine.isExpanded != nextState.isExpanded
        if nextState.isDragging {
            stateMachine = nextState
        } else {
            let anim = OverlayAnimationPolicy.animation(from: prevPhase, to: nextState.phase)
            withAnimation(anim) {
                stateMachine = nextState
            }
        }
        if expansionChanged {
            syncTelemetryRunningState(forceRefreshIfStarted: nextState.isExpanded)
            notifyMenuBarIconIfNeeded()
        }
        syncTaskHintDisplay()
    }

    func presentToast(_ message: String) {
        toastDismissTask?.cancel()
        applyStateMutation { $0.showToast(message) }
        toastDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.toastDismissNs)
            guard !Task.isCancelled, let self else { return }
            self.applyStateMutation { $0.clearToast() }
        }
    }
}
