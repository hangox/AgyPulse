import AgyPulseCore
import AppKit
import Foundation
import SwiftUI

/// 悬浮缩放微胶囊的动态外观状态（随宿主明暗背景与设置页液态玻璃档位实时联动）
@MainActor
private final class FloatingScaleGlassState: ObservableObject {
    @Published var isDarkBackdrop: Bool
    @Published var glassIntensity: LiquidGlassIntensity

    init(isDarkBackdrop: Bool, glassIntensity: LiquidGlassIntensity) {
        self.isDarkBackdrop = isDarkBackdrop
        self.glassIntensity = glassIntensity
    }
}

/// 桥接原生 Retina 滑块视图到 SwiftUI Liquid Glass 容器
private struct ScaleSliderRepresentable: NSViewRepresentable {
    let sliderView: MenuScaleSliderBarView

    func makeNSView(context: Context) -> MenuScaleSliderBarView {
        sliderView
    }

    func updateNSView(_ nsView: MenuScaleSliderBarView, context: Context) {}
}

/// 悬浮微胶囊宿主视图：严格复用 `.liquidGlassPanel` 并为 Even-Odd 外部阴影留出透明 bleed，彻底消除灰白矩形边角
private struct FloatingScaleGlassHostView: View {
    @ObservedObject var state: FloatingScaleGlassState
    let sliderView: MenuScaleSliderBarView

    var body: some View {
        ScaleSliderRepresentable(sliderView: sliderView)
            .frame(
                width: MenuScaleSliderBarView.preferredSize.width,
                height: MenuScaleSliderBarView.preferredSize.height
            )
            .liquidGlassPanel(cornerRadius: 14, isDarkBackdrop: state.isDarkBackdrop)
            .padding(ComposerStatusBarScaleSliderMath.floatingShadowBleed)
            .environment(\.colorScheme, state.isDarkBackdrop ? .dark : .light)
            .environment(\.liquidGlassIntensity, state.glassIntensity)
    }
}

/// 接力右键菜单拖拽的极简无焦点原生液态玻璃微胶囊滑块控制器（按下即收起菜单、零遮挡实时预览）
@MainActor
final class ComposerStatusBarScalePreviewController {
    private var panel: NSPanel?
    private var hostingView: NSHostingView<FloatingScaleGlassHostView>?
    private var glassState: FloatingScaleGlassState?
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
        let bundle = ensurePanel(config: config)
        let win = bundle.panel
        let view = bundle.sliderView
        let state = bundle.glassState
        let center = CGPoint(x: anchorScreenRect.midX, y: anchorScreenRect.midY)
        let visibleFrame = NSScreen.screens.first(where: { $0.frame.contains(center) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame
        let targetFrame = ComposerStatusBarScaleSliderMath.floatingPanelFrame(
            matchingMenuItemRect: anchorScreenRect,
            panelSize: MenuScaleSliderBarView.preferredSize,
            visibleScreenFrame: visibleFrame,
            shadowBleed: ComposerStatusBarScaleSliderMath.floatingShadowBleed
        )

        state.isDarkBackdrop = config.isDarkBackdrop
        state.glassIntensity = config.glassIntensity
        win.appearance = NSAppearance(named: config.isDarkBackdrop ? .darkAqua : .aqua)
        win.setFrame(targetFrame, display: true)
        view.applyConfig(config, value: initialDragValue)
        win.contentView?.layoutSubtreeIfNeeded()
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

    /// 彻底销毁缩放预览悬浮窗并释放引用（多窗实例退出时调用）
    func tearDown() {
        dismiss()
        if let panel {
            panel.isReleasedWhenClosed = false
            panel.contentView = nil
            panel.close()
        }
        panel = nil
        hostingView = nil
        glassState = nil
        sliderView = nil
    }

    private struct PanelBundle {
        let panel: NSPanel
        let sliderView: MenuScaleSliderBarView
        let glassState: FloatingScaleGlassState
    }

    private func ensurePanel(config: StatusBarScaleSliderConfig) -> PanelBundle {
        if let panel, let sliderView, let glassState {
            return PanelBundle(panel: panel, sliderView: sliderView, glassState: glassState)
        }
        let bleed = ComposerStatusBarScaleSliderMath.floatingShadowBleed
        let cardSize = MenuScaleSliderBarView.preferredSize
        let panelSize = CGSize(width: cardSize.width + bleed * 2, height: cardSize.height + bleed * 2)

        let newPanel = NSPanel(
            contentRect: CGRect(origin: .zero, size: panelSize),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        newPanel.level = .floating
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        // 投影统一由 SwiftUI `.liquidGlassPanel` 内部 Even-Odd 挖空层绘制，严禁开启系统窗口矩形阴影
        newPanel.hasShadow = false
        newPanel.hidesOnDeactivate = false
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]

        let rootContainer = NSView(frame: CGRect(origin: .zero, size: panelSize))
        rootContainer.wantsLayer = true
        rootContainer.layer?.backgroundColor = NSColor.clear.cgColor

        let bar = MenuScaleSliderBarView(config: config, isEmbeddedInMenu: false)
        let state = FloatingScaleGlassState(
            isDarkBackdrop: config.isDarkBackdrop,
            glassIntensity: config.glassIntensity
        )
        let host = NSHostingView(
            rootView: FloatingScaleGlassHostView(state: state, sliderView: bar)
        )
        host.frame = rootContainer.bounds
        host.autoresizingMask = [.width, .height]
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor

        rootContainer.addSubview(host)
        newPanel.contentView = rootContainer

        self.panel = newPanel
        self.hostingView = host
        self.glassState = state
        self.sliderView = bar
        return PanelBundle(panel: newPanel, sliderView: bar, glassState: state)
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
        let bodyFrame = ComposerStatusBarScaleSliderMath.cardBodyFrame(inPanelFrame: panel.frame)
        if !bodyFrame.insetBy(dx: -4, dy: -4).contains(NSEvent.mouseLocation) {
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
