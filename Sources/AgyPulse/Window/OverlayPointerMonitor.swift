import AppKit

/// 多窗口共享按需全局事件分发器：每种系统事件全进程最多注册 1 个 monitor，无订阅者时自动释放。
@MainActor
final class OverlayPointerMonitor {
    static let shared = OverlayPointerMonitor()

    static func isLeftPressed() -> Bool { (NSEvent.pressedMouseButtons & 1) != 0 }
    private var monitor: Any?
    private var listeners: [UUID: (CGPoint, Bool) -> Void] = [:]
    private var leftDragListeners: [UUID: () -> Void] = [:]
    private var mouseDownMonitor: Any?
    private var mouseDownListeners: [UUID: (NSEvent.EventType) -> Void] = [:]
    private var leftMouseUpMonitor: Any?
    private var leftMouseUpListeners: [UUID: () -> Void] = [:]
    private var keyDownMonitor: Any?
    private var keyDownListeners: [UUID: (UInt16, NSEvent.ModifierFlags) -> Void] = [:]
    private var scrollWheelMonitor: Any?
    private var scrollWheelListeners: [UUID: () -> Void] = [:]

    /// 当前实际持有的底层全局 NSEvent monitor 数量（供单测与诊断校验）
    var activeGlobalMonitorCount: Int {
        [monitor, mouseDownMonitor, leftMouseUpMonitor, keyDownMonitor, scrollWheelMonitor]
            .compactMap { $0 }.count
    }

    func observe(includingDrags: Bool, _ action: @escaping (CGPoint) -> Void) -> UUID {
        let token = UUID()
        listeners[token] = { point, dragging in
            if includingDrags || !dragging { action(point) }
        }
        ensurePointerMonitor()
        return token
    }

    func observeLeftMouseDragged(_ action: @escaping () -> Void) -> UUID {
        let token = UUID()
        leftDragListeners[token] = action
        ensurePointerMonitor()
        return token
    }

    func observeMouseDown(_ action: @escaping (NSEvent.EventType) -> Void) -> UUID {
        let token = UUID()
        mouseDownListeners[token] = action
        if mouseDownMonitor == nil {
            mouseDownMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown]
            ) { [weak self] event in
                let eventType = event.type
                MainActor.assumeIsolated { self?.dispatchMouseDown(type: eventType) }
            }
        }
        return token
    }

    func observeLeftMouseUp(_ action: @escaping () -> Void) -> UUID {
        let token = UUID()
        leftMouseUpListeners[token] = action
        if leftMouseUpMonitor == nil {
            leftMouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] _ in
                MainActor.assumeIsolated { self?.dispatchLeftMouseUp() }
            }
        }
        return token
    }

    func observeKeyDown(_ action: @escaping (UInt16, NSEvent.ModifierFlags) -> Void) -> UUID {
        let token = UUID()
        keyDownListeners[token] = action
        if keyDownMonitor == nil {
            keyDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
                let keyCode = event.keyCode
                let modifierFlags = event.modifierFlags
                MainActor.assumeIsolated { self?.dispatchKeyDown(keyCode: keyCode, modifierFlags: modifierFlags) }
            }
        }
        return token
    }

    func observeScrollWheel(_ action: @escaping () -> Void) -> UUID {
        let token = UUID()
        scrollWheelListeners[token] = action
        if scrollWheelMonitor == nil {
            scrollWheelMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.scrollWheel]) { [weak self] _ in
                MainActor.assumeIsolated { self?.dispatchScrollWheel() }
            }
        }
        return token
    }

    func dispatch(_ point: CGPoint, dragging: Bool) {
        OverlayRestPolicy.resume()
        for listener in listeners.values { listener(point, dragging) }
    }

    func dispatchLeftMouseDragged() {
        for listener in leftDragListeners.values { listener() }
    }

    func dispatchMouseDown(type: NSEvent.EventType) {
        for listener in mouseDownListeners.values { listener(type) }
    }

    func dispatchLeftMouseUp() {
        for listener in leftMouseUpListeners.values { listener() }
    }

    func dispatchKeyDown(keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags = []) {
        for listener in keyDownListeners.values { listener(keyCode, modifierFlags) }
    }

    func dispatchScrollWheel() {
        for listener in scrollWheelListeners.values { listener() }
    }

    func remove(_ token: Any?) {
        guard let token = token as? UUID else { return }
        listeners[token] = nil
        leftDragListeners[token] = nil
        if listeners.isEmpty, leftDragListeners.isEmpty, let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        mouseDownListeners[token] = nil
        if mouseDownListeners.isEmpty, let mouseDownMonitor {
            NSEvent.removeMonitor(mouseDownMonitor)
            self.mouseDownMonitor = nil
        }
        leftMouseUpListeners[token] = nil
        if leftMouseUpListeners.isEmpty, let leftMouseUpMonitor {
            NSEvent.removeMonitor(leftMouseUpMonitor)
            self.leftMouseUpMonitor = nil
        }
        keyDownListeners[token] = nil
        if keyDownListeners.isEmpty, let keyDownMonitor {
            NSEvent.removeMonitor(keyDownMonitor)
            self.keyDownMonitor = nil
        }
        scrollWheelListeners[token] = nil
        if scrollWheelListeners.isEmpty, let scrollWheelMonitor {
            NSEvent.removeMonitor(scrollWheelMonitor)
            self.scrollWheelMonitor = nil
        }
    }

    private func ensurePointerMonitor() {
        guard monitor == nil else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        monitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            let eventType = event.type
            MainActor.assumeIsolated {
                guard let self else { return }
                self.dispatch(NSEvent.mouseLocation, dragging: eventType != .mouseMoved)
                if eventType == .leftMouseDragged {
                    self.dispatchLeftMouseDragged()
                }
            }
        }
    }
}
