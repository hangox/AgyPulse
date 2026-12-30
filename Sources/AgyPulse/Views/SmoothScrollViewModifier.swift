import AgyPulseCore
import AppKit
import SwiftUI

extension View {
    /// 为 ScrollView 内部内容启用离散鼠标滚轮平滑插值（必须挂在 ScrollView 内容内，100% 透传触控板精确滚动）
    func enableSmoothWheelScroll(
        onScrollingChanged: (@MainActor (Bool) -> Void)? = nil
    ) -> some View {
        self.background(SmoothScrollAnchorRepresentable(onScrollingChanged: onScrollingChanged))
    }
}

private struct SmoothScrollAnchorRepresentable: NSViewRepresentable {
    let onScrollingChanged: (@MainActor (Bool) -> Void)?

    func makeNSView(context: Context) -> SmoothScrollAnchorNSView {
        let view = SmoothScrollAnchorNSView()
        view.onScrollingChanged = onScrollingChanged
        return view
    }

    func updateNSView(_ nsView: SmoothScrollAnchorNSView, context: Context) {
        nsView.onScrollingChanged = onScrollingChanged
        nsView.attachIfPossible()
    }

    static func dismantleNSView(_ nsView: SmoothScrollAnchorNSView, coordinator: ()) {
        nsView.detach()
    }
}

/// 零尺寸、不可命中的宿主探测视图，将外层 NSScrollView 注册至全局按需平滑滚动管理器
private final class SmoothScrollAnchorNSView: NSView {
    var onScrollingChanged: (@MainActor (Bool) -> Void)?
    private weak var attachedScrollView: NSScrollView?
    private var pendingAttachScheduled = false

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        attachIfPossible()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            detach()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            attachIfPossible()
        }
    }

    func attachIfPossible() {
        guard window != nil else { return }
        if let scrollView = enclosingScrollView {
            if attachedScrollView !== scrollView {
                detach()
                attachedScrollView = scrollView
            }
            SmoothScrollRegistry.shared.register(
                scrollView: scrollView,
                owner: self,
                onScrollingChanged: onScrollingChanged
            )
            return
        }
        // SwiftUI 首帧偶发尚未挂入 NSScrollView，延后一轮主队列补绑一次
        guard !pendingAttachScheduled else { return }
        pendingAttachScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingAttachScheduled = false
            self.attachIfPossible()
        }
    }

    func detach() {
        pendingAttachScheduled = false
        guard let scrollView = attachedScrollView else { return }
        attachedScrollView = nil
        SmoothScrollRegistry.shared.unregister(scrollView: scrollView, owner: self)
    }
}

/// 全局唯一按需 scrollWheel 本地监视器与弱引用驱动注册表（空表即摘除监听）
@MainActor
private final class SmoothScrollRegistry {
    static let shared = SmoothScrollRegistry()

    private struct Entry {
        weak var owner: SmoothScrollAnchorNSView?
        let driver: SmoothScrollDriver
    }

    private var entries: [ObjectIdentifier: Entry] = [:]
    private var wheelMonitor: Any?

    func register(
        scrollView: NSScrollView,
        owner: SmoothScrollAnchorNSView,
        onScrollingChanged: (@MainActor (Bool) -> Void)?
    ) {
        let key = ObjectIdentifier(scrollView)
        if let existing = entries[key] {
            existing.driver.onScrollingChanged = onScrollingChanged
            entries[key] = Entry(owner: owner, driver: existing.driver)
        } else {
            let driver = SmoothScrollDriver(scrollView: scrollView, onScrollingChanged: onScrollingChanged)
            entries[key] = Entry(owner: owner, driver: driver)
        }
        pruneAndSyncMonitor()
    }

    func unregister(scrollView: NSScrollView, owner: SmoothScrollAnchorNSView) {
        let key = ObjectIdentifier(scrollView)
        if let entry = entries[key], entry.owner === owner || entry.owner == nil {
            entry.driver.stopAnimation()
            entries.removeValue(forKey: key)
        }
        pruneAndSyncMonitor()
    }

    private func pruneAndSyncMonitor() {
        entries = entries.filter { _, entry in
            let alive = entry.driver.scrollView != nil && entry.owner != nil
            if !alive {
                entry.driver.stopAnimation()
            }
            return alive
        }
        if entries.isEmpty {
            if let monitor = wheelMonitor {
                NSEvent.removeMonitor(monitor)
                wheelMonitor = nil
            }
            return
        }
        guard wheelMonitor == nil else { return }
        wheelMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let consumed = MainActor.assumeIsolated {
                self?.routeScrollWheel(event) ?? false
            }
            return consumed ? nil : event
        }
    }

    /// 路由滚轮事件，返回 true 表示已由平滑滚动驱动消费
    private func routeScrollWheel(_ event: NSEvent) -> Bool {
        guard let window = event.window, let contentView = window.contentView else {
            return false
        }
        guard let hitView = contentView.hitTest(event.locationInWindow) else {
            return false
        }
        var candidate: NSView? = hitView
        while let current = candidate {
            if let scrollView = current as? NSScrollView,
               let entry = entries[ObjectIdentifier(scrollView)] {
                return entry.driver.handleScrollWheel(event)
            }
            candidate = current.superview
        }
        return false
    }
}

/// 单个 NSScrollView 的按需 DisplayLink 平滑插值驱动器（静止即销毁 DisplayLink）
@MainActor
private final class SmoothScrollDriver: NSObject {
    weak var scrollView: NSScrollView?
    var onScrollingChanged: (@MainActor (Bool) -> Void)?

    private var physics = SmoothScrollPhysics()
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?
    private var lastAppliedY: CGFloat?
    private var didNotifyScrolling = false

    init(scrollView: NSScrollView, onScrollingChanged: (@MainActor (Bool) -> Void)?) {
        self.scrollView = scrollView
        self.onScrollingChanged = onScrollingChanged
    }

    /// 处理一次滚轮事件，返回 true 表示已消费并启动/延续平滑插值
    func handleScrollWheel(_ event: NSEvent) -> Bool {
        // 系统减弱动态效果、修饰键缩放、精确触控板/Magic Mouse 滚动与横向滚动 100% 透传
        let modifiers = event.modifierFlags.intersection([.command, .option, .control])
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            || !modifiers.isEmpty
            || event.hasPreciseScrollingDeltas
            || event.phase != []
            || event.momentumPhase != []
            || abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) {
            stopAnimation()
            return false
        }

        guard let scrollView, let boundsInfo = scrollableBounds(for: scrollView) else {
            stopAnimation()
            return false
        }

        let clipView = scrollView.contentView
        let currentOriginY = clipView.bounds.origin.y
        if let lastAppliedY, abs(currentOriginY - lastAppliedY) > 2.0 {
            stopAnimation()
        }

        let shouldAnimate = physics.applyWheelDelta(
            Double(event.scrollingDeltaY),
            isFlipped: boundsInfo.isFlipped,
            currentOriginY: Double(currentOriginY),
            minY: Double(boundsInfo.minY),
            maxY: Double(boundsInfo.maxY)
        )
        guard shouldAnimate else {
            stopAnimation()
            return false
        }

        ensureDisplayLink(for: scrollView)
        return true
    }

    func stopAnimation() {
        displayLink?.invalidate()
        displayLink = nil
        lastTimestamp = nil
        lastAppliedY = nil
        physics.stop()
        if didNotifyScrolling {
            didNotifyScrolling = false
            onScrollingChanged?(false)
        }
    }

    private func ensureDisplayLink(for scrollView: NSScrollView) {
        if !didNotifyScrolling {
            didNotifyScrolling = true
            onScrollingChanged?(true)
        }
        if displayLink == nil {
            if scrollView.hasVerticalScroller {
                scrollView.flashScrollers()
            }
            let link = scrollView.displayLink(target: self, selector: #selector(handleDisplayLink(_:)))
            link.add(to: .main, forMode: .common)
            displayLink = link
            lastTimestamp = nil
        }
    }

    @objc private func handleDisplayLink(_ link: CADisplayLink) {
        guard let scrollView,
              let window = scrollView.window,
              window.isVisible,
              let boundsInfo = scrollableBounds(for: scrollView) else {
            stopAnimation()
            return
        }

        let clipView = scrollView.contentView
        if let lastAppliedY, abs(clipView.bounds.origin.y - lastAppliedY) > 2.0 {
            stopAnimation()
            return
        }

        let dt: TimeInterval
        if let prev = lastTimestamp {
            dt = link.timestamp - prev
        } else {
            dt = 1.0 / 120.0
        }
        lastTimestamp = link.timestamp

        let result = physics.step(
            dt: dt,
            minY: Double(boundsInfo.minY),
            maxY: Double(boundsInfo.maxY)
        )
        let targetOrigin = NSPoint(x: clipView.bounds.origin.x, y: CGFloat(result.y))
        clipView.scroll(to: targetOrigin)
        scrollView.reflectScrolledClipView(clipView)
        lastAppliedY = targetOrigin.y

        if result.finished {
            stopAnimation()
        }
    }

    private struct ScrollableBounds {
        let minY: CGFloat
        let maxY: CGFloat
        let isFlipped: Bool
    }

    private func scrollableBounds(for scrollView: NSScrollView) -> ScrollableBounds? {
        guard let documentView = scrollView.documentView else { return nil }
        let clipHeight = scrollView.contentView.bounds.height
        let insets = scrollView.contentInsets
        let docFrame = documentView.frame
        let minY = docFrame.minY - insets.top
        let maxY = max(minY, docFrame.maxY + insets.bottom - clipHeight)
        guard maxY - minY > 0.5 else { return nil }
        return ScrollableBounds(minY: minY, maxY: maxY, isFlipped: documentView.isFlipped)
    }
}
