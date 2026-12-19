import AgyPulseCore
import AppKit

/// ComposerStatusBarController 右键快捷菜单扩展（含状态条配置菜单与屋顶萌宠专属交互右键菜单）
extension ComposerStatusBarController {
    private enum ContextMenuEntry {
        case action(title: String, symbol: String, action: Selector, requiresAntigravityPanel: Bool = false)
        case hideAction
        case separator
        case scaleSubmenu
        case petScaleSubmenu
        case petSubmenu
        case hostCustomOverrideToggle
        case pathDropToggle
        case dropletToggle
    }

    private static var contextMenuEntries: [ContextMenuEntry] {
        [
            .action(
                title: L10n.tr("展开 / 收起详情大面板", en: "Toggle Details Panel"),
                symbol: "rectangle.expand.vertical", action: #selector(handleMenuToggleDetails),
                requiresAntigravityPanel: true
            ),
            .action(
                title: L10n.tr("立即刷新统计", en: "Refresh Telemetry Now"),
                symbol: "arrow.clockwise", action: #selector(handleMenuRefreshTelemetry)
            ),
            .separator,
            .action(
                title: L10n.tr("自定义状态条配置…", en: "Customize Status Bar…"),
                symbol: "slider.horizontal.3", action: #selector(handleMenuOpenCustomConfig)
            ),
            .action(
                title: L10n.tr("复制 AI 定制提示词", en: "Copy AI Customization Prompt"),
                symbol: "sparkles", action: #selector(handleMenuCopyAIPrompt)
            ),
            .scaleSubmenu,
            .petScaleSubmenu,
            .petSubmenu,
            .separator,
            .hostCustomOverrideToggle,
            .pathDropToggle,
            .dropletToggle,
            .hideAction,
            .action(
                title: L10n.tr("外观与更多设置…", en: "Appearance & Settings…"),
                symbol: "gearshape", action: #selector(handleMenuOpenSettings)
            ),
        ]
    }

    func buildContextMenu(atPanelPoint point: CGPoint) -> NSMenu {
        if let petRect = currentPetHitRectInPanel, petRect.insetBy(dx: -2, dy: -2).contains(point) {
            return buildPetInteractionContextMenu()
        }
        return buildContextMenu()
    }

    func buildContextMenu() -> NSMenu {
        let menu = NSMenu(title: L10n.tr("输入框状态条", en: "Composer Status Bar"))
        appendClipboardPathMenuItemIfAvailable(to: menu)
        for entry in Self.contextMenuEntries {
            appendContextMenuEntry(entry, to: menu)
        }
        return menu
    }

    private func appendClipboardPathMenuItemIfAvailable(to menu: NSMenu) {
        guard supportsComposerPathDrop,
              ComposerPasteboardPathExtractor.hasPotentialDroppableTypes(
                  in: .general,
                  allowRemoteURLs: false
              ) else {
            return
        }
        let items = ComposerPasteboardPathExtractor.extractItems(
            from: .general,
            allowRemoteURLs: false
        )
        let defaultPlan = ComposerDropImageClassifier.buildRoutingPlan(
            for: items,
            forcePathOnly: false
        )
        guard !defaultPlan.isEmpty else { return }
        menu.addItem(
            makeMenuItem(
                title: ComposerDropImageClassifier.makeClipboardMenuTitle(for: defaultPlan),
                symbol: defaultPlan.isPureImagePreview ? "photo.on.rectangle.angled" : "doc.on.clipboard",
                action: #selector(handleMenuPasteClipboardDefault)
            )
        )
        if !defaultPlan.nativePreviewImagePaths.isEmpty {
            let forcedPlan = ComposerDropImageClassifier.buildRoutingPlan(
                for: items,
                forcePathOnly: true
            )
            let altItem = makeMenuItem(
                title: ComposerDropImageClassifier.makeClipboardMenuTitle(for: forcedPlan),
                symbol: "doc.on.clipboard",
                action: #selector(handleMenuPasteClipboardForcePaths)
            )
            altItem.isAlternate = true
            altItem.keyEquivalentModifierMask = [.option]
            menu.addItem(altItem)
        }
        menu.addItem(.separator())
    }

    private func appendContextMenuEntry(_ entry: ContextMenuEntry, to menu: NSMenu) {
        switch entry {
        case .action(let title, let symbol, let action, let requiresPanel):
            guard !requiresPanel || showsAntigravityPanelActions else { return }
            menu.addItem(makeMenuItem(title: title, symbol: symbol, action: action))
        case .hideAction:
            let title = hideStatusBarMenuTitle ?? L10n.tr("隐藏输入框状态条", en: "Hide Composer Status Bar")
            menu.addItem(makeMenuItem(title: title, symbol: "eye.slash", action: #selector(handleMenuHideStatusBar)))
        case .separator:
            menu.addItem(.separator())
        case .scaleSubmenu:
            menu.addItem(buildScaleSubmenuItem())
        case .petScaleSubmenu:
            appendPetScaleSubmenuIfEnabled(to: menu)
        case .petSubmenu:
            menu.addItem(buildPetSubmenuItem())
        case .hostCustomOverrideToggle:
            menu.addItem(buildHostCustomOverrideMenuItem())
        case .pathDropToggle:
            appendPathDropToggleIfSupported(to: menu)
        case .dropletToggle:
            appendDropletToggleIfSupported(to: menu)
        }
    }

    private func appendPetScaleSubmenuIfEnabled(to menu: NSMenu) {
        guard (currentPetCompanionProvider?() ?? .defaultStyle) != .off else { return }
        menu.addItem(makePetScaleSubmenu(title: L10n.tr("屋顶萌宠大小", en: "Rooftop Pet Size")))
    }

    private func appendDropletToggleIfSupported(to menu: NSMenu) {
        guard showsAntigravityPanelActions else { return }
        menu.addItem(buildDropletToggleMenuItem())
    }

    private func appendPathDropToggleIfSupported(to menu: NSMenu) {
        guard supportsComposerPathDrop else { return }
        let isOn = isSwapComposerDropProvider?() ?? false
        let item = makeMenuItem(
            title: L10n.tr("接管输入框拖放（与状态条互换）", en: "Swap Composer & Status Bar Drop"),
            symbol: isOn ? "arrow.up.arrow.down.square.fill" : "arrow.up.arrow.down.square",
            action: #selector(handleMenuTogglePathDrop)
        )
        item.state = isOn ? .on : .off
        menu.addItem(item)
    }

    private func buildScaleSubmenuItem() -> NSMenuItem {
        let title = L10n.tr("状态条大小", en: "Status Bar Size")
        let rootItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        rootItem.image = NSImage(systemSymbolName: "textformat.size", accessibilityDescription: title)
        let current = DropletDisplayPreferences.clampStatusBarScale(
            currentStatusBarScaleProvider?() ?? DropletDisplayPreferences.defaultStatusBarScale
        )
        let sliderConfig = StatusBarScaleSliderConfig(
            title: L10n.tr("拖动预览大小", en: "Drag to Preview"),
            range: .statusBar,
            initialValue: current,
            isDarkBackdrop: panel.appearance?.name == .darkAqua,
            glassIntensity: currentGlassIntensityProvider?() ?? .clear,
            formatPercent: DropletDisplayPreferences.formatStatusBarScalePercent,
            onPreviewChange: { [weak self] val in self?.onSelectStatusBarScale?(val, false) },
            onCommit: { [weak self] val in self?.onSelectStatusBarScale?(val, true) }
        )
        rootItem.submenu = makeScalePresetMenu(
            title: title,
            sliderConfig: sliderConfig,
            presets: DropletDisplayPreferences.statusBarScalePresets,
            action: #selector(handleMenuSelectStatusBarScale(_:))
        )
        return rootItem
    }

    func buildHostCustomOverrideMenuItem() -> NSMenuItem {
        let isCustomForHost = hasHostCustomOverrideProvider?() ?? false
        let hostName = hostProfile.displayName
        let item = makeMenuItem(
            title: L10n.tr("仅为 \(hostName) 单独配置", en: "Customize for \(hostName) Only"),
            symbol: isCustomForHost ? "square.split.2x1.fill" : "square.split.2x1",
            action: #selector(handleMenuToggleHostCustomOverride)
        )
        item.state = isCustomForHost ? .on : .off
        return item
    }

    private func buildDropletToggleMenuItem() -> NSMenuItem {
        let isDropletShown = currentShowDropletProvider?() ?? true
        let item = makeMenuItem(
            title: L10n.tr("显示水滴悬浮球", en: "Show Floating Droplet"),
            symbol: isDropletShown ? "drop.circle.fill" : "drop.circle",
            action: #selector(handleMenuToggleDroplet)
        )
        item.state = isDropletShown ? .on : .off
        return item
    }

    func makeScalePresetMenu(
        title: String,
        sliderConfig: StatusBarScaleSliderConfig,
        presets: [Double],
        action: Selector
    ) -> NSMenu {
        let submenu = NSMenu(title: title)
        submenu.addItem(scalePreviewController.makeMenuSliderItem(config: sliderConfig))
        submenu.addItem(.separator())
        for preset in presets {
            let pctText = sliderConfig.formatPercent(preset)
            let isDefault = abs(preset - sliderConfig.range.defaultValue) < 0.001
            let itemTitle = isDefault ? L10n.tr("\(pctText)（默认）", en: "\(pctText) (Default)") : pctText
            let item = NSMenuItem(title: itemTitle, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = preset
            item.state = abs(sliderConfig.initialValue - preset) < 0.01 ? .on : .off
            submenu.addItem(item)
        }
        return submenu
    }

    func makeMenuItem(title: String, symbol: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        return item
    }

    @objc func handleMenuToggleDetails() { onToggleDetailsPanel?() }
    @objc func handleMenuPasteClipboardDefault() {
        performClipboardPathPaste(forcePathOnly: false)
    }

    @objc func handleMenuPasteClipboardForcePaths() {
        performClipboardPathPaste(forcePathOnly: true)
    }

    private func performClipboardPathPaste(forcePathOnly: Bool) {
        guard supportsComposerPathDrop else { return }
        let items = ComposerPasteboardPathExtractor.extractItems(
            from: .general,
            allowRemoteURLs: false
        )
        performComposerPathInjection(items: items, forcePathOnly: forcePathOnly)
    }
    @objc func handleMenuTogglePathDrop() {
        let isOn = isSwapComposerDropProvider?() ?? false
        onToggleSwapComposerDrop?(!isOn)
    }
    @objc func handleMenuRefreshTelemetry() { onRefreshTelemetry?() }
    @objc func handleMenuOpenCustomConfig() { onOpenCustomConfig?() }
    @objc func handleMenuCopyAIPrompt() { onCopyAIPrompt?() }
    @objc func handleMenuHideStatusBar() { onHideStatusBar?() }
    @objc func handleMenuToggleDroplet() { onToggleDroplet?() }
    @objc func handleMenuToggleHostCustomOverride() {
        let isCustom = hasHostCustomOverrideProvider?() ?? false
        onToggleHostCustomOverride?(!isCustom)
    }
    @objc func handleMenuOpenSettings() { onOpenSettings?() }

    @objc func handleMenuSelectStatusBarScale(_ sender: NSMenuItem) {
        guard let scale = sender.representedObject as? Double else { return }
        onSelectStatusBarScale?(scale, true)
    }
}
