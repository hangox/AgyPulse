import AgyPulseCore
import AppKit

/// 退场时暂留完整画布。每次重开、隐藏或换宿主都作废旧回调，不在动画帧内改尺寸。
@MainActor
final class EnvelopeCollapse {
    private var generation: UInt64 = 0
    private var task: Task<Void, Never>?
    var pending: Bool { task != nil }

    func cancel() {
        generation &+= 1
        task?.cancel()
        task = nil
    }

    func schedule(after delay: Double, action: @escaping @MainActor () -> Void) {
        cancel()
        let token = generation
        task = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, self.generation == token else { return }
            self.task = nil
            action()
        }
    }
}

extension ComposerStatusBarController {
    var drawerEnvelopeConfig: ComposerStatusBarDrawerEnvelopeConfig? {
        guard drawerState.isExpanded || drawerCollapse.pending else { return nil }
        return .init(uiScale: drawerState.uiScale, petRoofHeight: drawerState.petRoofHeight)
    }

    func scheduleDrawerContraction(after delay: Double = AgyMotion.statusBarDrawerCollapseDuration + 0.10) {
        // 壳层在 0.21s 动画后还保留 0.03s，另留主循环提交余量。
        drawerCollapse.schedule(after: delay) { [weak self] in
            guard let self, !drawerState.isExpanded, !isHostWindowTransitioning,
                  !isFadingOutForTransition, !isHiddenByPopup, !isRelocatingForComposerJump else { return }
            if revealAnimator.isAnimating || isAnimatingRevealFadeIn {
                scheduleDrawerContraction(after: delay)
                return
            }
            resizeDrawerEnvelope()
            syncMousePassthrough(at: NSEvent.mouseLocation)
        }
    }

    func resizeDrawerEnvelope() {
        if surface.enabled { updateUnifiedSurface(); return }
        guard let layout = currentLayout else { return }
        let host = stableHostFrameCocoa ?? lastTrackedState.hostFrameCocoa ?? layout.barFrameCocoa
        let reserve = drawerEnvelopeConfig.map {
            ComposerStatusBarDrawerLayoutPlanner.stableDrawerTopReserve(
                barMinY: layout.barFrameCocoa.minY, barHeight: layout.barFrameCocoa.height,
                hostFrameCocoa: host, visibleScreenFrame: screenContaining(hostFrame: host)?.visibleFrame,
                uiScale: $0.uiScale, petRoofHeight: $0.petRoofHeight
            )
        } ?? 0
        let next = layout.replacingDrawerReserve(reserve)
        syncLayoutHitSurface(next)
        if revealTargetFrame != nil { revealTargetFrame = next.panelEnvelopeFrame }
        // 入场弹簧中的实际原点可能尚未抵达目标。只扩展上边，不抢走平移。
        if panel.frame.size != next.panelEnvelopeFrame.size {
            panel.applyManagedFrame(CGRect(origin: panel.frame.origin, size: next.panelEnvelopeFrame.size))
        }
    }
}

extension OverlayStateMachine {
    var needsFullEnvelope: Bool { isExpanded || toastMessage != nil }
}

enum FloatingCardKind {
    case none
    case timeline
    case detail

    var requiredSize: CGSize {
        self == .timeline ? DockAnchorCalculator.timelinePanelEnvelopeSize : DockAnchorCalculator.compactPanelEnvelopeSize
    }
}

extension FloatingPanelController {
    private func targetSize(for state: OverlayStateMachine) -> CGSize {
        state.needsFullEnvelope || floatingCard == .detail ? currentEnvelopeSize : floatingCard.requiredSize
    }

    var activeEnvelopeSize: CGSize {
        if envelopeCollapse.pending, let currentLayout { return currentLayout.panelEnvelopeFrame.size }
        return targetSize(for: stateMachine)
    }

    func setFloatingCard(_ kind: FloatingCardKind) {
        guard kind != floatingCard else { return }
        floatingCard = kind
        prepareEnvelope(for: stateMachine)
    }

    func prepareEnvelope(for state: OverlayStateMachine) {
        envelopeCollapse.cancel()
        let size = targetSize(for: state)
        guard let old = currentLayout?.panelEnvelopeFrame.size, size != old else { return }
        if size.height >= old.height {
            resizeAroundAnchor(to: size)
        } else {
            // 旧画布留到退场完成，再按最新状态收紧。重开、隐藏与迁移会取消回调。
            envelopeCollapse.schedule(after: max(AgyMotion.collapseHudDuration, 0.36) + 0.16) { [weak self] in
                guard let self, !isHostWindowTransitioning, !isFadingOutForCollapsedDroplet else { return }
                resizeAroundAnchor(to: targetSize(for: stateMachine))
            }
        }
    }

    private func resizeAroundAnchor(to size: CGSize) {
        guard let old = currentLayout, old.panelEnvelopeFrame.size != size, !isHostWindowTransitioning else { return }
        let next = DockAnchorCalculator.envelope(around: old.anchorFrame, direction: old.expandDirection, size: size)
        let deltaX = old.anchorFrameInPanel.minX - next.anchorFrameInPanel.minX
        let deltaY = old.anchorFrameInPanel.minY - next.anchorFrameInPanel.minY
        let origin = CGPoint(x: panel.frame.minX + deltaX, y: panel.frame.minY + deltaY)
        followAnimator.translate(dx: deltaX, dy: deltaY)
        customInteractiveRects = nil
        // 上边缘停靠时 SwiftUI 的局部矩形可能不变，不会再上报，需同步平移原命中框。
        taskHintProximity.frameInPanel = taskHintProximity.frameInPanel?.offsetBy(dx: -deltaX, dy: -deltaY)
        applySolvedDockLayout(next)
        panel.applyManagedFrame(CGRect(origin: origin, size: size))
        syncMousePassthrough(at: NSEvent.mouseLocation)
    }
}
