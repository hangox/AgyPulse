import AgyPulseCore
import AppKit

/// CornerPetPanelController 的左右外侧纯垂直拖拽高度调节扩展
extension CornerPetPanelController {
    func handlePetDrag(screenPointCocoa _: CGPoint, deltaScreenY: CGFloat, isFinished: Bool) {
        guard let hostFrame = latestHostFrame, shouldShowPetPanel else {
            clearDragSnapshot()
            return
        }
        let currentEdge = currentLayout?.resolvedEdge ?? stageView.resolvedDockEdge
        guard currentEdge.isSideEdge else {
            if isFinished {
                clearDragSnapshot()
            } else {
                onPreferencesPreviewChanged?(preferences)
            }
            return
        }

        if !isFinished {
            guard abs(deltaScreenY) > 0.05 else {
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

        let snappedY = dragRawSideNormalizedY.map(CornerPetDragPolicy.snappedSideNormalizedY(forRaw:))
        clearDragSnapshot()
        let nextPrefs = CornerPetDragPolicy.preferencesAfterSideDrag(
            current: preferences,
            edge: currentEdge,
            snappedNormalizedY: snappedY
        )
        preferences = nextPrefs
        let visual = assetLoader.loadVisual(for: nextPrefs.selectedPet)
        snapToLayout(solvePetLayout(for: hostFrame, spec: visual.spec), hostFrame: hostFrame)
        onPreferencesChanged?(nextPrefs)
    }

    func clearDragSnapshot() {
        dragRawSideNormalizedY = nil
    }
}
