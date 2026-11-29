import AgyPulseCore
import AppKit
import SwiftUI

/// 浮窗生命周期、固定包络定位、防误触悬停延迟与自由拖拽记忆总控制器
@MainActor
public final class FloatingPanelController: ObservableObject {
    static let escapeKeyCode: UInt16 = 53
    static let hoverBridgePaddingPt: CGFloat = 10

    @Published public private(set) var stateMachine: OverlayStateMachine
    @Published public private(set) var anchorPosition: DockAnchorPosition
    @Published public internal(set) var currentLayout: SolvedDockLayout?

    public let panel: FloatingCompanionPanel
    public let containerView: PassthroughHostingContainerView
    public let anchorStore: DockAnchorStore
    public var onStateOrAnchorChanged: ((OverlayStateMachine, DockAnchorPosition) -> Void)?
    public var onHideOverlay: (() -> Void)?
    public var currentContrastModeProvider: (() -> DropletContrastMode)?
    public var onSelectContrastMode: ((DropletContrastMode) -> Void)?
    public var onOpenSettings: (() -> Void)?
    public var onHostWindowRefreshRequested: (() -> Void)?
    public var onFollowAnimationSettled: (() -> Void)?
    public var onPointerActiveChanged: ((Bool) -> Void)?
    public var onPointerNearTaskHintChanged: ((Bool) -> Void)?
    public var onHoveredResizeZoneChanged: ((HudResizeZone?) -> Void)?
    public var isPointOccludedProvider: ((CGPoint) -> Bool)?
    public var shouldIgnoreOutsideClickAt: ((CGPoint) -> Bool)?
    public var currentShowComposerStatusBarProvider: (() -> Bool)?
    public var onToggleComposerStatusBar: (() -> Void)?
    public var onHostZOrderCheckRequested: (() -> Void)?
    public var onHostInteractionDetected: (() -> Void)?
    /// 鼠标移动或左键按下时同步触发后台宿主裸露区预抬升检测（screenPointCocoa, pressedMouseButtons, isMouseDownEvent）
    public var onPointerHoverElevationCheck: ((CGPoint, Int, Bool) -> Void)?

    public var isFollowAnimating: Bool {
        followAnimator.isAnimating || isHostWindowTransitioning
    }

    var customInteractiveRects: [CGRect]?
    var taskHintProximity: (frameInPanel: CGRect?, isNear: Bool) = (nil, false)
    var trackedHostWindowID: Int?
    var elevationMode: CompanionWindowElevationMode = .attachedNormal
    var latestHostFrame: CGRect?
    var displayedHostFrame: CGRect?
    var hasDeferredHostFrame = false
    var commitNextTrackedWindowUpdateImmediately = false
    var isHostWindowTransitioning = false
    var isFadingOutForHostTransition = false
    var hostTransitionGeneration: UInt64 = 0
    var preTransitionEnvelopeOrigin: CGPoint?
    var preTransitionAnchorCenter: CGPoint?
    var preTransitionScreenFrame: CGRect?
    var isMenuTrackingActive = false
    var isControlCenterPopoverVisible = false
    var lastControlCenterDismissNs: UInt64?
    var isManuallyHidden = false
    var dragStartAnchorOrigin: CGPoint?
    var lastDragScreenDelta: CGPoint = .zero
    var isPointerPressedOnAnchor = false
    var isPointerInsideInteractiveZone = false
    var lastReportedPointerActive = false
    var pointerOcclusionCache = PointerOcclusionCache()
    var hoveredResizeZone: HudResizeZone?
    var activeDragResizeZone: HudResizeZone?
    var inactivePanelOpacity: Double = DropletDisplayPreferences.defaultInactivePanelOpacity
    var hudScale: Double = DropletDisplayPreferences.defaultHudScale
    var hudHeight: Double = DropletDisplayPreferences.defaultHudHeight
    var isResizingHud = false
    var latestLeftMouseUpClickCount: Int = 1
    var followAnimator: PanelSpringFollowAnimator!
    var hoverDelayTask: Task<Void, Never>?
    var hoverExitTask: Task<Void, Never>?
    var windowFollowDebounceTask: Task<Void, Never>?
    var mouseUpRecheckTask: Task<Void, Never>?
    var globalMouseMoveMonitor: Any?
    var localMouseMoveMonitor: Any?
    var globalMouseMonitor: Any?
    var localMouseMonitor: Any?
    var globalMouseUpMonitor: Any?
    var localMouseUpMonitor: Any?
    var globalKeyMonitor: Any?
    var localKeyMonitor: Any?
    var menuTrackingObservers: [NSObjectProtocol] = []

    public init<Content: View>(
        anchorStore: DockAnchorStore = DockAnchorStore(),
        initialState: OverlayStateMachine = OverlayStateMachine(),
        @ViewBuilder rootContent: () -> Content
    ) {
        let savedAnchor = anchorStore.load()
        let initialEnvelope = CGRect(origin: .zero, size: DockAnchorCalculator.defaultPanelEnvelopeSize)
        let container = PassthroughHostingContainerView(frameRect: initialEnvelope, rootView: rootContent())
        let companionPanel = FloatingCompanionPanel(contentRect: initialEnvelope)
        companionPanel.contentView = container
        self.anchorStore = anchorStore
        self.anchorPosition = savedAnchor
        self.stateMachine = initialState
        self.containerView = container
        self.panel = companionPanel
        self.followAnimator = PanelSpringFollowAnimator(panel: companionPanel)
        companionPanel.onBeforeExternalGeometryCorrection = { [weak self] in
            let windows = WindowGeometryProbe.readOnScreenWindowsFrontToBack()
            if WindowGeometryProbe.isSystemDesktopOverviewActive(in: windows) {
                self?.resetTrackingStateAndHidePanel(reason: "systemOverview")
                self?.onHostZOrderCheckRequested?()
                return false
            }
            return true
        }
        bindFollowAnimator()
        bindContainerCallbacks()
        installEventMonitors()
    }

    /// 根据窗口追踪器最新状态同步显隐、层级/Z-Order 贴附、延迟跟随/物理弹簧定位及内核穿透态
    public func applyTrackedWindowState(_ tracked: TrackedWindowState) {
        latestHostFrame = tracked.hostFrameCocoa
        guard !isManuallyHidden, tracked.shouldShowOverlay, let hostFrame = tracked.hostFrameCocoa else {
            resetTrackingStateAndHidePanel(reason: AgyPulseLog.resolveHideReason(isManuallyHidden: isManuallyHidden, tracked: tracked))
            return
        }
        syncPanelPresentationMode(
            hostWindowID: tracked.hostWindowID,
            elevationMode: tracked.companionElevationMode
        )
        let forceCommit = commitNextTrackedWindowUpdateImmediately
        commitNextTrackedWindowUpdateImmediately = false
        applyWindowFollowUpdate(hostFrame: hostFrame, forceCommitDeferred: forceCommit)
    }

    /// 供菜单栏快速手动隐藏或恢复浮窗显示
    public func setManuallyHidden(_ hidden: Bool, tracked: TrackedWindowState) {
        isManuallyHidden = hidden
        applyTrackedWindowState(tracked)
    }

    /// 供 SwiftUI PreferenceKey 上报已转换为 AppKit 左下角坐标系的精确可见交互区矩形
    public func setCustomInteractiveRects(_ rects: [CGRect], anchorRect: CGRect? = nil) {
        customInteractiveRects = rects.isEmpty ? nil : rects
        if let anchorRect {
            containerView.anchorHitRect = anchorRect
        }
        containerView.interactiveRects = rects
        syncMousePassthrough(at: NSEvent.mouseLocation)
    }

    /// 统一修改 4 态交互状态机并同步刷新面板坐标、穿透状态与监听者
    public func mutateState(_ body: (inout OverlayStateMachine) -> Void) {
        let prevPhase = stateMachine.phase
        body(&stateMachine)
        if stateMachine.phase != prevPhase {
            customInteractiveRects = nil
            pointerOcclusionCache.reset()
        }
        if let layoutHost = hasDeferredHostFrame ? (displayedHostFrame ?? latestHostFrame) : latestHostFrame {
            recalculateAndPositionPanel(in: layoutHost, animated: false)
        }
        applyEffectivePanelOpacity(animated: true)
        notifyStateChanged()
    }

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
        stateMachine.onPointerDown()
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
        let dragging = stateMachine.onPointerDrag(
            deltaX: Double(screenDeltaX),
            deltaY: Double(screenDeltaY)
        )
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
        stateMachine.onPointerUpOnAnchor(clickCount: resolvedClickCount)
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

extension FloatingPanelController {
    /// 更新鼠标离开固定/展开大面板时的目标不透明度并立即生效
    public func setInactivePanelOpacity(_ opacity: Double, animated: Bool = false) {
        inactivePanelOpacity = DropletDisplayPreferences.clampInactivePanelOpacity(opacity)
        applyEffectivePanelOpacity(animated: animated)
    }

    /// 更新大浮窗整体等比缩放倍率，实时扩缩透明包络并钉死水滴锚点不漂移
    public func setHudScale(_ scale: Double) {
        let clamped = DropletDisplayPreferences.clampHudScale(scale)
        guard abs(hudScale - clamped) > 0.0005 else { return }
        hudScale = clamped
        customInteractiveRects = nil
        if let hostFrame = hasDeferredHostFrame ? (displayedHostFrame ?? latestHostFrame) : latestHostFrame {
            recalculateAndPositionPanel(in: hostFrame, animated: false)
        }
    }

    /// 更新大浮窗逻辑基准高度，实时扩缩透明包络并钉死水滴锚点不漂移
    public func setHudHeight(_ height: Double) {
        let clamped = DropletDisplayPreferences.clampHudHeight(height)
        guard abs(hudHeight - clamped) > 0.5 else { return }
        hudHeight = clamped
        customInteractiveRects = nil
        if let hostFrame = hasDeferredHostFrame ? (displayedHostFrame ?? latestHostFrame) : latestHostFrame {
            recalculateAndPositionPanel(in: hostFrame, animated: false)
        }
    }

    /// 锁定缩放或调高拖拽期间的事件捕获，暂停跟手动画，并固定对应原生系统缩放光标
    public func beginHudResize(zone: HudResizeZone? = nil) {
        hoverDelayTask?.cancel()
        hoverExitTask?.cancel()
        windowFollowDebounceTask?.cancel()
        windowFollowDebounceTask = nil
        followAnimator.stop()
        isResizingHud = true
        activeDragResizeZone = zone ?? hoveredResizeZone
        if panel.ignoresMouseEvents {
            panel.ignoresMouseEvents = false
        }
        syncHoveredResizeZone(pointInPanel: nil, shouldCapture: true)
        syncPointerActiveState()
    }

    /// 结束缩放或调高拖拽并恢复鼠标穿透、悬停高亮与活跃态评估
    public func endHudResize() {
        isResizingHud = false
        activeDragResizeZone = nil
        syncMousePassthrough(at: NSEvent.mouseLocation)
        syncPointerActiveState()
        applyEffectivePanelOpacity(animated: true)
    }

    /// 切换水滴默认停靠角落并保持标准边距（20, 20）
    public func setAnchorCorner(_ corner: AnchorCorner) {
        let nextAnchor = DockAnchorPosition(
            corner: corner,
            dx: DockAnchorPosition.defaultPosition.dx,
            dy: DockAnchorPosition.defaultPosition.dy
        )
        anchorStore.save(nextAnchor)
        applyAnchorPosition(nextAnchor)
    }

    /// 重置停靠位置回默认右下角 (20, 20)
    public func resetAnchorToDefault() {
        applyAnchorPosition(anchorStore.resetToDefault())
    }

    private func applyAnchorPosition(_ nextAnchor: DockAnchorPosition) {
        anchorPosition = nextAnchor
        if let hostFrame = latestHostFrame {
            displayedHostFrame = hostFrame
            hasDeferredHostFrame = false
            recalculateAndPositionPanel(in: hostFrame, animated: panel.isVisible)
        }
        syncMousePassthrough(at: NSEvent.mouseLocation)
        syncPointerActiveState()
        applyEffectivePanelOpacity(animated: true)
        notifyStateChanged()
    }

    /// 释放全局与本地 NSEvent 监听器并停止物理帧动画
    public func tearDownMonitors() {
        followAnimator.stop()
        hoverDelayTask?.cancel()
        hoverExitTask?.cancel()
        windowFollowDebounceTask?.cancel()
        mouseUpRecheckTask?.cancel()
        removeAllEventMonitors()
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
