import AgyPulseCore
import AppKit
import QuartzCore

/// CornerPetStageView 的像素级命中检测与精灵归一化坐标换算扩展
extension CornerPetStageView {
    /// 将视图局部坐标换算为当前活跃精灵图的顶左上归一化坐标（支持侧边旋转、多态偏移与水平镜像）
    public func normalizedArtworkPoint(fromLocalPoint localPoint: CGPoint) -> CGPoint? {
        let stageSize = unrotatedStageSize
        guard stageSize.width > 1, stageSize.height > 1 else { return nil }
        let stageLocal = unrotatedStagePoint(fromLocalPoint: localPoint)
        if isUsingDedicatedSidePeek {
            let slideX = dedicatedSidePeekSlideX(for: lastSnapshot, width: stageSize.width)
            let nx = (stageLocal.x - slideX) / stageSize.width
            let ny = stageLocal.y / stageSize.height
            guard nx >= 0, nx <= 1, ny >= 0, ny <= 1 else { return nil }
            return CGPoint(x: nx, y: ny)
        }
        if visual.spec.multiState != nil {
            let ref = currentSpriteFrame.width > 1 ? currentSpriteFrame : CGRect(origin: .zero, size: stageSize)
            let verticalShift = usesTopHalfHeadLayeredMode(for: lastSnapshot, spec: visual.spec)
                ? halfHeadVerticalDeltaY(for: lastSnapshot, spec: visual.spec)
                : CGFloat(lastSnapshot.peekSinkNormalizedY) * (stageSize.height * 0.82)
            var nx = (stageLocal.x - ref.minX) / ref.width
            if lastSnapshot.horizontalFlip {
                nx = 1.0 - nx
            }
            let ny = (stageLocal.y - verticalShift - ref.minY) / ref.height
            guard nx >= 0, nx <= 1, ny >= 0, ny <= 1 else { return nil }
            return CGPoint(x: nx, y: ny)
        }

        let verticalShift = CGFloat(lastSnapshot.peekSinkNormalizedY + lastSnapshot.bounceOffsetNormalizedY)
        let nx = stageLocal.x / stageSize.width
        let ny = (stageLocal.y / stageSize.height) - verticalShift
        guard nx >= 0, nx <= 1, ny >= 0, ny <= 1 else { return nil }
        return CGPoint(x: nx, y: ny)
    }

    func isHitInTopHalfHeadMode(localPoint: CGPoint) -> Bool {
        let stageLocal = unrotatedStagePoint(fromLocalPoint: localPoint)
        let isShyRetracting = lastSnapshot.behaviorState == .peeking
            || lastSnapshot.peekSinkNormalizedY > 0.08
            || (resolvedDockEdge.isSideEdge && lastSnapshot.wallRetractProgress > 0.55)
        let hitsLeftPaw = isPointInForegroundPawLayer(stageLocal, layer: layerRig.pawLeftLayer, minX: 0.14, maxX: 0.46)
        let hitsRightPaw = isPointInForegroundPawLayer(stageLocal, layer: layerRig.pawRightLayer, minX: 0.54, maxX: 0.86)
        if !isShyRetracting,
           !layerRig.foregroundPawsLayer.isHidden,
           layerRig.foregroundPawsLayer.opacity > 0.25,
           hitsLeftPaw || hitsRightPaw {
            return true
        }
        if stageLocal.y <= currentLedgeLineY {
            guard let normalized = normalizedArtworkPoint(fromLocalPoint: localPoint) else {
                return false
            }
            let mask = visual.alphaMask(for: lastSnapshot.activeSpriteKey)
            guard mask.isHit(atNormalizedPoint: normalized, threshold: Self.alphaHitThreshold) else {
                return false
            }
            return isShyRetracting ? normalized.y <= 0.42 : true
        }
        return false
    }

    func isHitInDedicatedSidePeekMode(localPoint: CGPoint) -> Bool {
        guard let normalized = normalizedArtworkPoint(fromLocalPoint: localPoint) else {
            return false
        }
        let bodyHit = (visual.sidePeekBaseAlphaMask ?? visual.sidePeekAlphaMask)?
            .isHit(atNormalizedPoint: normalized, threshold: Self.alphaHitThreshold) ?? false
        let stageLocal = unrotatedStagePoint(fromLocalPoint: localPoint)
        let upperRect = CGRect(x: 0.87, y: 0.39, width: 0.08, height: 0.10)
        let lowerRect = CGRect(x: 0.86, y: 0.66, width: 0.09, height: 0.11)
        let pawHit = (!layerRig.sidePeekPawUpperLayer.isHidden && isPointInSidePeekPawBounds(stageLocal, normalizedRect: upperRect))
            || (!layerRig.sidePeekPawLowerLayer.isHidden && isPointInSidePeekPawBounds(stageLocal, normalizedRect: lowerRect))
        guard bodyHit || pawHit else {
            return false
        }
        if lastSnapshot.wallRetractProgress > 0.55 || lastSnapshot.behaviorState == .peeking {
            return visual.spec.sidePeek?.pettingZone.contains(normalizedPoint: normalized) ?? false
        }
        return true
    }

    private func isPointInSidePeekPawBounds(
        _ stageLocal: CGPoint,
        normalizedRect: CGRect
    ) -> Bool {
        let slideX = dedicatedSidePeekSlideX(for: lastSnapshot, width: unrotatedStageSize.width)
        let size = unrotatedStageSize
        guard size.width > 1, size.height > 1 else { return false }
        let nx = (stageLocal.x - slideX) / size.width
        let ny = stageLocal.y / size.height
        return normalizedRect.contains(CGPoint(x: nx, y: ny))
    }

    private func isPointInForegroundPawLayer(
        _ stageLocal: CGPoint,
        layer: CALayer,
        minX: CGFloat,
        maxX: CGFloat
    ) -> Bool {
        let frame = layer.frame
        guard frame.width > 1, frame.height > 1, frame.contains(stageLocal) else { return false }
        let nx = (stageLocal.x - frame.minX) / frame.width
        let ny = (stageLocal.y - frame.minY) / frame.height
        return nx >= minX && nx <= maxX && ny >= 0.72 && ny <= 0.98
    }
}
