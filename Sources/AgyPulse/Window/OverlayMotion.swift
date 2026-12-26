import AppKit
import SwiftUI

/// 锁屏、会话切换和显示器休眠可以重叠，任一原因尚未解除时不能恢复动画。
@MainActor
final class OverlayMotion: NSObject {
    static let shared = OverlayMotion()
    static let suspensionChanged = Notification.Name("OverlayMotionSuspensionChanged")
    enum Blocker { case screen, session, lock, hidden }
    private var blockers = Set<Blocker>()
    var suspended: Bool { !blockers.isEmpty }
    private let views = NSHashTable<OverlayMotionView>.weakObjects()
    private var deadline: Task<Void, Never>?

    private override init() {
        super.init()
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.addObserver(self, selector: #selector(receive), name: name, object: nil)
        }
        let distributed = DistributedNotificationCenter.default()
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            distributed.addObserver(self, selector: #selector(receive), name: Notification.Name(name), object: nil,
                                    suspensionBehavior: .deliverImmediately)
        }
        for name in [NSApplication.didHideNotification, NSApplication.didUnhideNotification,
                     NSWindow.didChangeOcclusionStateNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(receive), name: name, object: nil)
        }
    }

    @objc private func receive(_ note: Notification) {
        if let window = note.object as? NSWindow {
            refresh(window)
            for view in OverlayPerformance.shared.corners.allObjects where view.window === window {
                view.syncDisplayLinkState()
            }
            return
        }
        handleSessionChange(note.name)
    }

    private func handleSessionChange(_ name: Notification.Name) {
        switch name {
        case NSWorkspace.screensDidSleepNotification: set(.screen, true)
        case NSWorkspace.screensDidWakeNotification: set(.screen, false)
        case NSWorkspace.sessionDidResignActiveNotification: set(.session, true)
        case NSWorkspace.sessionDidBecomeActiveNotification: set(.session, false)
        case NSApplication.didHideNotification: set(.hidden, true)
        case NSApplication.didUnhideNotification: set(.hidden, false)
        case Notification.Name("com.apple.screenIsLocked"): set(.lock, true)
        case Notification.Name("com.apple.screenIsUnlocked"): set(.lock, false)
        default: break
        }
    }

    func set(_ cause: Blocker, _ active: Bool) {
        let previous = suspended
        if active { blockers.insert(cause) } else { blockers.remove(cause) }
        guard suspended != previous else { return }
        if suspended { OverlayRestPolicy.stopWatching() }
        let registry = OverlayPerformance.shared
        for roof in registry.roofs.allObjects { roof.updateTimerAndRenderIfNeeded() }
        for stage in registry.corners.allObjects { stage.syncDisplayLinkState() }
        refresh()
        NotificationCenter.default.post(name: Self.suspensionChanged, object: self)
    }

    func attach(_ view: OverlayMotionView) {
        if view.window == nil { views.remove(view) } else { views.add(view) }
        view.syncMotion()
        scheduleIfNeeded()
    }

    func refresh(_ window: NSWindow? = nil) {
        for view in views.allObjects where window == nil || view.window === window { view.syncMotion() }
        scheduleIfNeeded()
    }

    /// 只有实际播放的光效才需要静置截止时间。到期按最后一次输入补足剩余时间。
    func scheduleIfNeeded() {
        guard !suspended, views.allObjects.contains(where: \.motionEnabled) else {
            deadline?.cancel()
            deadline = nil
            return
        }
        guard deadline == nil else { return }
        let delay = max(0.5, 8.1 - OverlayRestPolicy.secondsWithoutInput)
        deadline = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            deadline = nil
            refresh()
        }
    }
}

@MainActor
class OverlayMotionView: NSView {
    private(set) var motionEnabled = false
    var requestsMotion = false {
        didSet {
            guard requestsMotion != oldValue else { return }
            syncMotion()
            OverlayMotion.shared.scheduleIfNeeded()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        OverlayMotion.shared.attach(self)
    }

    override func viewDidHide() {
        super.viewDidHide()
        OverlayMotion.shared.attach(self)
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        OverlayMotion.shared.attach(self)
    }

    func syncMotion() {
        let visible = requestsMotion && !isHiddenOrHasHiddenAncestor && !OverlayMotion.shared.suspended
            && window?.isVisible == true && window?.occlusionState.contains(.visible) == true
            && (window as? FloatingCompanionPanel)?.isPassiveComposer != true
        let enabled = visible && !OverlayRestPolicy.isQuiet
        if visible && !enabled { OverlayRestPolicy.watchForInput() }
        guard motionEnabled != enabled else { return }
        motionEnabled = enabled
        motionChanged()
    }

    func motionChanged() {}
}

/// 仅把实际承载该视图的窗口状态传回 SwiftUI。停表时不保留活动时间线。
struct OverlayMotionReader: NSViewRepresentable {
    @Binding var enabled: Bool
    var requested: Bool

    final class Reader: OverlayMotionView {
        var report: ((Bool) -> Void)?
        override func motionChanged() {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                report?(motionEnabled)
            }
        }
    }

    func makeNSView(context: Context) -> Reader { Reader() }

    func updateNSView(_ view: Reader, context: Context) {
        view.report = { enabled = $0 }
        view.requestsMotion = requested
    }
}
