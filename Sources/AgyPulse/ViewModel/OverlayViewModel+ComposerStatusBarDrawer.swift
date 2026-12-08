import AgyPulseCore
import SwiftUI

/// 状态条一体式展开抽屉经宿主/屏幕安全钳制后的实时高度规格
public struct ComposerStatusBarDrawerResolvedMetrics: Equatable, Sendable {
    public var expandedHeight: CGFloat
    public var needsScrollFallback: Bool

    public init(expandedHeight: CGFloat, needsScrollFallback: Bool) {
        self.expandedHeight = expandedHeight
        self.needsScrollFallback = needsScrollFallback
    }
}

/// OverlayViewModel 的状态条一体式抽屉状态控制、多窗池协同与高度求解扩展
extension OverlayViewModel {
    func bindStatusBarDrawerCallbacks(
        to controller: ComposerStatusBarController,
        hostWindowID: Int
    ) {
        controller.onToggleDrawer = { [weak self] in
            self?.toggleStatusBarDrawer(forHostWindowID: hostWindowID)
        }
        controller.onDrawerDismissRequested = { [weak self] _ in
            self?.dismissStatusBarDrawer(forHostWindowID: hostWindowID)
        }
        controller.onDrawerMetricsChanged = { [weak self] height, needsScroll in
            self?.updateStatusBarDrawerMetrics(
                forHostWindowID: hostWindowID,
                expandedHeight: height,
                needsScrollFallback: needsScroll
            )
        }
    }

    /// 单击输入框顶部状态条左键原地切换一体式液态玻璃抽屉展开/收起
    public func toggleStatusBarDrawer(forHostWindowID hostWindowID: Int? = nil) {
        setManuallyHidden(false)
        guard let targetHostID = hostWindowID ?? trackedWindow.hostWindowID else { return }
        if expandedDrawerHostWindowID == targetHostID {
            dismissStatusBarDrawer(forHostWindowID: targetHostID)
            return
        }
        dismissAllStatusBarDrawers()
        collapseOtherDropletPanels(exceptHostID: -1)
        if stateMachine.isExpanded {
            collapsePanel()
        }
        activeInteractiveHostWindowID = targetHostID
        refreshComposerStatusBarDisplayModel(forHostWindowID: targetHostID)
        expandedDrawerHostWindowID = targetHostID
        composerStatusBarControllers[targetHostID]?.setDrawerExpanded(true)
    }

    /// 收起指定宿主窗口的状态条展开抽屉
    public func dismissStatusBarDrawer(forHostWindowID hostWindowID: Int) {
        if expandedDrawerHostWindowID == hostWindowID {
            expandedDrawerHostWindowID = nil
        }
        composerStatusBarControllers[hostWindowID]?.setDrawerExpanded(false)
    }

    /// 收起全池所有宿主窗口的状态条展开抽屉
    public func dismissAllStatusBarDrawers() {
        expandedDrawerHostWindowID = nil
        for controller in composerStatusBarControllers.values {
            controller.setDrawerExpanded(false)
        }
    }

    func updateStatusBarDrawerMetrics(
        forHostWindowID hostWindowID: Int,
        expandedHeight: CGFloat,
        needsScrollFallback: Bool
    ) {
        let next = ComposerStatusBarDrawerResolvedMetrics(
            expandedHeight: expandedHeight,
            needsScrollFallback: needsScrollFallback
        )
        if composerStatusBarDrawerMetricsByHost[hostWindowID] != next {
            composerStatusBarDrawerMetricsByHost[hostWindowID] = next
        }
    }

    func statusBarDrawerModel(forHostWindowID hostWindowID: Int?) -> ComposerStatusBarDrawerModel {
        if let hostWindowID, let cached = composerStatusBarDrawerModelsByHost[hostWindowID] {
            return cached
        }
        return ComposerStatusBarDrawerEvaluator.evaluate(
            snapshot: snapshot(forHostWindowID: hostWindowID),
            preferences: dropletPreferences
        )
    }

    func isStatusBarDrawerExpanded(forHostWindowID hostWindowID: Int?) -> Bool {
        guard let expandedID = expandedDrawerHostWindowID else { return false }
        let targetID = hostWindowID ?? trackedWindow.hostWindowID
        return targetID != nil && targetID == expandedID
    }

    func statusBarDrawerMetrics(
        forHostWindowID hostWindowID: Int?,
        hasDiagnostics: Bool,
        barHeight: CGFloat,
        uiScale: CGFloat
    ) -> ComposerStatusBarDrawerResolvedMetrics {
        if let hostWindowID, let cached = composerStatusBarDrawerMetricsByHost[hostWindowID] {
            return cached
        }
        let fallbackHeight = ComposerStatusBarDrawerLayoutPlanner.idealTotalHeight(
            hasDiagnostics: hasDiagnostics,
            barHeight: barHeight,
            uiScale: uiScale
        )
        return ComposerStatusBarDrawerResolvedMetrics(
            expandedHeight: fallbackHeight,
            needsScrollFallback: false
        )
    }

    func syncSingleHostStatusBarAndDrawer(
        hostID: Int,
        petRoofHeight: CGFloat,
        extraTop: CGFloat
    ) {
        let nextState = evaluateStatusBarViewState(forHostWindowID: hostID)
        let nextDrawerModel = ComposerStatusBarDrawerEvaluator.evaluate(
            snapshot: snapshot(forHostWindowID: hostID),
            preferences: dropletPreferences
        )
        if composerStatusBarDrawerModelsByHost[hostID] != nextDrawerModel {
            composerStatusBarDrawerModelsByHost[hostID] = nextDrawerModel
        }
        if composerStatusBarStatesByHost[hostID] != nextState {
            composerStatusBarStatesByHost[hostID] = nextState
            composerStatusBarControllers[hostID]?.refreshSplitInteractiveRectsIfNeeded()
        }
        if hostID == trackedWindow.hostWindowID, composerStatusBarState != nextState {
            composerStatusBarState = nextState
        }
        composerStatusBarControllers[hostID]?.updateDrawerLayoutParameters(
            hasDiagnostics: nextDrawerModel.hasDiagnostics,
            uiScale: nextState.displayModel.style.uiScale,
            petRoofHeight: petRoofHeight
        )
        composerStatusBarControllers[hostID]?.updatePreferredMetrics(
            barHeight: nextState.displayModel.computedBarHeight,
            maxBarWidth: nextState.displayModel.style.maxWidth,
            extraTopBleed: extraTop
        )
    }
}
