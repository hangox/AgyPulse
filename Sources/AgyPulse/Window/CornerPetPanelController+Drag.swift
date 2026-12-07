import AgyPulseCore
import AppKit

/// CornerPetPanelController 的桌面宠物沿边垂向拖拽与跨边吸附停靠扩展
extension CornerPetPanelController {
    func handlePetDrag(screenPointCocoa: CGPoint, deltaScreenY: CGFloat, isFinished: Bool) {
        guard let hostFrame = latestHostFrame, shouldShowPetPanel else {
            clearDragSnapshot()
            return
        }
        let currentEdge = currentLayout?.resolvedEdge ?? stageView.resolvedDockEdge
        if !isFinished {
            captureDragOriginIfNeeded(for: currentEdge)
            guard currentEdge.isSideEdge, abs(deltaScreenY) > 0.05 else {
                onPreferencesPreviewChanged?(preferences)
                return
            }
            let track = CornerPetGeometryPlanner.sideEdgeVerticalTrack(hostFrameCocoa: hostFrame, edge: currentEdge)
            let baseRaw = dragRawSideNormalizedY ?? preferences.effectiveNormalizedY(for: currentEdge)
            let nextRaw = CornerPetDragPolicy.nextRawNormalizedY(
                currentRawNormalizedY: baseRaw,
                deltaScreenY: deltaScreenY,
                track: track
            )
            dragRawSideNormalizedY = nextRaw
            preferences.setNormalizedY(CornerPetDragPolicy.snappedSideNormalizedY(forRaw: nextRaw), for: currentEdge)
            let visual = assetLoader.loadVisual(for: preferences.selectedPet)
            snapToLayout(solvePetLayout(for: hostFrame, spec: visual.spec), hostFrame: hostFrame)
            onPreferencesPreviewChanged?(preferences)
            return
        }
        finishPetDrag(at: screenPointCocoa, hostFrame: hostFrame, currentEdge: currentEdge)
    }

    func clearDragSnapshot() {
        dragRawSideNormalizedY = nil
        dragSourceEdge = nil
        dragOriginSideNormalizedY = nil
    }

    private func captureDragOriginIfNeeded(for currentEdge: CornerPetResolvedDockEdge) {
        guard dragSourceEdge == nil else { return }
        dragSourceEdge = currentEdge
        dragOriginSideNormalizedY = currentEdge.isSideEdge ? preferences.effectiveNormalizedY(for: currentEdge) : nil
    }

    private func finishPetDrag(at screenPointCocoa: CGPoint, hostFrame: CGRect, currentEdge: CornerPetResolvedDockEdge) {
        let sameEdgeSnapped = dragRawSideNormalizedY.map(CornerPetDragPolicy.snappedSideNormalizedY(forRaw:))
        let originEdge = dragSourceEdge ?? currentEdge
        let originSideY = dragOriginSideNormalizedY
        clearDragSnapshot()

        let visual = assetLoader.loadVisual(for: preferences.selectedPet)
        let topAvailable = resolveTopEdgeAvailability(hostFrame: hostFrame, spec: visual.spec)
        let targetEdge = CornerPetDragPolicy.resolveDropTarget(CornerPetDragDropContext(
            dropPointCocoa: screenPointCocoa,
            hostFrameCocoa: hostFrame,
            currentEdge: originEdge,
            topEdgeAvailable: topAvailable
        ))
        let targetSideY = resolveDropTargetSideY(
            screenPointCocoa: screenPointCocoa,
            hostFrame: hostFrame,
            originEdge: originEdge,
            targetEdge: targetEdge,
            sameEdgeSnapped: sameEdgeSnapped
        )
        let nextPrefs = CornerPetDragPolicy.preferencesAfterDrop(
            current: preferences,
            origin: CornerPetDragOriginState(edge: originEdge, sideNormalizedY: originSideY),
            target: CornerPetDragDropTargetState(
                edge: targetEdge,
                sideNormalizedY: targetSideY,
                topEdgeAvailable: topAvailable
            )
        )
        preferences = nextPrefs
        let targetLayout = solvePetLayout(for: hostFrame, spec: visual.spec)
        if targetEdge != originEdge {
            animateToLayout(targetLayout, hostFrame: hostFrame)
        } else {
            snapToLayout(targetLayout, hostFrame: hostFrame)
        }
        onPreferencesChanged?(nextPrefs)
    }

    private func resolveTopEdgeAvailability(hostFrame: CGRect, spec: CornerPetRigSpec) -> Bool {
        let visibleScreen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: hostFrame.midX, y: hostFrame.midY)) }?.visibleFrame
            ?? NSScreen.main?.visibleFrame
        let baseH = (CGFloat(spec.baseHeightPt) * CGFloat(preferences.effectiveScale)).rounded()
        return CornerPetGeometryPlanner.isTopEdgeAvailable(
            hostFrameCocoa: hostFrame,
            baseHeightPt: baseH,
            visibleScreenFrame: visibleScreen
        )
    }

    private func resolveDropTargetSideY(
        screenPointCocoa: CGPoint,
        hostFrame: CGRect,
        originEdge: CornerPetResolvedDockEdge,
        targetEdge: CornerPetResolvedDockEdge,
        sameEdgeSnapped: Double?
    ) -> Double? {
        guard targetEdge.isSideEdge else { return nil }
        if targetEdge == originEdge {
            return sameEdgeSnapped
        }
        let targetTrack = CornerPetGeometryPlanner.sideEdgeVerticalTrack(hostFrameCocoa: hostFrame, edge: targetEdge)
        return CornerPetDragPolicy.snappedNormalizedY(forScreenPointY: screenPointCocoa.y, track: targetTrack)
    }
}
