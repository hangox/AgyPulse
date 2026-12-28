import AgyPulseCore
import AppKit

extension FloatingPanelController {
    /// 按下胶囊或圆点准备拖拽（锁定事件捕获，确保拖动全程不断触）
    public func beginAnchorDrag() {
        hoverDelayTask?.cancel()
        hoverExitTask?.cancel()
        windowFollowDebounceTask?.cancel()
        windowFollowDebounceTask = nil
        mouseUpRecheckTask?.cancel()
        mouseUpRecheckTask = nil
        followAnimator.stop()
        clearHostTransitionState(advanceGeneration: true)
        hasDeferredHostFrame = false
        if let latestHostFrame {
            displayedHostFrame = latestHostFrame
        }
        isPointerPressedOnAnchor = true
        latestLeftMouseUpClickCount = 1
        if panel.ignoresMouseEvents {
            panel.ignoresMouseEvents = false
        }
        var next = stateMachine
        next.onPointerDown()
        commitPanelState(next)
        dragStartAnchorOrigin = currentLayout?.anchorFrame.origin
        lastDragScreenDelta = .zero
        syncPointerActiveState()
    }

    /// 拖拽移动中：超过 4pt 进入自由拖拽，按宿主窗口 8px 安全留白实时更新位置
    public func updateAnchorDrag(screenDeltaX: CGFloat, screenDeltaY: CGFloat) {
        guard let hostFrame = latestHostFrame,
              let baseOrigin = dragStartAnchorOrigin else {
            return
        }
        var next = stateMachine
        let dragging = next.onPointerDrag(
            deltaX: Double(screenDeltaX),
            deltaY: Double(screenDeltaY)
        )
        commitPanelState(next)
        guard dragging else { return }
        lastDragScreenDelta = CGPoint(x: screenDeltaX, y: screenDeltaY)

        let candidateOrigin = CGPoint(
            x: baseOrigin.x + screenDeltaX,
            y: baseOrigin.y + screenDeltaY
        )
        let currentSize = currentAnchorElementSize()
        let clampedOrigin = DockAnchorCalculator.clampOrigin(
            candidateOrigin,
            itemSize: currentSize,
            in: hostFrame
        )
        anchorPosition = DockAnchorCalculator.anchorPositionAfterDrag(
            draggedOrigin: clampedOrigin,
            anchorSize: currentSize,
            hostFrame: hostFrame
        )
        displayedHostFrame = hostFrame
        recalculateAndPositionPanel(in: hostFrame, animated: false)
        notifyStateChanged()
    }

    /// 松开鼠标结束本轮按压：若触发了拖拽则执行 ≤16px 磁吸并持久化，未拖拽时按单/双击流转状态并恢复空白区穿透
    public func endAnchorDrag(
        screenDeltaX: CGFloat? = nil,
        screenDeltaY: CGFloat? = nil,
        clickCount: Int? = nil
    ) {
        let resolvedClickCount = max(clickCount ?? latestLeftMouseUpClickCount, 1)
        latestLeftMouseUpClickCount = 1

        let resolvedDeltaX = screenDeltaX ?? lastDragScreenDelta.x
        let resolvedDeltaY = screenDeltaY ?? lastDragScreenDelta.y
        let wasDragging = stateMachine.didExceedDragThreshold
        if wasDragging,
           let hostFrame = latestHostFrame,
           let baseOrigin = dragStartAnchorOrigin {
            let rawEnd = CGPoint(x: baseOrigin.x + resolvedDeltaX, y: baseOrigin.y + resolvedDeltaY)
            let snappedAnchor = DockAnchorCalculator.anchorPositionAfterDrag(
                draggedOrigin: rawEnd,
                anchorSize: currentAnchorElementSize(),
                hostFrame: hostFrame
            )
            anchorPosition = snappedAnchor
            anchorStore.save(snappedAnchor)
        }
        dragStartAnchorOrigin = nil
        lastDragScreenDelta = .zero
        isPointerPressedOnAnchor = false
        var next = stateMachine
        next.onPointerUpOnAnchor(clickCount: resolvedClickCount)
        commitPanelState(next)
        if !shouldPresentPanelForCurrentState {
            hidePanelAfterStateCollapse()
            notifyStateChanged()
            return
        }
        if let hostFrame = latestHostFrame {
            displayedHostFrame = hostFrame
            hasDeferredHostFrame = false
            recalculateAndPositionPanel(in: hostFrame, animated: wasDragging)
        }
        syncMousePassthrough(at: NSEvent.mouseLocation)
        syncPointerActiveState()
        applyEffectivePanelOpacity(animated: true)
        notifyStateChanged()
    }
}
