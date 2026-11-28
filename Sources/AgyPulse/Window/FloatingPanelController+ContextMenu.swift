import AgyPulseCore
import AppKit

/// FloatingPanelController 原生右键菜单构建与动作分发扩展（精简聚焦浮窗即时上下文 + 快捷深浅色切换）
extension FloatingPanelController {
    func buildAnchorContextMenu() -> NSMenu {
        let menu = NSMenu(title: "AgyPulse 快捷操作")
        appendPanelActionItems(to: menu)
        menu.addItem(.separator())
        appendSettingsAndPositionItems(to: menu)
        menu.addItem(.separator())
        menu.addItem(
            makeMenuItem(
                title: "退出 AgyPulse",
                symbolName: "power",
                action: #selector(onMenuQuitApp),
                keyEquivalent: "q"
            )
        )
        return menu
    }
}

private extension FloatingPanelController {
    func appendPanelActionItems(to menu: NSMenu) {
        let expandTitle = stateMachine.isExpanded ? "收起详情大面板" : "展开详情大面板"
        let expandSymbol = stateMachine.isExpanded
            ? "arrow.down.right.and.arrow.up.left"
            : "arrow.up.left.and.arrow.down.right"
        menu.addItem(
            makeMenuItem(
                title: expandTitle,
                symbolName: expandSymbol,
                action: #selector(onMenuToggleExpand)
            )
        )
        menu.addItem(
            makeMenuItem(
                title: "常驻盯屏模式",
                symbolName: stateMachine.isPinned ? "pin.fill" : "pin",
                action: #selector(onMenuTogglePin),
                state: stateMachine.isPinned ? .on : .off
            )
        )
        let showComposerBar = currentShowComposerStatusBarProvider?() ?? true
        menu.addItem(
            makeMenuItem(
                title: "输入框顶部状态条",
                symbolName: "rectangle.bottomthird.inset.filled",
                action: #selector(onMenuToggleComposerStatusBar),
                state: showComposerBar ? .on : .off
            )
        )
        menu.addItem(buildContrastSubmenuRootItem())
        menu.addItem(
            makeMenuItem(
                title: "隐藏伴随浮窗",
                symbolName: "eye.slash",
                action: #selector(onMenuHideOverlay)
            )
        )
    }

    func buildContrastSubmenuRootItem() -> NSMenuItem {
        let currentMode = currentContrastModeProvider?() ?? .auto
        let submenu = NSMenu(title: "外观")
        let orderedModes: [DropletContrastMode] = [.auto, .lightBackdrop, .darkBackdrop]
        for mode in orderedModes {
            let item = makeMenuItem(
                title: mode.contextMenuItemTitle,
                symbolName: symbolName(for: mode),
                action: #selector(onMenuSelectContrastMode(_:)),
                state: currentMode == mode ? .on : .off
            )
            item.representedObject = mode.rawValue
            submenu.addItem(item)
        }
        let rootItem = NSMenuItem(
            title: "外观（\(currentMode.shortAppearanceTitle)）",
            action: nil,
            keyEquivalent: ""
        )
        rootItem.image = NSImage(systemSymbolName: "circle.lefthalf.filled", accessibilityDescription: "外观")
        rootItem.submenu = submenu
        return rootItem
    }

    func symbolName(for mode: DropletContrastMode) -> String {
        switch mode {
        case .auto:
            return "circle.lefthalf.filled"
        case .lightBackdrop:
            return "sun.max"
        case .darkBackdrop:
            return "moon"
        }
    }

    func appendSettingsAndPositionItems(to menu: NSMenu) {
        menu.addItem(
            makeMenuItem(
                title: "重置到默认位置",
                symbolName: "arrow.counterclockwise",
                action: #selector(onMenuResetAnchor)
            )
        )
        menu.addItem(
            makeMenuItem(
                title: "外观与更多设置…",
                symbolName: "gearshape",
                action: #selector(onMenuOpenSettings),
                keyEquivalent: ","
            )
        )
    }

    func makeMenuItem(
        title: String,
        symbolName: String,
        action: Selector,
        keyEquivalent: String = "",
        state: NSControl.StateValue = .off
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        item.state = state
        item.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: title)
        return item
    }

    @objc func onMenuSelectContrastMode(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let mode = DropletContrastMode(rawValue: rawValue) else {
            return
        }
        onSelectContrastMode?(mode)
    }

    @objc func onMenuToggleExpand() {
        mutateState { machine in
            if machine.isExpanded {
                machine.collapse()
            } else {
                machine.expandDetails()
            }
        }
    }

    @objc func onMenuTogglePin() {
        mutateState { $0.togglePinned() }
    }

    @objc func onMenuToggleComposerStatusBar() {
        onToggleComposerStatusBar?()
    }

    @objc func onMenuHideOverlay() {
        onHideOverlay?()
    }

    @objc func onMenuResetAnchor() {
        resetAnchorToDefault()
    }

    @objc func onMenuOpenSettings() {
        onOpenSettings?()
    }

    @objc func onMenuQuitApp() {
        NSApplication.shared.terminate(nil)
    }
}
