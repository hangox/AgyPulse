import AgyPulseCore
import SwiftUI

/// UnifiedOverlayStageView 转场状态机与单壳融合生长/融化回收扩展
extension UnifiedOverlayStageView {
    func syncPresentation(
        targetKind: UnifiedPresentedOverlayKind?,
        targetRect: CGRect?
    ) {
        let now = ProcessInfo.processInfo.systemUptime
        guard let targetKind, let rect = targetRect, rect.width > 0, rect.height > 0 else {
            beginCollapseIfNeeded()
            return
        }
        let wasMelting = collapseTask != nil
        collapseTask?.cancel()
        collapseTask = nil

        guard let currentKind = presentedKind else {
            if case .fusedPopup(let alert) = targetKind {
                openFusedStage(alert: alert, rect: rect, now: now)
            } else {
                openStage(kind: targetKind, rect: rect, now: now)
            }
            return
        }
        if currentKind != targetKind {
            switchStageKind(from: currentKind, to: targetKind, rect: rect, now: now)
            return
        }
        if case .fusedPopup(let alert) = targetKind {
            updateFusedGeometry(alert: alert, rect: rect, resumeFromMelt: wasMelting)
        } else {
            updateStageGeometry(rect: rect, now: now)
        }
    }

    func openFusedStage(alert: AlertOverlayHostRouter.Alert, rect: CGRect, now: TimeInterval) {
        revealTask?.cancel()
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if !surface.isFusedPopupActive { surface.isFusedPopupActive = true }
            surface.isFusedStageMounted = true
            presentedKind = .fusedPopup(alert)
            frozenRect = rect
            frozenBarRect = surface.barRect
            frozenRecapEntry = (alert == .recap) ? viewModel.unified.recap.visible : nil
            animatedFusedHeight = 0
            fusedContentOpacity = 0
            revealOpacity = 1
            revealOffsetY = 0
            openedUptime = now
        }
        let heightAnim: Animation = reduceMotion
            ? .easeOut(duration: 0.14)
            : .spring(duration: 0.28, bounce: 0.08)
        let opacityAnim: Animation = .easeOut(duration: reduceMotion ? 0.10 : 0.16)
        revealTask = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled, presentedKind == .fusedPopup(alert) else { return }
            let targetHeight = frozenRect.height
            withAnimation(heightAnim) { animatedFusedHeight = targetHeight }
            withAnimation(opacityAnim) { fusedContentOpacity = 1 }
            revealTask = nil
        }
    }

    func updateFusedGeometry(
        alert: AlertOverlayHostRouter.Alert,
        rect: CGRect,
        resumeFromMelt: Bool
    ) {
        if frozenRect != rect { frozenRect = rect }
        if surface.barRect.width > 0 && frozenBarRect != surface.barRect { frozenBarRect = surface.barRect }
        if alert == .recap, let visible = viewModel.unified.recap.visible { frozenRecapEntry = visible }
        if revealTask != nil { return }
        if resumeFromMelt || fusedContentOpacity < 1 {
            withAnimation(.easeOut(duration: reduceMotion ? 0.10 : 0.16)) { fusedContentOpacity = 1 }
        }
        guard abs(animatedFusedHeight - rect.height) > 0.5 else { return }
        let anim: Animation = reduceMotion
            ? .easeInOut(duration: 0.14)
            : .spring(duration: 0.28, bounce: 0.06)
        withAnimation(anim) { animatedFusedHeight = rect.height }
    }

    func openStage(kind: UnifiedPresentedOverlayKind, rect: CGRect, now: TimeInterval) {
        revealTask?.cancel()
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if surface.isFusedPopupActive { surface.isFusedPopupActive = false }
            surface.isFusedStageMounted = false
            presentedKind = kind
            frozenRect = rect
            if case .popup(.recap) = kind { frozenRecapEntry = viewModel.unified.recap.visible }
            animatedHeight = rect.height
            openedUptime = now
            revealOpacity = 0
            revealOffsetY = reduceMotion ? 0 : 8
        }
        let anim: Animation = reduceMotion
            ? .easeOut(duration: 0.14)
            : .spring(duration: 0.24, bounce: 0.06)
        revealTask = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled, presentedKind == kind else { return }
            withAnimation(anim) {
                revealOpacity = 1
                revealOffsetY = 0
            }
            revealTask = nil
        }
    }

    func switchStageKind(
        from previous: UnifiedPresentedOverlayKind,
        to next: UnifiedPresentedOverlayKind,
        rect: CGRect,
        now: TimeInterval
    ) {
        revealTask?.cancel()
        revealTask = nil
        if case .fusedPopup(let nextAlert) = next {
            if previous.isFusedPopup {
                presentedKind = next
                frozenRect = rect
                frozenBarRect = surface.barRect
                frozenRecapEntry = (nextAlert == .recap) ? viewModel.unified.recap.visible : nil
                let anim: Animation = reduceMotion ? .easeInOut(duration: 0.14) : .spring(duration: 0.28, bounce: 0.06)
                withAnimation(anim) {
                    animatedFusedHeight = rect.height
                    fusedContentOpacity = 1
                }
            } else {
                openFusedStage(alert: nextAlert, rect: rect, now: now)
            }
            return
        }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if surface.isFusedPopupActive { surface.isFusedPopupActive = false }
            surface.isFusedStageMounted = false
            animatedFusedHeight = 0
            fusedContentOpacity = 0
            frozenRecapEntry = (next == .popup(.recap)) ? viewModel.unified.recap.visible : nil
            presentedKind = next
            frozenRect = rect
            animatedHeight = rect.height
            openedUptime = now
            revealOpacity = 1
            revealOffsetY = 0
        }
    }

    func updateStageGeometry(rect: CGRect, now: TimeInterval) {
        if frozenRect != rect { frozenRect = rect }
        guard abs(animatedHeight - rect.height) > 0.5 else {
            if revealOpacity < 1 {
                withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(duration: 0.2, bounce: 0.05)) {
                    revealOpacity = 1
                    revealOffsetY = 0
                }
            }
            return
        }
        let isInitialSettle = (now - openedUptime) < 0.08
        if surface.isResizingDrawerHeight || isInitialSettle {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { animatedHeight = rect.height }
        } else {
            let anim: Animation = reduceMotion
                ? .easeInOut(duration: 0.14)
                : .spring(duration: 0.28, bounce: 0.06)
            withAnimation(anim) { animatedHeight = rect.height }
        }
    }

    func beginCollapseIfNeeded() {
        revealTask?.cancel()
        revealTask = nil
        guard let currentKind = presentedKind else {
            reconcileStaleFusedPopupStateIfNeeded()
            return
        }
        guard collapseTask == nil else { return }
        if currentKind.isFusedPopup {
            beginFusedMeltCollapse()
            return
        }
        reconcileStaleFusedPopupStateIfNeeded()
        let duration = reduceMotion ? 0.12 : 0.16
        withAnimation(.easeIn(duration: duration)) {
            revealOpacity = 0
            revealOffsetY = reduceMotion ? 0 : 6
        }
        collapseTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Int((duration + 0.03) * 1000)))
            guard !Task.isCancelled else { return }
            collapseTask = nil
            guard targetKind == nil || surface.overlayRect == nil else { return }
            presentedKind = nil
            frozenRecapEntry = nil
            animatedHeight = 0
        }
    }

    func beginFusedMeltCollapse() {
        let meltDuration = reduceMotion ? 0.14 : 0.22
        let fadeDuration = reduceMotion ? 0.08 : 0.11
        withAnimation(.easeOut(duration: fadeDuration)) {
            fusedContentOpacity = 0
        }
        let heightAnim: Animation = reduceMotion
            ? .easeInOut(duration: meltDuration)
            : .timingCurve(0.32, 0, 0.2, 1, duration: meltDuration)
        withAnimation(heightAnim) {
            animatedFusedHeight = 0
        }
        collapseTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Int((meltDuration + 0.03) * 1000)))
            guard !Task.isCancelled else { return }
            collapseTask = nil
            guard targetKind == nil || surface.overlayRect == nil else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                presentedKind = nil
                frozenRecapEntry = nil
                animatedFusedHeight = 0
                surface.isFusedPopupActive = false
                surface.isFusedStageMounted = false
            }
            surface.controller?.finishFusedPopupCollapse()
        }
    }

    func reconcileStaleFusedPopupStateIfNeeded() {
        guard surface.isFusedPopupActive, surface.popup == nil else { return }
        surface.resetFusedPopupState()
        surface.controller?.finishFusedPopupCollapse()
    }
}
