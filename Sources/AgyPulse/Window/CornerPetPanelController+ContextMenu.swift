import AgyPulseCore
import AppKit

/// CornerPetPanelController 的右键上下文菜单扩展（切品种 / 切尺寸 / 摸摸头 / 试看巡游 / 哄睡打盹 / 避让开关 / 隐藏）
extension CornerPetPanelController {
    func buildContextMenu() -> NSMenu {
        let menu = NSMenu(title: L10n.tr("窗口萌宠", en: "Corner Pet"))
        appendPetAndSizeItems(to: menu)
        menu.addItem(.separator())
        appendActionAndToggleItems(to: menu)
        return menu
    }

    private func appendPetAndSizeItems(to menu: NSMenu) {
        let allPets = CornerPetAssetLoader.shared.loadManifest().pets
        let builtInPets = allPets.filter { !$0.isCustomSkin }
        let customPets = allPets.filter(\.isCustomSkin)

        for spec in builtInPets {
            let item = makeMenuItem(
                title: spec.localizedDisplayName,
                symbolName: spec.resolvedSymbolName,
                action: #selector(onMenuSelectPet(_:)),
                state: preferences.selectedPet.rawValue == spec.id ? .on : .off
            )
            item.representedObject = spec.id
            menu.addItem(item)
        }

        if !customPets.isEmpty {
            menu.addItem(.separator())
            for spec in customPets {
                let item = makeMenuItem(
                    title: spec.localizedDisplayName,
                    symbolName: spec.resolvedSymbolName,
                    action: #selector(onMenuSelectPet(_:)),
                    state: preferences.selectedPet.rawValue == spec.id ? .on : .off
                )
                item.representedObject = spec.id
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())
        menu.addItem(makeCornerPetSizeSubmenuItem())
        menu.addItem(makeDockPositionSubmenuItem())
    }

    private func makeDockPositionSubmenuItem() -> NSMenuItem {
        let dockSubmenu = NSMenu(title: L10n.tr("停靠位置", en: "Dock Position"))
        for pos in CornerPetDockPosition.allCases {
            let item = makeMenuItem(
                title: pos.displayTitle,
                symbolName: pos.symbolName,
                action: #selector(onMenuSelectDockPosition(_:)),
                state: preferences.dockPosition == pos ? .on : .off
            )
            item.representedObject = pos.rawValue
            dockSubmenu.addItem(item)
        }
        let dockRoot = NSMenuItem(
            title: L10n.tr("停靠：\(preferences.dockPosition.displayTitle)", en: "Dock: \(preferences.dockPosition.displayTitle)"),
            action: nil,
            keyEquivalent: ""
        )
        dockRoot.image = NSImage(systemSymbolName: preferences.dockPosition.symbolName, accessibilityDescription: nil)
        dockRoot.submenu = dockSubmenu
        return dockRoot
    }

    private func makeCornerPetSizeSubmenuItem() -> NSMenuItem {
        let sizeSubmenu = NSMenu(title: L10n.tr("萌宠大小", en: "Pet Size"))
        let sliderConfig = StatusBarScaleSliderConfig(
            title: L10n.tr("拖动预览大小", en: "Drag to Preview"),
            range: .cornerPet,
            initialValue: preferences.effectiveScale,
            isDarkBackdrop: panel.appearance?.name == .darkAqua,
            glassIntensity: currentGlassIntensityProvider?() ?? .clear,
            formatPercent: CornerPetPreferences.formatScalePercent,
            onPreviewChange: { [weak self] val in self?.applyScaleFromMenu(val, persist: false) },
            onCommit: { [weak self] val in self?.applyScaleFromMenu(val, persist: true) }
        )
        sizeSubmenu.addItem(scalePreviewController.makeMenuSliderItem(config: sliderConfig))
        sizeSubmenu.addItem(.separator())

        for preset in CornerPetPreferences.scalePresets {
            let pctText = CornerPetPreferences.formatScalePercent(preset)
            let isDefault = abs(preset - CornerPetPreferences.defaultScale) < 0.001
            let title = isDefault
                ? L10n.tr("\(pctText)（默认）", en: "\(pctText) (Default)")
                : pctText
            let item = makeMenuItem(
                title: title,
                symbolName: "arrow.up.left.and.arrow.down.right",
                action: #selector(onMenuSelectScale(_:)),
                state: abs(preferences.effectiveScale - preset) < 0.01 ? .on : .off
            )
            item.representedObject = preset
            sizeSubmenu.addItem(item)
        }
        let scalePercent = CornerPetPreferences.formatScalePercent(preferences.effectiveScale)
        let sizeTitle = L10n.tr("大小：\(scalePercent)", en: "Size: \(scalePercent)")
        let sizeRoot = NSMenuItem(title: sizeTitle, action: nil, keyEquivalent: "")
        sizeRoot.image = NSImage(systemSymbolName: "aspectratio", accessibilityDescription: nil)
        sizeRoot.submenu = sizeSubmenu
        return sizeRoot
    }

    private func appendActionAndToggleItems(to menu: NSMenu) {
        menu.addItem(
            makeMenuItem(
                title: L10n.tr("摸摸头", en: "Pat Head"),
                symbolName: "hand.wave.fill",
                action: #selector(onMenuPatHead)
            )
        )
        menu.addItem(
            makeMenuItem(
                title: L10n.tr("试看完成庆祝", en: "Preview Celebration"),
                symbolName: "sparkles",
                action: #selector(onMenuPreviewCompletedPatrol)
            )
        )
        menu.addItem(
            makeMenuItem(
                title: engine.isSleeping ? L10n.tr("叫醒它", en: "Wake Up") : L10n.tr("哄睡打盹", en: "Nap Time"),
                symbolName: engine.isSleeping ? "sun.max.fill" : "moon.fill",
                action: #selector(onMenuToggleSleep)
            )
        )

        menu.addItem(.separator())

        menu.addItem(
            makeMenuItem(
                title: L10n.tr("打字互动反馈", en: "Typing Reaction"),
                symbolName: "keyboard",
                action: #selector(onMenuToggleTypingReaction),
                state: preferences.typingReactionEnabled ? .on : .off
            )
        )
        menu.addItem(
            makeMenuItem(
                title: L10n.tr("鼠标靠近缩回避让", en: "Shy Edge Avoidance"),
                symbolName: "eye.trianglebadge.exclamationmark",
                action: #selector(onMenuToggleAvoidance),
                state: preferences.avoidWindowCornerControls ? .on : .off
            )
        )
        appendSettingsAndHideItems(to: menu)
    }

    private func appendSettingsAndHideItems(to menu: NSMenu) {
        let hostName = hostProvider.core.descriptor.displayName
        let isCustomForHost = hasHostCustomOverrideProvider?() ?? false
        menu.addItem(.separator())
        menu.addItem(
            makeMenuItem(
                title: L10n.tr("仅为 \(hostName) 单独配置宠物", en: "Customize Pet for \(hostName) Only"),
                symbolName: isCustomForHost ? "square.split.2x1.fill" : "square.split.2x1",
                action: #selector(onMenuToggleHostCustomOverride),
                state: isCustomForHost ? .on : .off
            )
        )
        menu.addItem(
            makeMenuItem(
                title: L10n.tr("大宠物设置…", en: "Corner Pet Settings…"),
                symbolName: "slider.horizontal.3",
                action: #selector(onMenuOpenSettings)
            )
        )
        let hideTitle = isCustomForHost
            ? L10n.tr("隐藏 \(hostName) 窗口萌宠", en: "Hide \(hostName) Corner Pet")
            : L10n.tr("隐藏窗口萌宠", en: "Hide Corner Pet")
        menu.addItem(
            makeMenuItem(
                title: hideTitle,
                symbolName: "eye.slash",
                action: #selector(onMenuHideCornerPet)
            )
        )
    }

    private func makeMenuItem(
        title: String,
        symbolName: String,
        action: Selector,
        state: NSControl.StateValue = .off
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.state = state
        item.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: title)
        return item
    }

    @objc func onMenuSelectPet(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let kind = CornerPetKind(rawValue: raw) else { return }
        var next = preferences
        next.selectedPet = kind
        updatePreferences(next)
        onPreferencesChanged?(next)
    }

    @objc func onMenuSelectScale(_ sender: NSMenuItem) {
        guard let scale = sender.representedObject as? Double else { return }
        applyScaleFromMenu(scale, persist: true)
    }

    private func applyScaleFromMenu(_ scale: Double, persist: Bool) {
        let clamped = CornerPetPreferences.clampScale(scale)
        var next = preferences
        next.scale = clamped
        next.sizePreset = CornerPetSizePreset.nearest(forScale: clamped)
        updatePreferences(next)
        if persist {
            onPreferencesChanged?(next)
        } else {
            onPreferencesPreviewChanged?(next)
        }
    }

    @objc func onMenuPatHead() {
        engine.triggerPetting()
    }

    @objc func onMenuPreviewCompletedPatrol() {
        engine.triggerCompletedPatrol()
    }

    @objc func onMenuToggleSleep() {
        engine.toggleSleep()
    }

    @objc func onMenuToggleAvoidance() {
        var next = preferences
        next.avoidWindowCornerControls.toggle()
        updatePreferences(next)
        onPreferencesChanged?(next)
    }

    @objc func onMenuToggleTypingReaction() {
        var next = preferences
        next.typingReactionEnabled.toggle()
        updatePreferences(next)
        onPreferencesChanged?(next)
    }

    @objc func onMenuSelectDockPosition(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let position = CornerPetDockPosition(rawValue: raw) else { return }
        var next = preferences
        next.dockPosition = position
        updatePreferences(next)
        onPreferencesChanged?(next)
    }

    @objc func onMenuToggleHostCustomOverride() {
        let isCustom = hasHostCustomOverrideProvider?() ?? false
        onToggleHostCustomOverride?(!isCustom)
    }

    @objc func onMenuOpenSettings() {
        onOpenSettings?()
    }

    @objc func onMenuHideCornerPet() {
        var next = preferences
        next.isEnabled = false
        updatePreferences(next)
        onPreferencesChanged?(next)
    }
}
