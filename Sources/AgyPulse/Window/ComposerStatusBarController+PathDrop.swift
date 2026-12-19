import AgyPulseCore
import AppKit
import Foundation

/// 跨进程 CoreDrag 探测、25ms 按键期主动轮询与状态条接收态运行时状态
struct ComposerExternalDragSessionState {
    var lastConsumedDragChangeCount: Int = NSPasteboard(name: .drag).changeCount
    var checkedDragChangeCount: Int?
    var cachedItems: [ComposerDroppedItem] = []
    var isExternalDragActive = false
    var isTargetingBar = false
    var isTargetingShield = false
    var hoverState: ComposerDropHoverState = .inactive
    var confirmedResetTask: Task<Void, Never>?
    var dragWatchTimer: Timer?
}

/// ComposerStatusBarController 的 1:1 预热护盾双模式路径拖放与无损注入扩展（仅 Antigravity 启用）
extension ComposerStatusBarController {
    private static let dropHitOutsetPt: CGFloat = 6
    private static let nativePassthroughHintOutsetPt: CGFloat = 4
    private static let confirmedBannerDurationNs: UInt64 = 1_400_000_000
    private static let dragWatchIntervalSec: TimeInterval = 0.025

    /// 按宿主能力在初始化阶段绑定 1:1 护盾回调并预先向 WindowServer 注册 CoreDrag
    func installPathDropHandlersIfSupported() {
        guard supportsComposerPathDrop else { return }
        composerDropShieldController.onValidateDrag = { [weak self] pb in
            self?.validateIncomingDrag(from: pb) ?? false
        }
        composerDropShieldController.onDragExited = { [weak self] in
            self?.handleIncomingDragExited()
        }
        composerDropShieldController.onDragEnded = { [weak self] count in
            self?.handleIncomingDragEnded(changeCount: count)
        }
        composerDropShieldController.onPerformDrop = { [weak self] pb in
            self?.handleIncomingDropPerform(from: pb) ?? false
        }
        composerDropShieldController.prewarmIfNeeded()
    }

    /// 鼠标按下瞬间启动 25ms 按键期主动探测（绝不在 mouseDown 提前改写 changeCount 基准）
    func startDragWatchIfNeeded() {
        guard supportsComposerPathDrop, isEnabled, !isManuallyHidden else { return }
        if pathDropState.dragWatchTimer == nil {
            let timer = Timer(timeInterval: Self.dragWatchIntervalSec, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.evaluateExternalDragTick() }
            }
            RunLoop.main.add(timer, forMode: .common)
            pathDropState.dragWatchTimer = timer
        }
        if Self.isLeftMouseButtonCurrentlyPressed {
            evaluateExternalDragTick()
        }
    }

    /// 停止按键期拖拽主动探测定时器
    func stopDragWatchTimer() {
        pathDropState.dragWatchTimer?.invalidate()
        pathDropState.dragWatchTimer = nil
    }

    /// 跨进程 .leftMouseDragged 加速触发：确保轮询表运行并立即执行一次探测
    func handlePathDropMouseDragged() {
        guard supportsComposerPathDrop else { return }
        startDragWatchIfNeeded()
        evaluateExternalDragTick()
    }

    /// 左键松开或按键状态归零时自愈清理外部拖拽会话（覆盖 ESC 取消拖拽场景）
    func endExternalDragTrackingIfNeeded(syncConsumedCount: Bool = true) {
        stopDragWatchTimer()
        guard pathDropState.isExternalDragActive
            || pathDropState.isTargetingBar
            || pathDropState.isTargetingShield else { return }
        if syncConsumedCount {
            pathDropState.lastConsumedDragChangeCount = NSPasteboard(name: .drag).changeCount
        }
        clearDragSessionStateAndHideShield()
        if isTransientHoverState(pathDropState.hoverState) {
            publishDropHoverState(.inactive)
        }
        syncMousePassthrough(at: NSEvent.mouseLocation)
    }

    /// 清理路径拖拽状态、护盾与确认定时器（隐藏/切换模式/销毁状态条时调用）
    func resetPathDropState() {
        stopDragWatchTimer()
        cancelConfirmedResetTimer()
        pathDropState.lastConsumedDragChangeCount = NSPasteboard(name: .drag).changeCount
        clearDragSessionStateAndHideShield()
        if pathDropState.hoverState != .inactive {
            publishDropHoverState(.inactive)
        }
    }

    /// 按智能分流计划异步执行图片预览粘贴与纯文本路径注入，成功后展示确认反馈
    func performComposerPathInjection(items: [ComposerDroppedItem], forcePathOnly: Bool = false) {
        guard supportsComposerPathDrop, !items.isEmpty, trackedHostPID > 0,
              let hostWindowID = lastTrackedState.hostWindowID,
              let hostFrame = stableHostFrameCocoa ?? lastTrackedState.hostFrameCocoa else { return }
        let plan = ComposerDropImageClassifier.buildRoutingPlan(for: items, forcePathOnly: forcePathOnly)
        guard !plan.isEmpty else { return }
        let target = ComposerPathInjectionTarget(
            pid: trackedHostPID, hostWindowID: hostWindowID, hostFrameCocoa: hostFrame, probe: geometryProbe
        )
        Task { @MainActor [weak self] in
            let inserted = await ComposerPathInjector.inject(plan: plan, target: target)
            guard let self, inserted else { return }
            self.presentDropConfirmedFeedback(for: plan, sourceItems: items)
            self.boostHotTracking(duration: 0.9)
            self.scheduleCoalescedReprobe(forceRebind: false)
        }
    }

    /// 计算当前胶囊拖拽接收热区（即使处于裂开态也覆盖完整胶囊条带）
    func dropTargetRectInPanel(for layout: ComposerStatusBarLayout) -> CGRect {
        layout.barRectInPanel.insetBy(dx: -Self.dropHitOutsetPt, dy: -Self.dropHitOutsetPt)
    }
}

private extension ComposerStatusBarController {
    var isDarkBackdrop: Bool { panel.appearance?.name == .darkAqua }

    var nativePassthroughHintText: String {
        L10n.tr("松手走 Antigravity 原生拖放", en: "Drop for Native Antigravity Upload")
    }

    /// 核心 25ms 探测循环：外部文件拖拽一旦启动立即 Pre-arm 1:1 护盾，不检查主 panel.isVisible
    func evaluateExternalDragTick() {
        guard Self.isLeftMouseButtonCurrentlyPressed else {
            stopDragWatchTimer()
            endExternalDragTrackingIfNeeded(syncConsumedCount: true)
            return
        }
        guard supportsComposerPathDrop, isEnabled, !isManuallyHidden,
              lastTrackedState.shouldShowOverlay, !isHostWindowTransitioning,
              !isRelocatingForComposerJump, trackedHostPID > 0 else { return }
        let dragPB = NSPasteboard(name: .drag)
        let currentCount = dragPB.changeCount
        guard currentCount != pathDropState.lastConsumedDragChangeCount else { return }
        let items = cachedOrExtractDragItems(from: dragPB, changeCount: currentCount)
        guard !items.isEmpty else {
            pathDropState.lastConsumedDragChangeCount = currentCount
            if pathDropState.isExternalDragActive { clearActiveDragPresentation() }
            return
        }
        pathDropState.isExternalDragActive = true
        if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
        let point = NSEvent.mouseLocation
        let forcePathOnly = NSEvent.modifierFlags.contains(.option)
        if isSwapComposerDropActive {
            routeSwappedModeDrag(at: point, items: items, forcePathOnly: forcePathOnly)
        } else {
            routeDefaultModeDrag(at: point, items: items, forcePathOnly: forcePathOnly)
        }
    }

    /// 互换模式：始终保持输入框 1:1 护盾 Pre-arm 待命；指针滑到状态条则提示穿透走原生
    func routeSwappedModeDrag(at screenPoint: CGPoint, items: [ComposerDroppedItem], forcePathOnly: Bool) {
        guard let composerFrame = resolveActiveComposerFrameCocoa() else {
            clearActiveDragPresentation()
            return
        }
        let shieldFrame = swappedComposerShieldFrame(for: composerFrame)
        let hitsBar = isPointerHittingBarForNativePassthrough(at: screenPoint)
        let hitsShield = !hitsBar && shieldFrame.contains(screenPoint)
            && !(isPointOccludedProvider?(screenPoint) ?? false)
        pathDropState.isTargetingBar = false
        pathDropState.isTargetingShield = hitsShield
        let hoverSummary = hitsShield ? makeLivePreviewSummary(for: items, forcePathOnly: forcePathOnly) : nil
        presentSwappedModeShield(frame: shieldFrame, hoverSummary: hoverSummary, hitsBar: hitsBar)
    }

    func presentSwappedModeShield(
        frame: CGRect,
        hoverSummary: ComposerDropPreviewSummary?,
        hitsBar: Bool
    ) {
        let elevation = resolveShieldElevation(for: frame)
        if let summary = hoverSummary {
            dismissDrawerIfExpanded(reason: .outsideMouseDown)
            cancelConfirmedResetTimer()
            composerDropShieldController.presentAndArm(
                frameCocoa: frame, isDark: isDarkBackdrop,
                style: .composerCard(isHovered: true, title: summary.primaryLabel, detail: summary.detailLabel),
                elevationMode: elevation, hostWindowID: lastTrackedState.hostWindowID
            )
            publishDropHoverState(.hovering(summary))
            return
        }
        composerDropShieldController.presentAndArm(
            frameCocoa: frame, isDark: isDarkBackdrop,
            style: .composerCard(
                isHovered: false,
                title: L10n.tr("拖入此处智能添入", en: "Drop Here for Smart Routing"),
                detail: L10n.tr("小图预览 · 大文件/目录填路径", en: "Thumbnails or Paths")
            ),
            elevationMode: elevation, hostWindowID: lastTrackedState.hostWindowID
        )
        if hitsBar {
            cancelConfirmedResetTimer()
            publishDropHoverState(.nativePassthroughHint(nativePassthroughHintText))
        } else if isTransientHoverState(pathDropState.hoverState) {
            publishDropHoverState(.inactive)
        }
    }

    func isPointerHittingBarForNativePassthrough(at screenPoint: CGPoint) -> Bool {
        guard panel.isVisible, let layout = currentLayout else { return false }
        let barZone = barScreenRect(for: layout).insetBy(
            dx: -Self.nativePassthroughHintOutsetPt, dy: -Self.nativePassthroughHintOutsetPt
        )
        return barZone.contains(screenPoint) && !(isPointOccludedProvider?(screenPoint) ?? false)
    }

    /// 默认模式：状态条 492pt 主包络保持穿透，改由 1:1 状态条胶囊护盾 Pre-arm 接管拖拽
    func routeDefaultModeDrag(at screenPoint: CGPoint, items: [ComposerDroppedItem], forcePathOnly: Bool) {
        guard panel.isVisible, !isHiddenByPopup, let layout = currentLayout else {
            clearActiveDragPresentation()
            return
        }
        let barShieldFrame = dropTargetRectInPanel(for: layout).offsetBy(dx: panel.frame.minX, dy: panel.frame.minY)
        let elevation = resolveShieldElevation(for: barShieldFrame)
        let hitsBar = barShieldFrame.contains(screenPoint) && !(isPointOccludedProvider?(screenPoint) ?? false)
        pathDropState.isTargetingShield = false
        pathDropState.isTargetingBar = hitsBar
        composerDropShieldController.presentAndArm(
            frameCocoa: barShieldFrame, isDark: isDarkBackdrop,
            style: .statusBarCapsule(isHovered: hitsBar),
            elevationMode: elevation, hostWindowID: lastTrackedState.hostWindowID
        )
        if hitsBar {
            dismissDrawerIfExpanded(reason: .outsideMouseDown)
            cancelConfirmedResetTimer()
            publishDropHoverState(.hovering(makeLivePreviewSummary(for: items, forcePathOnly: forcePathOnly)))
        } else if isTransientHoverState(pathDropState.hoverState) {
            publishDropHoverState(.inactive)
        }
    }

    func resolveActiveComposerFrameCocoa() -> CGRect? {
        if let cached = lastComposerFrameCocoa { return cached }
        guard let hostWindowID = lastTrackedState.hostWindowID,
              let hostFrame = stableHostFrameCocoa ?? lastTrackedState.hostFrameCocoa else { return nil }
        let hostQuartz = ScreenCoordinateConverter.cocoaToQuartz(
            rect: hostFrame, primaryScreenHeight: WindowGeometryProbe.primaryScreenHeight()
        )
        guard let snapshot = geometryProbe.probe(
            pid: trackedHostPID, hostWindowID: hostWindowID, hostFrameQuartz: hostQuartz,
            forceRebind: false, isHostActive: lastTrackedState.isAntigravityActive, expectedBarHeight: preferredBarHeight
        ) else { return nil }
        lastComposerFrameCocoa = snapshot.composerFrameCocoa
        return snapshot.composerFrameCocoa
    }

    func swappedComposerShieldFrame(for composerFrame: CGRect) -> CGRect {
        var rect = composerFrame.insetBy(dx: -8, dy: -6)
        if panel.isVisible, let layout = currentLayout {
            let maxTop = barScreenRect(for: layout).minY - 2
            if rect.maxY > maxTop { rect.size.height = max(24, maxTop - rect.minY) }
        }
        return rect
    }

    func resolveShieldElevation(for frameCocoa: CGRect) -> CompanionWindowElevationMode {
        (isRectOccludedBeforeHostProvider?(frameCocoa, 0.01, 2.0) == true) ? .attachedNormal : .elevatedAboveActiveHost
    }

    func clearActiveDragPresentation() {
        pathDropState.isTargetingBar = false
        pathDropState.isTargetingShield = false
        composerDropShieldController.disarmAndHide()
        if isTransientHoverState(pathDropState.hoverState) { publishDropHoverState(.inactive) }
    }

    func clearDragSessionStateAndHideShield() {
        pathDropState.checkedDragChangeCount = nil
        pathDropState.cachedItems = []
        pathDropState.isExternalDragActive = false
        pathDropState.isTargetingBar = false
        pathDropState.isTargetingShield = false
        composerDropShieldController.disarmAndHide()
    }

    func isTransientHoverState(_ state: ComposerDropHoverState) -> Bool {
        if case .hovering = state { return true }
        if case .nativePassthroughHint = state { return true }
        return false
    }

    func barScreenRect(for layout: ComposerStatusBarLayout) -> CGRect {
        layout.barRectInPanel.offsetBy(dx: panel.frame.minX, dy: panel.frame.minY)
    }

    func cancelConfirmedResetTimer() {
        pathDropState.confirmedResetTask?.cancel()
        pathDropState.confirmedResetTask = nil
    }

    func cachedOrExtractDragItems(from pasteboard: NSPasteboard, changeCount: Int) -> [ComposerDroppedItem] {
        if pathDropState.checkedDragChangeCount == changeCount { return pathDropState.cachedItems }
        let items = ComposerPasteboardPathExtractor.extractItems(from: pasteboard)
        pathDropState.checkedDragChangeCount = changeCount
        pathDropState.cachedItems = items
        return items
    }

    func makeLivePreviewSummary(for items: [ComposerDroppedItem], forcePathOnly: Bool) -> ComposerDropPreviewSummary {
        let plan = ComposerDropImageClassifier.buildRoutingPlan(for: items, forcePathOnly: forcePathOnly)
        return ComposerDropImageClassifier.makeHoverPreviewSummary(for: plan, sourceItems: items)
    }

    func validateIncomingDrag(from pasteboard: NSPasteboard) -> Bool {
        guard supportsComposerPathDrop else { return false }
        let items = cachedOrExtractDragItems(from: pasteboard, changeCount: pasteboard.changeCount)
        guard !items.isEmpty else { return false }
        pathDropState.isExternalDragActive = true
        if isSwapComposerDropActive {
            pathDropState.isTargetingShield = true
        } else {
            pathDropState.isTargetingBar = true
        }
        publishDropHoverState(.hovering(makeLivePreviewSummary(for: items, forcePathOnly: NSEvent.modifierFlags.contains(.option))))
        return true
    }

    func handleIncomingDragExited() {
        // 保持预热护盾窗不卸载，交由 25ms 探测函数按新坐标切换待命框或状态条原生提示
        evaluateExternalDragTick()
    }

    func handleIncomingDragEnded(changeCount: Int) {
        stopDragWatchTimer()
        pathDropState.lastConsumedDragChangeCount = max(changeCount, NSPasteboard(name: .drag).changeCount)
        endExternalDragTrackingIfNeeded(syncConsumedCount: false)
    }

    func handleIncomingDropPerform(from pasteboard: NSPasteboard) -> Bool {
        stopDragWatchTimer()
        guard supportsComposerPathDrop else {
            endExternalDragTrackingIfNeeded(syncConsumedCount: false)
            return false
        }
        let items = ComposerPasteboardPathExtractor.extractItems(from: pasteboard)
        let forcePathOnly = NSEvent.modifierFlags.contains(.option)
        pathDropState.lastConsumedDragChangeCount = max(pasteboard.changeCount, NSPasteboard(name: .drag).changeCount)
        endExternalDragTrackingIfNeeded(syncConsumedCount: false)
        guard !items.isEmpty else { return false }
        performComposerPathInjection(items: items, forcePathOnly: forcePathOnly)
        return true
    }

    func presentDropConfirmedFeedback(for plan: ComposerDropRoutingPlan, sourceItems: [ComposerDroppedItem]) {
        cancelConfirmedResetTimer()
        publishDropHoverState(.confirmed(ComposerDropImageClassifier.makeConfirmedText(for: plan, sourceItems: sourceItems)))
        let delayNs = Self.confirmedBannerDurationNs
        pathDropState.confirmedResetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled, let self else { return }
            self.pathDropState.confirmedResetTask = nil
            if case .confirmed = self.pathDropState.hoverState { self.publishDropHoverState(.inactive) }
        }
    }

    func publishDropHoverState(_ nextState: ComposerDropHoverState) {
        guard pathDropState.hoverState != nextState else { return }
        pathDropState.hoverState = nextState
        onDropHoverStateChanged?(nextState)
    }
}
