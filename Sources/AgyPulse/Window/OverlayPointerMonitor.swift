import AppKit

/// 多窗口共享一次全局事件读取。拖动保持原始事件频率，不丢弃离开热区的最后一个位置。
@MainActor
final class OverlayPointerMonitor {
    static let shared = OverlayPointerMonitor()
    private var monitor: Any?
    private var listeners: [UUID: (CGPoint, Bool) -> Void] = [:]

    func observe(includingDrags: Bool, _ action: @escaping (CGPoint) -> Void) -> UUID {
        let token = UUID()
        listeners[token] = { point, dragging in
            if includingDrags || !dragging { action(point) }
        }
        if monitor == nil {
            let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
            monitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
                MainActor.assumeIsolated { self?.dispatch(NSEvent.mouseLocation, dragging: event.type != .mouseMoved) }
            }
        }
        return token
    }

    func dispatch(_ point: CGPoint, dragging: Bool) {
        OverlayRestPolicy.resume()
        for listener in listeners.values { listener(point, dragging) }
    }

    func remove(_ token: Any?) {
        guard let token = token as? UUID else { return }
        listeners[token] = nil
        if listeners.isEmpty, let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}
