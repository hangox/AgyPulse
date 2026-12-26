import AgyPulseCore
import AppKit

/// 交互区内指针微动时的遮挡判定短时缓存（非响应式，规避 120Hz WindowServer IPC）
struct PointerOcclusionCache {
    var point: CGPoint?
    var uptimeNs: UInt64 = 0
    var isCovered = false

    mutating func reset() {
        point = nil
        uptimeNs = 0
        isCovered = false
    }
}

/// FloatingPanelController 动态层级、同层 Z-Order 贴附、遮挡点数探针与点击防压底重排扩展
extension FloatingPanelController {
    /// 结合 50ms / 6pt 节流策略判定交互区内当前坐标是否被前层窗口遮挡
    func resolveCachedOcclusion(
        at screenPoint: CGPoint,
        isDraggingOrResizing: Bool,
        hitsInteractive: Bool
    ) -> Bool {
        guard !isDraggingOrResizing, hitsInteractive else {
            pointerOcclusionCache.reset()
            return false
        }
        let nowNs = DispatchTime.now().uptimeNanoseconds
        let elapsedNs = nowNs >= pointerOcclusionCache.uptimeNs
            ? (nowNs - pointerOcclusionCache.uptimeNs)
            : .max
        let canReuse = FloatingPointerPassthroughPolicy.shouldReuseCachedOcclusion(
            isActivelyCapturing: !panel.ignoresMouseEvents && isPointerInsideInteractiveZone,
            previousPoint: pointerOcclusionCache.point,
            currentPoint: screenPoint,
            elapsedNs: elapsedNs
        )
        if canReuse {
            return pointerOcclusionCache.isCovered
        }
        let covered = isCoveredByFrontWindow(screenPoint)
        pointerOcclusionCache.point = screenPoint
        pointerOcclusionCache.uptimeNs = nowNs
        pointerOcclusionCache.isCovered = covered
        return covered
    }
    /// 同步伴随面板的目标窗口层级与追踪宿主窗口 ID（前台/裸露悬停抬升 normal+1；失焦或遮挡降回 .normal）
    func syncPanelPresentationMode(hostWindowID: Int?, elevationMode nextMode: CompanionWindowElevationMode) {
        let targetLevel = FloatingCompanionPanel.windowLevel(for: nextMode)
        let modeChanged = panel.level != targetLevel || elevationMode != nextMode
        let hostChanged = trackedHostWindowID != hostWindowID

        elevationMode = nextMode
        trackedHostWindowID = hostWindowID
        if modeChanged || hostChanged {
            AgyPulseLog.logPanelElevation(
                mode: nextMode, levelRaw: targetLevel.rawValue, winID: hostWindowID,
                isVisible: panel.isVisible, isTransitioning: isHostWindowTransitioning
            )
        }
        if panel.level != targetLevel {
            panel.level = targetLevel
        }
        if panel.isVisible && !isHostWindowTransitioning && (modeChanged || (nextMode == .attachedNormal && hostChanged)) {
            orderPanelForCurrentMode()
        }
    }

    /// 激活快路径抢在跨进程 AX 遍历前同步前置提层，避免切回瞬间被宿主置顶压底
    public func applyPreemptiveElevation(hostWindowID: Int, mode: CompanionWindowElevationMode) {
        guard shouldPresentPanelForCurrentState,
              !isHostWindowTransitioning,
              panel.isVisible,
              trackedHostWindowID == hostWindowID else {
            return
        }
        syncPanelPresentationMode(hostWindowID: hostWindowID, elevationMode: mode)
    }

    /// 按当前模式将面板排序上屏（活跃/悬停防压底模式置前，同层附着模式紧贴宿主正上方）
    func orderPanelForCurrentMode() {
        panel.orderForCompanionMode(elevationMode, hostWindowID: trackedHostWindowID)
    }

    /// 当追踪器检测到宿主窗口跑到伴随面板上方（或中间夹杂其他窗口）时立即贴回宿主正上方
    public func reassertOrderAboveHost(windowID: Int) {
        guard shouldPresentPanelForCurrentState,
              !isHostWindowTransitioning,
              elevationMode == .attachedNormal,
              panel.isVisible,
              trackedHostWindowID == windowID,
              windowID > 0 else {
            return
        }
        panel.order(.above, relativeTo: windowID)
    }

    /// 判断给定屏幕坐标点是否已被本应用其他窗口或 Z-Order 中排在宿主前方的外部窗口遮挡
    func isCoveredByFrontWindow(_ screenPoint: CGPoint) -> Bool {
        if isPointInsideOtherOwnWindow(screenPoint) {
            return true
        }
        return isPointOccludedProvider?(screenPoint) ?? false
    }

    /// 全局左键按下时立刻处理悬停预抬升（点外部窗即时降级 / 点宿主维持），同层命中宿主时同步纠偏 Z-Order
    func handleGlobalMouseDownElevationAndZOrder(at screenPoint: CGPoint) {
        let isRelevantHostOrPanel = (latestHostFrame?.insetBy(dx: -8, dy: -8).contains(screenPoint) == true)
            || panel.frame.contains(screenPoint)
        if isRelevantHostOrPanel || lastTrackedState.isPointerHoveringExposedHost {
            onPointerHoverElevationCheck?(screenPoint, NSEvent.pressedMouseButtons, true)
        }
        guard panel.isVisible, isRelevantHostOrPanel else {
            return
        }
        // 屏幕坐标相交时，按实际顶层命中区分宿主与覆盖它的其他应用。
        let hitWindowID = NSWindow.windowNumber(at: screenPoint, belowWindowWithWindowNumber: 0)
        guard lastTrackedState.isAntigravityActive || hitWindowID == trackedHostWindowID
                || hitWindowID == panel.windowNumber else { return }
        onHostInteractionDetected?()
        guard elevationMode == .attachedNormal else { return }
        if let hostID = trackedHostWindowID, hostID > 0, hitWindowID == hostID {
            onHostZOrderCheckRequested?()
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel.isVisible, self.elevationMode == .attachedNormal else {
                return
            }
            self.onHostZOrderCheckRequested?()
        }
    }

    /// 隐藏或脱离宿主追踪时把层级复位回同层正常级别，防止隐藏态残留 `normal + 1`
    func resetPresentationToAttachedNormal() {
        trackedHostWindowID = nil
        elevationMode = .attachedNormal
        if panel.level != .normal {
            panel.level = .normal
        }
    }

    /// 更新水滴头顶任务提示/回顾卡在 NSPanel 局部坐标中的矩形（用于窄屏重叠风险时的鼠标靠近淡出避让）
    public func setTaskHintFrameInPanel(_ rect: CGRect?) {
        let normalized = rect.flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil }
        guard taskHintProximity.frameInPanel != normalized else { return }
        taskHintProximity.frameInPanel = normalized
        if normalized == nil {
            reportPointerNearTaskHintIfChanged(false)
        } else {
            syncMousePassthrough(at: NSEvent.mouseLocation)
        }
    }

    func reportPointerNearTaskHintIfChanged(_ isNear: Bool) {
        guard isNear != taskHintProximity.isNear else { return }
        taskHintProximity.isNear = isNear
        onPointerNearTaskHintChanged?(isNear)
    }

    func syncPointerNearTaskHint(pointInPanel: CGPoint?) {
        guard let pointInPanel,
              let rect = taskHintProximity.frameInPanel,
              panel.isVisible,
              !stateMachine.isExpanded,
              !stateMachine.isDragging else {
            reportPointerNearTaskHintIfChanged(false)
            return
        }
        let shouldGhost = FloatingPointerPassthroughPolicy.shouldGhostTaskHint(
            pointInPanel: pointInPanel,
            taskHintRect: rect,
            interactiveRects: containerView.interactiveRects,
            anchorHitRect: containerView.anchorHitRect
        )
        reportPointerNearTaskHintIfChanged(shouldGhost)
    }

    /// 按当前全局指针坐标同步大面板外角/自由边悬停热区与原生光标
    func syncHoveredResizeZone(pointInPanel: CGPoint?, shouldCapture: Bool) {
        let effectiveZone: HudResizeZone?
        if isResizingHud {
            effectiveZone = activeDragResizeZone
        } else if let pointInPanel,
                  panel.isVisible,
                  shouldCapture,
                  stateMachine.isExpanded,
                  !followAnimator.isAnimating,
                  !isMenuTrackingActive,
                  !isPointerPressedOnAnchor,
                  !stateMachine.isDragging,
                  let layout = currentLayout {
            let hudSize = DockAnchorCalculator.scaledHudSize(for: hudScale, baseHeight: hudHeight)
            let hudRect = expandedCardRectInPanel(
                cardSize: hudSize,
                anchorRect: layout.anchorFrameInPanel,
                direction: layout.expandDirection,
                gap: 8
            )
            effectiveZone = FloatingPointerPassthroughPolicy.hitTestHudResizeZone(
                pointInPanel: pointInPanel,
                hudRectInPanel: hudRect,
                direction: layout.expandDirection
            )
        } else {
            effectiveZone = nil
        }

        guard hoveredResizeZone != effectiveZone else { return }
        hoveredResizeZone = effectiveZone
        containerView.activeResizeCursorZone = effectiveZone
        onHoveredResizeZoneChanged?(effectiveZone)
    }
}
