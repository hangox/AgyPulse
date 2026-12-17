import AgyPulseCore
import AppKit

/// CornerPetPanelController 的 `.bottomLeft` 聊天输入框避让探测与无状态条兜底重测扩展
extension CornerPetPanelController {
    /// 在宿主切走或状态清除时重置全部兜底避让探测缓存
    func resetFallbackComposerProbeState() {
        fallbackComposerRecheckTask?.cancel()
        fallbackComposerRecheckTask = nil
        fallbackComposerProbe?.resetCache()
        fallbackComposerProbe = nil
        fallbackComposerFrameCocoa = nil
    }

    /// 因外部窗口完全遮挡或左下角被折叠侧边栏后的输入框占用而静默隐身并停表 0 FPS
    func suspendPanelForObstruction(hostWindowID: Int?, layout: CornerPetSolvedLayout?) {
        engine.interruptCompletedPatrol()
        followAnimator.stop()
        followDebounceTask?.cancel()
        followDebounceTask = nil
        debouncedTransitionHostFrame = nil
        cancelEdgeTransitionAndResetVisual()
        isHostWindowTransitioning = false
        hostTransitionGeneration &+= 1
        hasDeferredHostFrame = false
        if let layout {
            currentLayout = layout
        }
        trackedHostWindowID = hostWindowID
        elevationMode = .attachedNormal
        if panel.level != .normal { panel.level = .normal }
        if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
        if panel.isVisible { panel.orderOut(nil) }
        syncStageRenderingSuspension()
    }

    /// 评估 `.bottomLeft` 宠物是否会与宿主左下角聊天输入框碰撞（优先复用状态条坐标，停用时低频兜底探测）
    func resolveBottomLeftComposerObstruction(
        layout: CornerPetSolvedLayout,
        hostFrame: CGRect,
        tracked: TrackedWindowState,
        forceFallbackProbe: Bool = false
    ) -> Bool {
        guard layout.resolvedEdge == .bottomLeft else {
            resetFallbackComposerProbeState()
            return false
        }
        if let externalFrame = composerFrameProvider?() {
            fallbackComposerProbe?.resetCache()
            fallbackComposerProbe = nil
            fallbackComposerFrameCocoa = nil
            return CornerPetGeometryPlanner.isBottomLeftObstructedByComposer(
                layout: layout,
                composerFrameCocoa: externalFrame,
                hostFrameCocoa: hostFrame
            )
        }
        let hostPID = hostPIDProvider?() ?? 0
        guard tracked.isAccessibilityTrusted, hostPID > 0, let hostWindowID = tracked.hostWindowID else {
            fallbackComposerFrameCocoa = nil
            return false
        }
        let now = ProcessInfo.processInfo.systemUptime
        if forceFallbackProbe || now - lastFallbackComposerProbeUptime >= 0.45 {
            lastFallbackComposerProbeUptime = now
            let probe = fallbackComposerProbe ?? ComposerGeometryProbe(hostProvider: hostProvider)
            fallbackComposerProbe = probe
            let hostQuartz = ScreenCoordinateConverter.cocoaToQuartz(
                rect: hostFrame,
                primaryScreenHeight: WindowGeometryProbe.primaryScreenHeight()
            )
            let snapshot = probe.probe(
                pid: hostPID,
                hostWindowID: hostWindowID,
                hostFrameQuartz: hostQuartz,
                forcePopupCheck: false,
                forceFloatingControlCheck: false,
                isHostActive: tracked.isAntigravityActive
            )
            fallbackComposerFrameCocoa = snapshot?.composerFrameCocoa
        }
        return CornerPetGeometryPlanner.isBottomLeftObstructedByComposer(
            layout: layout,
            composerFrameCocoa: fallbackComposerFrameCocoa,
            hostFrameCocoa: hostFrame
        )
    }

    /// 状态条关闭时响应宿主键鼠交互的 180ms 防抖兜底重测，及时感知侧边栏折叠/展开切换
    func scheduleFallbackBottomLeftRecheckIfNeeded() {
        guard shouldShowPetPanel,
              currentLayout?.resolvedEdge == .bottomLeft || isBottomLeftObstructedByComposer,
              composerFrameProvider?() == nil else {
            return
        }
        fallbackComposerRecheckTask?.cancel()
        fallbackComposerRecheckTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled, let self,
                  self.shouldShowPetPanel,
                  let hostFrame = self.lastTrackedState.hostFrameCocoa,
                  self.composerFrameProvider?() == nil else {
                return
            }
            let visual = self.assetLoader.loadVisual(for: self.preferences.selectedPet)
            let layout = self.solvePetLayout(for: hostFrame, spec: visual.spec)
            let prevObstructed = self.isBottomLeftObstructedByComposer
            let nextObstructed = self.resolveBottomLeftComposerObstruction(
                layout: layout,
                hostFrame: hostFrame,
                tracked: self.lastTrackedState,
                forceFallbackProbe: true
            )
            if prevObstructed != nextObstructed {
                self.applyTrackedWindowState(self.lastTrackedState)
            }
        }
    }
}
