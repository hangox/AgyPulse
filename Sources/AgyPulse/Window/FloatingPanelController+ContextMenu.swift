import AgyPulseCore
import AppKit

/// FloatingPanelController 原生右键菜单构建与动作分发扩展（精简聚焦浮窗即时上下文 + 快捷深浅色切换）
extension FloatingPanelController {
    func buildAnchorContextMenu() -> NSMenu {
        let menu = NSMenu(title: L10n.tr("反反重力条快捷操作", en: "AgyPulse Quick Actions"))
        appendPanelActionItems(to: menu)
        menu.addItem(.separator())
        appendSettingsAndPositionItems(to: menu)
        menu.addItem(.separator())
        menu.addItem(
            makeMenuItem(
                title: L10n.tr("退出反反重力条", en: "Quit AgyPulse"),
                symbolName: "power",
                action: #selector(onMenuQuitApp),
                keyEquivalent: "q"
            )
        )
        menu.addItem(.separator())
        menu.addItem(OverlayPerformance.shared.makeItem())
        return menu
    }
}

private extension FloatingPanelController {
    func appendPanelActionItems(to menu: NSMenu) {
        let expandTitle = stateMachine.isExpanded
            ? L10n.tr("收起详情大面板", en: "Collapse Details Panel")
            : L10n.tr("展开详情大面板", en: "Expand Details Panel")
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
                title: L10n.tr("常驻盯屏模式", en: "Always-On Monitor Mode"),
                symbolName: stateMachine.isPinned ? "pin.fill" : "pin",
                action: #selector(onMenuTogglePin),
                state: stateMachine.isPinned ? .on : .off
            )
        )
        menu.addItem(
            makeMenuItem(
                title: L10n.tr("水滴悬浮球", en: "Floating Droplet"),
                symbolName: isDropletEnabled ? "drop.circle.fill" : "drop.circle",
                action: #selector(onMenuToggleDroplet),
                state: isDropletEnabled ? .on : .off
            )
        )
        menu.addItem(makeComposerStatusBarMenuItem())
        menu.addItem(buildContrastSubmenuRootItem())
        menu.addItem(
            makeMenuItem(
                title: L10n.tr("隐藏全部伴随浮窗", en: "Hide All Floating Widgets"),
                symbolName: "eye.slash",
                action: #selector(onMenuHideOverlay)
            )
        )
    }

    func makeComposerStatusBarMenuItem() -> NSMenuItem {
        let showComposerBar = currentShowComposerStatusBarProvider?() ?? true
        let isAccessibilityTrusted = isAccessibilityTrustedProvider?() ?? true
        let presentation = ComposerStatusBarTogglePresentation.evaluate(
            preferenceEnabled: showComposerBar,
            isAccessibilityTrusted: isAccessibilityTrusted
        )
        let action: Selector = presentation.tapAction == .requestAccessibilityPermission
            ? #selector(onMenuRequestAccessibilityPermission)
            : #selector(onMenuToggleComposerStatusBar)
        return makeMenuItem(
            title: presentation.contextMenuTitle,
            symbolName: presentation.contextMenuSymbolName,
            action: action,
            state: presentation.isVisuallyActive ? .on : .off
        )
    }

    func buildContrastSubmenuRootItem() -> NSMenuItem {
        let currentMode = currentContrastModeProvider?() ?? .auto
        let appearanceLabel = L10n.tr("外观", en: "Appearance")
        let submenu = NSMenu(title: appearanceLabel)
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
            title: L10n.tr(
                "外观（\(currentMode.shortAppearanceTitle)）",
                en: "Appearance (\(currentMode.shortAppearanceTitle))"
            ),
            action: nil,
            keyEquivalent: ""
        )
        rootItem.image = NSImage(systemSymbolName: "circle.lefthalf.filled", accessibilityDescription: appearanceLabel)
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
                title: L10n.tr("重置到默认位置", en: "Reset to Default Position"),
                symbolName: "arrow.counterclockwise",
                action: #selector(onMenuResetAnchor)
            )
        )
        menu.addItem(
            makeMenuItem(
                title: L10n.tr("外观与更多设置…", en: "Appearance & Settings…"),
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

    @objc func onMenuToggleDroplet() {
        onToggleDroplet?()
    }

    @objc func onMenuToggleComposerStatusBar() {
        onToggleComposerStatusBar?()
    }

    @objc func onMenuRequestAccessibilityPermission() {
        onRequestAccessibilityPermission?()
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
