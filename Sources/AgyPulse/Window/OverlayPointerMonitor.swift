import AppKit

/// 多窗口共享按需全局事件分发器：每种系统事件全进程最多注册 1 个 monitor，无订阅者时自动释放。
@MainActor
final class OverlayPointerMonitor {
    static let shared = OverlayPointerMonitor()

    static func isLeftPressed() -> Bool { (NSEvent.pressedMouseButtons & 1) != 0 }
    private var monitor: Any?
    private var movePort: CFMachPort?
    private var motionTimer: Timer?
    private var sampledPoint: CGPoint?
    private var lastChange: TimeInterval = 0
    private var lastMove: CGPoint?
    private var nextMoveTime: TimeInterval = 0
    private var trailingMove: Task<Void, Never>?
    private let readPointer: () -> CGPoint
    private let observeSystemMotion: Bool

    init(observeSystemMotion: Bool = true, readPointer: @escaping () -> CGPoint = { NSEvent.mouseLocation }) {
        self.observeSystemMotion = observeSystemMotion
        self.readPointer = readPointer
    }
    private var listeners: [UUID: (CGPoint, Bool) -> Void] = [:]
    private var leftDragListeners: [UUID: () -> Void] = [:]
    private var mouseDownMonitor: Any?
    private var mouseDownListeners: [UUID: (NSEvent.EventType) -> Void] = [:]
    private var leftMouseUpMonitor: Any?
    private var leftMouseUpListeners: [UUID: () -> Void] = [:]
    private var keyDownMonitor: Any?
    private var keyDownListeners: [UUID: (UInt16, NSEvent.ModifierFlags) -> Void] = [:]
    private var wheelPort: CFMachPort?
    private var wheelTimer: Timer?
    private var wheelCount: UInt32 = 0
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
        if self === Self.shared, wheelPort == nil, scrollWheelMonitor == nil {
            installPassiveScroll()
        }
        if observeSystemMotion, wheelPort == nil, scrollWheelMonitor == nil {
            scrollWheelMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.scrollWheel]) { [weak self] _ in
                MainActor.assumeIsolated { self?.dispatchScrollWheel() }
            }
        }
        return token
    }

    /// 仅合并高回报率鼠标的移动。首个事件立即分发，尾次在最迟一个 120Hz 帧间隔后读取真实落点。
    func handlePointerEvent(_ type: NSEvent.EventType, point: CGPoint? = nil, now: TimeInterval = CACurrentMediaTime()) {
        if type != .mouseMoved {
            let location = point ?? readPointer()
            interruptMove(at: location)
            dispatch(location, dragging: true)
            if type == .leftMouseDragged { dispatchLeftMouseDragged() }
            return
        }
        guard !listeners.isEmpty else { return }
        lastMove = point
        if now >= nextMoveTime {
            trailingMove?.cancel()
            trailingMove = nil
            deliverMove(at: now)
        } else if trailingMove == nil {
            let delay = nextMoveTime - now
            trailingMove = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self else { return }
                self.trailingMove = nil
                self.deliverMove(at: CACurrentMediaTime())
            }
        }
    }

    private func deliverMove(at now: TimeInterval) {
        nextMoveTime = now + 1.0 / 120.0
        let point = lastMove ?? readPointer()
        lastMove = nil
        dispatch(point, dragging: false)
    }

}

extension OverlayPointerMonitor {
    /// 首点同步送达。连续移动保持 120Hz，短暂停顿降到 60Hz，静止后完全停表。
    func beginMotion(at point: CGPoint, now: TimeInterval = CACurrentMediaTime()) {
        guard !listeners.isEmpty, motionTimer == nil else { return }
        sampledPoint = point
        lastChange = now
        setSamplingInterval(Self.activeInterval)
        if let movePort { CGEvent.tapEnable(tap: movePort, enable: false) }
        dispatch(point, dragging: false)
    }

    private static let activeInterval = 1.0 / 120.0
    private static let coastInterval = 1.0 / 60.0
    private static let idleHold = 0.25
    var samplingInterval: TimeInterval? { motionTimer?.timeInterval }

    private func setSamplingInterval(_ interval: TimeInterval) {
        guard samplingInterval != interval else { return }
        motionTimer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            MainActor.assumeIsolated {
                self.sampleMotion(now: CACurrentMediaTime(), pressed: NSEvent.pressedMouseButtons != 0)
            }
        }
        motionTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func sampleMotion(now: TimeInterval, pressed: Bool) {
        guard motionTimer != nil else { return }
        guard !listeners.isEmpty else { cancelPendingMove(); return }
        // 先读尾点，跨过停表期限的真实移动也沿用本轮，不先开再关。
        let point = readPointer()
        if !pressed, point != sampledPoint {
            sampledPoint = point
            lastChange = now
            setSamplingInterval(Self.activeInterval)
            dispatch(point, dragging: false)
            return
        }
        if pressed { sampledPoint = point }
        let still = now - lastChange
        if still >= Self.idleHold {
            cancelPendingMove()
            // 恢复监听所需的同步调用期间鼠标可能已经移走，只补发尾点，不再暂停端口。
            guard !pressed, movePort != nil, !listeners.isEmpty else { return }
            let tail = readPointer()
            if tail != point, NSEvent.pressedMouseButtons == 0 { dispatch(tail, dragging: false) }
        } else if pressed || still >= 0.024 {
            setSamplingInterval(Self.coastInterval)
        }
    }

    /// 按键和拖拽走独立监听，废弃待发移动，但不反复翻转系统端口。
    private func interruptMove(at point: CGPoint? = nil, released: Bool = false) {
        clearTrailingMove()
        guard motionTimer != nil else { return }
        sampledPoint = point ?? readPointer()
        if released { lastChange = CACurrentMediaTime() }
        setSamplingInterval(released ? Self.activeInterval : Self.coastInterval)
    }

    private func cancelPendingMove() {
        if let motionTimer {
            motionTimer.invalidate()
            self.motionTimer = nil
            sampledPoint = nil
            if let movePort { CGEvent.tapEnable(tap: movePort, enable: true) }
        }
        clearTrailingMove()
    }

    private func clearTrailingMove() {
        trailingMove?.cancel()
        trailingMove = nil
        nextMoveTime = 0
        lastMove = nil
    }

    func dispatch(_ point: CGPoint, dragging: Bool) {
        OverlayRestPolicy.resume()
        for listener in listeners.values { listener(point, dragging) }
    }

    func dispatchLeftMouseDragged() {
        for listener in leftDragListeners.values { listener() }
    }

    func dispatchMouseDown(type: NSEvent.EventType) {
        interruptMove()
        for listener in mouseDownListeners.values { listener(type) }
    }

    func dispatchLeftMouseUp() {
        interruptMove(released: true)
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
        if listeners.isEmpty { cancelPendingMove() }
        if listeners.isEmpty, leftDragListeners.isEmpty {
            if let movePort {
                CFMachPortInvalidate(movePort)
                self.movePort = nil
            }
        }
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
        removeScrollListener(token)
    }

    private func removeScrollListener(_ token: UUID) {
        scrollWheelListeners[token] = nil
        if scrollWheelListeners.isEmpty {
            wheelTimer?.invalidate()
            wheelTimer = nil
            if let wheelPort { CFMachPortInvalidate(wheelPort) }
            wheelPort = nil
        }
        if scrollWheelListeners.isEmpty, let scrollWheelMonitor {
            NSEvent.removeMonitor(scrollWheelMonitor)
            self.scrollWheelMonitor = nil
        }
    }

    /// 移动和滚轮各自按需旁听，独立停启。仅使用辅助功能授权，未授权或创建失败时回退至 AppKit。
    private func passivePort(for type: CGEventType, callback: CGEventTapCallBack) -> CFMachPort? {
        guard AXIsProcessTrusted() else { return nil }
        let mask = CGEventMask(1) << type.rawValue
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: mask,
            callback: callback, userInfo: nil
        ) else { return nil }
        guard let source = CFMachPortCreateRunLoopSource(nil, port, 0) else {
            CFMachPortInvalidate(port)
            return nil
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        return port
    }

    private func installPassiveMoves() {
        movePort = passivePort(for: .mouseMoved) { _, type, event, _ in
            MainActor.assumeIsolated {
                let hub = OverlayPointerMonitor.shared
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if hub.motionTimer == nil, let port = hub.movePort { CGEvent.tapEnable(tap: port, enable: true) }
                } else if type == .mouseMoved {
                    if event.getIntegerValueField(.eventTargetUnixProcessID) == Int64(getpid()) {
                        hub.cancelPendingMove()
                    } else {
                        hub.beginMotion(at: event.unflippedLocation)
                    }
                }
            }
            return Unmanaged.passUnretained(event)
        }
    }

    private func ensurePointerMonitor() {
        guard observeSystemMotion else { return }
        if self === Self.shared, !listeners.isEmpty, movePort == nil, monitor == nil {
            installPassiveMoves()
        }
        guard monitor == nil else { return }
        var mask: NSEvent.EventTypeMask = [.leftMouseDragged, .rightMouseDragged]
        if movePort == nil { mask.insert(.mouseMoved) }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            let eventType = event.type
            MainActor.assumeIsolated {
                self?.handlePointerEvent(eventType, point: event.cgEvent?.unflippedLocation)
            }
        }
    }
}

extension OverlayPointerMonitor {
    private static var scrollCount: UInt32 {
        CGEventSource.counterForEventType(.combinedSessionState, eventType: .scrollWheel)
    }

    private func installPassiveScroll() {
        wheelPort = passivePort(for: .scrollWheel) { _, type, event, _ in
            MainActor.assumeIsolated {
                let hub = OverlayPointerMonitor.shared
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if hub.wheelTimer == nil, let port = hub.wheelPort { CGEvent.tapEnable(tap: port, enable: true) }
                } else if type == .scrollWheel, event.getIntegerValueField(.eventTargetUnixProcessID) != Int64(getpid()) {
                    hub.beginScroll(count: OverlayPointerMonitor.scrollCount)
                }
            }
            return Unmanaged.passUnretained(event)
        }
    }

    /// 订阅者只需要知道滚动发生，无需每个触控板增量。首事件同步通知，惯性阶段只读事件计数。
    func beginScroll(count: UInt32) {
        guard !scrollWheelListeners.isEmpty, wheelTimer == nil else { return }
        wheelCount = count
        if let wheelPort { CGEvent.tapEnable(tap: wheelPort, enable: false) }
        let timer = Timer(timeInterval: 0.04, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            MainActor.assumeIsolated { self.sampleScroll { Self.scrollCount } }
        }
        wheelTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        dispatchScrollWheel()
    }

    func sampleScroll(_ readCount: () -> UInt32) {
        guard let wheelTimer else { return }
        let latest = readCount()
        if latest != wheelCount {
            wheelCount = latest
            dispatchScrollWheel()
            return
        }
        wheelTimer.invalidate()
        self.wheelTimer = nil
        if let wheelPort { CGEvent.tapEnable(tap: wheelPort, enable: true) }
        let tail = readCount()
        if tail != latest { beginScroll(count: tail) }
    }
}
