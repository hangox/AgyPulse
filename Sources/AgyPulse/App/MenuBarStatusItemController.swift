import AgyPulseCore
import AppKit
import SwiftUI

/// 原生 AppKit 状态栏图标与控制中心弹窗控制器（替代 SwiftUI MenuBarExtra，消除多屏 _updateReplicants 自激重绘死循环）
@MainActor
final class MenuBarStatusItemController: NSObject, NSPopoverDelegate {
    private let viewModel: OverlayViewModel
    private let updateManager: AppUpdateManager

    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var badgeDotView: MenuBarUpdateBadgeDotView?
    private var lastSymbolName: String?
    private var lastHasUpdateBadge = false
    private var lastCustomToolTip: String?
    private var globalMouseDownMonitor: Any?
    private var localKeyDownMonitor: Any?

    init(viewModel: OverlayViewModel, updateManager: AppUpdateManager) {
        self.viewModel = viewModel
        self.updateManager = updateManager
        super.init()
    }

    /// 创建并挂载原生系统状态栏图标
    func install() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.toolTip = AgyPulseCoreInfo.localizedDisplayName
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            let dot = MenuBarUpdateBadgeDotView()
            dot.translatesAutoresizingMaskIntoConstraints = false
            dot.isHidden = !lastHasUpdateBadge
            button.addSubview(dot)
            NSLayoutConstraint.activate([
                dot.widthAnchor.constraint(equalToConstant: MenuBarUpdateBadgeDotView.diameter),
                dot.heightAnchor.constraint(equalToConstant: MenuBarUpdateBadgeDotView.diameter),
                dot.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -2.5),
                dot.topAnchor.constraint(equalTo: button.topAnchor, constant: 2.5),
            ])
            badgeDotView = dot
        }
        statusItem = item
        updateIcon(symbolName: viewModel.menuBarIconName)
        updateBadgeState(
            hasPendingUpdate: updateManager.showsMenuBarUpdateBadge,
            toolTip: updateManager.menuBarBadgeToolTip
        )
    }

    /// 仅在 SF Symbol 名称实际变更时更新图标，避免触发无意义的 NSStatusItem 重绘与长度重算
    func updateIcon(symbolName: String) {
        guard symbolName != lastSymbolName else { return }
        lastSymbolName = symbolName
        guard let button = statusItem?.button else { return }
        let image = NSImage(
            systemSymbolName: symbolName,
            accessibilityDescription: AgyPulseCoreInfo.localizedDisplayName
        )
        image?.isTemplate = true
        button.image = image
    }

    /// 仅在更新角标或提示文本真正变化时更新状态栏圆点与 Tooltip，防止无意义重绘
    func updateBadgeState(hasPendingUpdate: Bool, toolTip: String?) {
        guard hasPendingUpdate != lastHasUpdateBadge || toolTip != lastCustomToolTip else {
            return
        }
        lastHasUpdateBadge = hasPendingUpdate
        lastCustomToolTip = toolTip
        badgeDotView?.isHidden = !hasPendingUpdate
        statusItem?.button?.toolTip = toolTip ?? AgyPulseCoreInfo.localizedDisplayName
    }

    /// 应用显示语言切换后立即刷新状态栏按钮悬停提示与无障碍名称
    func refreshLocalizedLabels() {
        let displayName = AgyPulseCoreInfo.localizedDisplayName
        statusItem?.button?.toolTip = lastCustomToolTip ?? displayName
        statusItem?.button?.image?.accessibilityDescription = displayName
    }

    /// 卸载状态栏图标、关闭弹窗并清理全部临时监听器
    func tearDown() {
        closePopover()
        removeDismissMonitors()
        popover = nil
        badgeDotView?.removeFromSuperview()
        badgeDotView = nil
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
        lastSymbolName = nil
        lastHasUpdateBadge = false
        lastCustomToolTip = nil
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        _ = sender
        if let popover, popover.isShown {
            closePopover()
            return
        }
        guard let button = statusItem?.button else { return }
        showPopover(relativeTo: button)
    }

    func closePopover() {
        removeDismissMonitors()
        if let popover, popover.isShown {
            popover.performClose(nil)
        }
    }

    func popoverDidClose(_ notification: Notification) {
        _ = notification
        removeDismissMonitors()
        popover?.contentViewController = nil
        viewModel.setControlCenterPopoverVisible(false)
    }
}

private extension MenuBarStatusItemController {
    func showPopover(relativeTo button: NSStatusBarButton) {
        let targetPopover = ensurePopover()
        let contentView = MenuBarControlCenterView(
            viewModel: viewModel,
            updateManager: updateManager,
            onDismiss: { [weak self] in
                self?.closePopover()
            }
        )
        let hostingController = NSHostingController(rootView: contentView)
        hostingController.sizingOptions = .preferredContentSize
        targetPopover.contentViewController = hostingController

        viewModel.setControlCenterPopoverVisible(true)
        targetPopover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        installDismissMonitors()
    }

    func ensurePopover() -> NSPopover {
        if let existing = popover {
            return existing
        }
        let created = NSPopover()
        created.behavior = .transient
        created.animates = true
        created.delegate = self
        popover = created
        return created
    }

    func installDismissMonitors() {
        removeDismissMonitors()
        globalMouseDownMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleGlobalMouseDown(at: NSEvent.mouseLocation)
            }
        }
        localKeyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            if event.keyCode == 53 {
                MainActor.assumeIsolated {
                    self?.closePopover()
                }
                return nil
            }
            return event
        }
    }

    func removeDismissMonitors() {
        if let globalMouseDownMonitor {
            NSEvent.removeMonitor(globalMouseDownMonitor)
            self.globalMouseDownMonitor = nil
        }
        if let localKeyDownMonitor {
            NSEvent.removeMonitor(localKeyDownMonitor)
            self.localKeyDownMonitor = nil
        }
    }

    func handleGlobalMouseDown(at screenPoint: CGPoint) {
        if let popoverWindow = popover?.contentViewController?.view.window,
           popoverWindow.frame.contains(screenPoint) {
            return
        }
        if let buttonWindow = statusItem?.button?.window,
           buttonWindow.frame.contains(screenPoint) {
            return
        }
        closePopover()
    }
}

/// 菜单栏图标右上角静默更新提示圆点（全点击穿透，自适应系统深浅色与强调色）
private final class MenuBarUpdateBadgeDotView: NSView {
    static let diameter: CGFloat = 5.5

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        applyAppearanceColors()
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        _ = point
        return nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearanceColors()
    }

    private func applyAppearanceColors() {
        guard let layer else { return }
        layer.cornerRadius = Self.diameter * 0.5
        layer.backgroundColor = NSColor.controlAccentColor.cgColor
        layer.borderWidth = 0.6
        layer.borderColor = NSColor.windowBackgroundColor.withAlphaComponent(0.75).cgColor
    }
}
