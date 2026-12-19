import AgyPulseCore
import ApplicationServices
import CoreGraphics
import Foundation

/// ComposerGeometryProbe 稳态外壳扩展与尺寸缓存节流扩展（减少稳态 AX 兄弟/祖先轮询 IPC）
extension ComposerGeometryProbe {
    func resolveEffectiveComposerRect(
        composer: AXUIElement,
        composerRect: CGRect,
        hostFrameQuartz: CGRect,
        forceRebind: Bool
    ) -> CGRect {
        let validWrapperRect: CGRect? = cachedStackWrapperElement.flatMap { wrapper in
            guard let rect = WindowGeometryProbe.readAXFrameQuartz(wrapper),
                  isValidStackWrapperFrame(rect, composerRect: composerRect, hostFrameQuartz: hostFrameQuartz) else {
                return nil
            }
            return rect
        }

        let nowNs = DispatchTime.now().uptimeNanoseconds
        if !forceRebind,
           let cachedEffective = lastExpandedEffectiveQuartz,
           let prevComposer = lastComposerRectQuartz,
           isApproximatelyEqualRect(prevComposer, composerRect),
           isApproximatelyEqualOptionalRect(lastWrapperRectQuartz, validWrapperRect),
           nowNs >= lastExpansionProbeUptimeNs,
           (nowNs - lastExpansionProbeUptimeNs) < Self.expansionRecheckThrottleNs {
            return cachedEffective
        }

        var effectiveQuartz = composerRect
        if let wrapper = cachedStackWrapperElement, let validWrapperRect {
            effectiveQuartz = expandWithStackedSiblingAccessories(
                wrapper: wrapper,
                composerRect: composerRect,
                initialEffective: composerRect.union(validWrapperRect),
                hostFrameQuartz: hostFrameQuartz
            )
        }
        effectiveQuartz = expandWithEnclosingShellAncestors(
            startingFrom: cachedStackWrapperElement ?? composer,
            initialEffective: effectiveQuartz,
            hostFrameQuartz: hostFrameQuartz
        )

        lastComposerRectQuartz = composerRect
        lastWrapperRectQuartz = validWrapperRect
        lastExpandedEffectiveQuartz = effectiveQuartz
        lastExpansionProbeUptimeNs = nowNs
        return effectiveQuartz
    }

    func isValidStackWrapperFrame(
        _ wrapper: CGRect,
        composerRect: CGRect,
        hostFrameQuartz: CGRect
    ) -> Bool {
        abs(wrapper.width - composerRect.width) <= 24
            && abs(wrapper.midX - composerRect.midX) <= 12
            && wrapper.height >= composerRect.height
            && wrapper.height <= hostFrameQuartz.height * 0.65
            && wrapper.minY <= composerRect.minY + 4
            && wrapper.maxY <= composerRect.maxY + 14
    }

    func expandWithEnclosingShellAncestors(
        startingFrom startElement: AXUIElement,
        initialEffective: CGRect,
        hostFrameQuartz: CGRect
    ) -> CGRect {
        var effective = initialEffective
        var cursor: AXUIElement? = startElement
        for _ in 0 ..< 3 {
            guard let node = cursor,
                  let parent = WindowGeometryProbe.readAXElementAttribute(node, attribute: kAXParentAttribute) else {
                break
            }
            let role = WindowGeometryProbe.readAXStringAttribute(parent, attribute: kAXRoleAttribute) ?? ""
            if role == "AXWebArea" || role == "AXWindow" || role == "AXScrollArea" {
                break
            }
            guard let parentRect = WindowGeometryProbe.readAXFrameQuartz(parent),
                  ComposerPopupOverlapGeometry.isEnclosingComposerShellRect(
                      parentRect,
                      enclosing: effective,
                      hostQuartz: hostFrameQuartz
                  ) else {
                break
            }
            effective = effective.union(parentRect)
            cursor = parent
        }
        return effective
    }

    func expandWithStackedSiblingAccessories(
        wrapper: AXUIElement,
        composerRect: CGRect,
        initialEffective: CGRect,
        hostFrameQuartz: CGRect
    ) -> CGRect {
        guard let parent = WindowGeometryProbe.readAXElementAttribute(wrapper, attribute: kAXParentAttribute) else {
            return initialEffective
        }
        var candidates: [(rect: CGRect, classes: [String])] = []
        for sibling in WindowGeometryProbe.readAXChildrenAttribute(parent) {
            if CFEqual(sibling, wrapper) { continue }
            if let composer = cachedComposerElement, CFEqual(sibling, composer) { continue }
            let role = WindowGeometryProbe.readAXStringAttribute(sibling, attribute: kAXRoleAttribute) ?? ""
            let classes = WindowGeometryProbe.readAXStringArrayAttribute(sibling, attribute: "AXDOMClassList")
            if hasExplicitPopupSemantics(sibling, role: role, classes: classes) { continue }
            if let rect = WindowGeometryProbe.readAXFrameQuartz(sibling) {
                candidates.append((rect, classes))
            }
        }
        candidates.sort { $0.rect.maxY > $1.rect.maxY }

        var effective = initialEffective
        var mergedCount = 0
        for (rect, classes) in candidates {
            guard mergedCount < 3 else { break }
            if ComposerPopupOverlapGeometry.isStackedComposerAccessoryRect(
                rect,
                above: effective,
                composerQuartz: composerRect,
                hostQuartz: hostFrameQuartz,
                hostProfile: hostProvider.core.descriptor.id,
                classes: classes,
                hasMergedAccessory: mergedCount > 0
            ) {
                effective = effective.union(rect)
                mergedCount += 1
            }
        }
        return effective
    }

    private func isApproximatelyEqualRect(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        abs(lhs.minX - rhs.minX) <= 0.5
            && abs(lhs.minY - rhs.minY) <= 0.5
            && abs(lhs.width - rhs.width) <= 0.5
            && abs(lhs.height - rhs.height) <= 0.5
    }

    private func isApproximatelyEqualOptionalRect(_ lhs: CGRect?, _ rhs: CGRect?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil):
            return true
        case let (left?, right?):
            return isApproximatelyEqualRect(left, right)
        default:
            return false
        }
    }
}
