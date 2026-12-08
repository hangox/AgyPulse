import AgyPulseCore
import AppKit

/// OverlayViewModel 水滴头顶浮层卡片窄屏稳态几何缓存与 120ms 防抖调度
extension OverlayViewModel {
    /// 按宿主窗口 ID 同步实时输入框矩形，并仅为主追踪窗口更新任务卡片避让计算
    func handleComposerFrameChanged(_ nextFrame: CGRect?, forHostWindowID hostWindowID: Int) {
        if let nextFrame {
            let changed = composerFramesByHost[hostWindowID].map { prev in
                abs(prev.minX - nextFrame.minX) > 1.0
                    || abs(prev.maxX - nextFrame.maxX) > 1.0
                    || abs(prev.minY - nextFrame.minY) > 1.0
                    || abs(prev.maxY - nextFrame.maxY) > 1.0
            } ?? true
            if changed {
                composerFramesByHost[hostWindowID] = nextFrame
            }
        } else {
            composerFramesByHost.removeValue(forKey: hostWindowID)
        }
        if hostWindowID == trackedWindow.hostWindowID {
            handleComposerFrameChanged(nextFrame)
        }
    }

    func handleComposerFrameChanged(_ nextFrame: CGRect?) {
        let currentWindowID = trackedWindow.hostWindowID
        if let nextFrame {
            let changed = composerFrameCocoa.map { prev in
                abs(prev.minX - nextFrame.minX) > 1.0
                    || abs(prev.maxX - nextFrame.maxX) > 1.0
                    || abs(prev.width - nextFrame.width) > 1.0
            } ?? true
            composerFrameCocoa = nextFrame
            composerFrameWindowID = currentWindowID
            if changed {
                scheduleTaskHintLayoutRefresh(immediate: false)
            }
            return
        }

        // 同窗口下状态条短暂隐藏/遮挡时保留上一次有效输入框边界，避免卡片无故弹回 360pt
        if composerFrameWindowID != currentWindowID {
            composerFrameCocoa = nil
            composerFrameWindowID = nil
            scheduleTaskHintLayoutRefresh(immediate: true)
        }
    }

    func handleHostWindowGeometryChangeForTaskHint(prevWindowID: Int?, prevHostFrame: CGRect?) {
        let nextWindowID = trackedWindow.hostWindowID
        if nextWindowID != prevWindowID {
            composerFrameCocoa = nil
            composerFrameWindowID = nil
            scheduleTaskHintLayoutRefresh(immediate: true)
            return
        }

        let nextHostFrame = trackedWindow.hostFrameCocoa
        let hostChanged: Bool
        switch (prevHostFrame, nextHostFrame) {
        case (nil, nil):
            hostChanged = false
        case let (prev?, next?):
            hostChanged = abs(prev.minX - next.minX) > 2.0
                || abs(prev.maxX - next.maxX) > 2.0
                || abs(prev.width - next.width) > 2.0
        default:
            hostChanged = true
        }
        if hostChanged {
            scheduleTaskHintLayoutRefresh(immediate: false)
        }
    }

    func scheduleTaskHintLayoutRefresh(immediate: Bool) {
        let candidate = computeLiveTaskHintLayoutSpec()
        if immediate || (settledTaskHintLayoutSpec == .defaultFull && candidate != .defaultFull) {
            taskHintLayoutDebounceTask?.cancel()
            taskHintLayoutDebounceTask = nil
            if settledTaskHintLayoutSpec != candidate {
                settledTaskHintLayoutSpec = candidate
                logTaskHintLayoutChanged(candidate)
            }
            return
        }

        taskHintLayoutDebounceTask?.cancel()
        taskHintLayoutDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled, let self else { return }
            let settled = self.computeLiveTaskHintLayoutSpec()
            if self.settledTaskHintLayoutSpec != settled {
                self.settledTaskHintLayoutSpec = settled
                self.logTaskHintLayoutChanged(settled)
            }
        }
    }

    private func logTaskHintLayoutChanged(_ spec: DropletTaskHintLayoutSpec) {
        let gutter = spec.availableGutterWidth.map { "\(Int($0.rounded()))" } ?? "nil"
        let hasComposer = composerFrameCocoa != nil
        let host = AgyPulseLog.rectSummary(trackedWindow.hostFrameCocoa)
        let msg = "width=\(Int(spec.cardWidth)) gutter=\(gutter) hasComposer=\(hasComposer) host=\(host)"
        AgyPulseLog.layout.notice("卡片布局切换 \(msg, privacy: .public)")
    }

    private func computeLiveTaskHintLayoutSpec() -> DropletTaskHintLayoutSpec {
        let hostFrame = trackedWindow.hostFrameCocoa
        let envelopeSize = DockAnchorCalculator.panelEnvelopeSize(
            forHudScale: dropletPreferences.hudScale,
            hudHeight: dropletPreferences.hudHeight
        )
        let anchorFrame: CGRect? = hostFrame.map { frame in
            DockAnchorCalculator.solvePanelAndAnchorLayout(
                hostFrame: frame,
                anchorSize: DockAnchorCalculator.miniDotSize,
                panelSize: envelopeSize,
                anchor: anchorPosition
            ).anchorFrame
        } ?? panelController?.currentLayout?.anchorFrame

        return DropletTaskHintLayoutPlanner.plan(
            hostFrame: hostFrame,
            composerFrame: composerFrameCocoa,
            anchorFrame: anchorFrame,
            expandDirection: expandDirection,
            envelopeWidth: envelopeSize.width
        )
    }
}
