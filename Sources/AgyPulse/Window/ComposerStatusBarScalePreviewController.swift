import AgyPulseCore
import AppKit
import Foundation

/// 接力右键菜单拖拽的极简无焦点液态玻璃微胶囊滑块控制器（按下即收起菜单、零遮挡实时预览）
@MainActor
final class ComposerStatusBarScalePreviewController {
    private var panel: NSPanel?
    private var backdropView: NSVisualEffectView?
    private var sliderView: MenuScaleSliderBarView?

    private var globalDismissMonitor: Any?
    private var localDismissMonitor: Any?
    private var localKeyMonitor: Any?
    private var globalDragMonitor: Any?
    private var localDragMonitor: Any?
    private var isHandoffDragging = false

    var activeWindowNumber: Int? {
        guard let panel, panel.isVisible, panel.windowNumber > 0 else { return nil }
        return panel.windowNumber
    }

    func makeMenuSliderItem(config: StatusBarScaleSliderConfig) -> NSMenuItem {
        let item = NSMenuItem()
        let view = MenuScaleSliderBarView(config: config, isEmbeddedInMenu: true)
        view.onHandoffToFloatingPreview = { [weak self] screenRect, initialValue in
            DispatchQueue.main.async { [weak self] in
                self?.presentFromMenuHandoff(
                    config: config,
                    anchorScreenRect: screenRect,
                    initialDragValue: initialValue
                )
            }
        }
        item.view = view
        return item
    }

    func presentFromMenuHandoff(
        config: StatusBarScaleSliderConfig,
        anchorScreenRect: CGRect,
        initialDragValue: Double
    ) {
        removeAllMonitors()
        let (win, view) = ensurePanel(config: config)
        let center = CGPoint(x: anchorScreenRect.midX, y: anchorScreenRect.midY)
        let visibleFrame = NSScreen.screens.first(where: { $0.frame.contains(center) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame
        let targetFrame = ComposerStatusBarScaleSliderMath.floatingPanelFrame(
            matchingMenuItemRect: anchorScreenRect,
            panelSize: MenuScaleSliderBarView.preferredSize,
            visibleScreenFrame: visibleFrame
        )

        win.appearance = NSAppearance(named: config.isDarkBackdrop ? .darkAqua : .aqua)
        backdropView?.layer?.borderColor = NSColor.labelColor.withAlphaComponent(config.isDarkBackdrop ? 0.18 : 0.10).cgColor
        win.setFrame(targetFrame, display: true)
        view.applyConfig(config, value: initialDragValue)
        win.orderFrontRegardless()

        installDismissMonitors()
        let isLeftPressed = (NSEvent.pressedMouseButtons & 1) != 0
        if isLeftPressed {
            isHandoffDragging = true
            view.setDraggingVisual(true)
            view.updateFromScreenX(NSEvent.mouseLocation.x)
            installHandoffDragMonitors(config: config, sliderView: view)
        } else {
            view.setDraggingVisual(false)
            config.onCommit(initialDragValue)
        }
    }

    func dismiss() {
        isHandoffDragging = false
        removeAllMonitors()
        sliderView?.setDraggingVisual(false)
        panel?.orderOut(nil)
    }

    private func ensurePanel(config: StatusBarScaleSliderConfig) -> (NSPanel, MenuScaleSliderBarView) {
        if let panel, let sliderView {
            return (panel, sliderView)
        }
        let size = MenuScaleSliderBarView.preferredSize
        let newPanel = NSPanel(
            contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        newPanel.level = .floating
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.hidesOnDeactivate = false
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]

        let effect = NSVisualEffectView(frame: CGRect(origin: .zero, size: size))
        effect.material = .popover
        effect.state = .active
        effect.blendingMode = .behindWindow
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 12
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.5

        let bar = MenuScaleSliderBarView(config: config, isEmbeddedInMenu: false)
        bar.frame = effect.bounds
        bar.autoresizingMask = [.width, .height]
        effect.addSubview(bar)
        newPanel.contentView = effect

        self.panel = newPanel
        self.backdropView = effect
        self.sliderView = bar
        return (newPanel, bar)
    }

    private func installDismissMonitors() {
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        globalDismissMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.dismissIfPointerOutsidePanel()
            }
        }
        localDismissMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            MainActor.assumeIsolated {
                self?.dismissIfPointerOutsidePanel()
            }
            return event
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 || event.keyCode == 36 || event.keyCode == 76 {
                MainActor.assumeIsolated { self?.dismiss() }
                return nil
            }
            return event
        }
    }

    private func installHandoffDragMonitors(
        config: StatusBarScaleSliderConfig,
        sliderView: MenuScaleSliderBarView
    ) {
        let mask: NSEvent.EventTypeMask = [.leftMouseDragged, .leftMouseUp]
        globalDragMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            let type = event.type
            Task { @MainActor [weak self] in
                self?.handleHandoffEvent(type: type, config: config, sliderView: sliderView)
            }
        }
        localDragMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handleHandoffEvent(type: event.type, config: config, sliderView: sliderView)
            }
            return event
        }
    }

    private func handleHandoffEvent(
        type: NSEvent.EventType,
        config: StatusBarScaleSliderConfig,
        sliderView: MenuScaleSliderBarView
    ) {
        switch type {
        case .leftMouseDragged:
            sliderView.updateFromScreenX(NSEvent.mouseLocation.x)
        case .leftMouseUp:
            isHandoffDragging = false
            removeDragMonitors()
            sliderView.setDraggingVisual(false)
            config.onCommit(sliderView.currentValue)
        default:
            break
        }
    }

    private func dismissIfPointerOutsidePanel() {
        guard let panel, panel.isVisible,
              !isHandoffDragging,
              sliderView?.isDragging != true else {
            return
        }
        if !panel.frame.insetBy(dx: -4, dy: -4).contains(NSEvent.mouseLocation) {
            dismiss()
        }
    }

    private func removeDragMonitors() {
        if let m = globalDragMonitor { NSEvent.removeMonitor(m); globalDragMonitor = nil }
        if let m = localDragMonitor { NSEvent.removeMonitor(m); localDragMonitor = nil }
    }

    private func removeAllMonitors() {
        removeDragMonitors()
        if let m = globalDismissMonitor { NSEvent.removeMonitor(m); globalDismissMonitor = nil }
        if let m = localDismissMonitor { NSEvent.removeMonitor(m); localDismissMonitor = nil }
        if let m = localKeyMonitor { NSEvent.removeMonitor(m); localKeyMonitor = nil }
    }
}
