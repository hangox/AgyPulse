import AgyPulseCore
import AppKit

/// ComposerStatusBarController 右键快捷菜单扩展（含状态条配置菜单与屋顶萌宠专属交互右键菜单）
extension ComposerStatusBarController {
    private enum ContextMenuEntry {
        case action(title: String, symbol: String, action: Selector)
        case separator
        case scaleSubmenu
        case petScaleSubmenu
        case petSubmenu
        case dropletToggle
    }

    private static var contextMenuEntries: [ContextMenuEntry] {
        [
            .action(
                title: L10n.tr("展开 / 收起详情大面板", en: "Toggle Details Panel"),
                symbol: "rectangle.expand.vertical", action: #selector(handleMenuToggleDetails)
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
            .dropletToggle,
            .action(
                title: L10n.tr("隐藏输入框状态条", en: "Hide Composer Status Bar"),
                symbol: "eye.slash", action: #selector(handleMenuHideStatusBar)
            ),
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
        for entry in Self.contextMenuEntries {
            switch entry {
            case .action(let title, let symbol, let action):
                menu.addItem(makeMenuItem(title: title, symbol: symbol, action: action))
            case .separator:
                menu.addItem(.separator())
            case .scaleSubmenu:
                menu.addItem(buildScaleSubmenuItem())
            case .petScaleSubmenu:
                if (currentPetCompanionProvider?() ?? .defaultStyle) != .off {
                    menu.addItem(makePetScaleSubmenu(title: L10n.tr("屋顶萌宠大小", en: "Rooftop Pet Size")))
                }
            case .petSubmenu:
                menu.addItem(buildPetSubmenuItem())
            case .dropletToggle:
                menu.addItem(buildDropletToggleMenuItem())
            }
        }
        return menu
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

    private func buildPetInteractionContextMenu() -> NSMenu {
        let currentPet = currentPetCompanionProvider?() ?? .defaultStyle
        let activeCustom = activeCustomPetDefinition
        let petName = activeCustom?.shortName ?? currentPet.shortTitle
        let stats = currentPetDailyStatsProvider?() ?? .empty(for: ComposerStatusBarPetDailyStats.currentDateKey())
        let menu = NSMenu(title: activeCustom?.name ?? currentPet.displayTitle)

        let headerTitle = L10n.tr(
            "\(petName) · 今日摸头 \(stats.totalInteractions) 次",
            en: "\(petName) · \(stats.totalInteractions) pats today"
        )
        let headerItem = NSMenuItem(title: headerTitle, action: nil, keyEquivalent: "")
        headerItem.image = NSImage(systemSymbolName: "heart.fill", accessibilityDescription: headerTitle)
        menu.addItem(headerItem)
        menu.addItem(.separator())

        appendPetActionMenuItems(to: menu, currentPet: currentPet, activeCustom: activeCustom)
        menu.addItem(.separator())
        menu.addItem(makeCompanionSwitchSubmenu(currentPet: currentPet))
        menu.addItem(makePetScaleSubmenu())
        menu.addItem(makeMenuItem(
            title: L10n.tr("暂时隐藏屋顶萌宠", en: "Hide Rooftop Pet"),
            symbol: "eye.slash", action: #selector(handleMenuHidePet)
        ))
        return menu
    }

    private func appendPetActionMenuItems(
        to menu: NSMenu,
        currentPet: ComposerStatusBarPetCompanion,
        activeCustom: CustomPetDefinition?
    ) {
        menu.addItem(makeMenuItem(
            title: L10n.tr("摸摸头", en: "Pat Head"),
            symbol: "hand.raised.fill", action: #selector(handleMenuPetHead)
        ))
        let treatTitle = activeCustom.map { L10n.tr("喂\($0.treat.label)", en: "Give \($0.treat.label)") }
            ?? L10n.tr("喂\(currentPet.defaultTreatLabel)", en: "Give \(currentPet.defaultTreatLabel)")
        menu.addItem(makeMenuItem(title: treatTitle, symbol: "gift.fill", action: #selector(handleMenuFeedTreat)))

        let napTitle = resolveNapMenuTitle(currentPet: currentPet, activeCustom: activeCustom)
        menu.addItem(makeMenuItem(title: napTitle, symbol: "moon.zzz.fill", action: #selector(handleMenuNapNow)))

        if activeCustom?.behavior.supportsTalismanFreeze ?? (currentPet == .chineseZombie) {
            menu.addItem(makeMenuItem(
                title: L10n.tr("摇铃叫醒 🔔", en: "Ring Bell Wake 🔔"),
                symbol: "bell.fill", action: #selector(handleMenuRingBellWake)
            ))
        }
        let supportsDribble = activeCustom?.behavior.gaitProfile == .dribbleBounce
            || (activeCustom == nil && currentPet == .basketballChick)
        if supportsDribble {
            menu.addItem(makeMenuItem(
                title: L10n.tr("指尖转球 🏀", en: "Spin Basketball 🏀"),
                symbol: "basketball.fill", action: #selector(handleMenuSpinBasketball)
            ))
            menu.addItem(makeMenuItem(
                title: L10n.tr("投个三分 🏀", en: "Shoot a Three 🏀"),
                symbol: "flame.fill", action: #selector(handleMenuShootBasketball)
            ))
        }
        if activeCustom == nil && currentPet == .aobaiSleigh {
            menu.addItem(.separator())
            appendAobaiPullModeItems(to: menu)
        }
    }

    private func appendAobaiPullModeItems(to menu: NSMenu, prefixed: Bool = true) {
        let currentMode = currentAobaiPullModeProvider?() ?? .defaultMode
        for mode in AobaiSleighPullMode.allCases {
            let title = prefixed ? L10n.tr("牵引：\(mode.shortTitle)", en: "Pull: \(mode.shortTitle)") : mode.displayTitle
            let symbol = mode == .beast ? "hare.fill" : "figure.run"
            let item = makeMenuItem(title: title, symbol: symbol, action: #selector(handleMenuSelectAobaiPullMode(_:)))
            item.representedObject = mode.rawValue
            item.state = currentMode == mode ? .on : .off
            menu.addItem(item)
        }
    }

    private func makeAobaiPullModeSubmenu() -> NSMenuItem {
        let title = L10n.tr("鳌拜牵引模式", en: "Aobai Pull Mode")
        let root = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        root.image = NSImage(systemSymbolName: "arrow.left.arrow.right", accessibilityDescription: title)
        let sub = NSMenu(title: title)
        appendAobaiPullModeItems(to: sub, prefixed: false)
        root.submenu = sub
        return root
    }

    private func resolveNapMenuTitle(
        currentPet: ComposerStatusBarPetCompanion,
        activeCustom: CustomPetDefinition?
    ) -> String {
        guard activeCustom == nil else { return L10n.tr("哄它打盹", en: "Tuck Into Nap") }
        if currentPet == .westernZombie { return L10n.tr("躺平装死", en: "Play Dead") }
        if currentPet == .chineseZombie { return L10n.tr("立正定身", en: "Stand Frozen") }
        if currentPet == .basketballChick { return L10n.tr("抱球打盹", en: "Nap with Ball") }
        if currentPet == .westernSantaSleigh { return L10n.tr("靠礼盒小憩", en: "Nap by Gifts") }
        if currentPet == .aobaiSleigh { return L10n.tr("靠元宝小憩", en: "Nap by Gold") }
        return L10n.tr("哄它打盹", en: "Tuck Into Nap")
    }

    private func buildPetSubmenuItem() -> NSMenuItem {
        let title = L10n.tr("屋顶萌宠伴侣", en: "Rooftop Pet Companion")
        let rootItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        rootItem.image = NSImage(systemSymbolName: "pawprint", accessibilityDescription: title)
        let submenu = NSMenu(title: title)
        let currentPet = currentPetCompanionProvider?() ?? .defaultStyle

        let toggleItem = NSMenuItem(
            title: L10n.tr("显示屋顶萌宠", en: "Show Rooftop Pet"),
            action: #selector(handleMenuTogglePetEnabled),
            keyEquivalent: ""
        )
        toggleItem.target = self
        toggleItem.state = currentPet.isEnabled ? .on : .off
        submenu.addItem(toggleItem)
        submenu.addItem(.separator())
        appendCompanionItems(to: submenu, currentPet: currentPet)
        if activeCustomPetDefinition == nil && currentPet == .aobaiSleigh {
            submenu.addItem(.separator())
            submenu.addItem(makeAobaiPullModeSubmenu())
        }
        submenu.addItem(.separator())
        submenu.addItem(makePetScaleSubmenu())
        rootItem.submenu = submenu
        return rootItem
    }

    private func makeCompanionSwitchSubmenu(currentPet: ComposerStatusBarPetCompanion) -> NSMenuItem {
        let title = L10n.tr("切换萌宠品种", en: "Switch Pet Companion")
        let root = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        root.image = NSImage(systemSymbolName: "pawprint.fill", accessibilityDescription: title)
        let sub = NSMenu(title: title)
        appendCompanionItems(to: sub, currentPet: currentPet)
        root.submenu = sub
        return root
    }

    private func makePetScaleSubmenu(title: String = L10n.tr("萌宠大小", en: "Pet Size")) -> NSMenuItem {
        let root = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        root.image = NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: title)
        let current = DropletDisplayPreferences.clampStatusBarPetScale(
            currentPetScaleProvider?() ?? DropletDisplayPreferences.defaultStatusBarPetScale
        )
        let sliderConfig = StatusBarScaleSliderConfig(
            title: L10n.tr("拖动预览大小", en: "Drag to Preview"),
            range: .pet,
            initialValue: current,
            isDarkBackdrop: panel.appearance?.name == .darkAqua,
            glassIntensity: currentGlassIntensityProvider?() ?? .clear,
            formatPercent: DropletDisplayPreferences.formatStatusBarPetScalePercent,
            onPreviewChange: { [weak self] val in self?.onSelectPetScale?(val, false) },
            onCommit: { [weak self] val in self?.onSelectPetScale?(val, true) }
        )
        root.submenu = makeScalePresetMenu(
            title: title,
            sliderConfig: sliderConfig,
            presets: DropletDisplayPreferences.statusBarPetScalePresets,
            action: #selector(handleMenuSelectPetScale(_:))
        )
        return root
    }

    private func makeScalePresetMenu(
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

    private var activeCustomPetDefinition: CustomPetDefinition? {
        guard let selectedId = currentCustomPetIdProvider?() else { return nil }
        return (customPetsProvider?() ?? []).first(where: { $0.id == selectedId })
    }

    private func appendCompanionItems(to menu: NSMenu, currentPet: ComposerStatusBarPetCompanion) {
        let activeCustomId = currentCustomPetIdProvider?()
        for companion in ComposerStatusBarPetCompanion.enabledCases {
            let item = NSMenuItem(title: companion.displayTitle, action: #selector(handleMenuSelectPet(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = companion.rawValue
            item.state = (activeCustomId == nil && companion == currentPet) ? .on : .off
            menu.addItem(item)
        }
        let customs = customPetsProvider?() ?? []
        if !customs.isEmpty {
            menu.addItem(.separator())
            for custom in customs {
                let item = NSMenuItem(
                    title: "\(custom.name) · " + L10n.tr("自定义", en: "Custom"),
                    action: #selector(handleMenuSelectCustomPet(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = custom.id
                item.state = (custom.id == activeCustomId) ? .on : .off
                menu.addItem(item)
            }
        }
    }

    private func makeMenuItem(title: String, symbol: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        return item
    }

    @objc func handleMenuToggleDetails() { onToggleDetailsPanel?() }
    @objc func handleMenuRefreshTelemetry() { onRefreshTelemetry?() }
    @objc func handleMenuOpenCustomConfig() { onOpenCustomConfig?() }
    @objc func handleMenuCopyAIPrompt() { onCopyAIPrompt?() }
    @objc func handleMenuHideStatusBar() { onHideStatusBar?() }
    @objc func handleMenuToggleDroplet() { onToggleDroplet?() }
    @objc func handleMenuOpenSettings() { onOpenSettings?() }

    @objc func handleMenuSelectStatusBarScale(_ sender: NSMenuItem) {
        guard let scale = sender.representedObject as? Double else { return }
        onSelectStatusBarScale?(scale, true)
    }
    @objc func handleMenuPetHead() { petInteractionBridge.dispatch(.petHead) }
    @objc func handleMenuFeedTreat() { petInteractionBridge.dispatch(.feedTreat) }
    @objc func handleMenuNapNow() { petInteractionBridge.dispatch(.napNow) }
    @objc func handleMenuRingBellWake() { petInteractionBridge.dispatch(.ringBellWake) }
    @objc func handleMenuSpinBasketball() { petInteractionBridge.dispatch(.spinBasketball) }
    @objc func handleMenuShootBasketball() { petInteractionBridge.dispatch(.shootBasketball) }
    @objc func handleMenuHidePet() { onTogglePetEnabled?(false) }

    @objc func handleMenuTogglePetEnabled() {
        let isEnabled = (currentPetCompanionProvider?() ?? .defaultStyle).isEnabled
        onTogglePetEnabled?(!isEnabled)
    }

    @objc func handleMenuSelectPet(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let companion = ComposerStatusBarPetCompanion(rawValue: raw) else {
            return
        }
        onSelectPetCompanion?(companion)
    }

    @objc func handleMenuSelectCustomPet(_ sender: NSMenuItem) {
        guard let petId = sender.representedObject as? String else { return }
        onSelectCustomPet?(petId)
    }

    @objc func handleMenuSelectPetScale(_ sender: NSMenuItem) {
        guard let scale = sender.representedObject as? Double else { return }
        onSelectPetScale?(scale, true)
    }

    @objc func handleMenuSelectAobaiPullMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let mode = AobaiSleighPullMode(rawValue: raw) else {
            return
        }
        onSelectAobaiPullMode?(mode)
    }
}
