import AgyPulseCore
import AppKit
import SwiftUI

/// 无焦点透明伴随 NSPanel：默认内核级穿透空白区域，并屏蔽 Magnet/系统边缘分屏等外部窗口管理器的误触拖拽改位与缩放
public final class FloatingCompanionPanel: NSPanel {
    var isPassiveComposer = false {
        didSet {
            guard oldValue != isPassiveComposer else { return }
            OverlayMotion.shared.refresh(self)
            for view in OverlayPerformance.shared.roofs.allObjects where view.window === self {
                view.updateTimerAndRenderIfNeeded()
            }
        }
    }
    /// 外部几何强拉纠偏前的前置守卫（返回 false 表示当前正处于系统调度/显示桌面接管态，禁止逆向拉扯）
    public var onBeforeExternalGeometryCorrection: (() -> Bool)?

    private var managedEnvelopeFrame: CGRect
    private var hasFinishedInit = false
    private var isApplyingManagedGeometry = false

    public init(contentRect: CGRect) {
        self.managedEnvelopeFrame = contentRect
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        level = .normal
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        // 伴随浮窗的显隐过渡全部由 AgyPulse 自控，禁用系统默认 orderOut 模糊淡出动画
        animationBehavior = .none
        isMovable = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        minSize = contentRect.size
        maxSize = contentRect.size
        // 启动与悬停外一律默认穿透给底层应用，由 PointerTracking 单一真相源实时按需打开接收
        ignoresMouseEvents = true
        // 声明瞬态辅助浮窗，防止 Mission Control 与系统 Window Tiling / 第三方分屏吸附接管
        collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .ignoresCycle,
            .transient,
            .fullScreenDisallowsTiling,
        ]
        setAccessibilityElement(false)
        hasFinishedInit = true
        installExternalGeometryGuards()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override public var canBecomeKey: Bool { false }
    override public var canBecomeMain: Bool { false }

    /// 唯一受控的面板矩形更新入口（同步放开并重锁 min/maxSize，支持大面板缩放同时阻断外部修改）
    public func applyManagedFrame(_ frame: CGRect, display: Bool = true) {
        isApplyingManagedGeometry = true
        defer { isApplyingManagedGeometry = false }
        managedEnvelopeFrame = frame
        // 只放开发生变化的轴，避免同尺寸位移反复解除约束并重新测量 SwiftUI。
        let target = frame.size
        let lower = CGSize(width: min(minSize.width, target.width), height: min(minSize.height, target.height))
        let upper = CGSize(width: max(maxSize.width, target.width), height: max(maxSize.height, target.height))
        if minSize != lower { minSize = lower }
        if maxSize != upper { maxSize = upper }
        if self.frame != frame {
            if self.frame.size == target {
                super.setFrameOrigin(frame.origin)
            } else {
                super.setFrame(frame, display: display, animate: false)
            }
        }
        if minSize != target { minSize = target }
        if maxSize != target { maxSize = target }
    }

    /// 唯一受控的面板原点平移入口（供 120Hz CADisplayLink 弹簧动画使用）
    public func applyManagedOrigin(_ origin: CGPoint) {
        isApplyingManagedGeometry = true
        defer { isApplyingManagedGeometry = false }
        managedEnvelopeFrame.origin = origin
        super.setFrameOrigin(origin)
    }

    /// 允许固定透明阴影出血区自然跨越菜单栏或屏幕边缘，防止 AppKit 自动推挤导致锚点偏移
    override public func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    // MARK: - 拦截非受控外部几何修改（防止 WindowServer / 窗口管理器直接推挤或缩放）

    override public func setFrame(_ frameRect: NSRect, display flag: Bool) {
        guard !hasFinishedInit || isApplyingManagedGeometry else { return }
        super.setFrame(frameRect, display: flag)
    }

    override public func setFrame(_ frameRect: NSRect, display flag: Bool, animate animateFlag: Bool) {
        guard !hasFinishedInit || isApplyingManagedGeometry else { return }
        super.setFrame(frameRect, display: flag, animate: animateFlag)
    }

    override public func setFrameOrigin(_ point: NSPoint) {
        guard !hasFinishedInit || isApplyingManagedGeometry else { return }
        super.setFrameOrigin(point)
    }

    override public func setContentSize(_ size: NSSize) {
        guard !hasFinishedInit || isApplyingManagedGeometry else { return }
        super.setContentSize(size)
    }

    // MARK: - Accessibility 免疫层（令 Magnet / Rectangle 等外部窗口吸附工具忽略此伴随浮窗）

    override public func isAccessibilityElement() -> Bool {
        false
    }

    override public func accessibilitySubrole() -> NSAccessibility.Subrole? {
        .floatingWindow
    }

    override public func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        let blockedSelectors: Set<Selector> = [
            #selector(NSWindow.setAccessibilityFrame(_:)),
            #selector(NSWindow.setAccessibilityMinimized(_:)),
            #selector(NSWindow.setAccessibilityMain(_:)),
            #selector(NSWindow.setAccessibilityFocused(_:)),
        ]
        if blockedSelectors.contains(selector) {
            return false
        }
        return super.isAccessibilitySelectorAllowed(selector)
    }

    override public func setAccessibilityFrame(_ frame: NSRect) {
        // 拒绝 Accessibility API 外部改写浮窗位置与尺寸
    }

    @available(macOS, deprecated: 10.10, message: "仅用于兼容旧版辅助功能接口")
    override public func accessibilityIsAttributeSettable(_ attribute: NSAccessibility.Attribute) -> Bool {
        if Self.isBlockedAXAttribute(attribute) {
            return false
        }
        return super.accessibilityIsAttributeSettable(attribute)
    }

    @available(macOS, deprecated: 10.10, message: "仅用于兼容旧版辅助功能接口")
    override public func accessibilitySetValue(_ value: Any?, forAttribute attribute: NSAccessibility.Attribute) {
        if Self.isBlockedAXAttribute(attribute) {
            return
        }
        super.accessibilitySetValue(value, forAttribute: attribute)
    }

    private nonisolated static func isBlockedAXAttribute(_ attribute: NSAccessibility.Attribute) -> Bool {
        switch attribute.rawValue {
        case NSAccessibility.Attribute.position.rawValue,
             NSAccessibility.Attribute.size.rawValue,
             NSAccessibility.Attribute.minimized.rawValue,
             NSAccessibility.Attribute.main.rawValue,
             NSAccessibility.Attribute.focused.rawValue,
             "AXFullScreen":
            return true
        default:
            return false
        }
    }

    private func installExternalGeometryGuards() {
        let center = NotificationCenter.default
        center.addObserver(
            self,
            selector: #selector(handleExternalGeometryChange(_:)),
            name: NSWindow.didMoveNotification,
            object: self
        )
        center.addObserver(
            self,
            selector: #selector(handleExternalGeometryChange(_:)),
            name: NSWindow.didResizeNotification,
            object: self
        )
    }

    @objc private func handleExternalGeometryChange(_ notification: Notification) {
        _ = notification
        guard hasFinishedInit, !isApplyingManagedGeometry, isVisible else { return }
        // AppKit 也会延迟送达自身移动、缩放通知。先排除已处于目标包络的回声，再读窗口栈。
        if abs(frame.minX - managedEnvelopeFrame.minX) > 0.5
            || abs(frame.minY - managedEnvelopeFrame.minY) > 0.5
            || abs(frame.width - managedEnvelopeFrame.width) > 0.5
            || abs(frame.height - managedEnvelopeFrame.height) > 0.5 {
            guard onBeforeExternalGeometryCorrection?() != false else { return }
            applyManagedFrame(managedEnvelopeFrame, display: true)
        }
    }
}

/// 支持动态命中矩形与进程内二次鼠标穿透防护的 SwiftUI 承载容器视图
public final class PassthroughHostingContainerView: NSView {
    /// 当前允许拦截鼠标点击/滚轮的可见交互区矩形列表（采用左下角原点视图坐标）
    public var interactiveRects: [CGRect] = []
    /// 停靠浮标（胶囊或极简圆点）的局部矩形，用于精准触发右键菜单
    public var anchorHitRect: CGRect = .zero
    /// 当前鼠标悬停或正在拖拽的大面板尺寸调整热区（驱动后台无焦点面板实时更新系统缩放光标）
    public var activeResizeCursorZone: HudResizeZone? {
        didSet {
            guard activeResizeCursorZone != oldValue else { return }
            syncResizeTracking()
            applyCurrentResizeCursorIfNeeded(forceResetToArrow: true)
            window?.invalidateCursorRects(for: self)
        }
    }

    public var onContextMenuRequested: (() -> NSMenu)?
    public var onContextMenuAtPointRequested: ((CGPoint) -> NSMenu)?

    /// 当前承载的根视图是否为占位 EmptyView（用于诊断与单元测试防隐身守卫）
    public private(set) var isPlaceholderEmptyView: Bool

    private var hostingView: NSHostingView<AnyView>?
    private var hoverCursorTrackingArea: NSTrackingArea?

    public init<Content: View>(frameRect: CGRect, rootView: Content) {
        self.isPlaceholderEmptyView = (Content.self == EmptyView.self)
        let host = NSHostingView(rootView: AnyView(rootView))
        self.hostingView = host
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        host.frame = bounds
        host.autoresizingMask = [.width, .height]
        addSubview(host)
    }

    /// 状态条外框由宿主输入框求解，内部内容只跟随外框，不向窗口反向请求尺寸。
    func useManagedSizing() {
        hostingView?.sizingOptions = []
    }

    /// 释放内部 SwiftUI 视图树强引用及回调闭包，彻底打断控制器与 NSPanel 之间的循环引用
    public func tearDown() {
        activeResizeCursorZone = nil
        interactiveRects = []
        anchorHitRect = .zero
        onContextMenuRequested = nil
        onContextMenuAtPointRequested = nil
        isPlaceholderEmptyView = true
        hostingView?.rootView = AnyView(EmptyView())
        hostingView?.removeFromSuperview()
        hostingView = nil
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("不支持从 Interface Builder 初始化")
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        syncResizeTracking()
    }

    // 缩放热区由面板的全局命中测试计算。仅命中时才订阅本地光标更新，避免整个透明包络接收移动事件。
    private func syncResizeTracking() {
        guard activeResizeCursorZone != nil else {
            if let area = hoverCursorTrackingArea { removeTrackingArea(area) }
            hoverCursorTrackingArea = nil
            return
        }
        guard hoverCursorTrackingArea == nil else { return }
        let options: NSTrackingArea.Options = [
            .mouseEnteredAndExited,
            .mouseMoved,
            .cursorUpdate,
            .activeAlways,
            .inVisibleRect,
        ]
        let area = NSTrackingArea(rect: .zero, options: options, owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverCursorTrackingArea = area
    }

    override public func cursorUpdate(with event: NSEvent) {
        if applyCurrentResizeCursorIfNeeded(forceResetToArrow: false) {
            return
        }
        super.cursorUpdate(with: event)
    }

    override public func mouseMoved(with event: NSEvent) {
        _ = applyCurrentResizeCursorIfNeeded(forceResetToArrow: false)
        super.mouseMoved(with: event)
    }

    override public func mouseExited(with event: NSEvent) {
        if activeResizeCursorZone != nil {
            NSCursor.arrow.set()
        }
        super.mouseExited(with: event)
    }

    /// 按命中或拖拽热区解析原生系统缩放光标（macOS 15+ 启用 frameResize 对角/边缘光标）
    static func cursor(for zone: HudResizeZone) -> NSCursor {
        if #available(macOS 15.0, *) {
            switch zone {
            case .verticalEdge(.topLeft), .verticalEdge(.topRight):
                return NSCursor.frameResize(position: .top, directions: .all)
            case .verticalEdge(.bottomLeft), .verticalEdge(.bottomRight):
                return NSCursor.frameResize(position: .bottom, directions: .all)
            case .corner(.topLeft):
                return NSCursor.frameResize(position: .topLeft, directions: .all)
            case .corner(.topRight):
                return NSCursor.frameResize(position: .topRight, directions: .all)
            case .corner(.bottomLeft):
                return NSCursor.frameResize(position: .bottomLeft, directions: .all)
            case .corner(.bottomRight):
                return NSCursor.frameResize(position: .bottomRight, directions: .all)
            }
        }
        switch zone {
        case .verticalEdge:
            return .resizeUpDown
        case .corner:
            return .crosshair
        }
    }

    @discardableResult
    private func applyCurrentResizeCursorIfNeeded(forceResetToArrow: Bool) -> Bool {
        if let zone = activeResizeCursorZone {
            Self.cursor(for: zone).set()
            return true
        }
        if forceResetToArrow {
            NSCursor.arrow.set()
        }
        return false
    }

    /// 更新承载的根 SwiftUI 视图
    public func updateRootView<Content: View>(_ rootView: Content) {
        isPlaceholderEmptyView = (Content.self == EmptyView.self)
        hostingView?.rootView = AnyView(rootView)
    }

    /// 进程内二道防护：仅当鼠标位于可见交互卡片/胶囊/桥接条内时命中，其余空白区返回 nil
    override public func hitTest(_ point: NSPoint) -> NSView? {
        let localPoint = superview != nil ? convert(point, from: superview) : point
        guard interactiveRects.contains(where: { $0.contains(localPoint) }) else {
            return nil
        }
        return super.hitTest(point) ?? self
    }

    override public func menu(for event: NSEvent) -> NSMenu? {
        let localPoint = convert(event.locationInWindow, from: nil)
        let hitAnchorOrCard = anchorHitRect.contains(localPoint)
            || interactiveRects.contains { $0.contains(localPoint) }
        guard hitAnchorOrCard else { return nil }
        return onContextMenuAtPointRequested?(localPoint) ?? onContextMenuRequested?()
    }

    override public func rightMouseDown(with event: NSEvent) {
        let localPoint = convert(event.locationInWindow, from: nil)
        let hitAnchorOrCard = anchorHitRect.contains(localPoint)
            || interactiveRects.contains { $0.contains(localPoint) }
        if hitAnchorOrCard,
           let menu = onContextMenuAtPointRequested?(localPoint) ?? onContextMenuRequested?() {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
            return
        }
        super.rightMouseDown(with: event)
    }
}
