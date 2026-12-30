import AgyPulseCore
import AppKit
import os

private let pathDropLogger = Logger(subsystem: "com.hangox.AgyPulse", category: "pathdrop")

private final class PathDropPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// 接收窗只覆盖胶囊，所有绘制、常规交互和反馈仍由上方主窗负责。
@MainActor
final class ComposerStatusBarDropReceiverController {
    let panel: NSPanel = PathDropPanel(
        contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false
    )
    private let surface = PathDropSurface()

    init(owner: ComposerStatusBarController) {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.acceptsMouseMovedEvents = true
        panel.collectionBehavior = owner.panel.collectionBehavior
        panel.setAccessibilityElement(false)
        // macOS AppKit 透明窗口默认按像素 alpha 自动穿透；必须无条件显式赋值 false 才能关闭隐式穿透，切勿用 if 守卫跳过
        panel.ignoresMouseEvents = false
        surface.owner = owner
        surface.registerForDraggedTypes(ComposerPasteboardPathExtractor.supportedDragTypes)
        panel.contentView = surface
    }

    func sync(frame: CGRect, below main: NSPanel, reorder: Bool) {
        let levelChanged = panel.level != main.level
        if levelChanged { panel.level = main.level }
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        if levelChanged || reorder || !panel.isVisible {
            panel.ignoresMouseEvents = false
            panel.order(.below, relativeTo: main.windowNumber)
        }
    }

    func hide() {
        surface.finish()
        if panel.isVisible { panel.orderOut(nil) }
    }
}

private final class PathDropSurface: NSView {
    weak var owner: ComposerStatusBarController?
    private var sequence: Int?
    private var items: [ComposerDroppedItem] = []

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseMoved(with event: NSEvent) {
        owner?.syncMousePassthrough(at: NSEvent.mouseLocation)
    }

    override func mouseDown(with event: NSEvent) {
        mouseMoved(with: event)
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
        } else {
            owner?.surface.tapThroughReceiver(at: NSEvent.mouseLocation)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        mouseMoved(with: event)
        guard let owner else { return }
        let point = owner.panel.convertPoint(fromScreen: NSEvent.mouseLocation)
        NSMenu.popUpContextMenu(owner.buildContextMenu(atPanelPoint: point), with: event, for: self)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        finish()
        let op = draggingUpdated(sender)
        pathDropLogger.info("draggingEntered seq=\(sender.draggingSequenceNumber) count=\(self.items.count) accepted=\(op == .copy)")
        return op
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let allowedMask = !sender.draggingSourceOperationMask.isDisjoint(with: [.copy, .generic, .link])
        guard window?.isVisible == true, owner?.dropFrame != nil, allowedMask else {
            finish()
            return []
        }
        if sequence != sender.draggingSequenceNumber {
            sequence = sender.draggingSequenceNumber
            items = ComposerPasteboardPathExtractor.extractItems(from: sender.draggingPasteboard)
            if !items.isEmpty {
                owner?.setDropHover(.hovering(ComposerPathDropFormatter.makeHoverPreviewSummary(for: items)))
            } else {
                pathDropLogger.info("draggingUpdated 无有效本地文件 seq=\(sender.draggingSequenceNumber)")
            }
        }
        return items.isEmpty ? [] : .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { finish() }
    override func draggingEnded(_ sender: NSDraggingInfo) { finish() }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        draggingUpdated(sender) == .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { finish() }
        guard prepareForDragOperation(sender), let owner else {
            pathDropLogger.info("performDragOperation 拒绝 seq=\(sender.draggingSequenceNumber) count=\(self.items.count)")
            return false
        }
        pathDropLogger.info("performDragOperation 接收 seq=\(sender.draggingSequenceNumber) count=\(self.items.count)")
        owner.performComposerPathInjection(items)
        return true
    }

    func finish() {
        sequence = nil
        guard !items.isEmpty else { return }
        items = []
        owner?.setDropHover(.inactive)
    }
}
