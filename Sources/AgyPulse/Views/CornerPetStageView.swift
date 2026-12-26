import AgyPulseCore
import AppKit
import QuartzCore

/// 窗口右上角 2.5D 萌宠 Core Animation GPU 合成舞台视图
///
/// - 顶左上坐标系（`isFlipped = true`）与 `rig-manifest.json` 归一化坐标 100% 对齐
/// - 全程仅更新 `CALayer` GPU 属性（零 CPU 光栅化重绘）
/// - 像素级 `alpha > 0.12` 命中检测，透明区彻底穿透给底层宿主窗口
/// - 隐藏、完全遮挡或息屏时自动销毁 `CADisplayLink`，实现闲时 0 FPS
@MainActor
public final class CornerPetStageView: NSView {
    public static let alphaHitThreshold: CGFloat = 0.12

    /// 单帧驱动回调：向控制器询问当前帧物理/交互快照
    public var onStepFrame: ((TimeInterval) -> CornerPetRenderSnapshot)?
    /// 左键点击宠物实体回调
    public var onPetClicked: ((CGPoint) -> Void)?
    /// 边缘拖拽高度调节与跨边换边回调（currentScreenPoint, deltaScreenY, isFinished）
    public var onPetDragChanged: ((CGPoint, CGFloat, Bool) -> Void)?
    /// 右键弹出菜单回调
    public var onContextMenuRequested: (() -> NSMenu)?

    public private(set) var visual: CornerPetLoadedVisual
    public private(set) var lastSnapshot: CornerPetRenderSnapshot = .initial
    public private(set) var isRenderingSuspended: Bool = false
    public internal(set) var isPowerSavingPassiveMode: Bool = false
    public private(set) var resolvedDockEdge: CornerPetResolvedDockEdge = .topRight
    public private(set) var edgeTransitionRetractProgress: CGFloat = 0
    public private(set) var edgeTransitionOpacity: CGFloat = 1
    public private(set) var isEdgeTransitionActive: Bool = false

    /// 当前是否正处于侧边专属「正立歪头双斜爪扶框」探头渲染模式
    public var isUsingDedicatedSidePeek: Bool {
        resolvedDockEdge.isSideEdge
            && (visual.sidePeekBaseImage != nil || visual.sidePeekImage != nil)
            && visual.spec.sidePeek != nil
    }

    /// 未旋转舞台的逻辑尺寸（顶沿等于 bounds.size，侧边交换宽高）
    public var unrotatedStageBoundsSize: CGSize {
        unrotatedStageSize
    }

    /// 当前帧在未旋转舞台中实际绘制头部精灵的矩形（含斜放侧边平移与半头探出/缩回位移，供眼神视线追踪精准映射）
    public var currentRenderSpriteFrame: CGRect {
        let baseSize = unrotatedStageSize
        if isUsingDedicatedSidePeek {
            let slideX = dedicatedSidePeekSlideX(for: lastSnapshot, width: baseSize.width)
            return CGRect(origin: CGPoint(x: slideX, y: 0), size: baseSize)
        }
        let ref = currentSpriteFrame.width > 1 ? currentSpriteFrame : CGRect(origin: .zero, size: baseSize)
        guard visual.spec.multiState != nil else {
            let shiftY = CGFloat(lastSnapshot.peekSinkNormalizedY + lastSnapshot.bounceOffsetNormalizedY) * baseSize.height
            return ref.offsetBy(dx: 0, dy: shiftY)
        }
        let lookX = CGFloat(lastSnapshot.headLookOffsetNormalized.x) * baseSize.width
        let lookY = CGFloat(lastSnapshot.headLookOffsetNormalized.y) * baseSize.height
        let deltaY = multiStateVerticalShiftY(for: lastSnapshot, spec: visual.spec, envelopeSize: baseSize)
        return ref.offsetBy(dx: lookX, dy: lookY + deltaY)
    }

    let layerRig = CornerPetLayerRig()
    var currentDisplayedSpriteKey: CornerPetSpriteKey = .peekIdle
    var currentSpriteFrame: CGRect = .zero
    var lastLaidOutSpriteFrame: CGRect = .zero
    var lastLaidOutHalfHeadMode: Bool = false
    var lastForegroundPawDropPt: CGFloat = 0
    var currentLedgeLineY: CGFloat = 0
    var layoutLedgeLineOverrideY: CGFloat?
    var lastStageClipMaskFrame: CGRect?
    private var dragStartScreenPoint: CGPoint?
    private var dragLastScreenPoint: CGPoint?
    fileprivate var hoverTrackingArea: NSTrackingArea?
    fileprivate var activeCursorMode: PetCursorMode = .arrow
    var isSideDragging = false
    var dragLiftScale: CGFloat { isSideDragging ? 1.055 : 1.0 }
    var isDraggableDockEdge: Bool { resolvedDockEdge.isSideEdge }
    var ambientTimer: Timer?
    var displayLink: CADisplayLink?
    var displayLinkProxy: AnyObject?
    var lastFrameTimestamp: CFTimeInterval?
    var currentActiveFpsHint: Float = 60
    var holdingSleepPose = false
    var quietSince: TimeInterval?
    var quietWake: Task<Void, Never>?
    var remainingIdleTime: (() -> TimeInterval?)?
    var onQuietElapsed: ((TimeInterval) -> Void)?

    public init(frame frameRect: NSRect, visual: CornerPetLoadedVisual) {
        self.visual = visual
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
        layer?.backgroundColor = NSColor.clear.cgColor
        setupLayerHierarchy()
        applyVisualArtwork(visual)
        layoutLayerRig()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("不支持从 Interface Builder 初始化")
    }

    override public var isFlipped: Bool { true }

    override public func layout() {
        super.layout()
        updateHoverTrackingArea()
        layoutLayerRig()
        applyRenderSnapshot(lastSnapshot)
    }

    override public func viewDidHide() { super.viewDidHide(); syncDisplayLinkState() }
    override public func viewDidUnhide() { super.viewDidUnhide(); syncDisplayLinkState() }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        OverlayPerformance.shared.corners.add(self)
        updateHoverTrackingArea()
        syncDisplayLinkState()
    }

    /// 切换角色纹理与骨骼规范（立即重建图层纹理并刷新首帧布局）
    public func updateVisual(_ nextVisual: CornerPetLoadedVisual) {
        visual = nextVisual
        applyVisualArtwork(nextVisual)
        layoutLayerRig()
        applyRenderSnapshot(lastSnapshot)
    }

    /// 同步当前宿主贴边方位（顶沿 0° / 右侧 -90° / 左侧 +90°）并刷新旋转布局
    public func setResolvedDockEdge(_ edge: CornerPetResolvedDockEdge) {
        guard resolvedDockEdge != edge else { return }
        resolvedDockEdge = edge
        layoutLayerRig()
        applyRenderSnapshot(lastSnapshot)
    }

    /// 同步布局求解后的窗沿基线覆盖值（保证钳位下绝对对齐宿主顶部真实边框）
    public func setLayoutLedgeLineY(_ ledgeY: CGFloat?) {
        let changed: Bool
        switch (layoutLedgeLineOverrideY, ledgeY) {
        case (nil, nil):
            changed = false
        case let (.some(lhs), .some(rhs)):
            changed = abs(lhs - rhs) > 0.25
        default:
            changed = true
        }
        guard changed else { return }
        layoutLedgeLineOverrideY = ledgeY
        layoutLayerRig()
        applyRenderSnapshot(lastSnapshot)
    }
}

extension CornerPetStageView {
    /// 控制渲染挂起态（窗口隐藏、被完全遮挡或息屏时设为 true，立即停表并暂停视频归零功耗）
    public func setRenderingSuspended(_ suspended: Bool) {
        guard isRenderingSuspended != suspended else { return }
        isRenderingSuspended = suspended
        syncDisplayLinkState()
    }

    /// 手动刷新一次静态渲染快照（在暂停态切换皮肤/参数时同步单帧画面）
    public func applyRenderSnapshot(_ snapshot: CornerPetRenderSnapshot) {
        lastSnapshot = snapshot
        guard !OverlayPerformance.shared.cornerPaused, !OverlayMotion.shared.suspended, !isHiddenOrHasHiddenAncestor else { return }
        OverlayPerformance.shared.record(\.corner)
        updateLayerRig(with: snapshot, spec: visual.spec)
        updatePreferredFrameRateIfNeeded(for: snapshot)
    }

    /// 同步顶沿 ↔ 侧边两段式转场的窗沿缩回进度与透明度（由 CADisplayLink 驱动）
    public func applyEdgeTransitionVisualState(
        retractProgress: Double,
        opacity: Double,
        isActive: Bool
    ) {
        let clampedRetract = CGFloat(min(max(retractProgress, 0.0), 1.0))
        let clampedOpacity = CGFloat(min(max(opacity, 0.0), 1.0))
        let changed = abs(edgeTransitionRetractProgress - clampedRetract) > 0.001
            || abs(edgeTransitionOpacity - clampedOpacity) > 0.001
            || isEdgeTransitionActive != isActive
        edgeTransitionRetractProgress = clampedRetract
        edgeTransitionOpacity = clampedOpacity
        isEdgeTransitionActive = isActive
        if changed {
            if isActive { wakeFromSleepHold() }
            applyRenderSnapshot(lastSnapshot)
        }
    }

    /// 严格像素级 Alpha 命中检测：透明区返回 nil 彻底穿透给底层 Antigravity 窗口
    override public func hitTest(_ point: NSPoint) -> NSView? {
        let localPoint = superview != nil ? convert(point, from: superview) : point
        return isHitAtLocalPoint(localPoint) ? self : nil
    }

    /// 查询视图局部坐标（顶左上原点）是否落在当前精灵图 `alpha > 0.12` 的实体像素区域
    public func isHitAtLocalPoint(_ localPoint: CGPoint) -> Bool {
        guard !isEdgeTransitionActive,
              edgeTransitionOpacity > 0.15,
              bounds.contains(localPoint),
              bounds.width > 1,
              bounds.height > 1 else {
            return false
        }
        if isUsingDedicatedSidePeek {
            return isHitInDedicatedSidePeekMode(localPoint: localPoint)
        }
        if usesTopHalfHeadLayeredMode(for: lastSnapshot, spec: visual.spec) {
            return isHitInTopHalfHeadMode(localPoint: localPoint)
        }
        guard let normalized = normalizedArtworkPoint(fromLocalPoint: localPoint) else {
            return false
        }
        let mask = visual.spec.multiState != nil
            ? visual.alphaMask(for: lastSnapshot.activeSpriteKey)
            : visual.alphaMask
        guard mask.isHit(atNormalizedPoint: normalized, threshold: Self.alphaHitThreshold) else {
            return false
        }
        if lastSnapshot.behaviorState == .peeking || lastSnapshot.peekSinkNormalizedY > 0.08 {
            // 顶沿缩回态下仅允许露出窗沿上方的耳尖/头顶区命中唤醒与右键菜单，其余区域穿透
            return normalized.y <= 0.38
        }
        return true
    }

    override public func mouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        guard isHitAtLocalPoint(local) else { return }
        let screenPt = NSEvent.mouseLocation
        dragStartScreenPoint = screenPt
        dragLastScreenPoint = screenPt
        isSideDragging = false
        syncHoverCursor(isHoveringBody: !isRetractingForShyOrTransition)
    }

    override public func mouseDragged(with event: NSEvent) {
        guard isDraggableDockEdge,
              !isRetractingForShyOrTransition || isSideDragging,
              let startPt = dragStartScreenPoint,
              let lastPt = dragLastScreenPoint else {
            return
        }
        let currentPt = NSEvent.mouseLocation
        let totalDist = hypot(currentPt.x - startPt.x, currentPt.y - startPt.y)
        if !isSideDragging && totalDist >= CornerPetDragPolicy.dragActivationThresholdPt {
            isSideDragging = true
            syncHoverCursor(isHoveringBody: true)
            applyRenderSnapshot(lastSnapshot)
        }
        let deltaY = currentPt.y - lastPt.y
        dragLastScreenPoint = currentPt
        if isSideDragging {
            syncHoverCursor(isHoveringBody: true)
            onPetDragChanged?(currentPt, deltaY, false)
        }
    }

    override public func mouseUp(with event: NSEvent) {
        let wasDragging = isSideDragging
        let dropPoint = NSEvent.mouseLocation
        dragStartScreenPoint = nil
        dragLastScreenPoint = nil
        isSideDragging = false
        if wasDragging {
            onPetDragChanged?(dropPoint, 0, true)
            applyRenderSnapshot(lastSnapshot)
            syncHoverCursor(isHoveringBody: isHitAtLocalPoint(convert(event.locationInWindow, from: nil)))
            return
        }
        let local = convert(event.locationInWindow, from: nil)
        syncHoverCursor(isHoveringBody: isHitAtLocalPoint(local))
        guard isHitAtLocalPoint(local), let normalized = normalizedArtworkPoint(fromLocalPoint: local) else {
            return
        }
        onPetClicked?(normalized)
    }

    override public func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if !isSideDragging {
            syncHoverCursor(isHoveringBody: false)
        }
    }

    override public func menu(for event: NSEvent) -> NSMenu? {
        let local = convert(event.locationInWindow, from: nil)
        guard isHitAtLocalPoint(local) else { return nil }
        return onContextMenuRequested?()
    }

    override public func rightMouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        guard isHitAtLocalPoint(local), let menu = onContextMenuRequested?() else {
            return
        }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
}

public extension CornerPetStageView {
    /// 静态基准画框（剔除害羞下沉与侧缩瞬时位移，专供避让区稳定锁定防止几何反馈环震荡）
    var restingRenderSpriteFrame: CGRect {
        let baseSize = unrotatedStageSize
        if isUsingDedicatedSidePeek {
            let wallR = CGFloat(min(max(visual.spec.sidePeek?.wallAnchorNormalizedX ?? 0.9375, 0.5), 0.98))
            let baseSlideX = baseSize.width * (1.0 - wallR)
            return CGRect(origin: CGPoint(x: baseSlideX, y: 0), size: baseSize)
        }
        if visual.spec.multiState != nil {
            return currentSpriteFrame.width > 1 ? currentSpriteFrame : CGRect(origin: .zero, size: baseSize)
        }
        return CGRect(origin: .zero, size: baseSize)
    }

    var isRetractingForShyOrTransition: Bool {
        isEdgeTransitionActive
            || lastSnapshot.behaviorState == .peeking
            || lastSnapshot.peekSinkNormalizedY > 0.08
            || (resolvedDockEdge.isSideEdge && lastSnapshot.wallRetractProgress > 0.55)
    }

    /// 同步悬停/拖拽手势光标（缩回态禁抢光标，且仅状态真正切换时才更新系统光标）
    func syncHoverCursor(isHoveringBody: Bool) {
        let nextMode: PetCursorMode
        if isSideDragging && isDraggableDockEdge {
            nextMode = .closedHand
        } else if isHoveringBody && isDraggableDockEdge && !isRetractingForShyOrTransition {
            nextMode = .openHand
        } else {
            nextMode = .arrow
        }
        guard activeCursorMode != nextMode else { return }
        activeCursorMode = nextMode
        nextMode.cursor.set()
    }

    /// 释放 DisplayLink、视频播放器与动画资源
    func tearDown() {
        stopDisplayLink()
        layerRig.alphaVideoPlayer.tearDown()
    }

    fileprivate func updateHoverTrackingArea() {
        if let existing = hoverTrackingArea {
            removeTrackingArea(existing)
        }
        guard bounds.width > 1, bounds.height > 1 else {
            hoverTrackingArea = nil
            return
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }
}

private enum PetCursorMode {
    case arrow
    case openHand
    case closedHand

    var cursor: NSCursor {
        switch self {
        case .arrow:
            return .arrow
        case .openHand:
            return .openHand
        case .closedHand:
            return .closedHand
        }
    }
}
