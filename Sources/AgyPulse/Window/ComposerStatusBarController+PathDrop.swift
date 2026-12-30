import AgyPulseCore
import AppKit

private struct ClipboardPaths {
    let changeCount: Int
    let items: [ComposerDroppedItem]
}

extension ComposerStatusBarController {
    func installPathDropHandlersIfSupported() {
        guard supportsComposerPathDrop else { return }
        dropReceiver = ComposerStatusBarDropReceiverController(owner: self)
    }

    var dropFrame: CGRect? {
        guard !surface.compact, isEnabled, !isManuallyHidden, panel.isVisible, panel.alphaValue > 0, !isFadingOutForTransition,
              !isHostWindowTransitioning, !isHiddenByPopup, !isRelocatingForComposerJump,
              !isAnimatingRevealFadeIn, !revealAnimator.isAnimating,
              let layout = currentLayout, layout.splitGap == nil, !layout.barFrameCocoa.isEmpty else { return nil }
        return layout.barFrameCocoa
    }

    func syncDropReceiver(reorder: Bool = false) {
        guard let dropReceiver else { return }
        guard let frame = dropFrame else {
            dropReceiver.hide()
            return
        }
        dropReceiver.sync(frame: frame, below: panel, reorder: reorder)
    }

    func resetPathDropState() {
        dropReceiver?.hide()
        if dropFeedbackTask != nil { setDropHover(.inactive) }
    }

    func setDropHover(_ state: ComposerDropHoverState) {
        dropFeedbackTask?.cancel()
        dropFeedbackTask = nil
        onDropHoverStateChanged?(state)
    }

    private func showPathFeedback(_ message: String, notice: Bool = false) {
        setDropHover(notice ? .notice(message) : .confirmed(message))
        dropFeedbackTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.4))
            guard !Task.isCancelled else { return }
            self?.setDropHover(.inactive)
        }
    }

    func performComposerPathInjection(_ items: [ComposerDroppedItem], expectedVersion: Int? = nil) {
        guard supportsComposerPathDrop, !items.isEmpty else { return }
        let target = ComposerPathInjectionTarget(
            pid: trackedHostPID, hostWindowID: lastTrackedState.hostWindowID ?? 0,
            hostFrameCocoa: stableHostFrameCocoa ?? lastTrackedState.hostFrameCocoa ?? .zero,
            probe: ComposerGeometryProbe(hostProvider: hostProvider)
        )
        Task { [weak self] in
            let result = await ComposerPathInjector.inject(items: items, target: target, expectedVersion: expectedVersion)
            guard let self, self.dropReceiver != nil else { return }
            switch result {
            case let .inserted(count):
                self.showPathFeedback(L10n.tr("已添入 \(count) 个路径", en: "Inserted \(count) paths"))
                self.boostHotTracking(duration: 0.9)
                self.scheduleCoalescedReprobe(forceRebind: false)
            case let .copiedFallback(count):
                self.showPathFeedback(L10n.tr("已复制 \(count) 个路径，在输入框按 ⌘V 粘贴", en: "Copied \(count) paths. Press ⌘V in the composer"))
            case .failed:
                self.showPathFeedback(L10n.tr("路径复制失败，请重试", en: "Could not copy paths. Try again"), notice: true)
            }
        }
    }

    func appendPathMenuItems(to menu: NSMenu) {
        guard supportsComposerPathDrop else { return }
        let board = NSPasteboard.general
        let version = board.changeCount
        let items = ComposerPasteboardPathExtractor.extractItems(from: board)
        if !items.isEmpty, version == board.changeCount {
            let item = makeMenuItem(
                title: L10n.tr("添入剪贴板中的 \(items.count) 个文件路径", en: "Insert \(items.count) file paths from clipboard"),
                symbol: "doc.on.clipboard", action: #selector(insertClipboardPaths(_:))
            )
            item.representedObject = ClipboardPaths(changeCount: version, items: items)
            menu.addItem(item)
        }
        menu.addItem(makeMenuItem(
            title: L10n.tr("选择文件并添入路径…", en: "Choose files and insert paths…"),
            symbol: "folder", action: #selector(choosePaths)
        ))
        menu.addItem(.separator())
    }

    @objc private func insertClipboardPaths(_ sender: NSMenuItem) {
        guard let snapshot = sender.representedObject as? ClipboardPaths,
              NSPasteboard.general.changeCount == snapshot.changeCount else {
            showPathFeedback(L10n.tr("剪贴板已更新，请重新打开菜单", en: "Clipboard changed. Reopen the menu"), notice: true)
            return
        }
        performComposerPathInjection(snapshot.items, expectedVersion: snapshot.changeCount)
    }

    @objc private func choosePaths() {
        let picker = NSOpenPanel()
        picker.allowsMultipleSelection = true
        picker.canChooseFiles = true
        picker.canChooseDirectories = true
        picker.begin { [weak self] response in
            guard response == .OK else { return }
            self?.performComposerPathInjection(ComposerPasteboardPathExtractor.resolve(picker.urls))
        }
    }
}
