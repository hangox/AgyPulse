import AgyPulseCore
import ApplicationServices
import CoreGraphics
import Foundation

/// 悬停气泡（Tooltip / HoverCard）只读浮层探针、幽灵指纹学习与可命中性校验
extension ComposerGeometryProbe {
    private static let maxGhostSignatures = 16
    private static let readableTextScanMaxNodes = 16
    private static let readableTextScanMaxDepth = 4
    private static let hoverMetadataChildLimit = 4
    private static let hitTestAncestorDepth = 6

    struct PortalNodeMetadata {
        let role: String
        let subrole: String
        let roleDescription: String
        let domId: String
        let classes: [String]
        let frame: CGRect
    }

    func evaluateReadOnlyHoverPortalNode(
        _ element: AXUIElement,
        metadata: PortalNodeMetadata,
        allowUnmarkedOverlay: Bool,
        query: OverlapQuery
    ) -> Bool {
        guard WindowGeometryProbe.readAXBoolAttribute(element, attribute: "AXHidden") != true else {
            return false
        }
        let merged = mergeOverlayMetadata(element, base: metadata, query: query)
        guard !ComposerPopupOverlapGeometry.isHiddenByCSSClassList(
            merged.classes,
            allowPointerEventsNone: true
        ) else {
            return false
        }

        let signature = ComposerHoverGhostSignature(domId: merged.domId, frameQuartz: merged.frame)
        if recordStaleGhostIfFarFromPointer(element, merged: merged, signature: signature, query: query) {
            return false
        }
        guard !query.isPointerOnStatusBar,
              let pointerQuartz = query.pointerQuartz,
              ComposerPopupOverlapGeometry.isHoverTooltipOverlayRect(
                  merged.frame,
                  overlapping: query.expectedZone,
                  composerQuartz: query.composerQuartz,
                  hostQuartz: query.hostQuartz
              ),
              ComposerPopupOverlapGeometry.isPointerNearHoverOverlay(
                  pointerQuartz: pointerQuartz,
                  overlayFrameQuartz: merged.frame,
                  composerQuartz: query.composerQuartz
              ) else {
            return false
        }

        let hasText = hasReadableTextDescendant(element)
        guard hasText else { return false }

        let descriptor = buildHoverOverlayDescriptor(
            element,
            merged: merged,
            signature: signature,
            allowUnmarkedOverlay: allowUnmarkedOverlay,
            query: query
        )
        let context = ComposerHoverOverlayContext(
            pointerQuartz: pointerQuartz,
            isPointerOnStatusBar: query.isPointerOnStatusBar,
            expectedBarZone: query.expectedZone,
            composerQuartz: query.composerQuartz,
            hostQuartz: query.hostQuartz
        )
        return ComposerPopupOverlapGeometry.shouldTreatReadOnlyOverlayAsHoverPopup(
            descriptor,
            context: context
        )
    }

    private func buildHoverOverlayDescriptor(
        _ element: AXUIElement,
        merged: PortalNodeMetadata,
        signature: ComposerHoverGhostSignature,
        allowUnmarkedOverlay: Bool,
        query: OverlapQuery
    ) -> ComposerReadOnlyOverlayDescriptor {
        let isTooltip = ComposerPopupOverlapGeometry.isTooltipSemantics(
            role: merged.role,
            subrole: merged.subrole,
            roleDescription: merged.roleDescription,
            domId: merged.domId,
            classList: merged.classes
        )
        let isGhost = staleHoverGhostSignatures.contains(signature)
        let hitTestable = (isGhost && !isTooltip)
            ? isElementHitTestableAtCenter(element, frameQuartz: merged.frame, pid: query.pid)
            : false
        return ComposerReadOnlyOverlayDescriptor(
            role: merged.role,
            subrole: merged.subrole,
            roleDescription: merged.roleDescription,
            domId: merged.domId,
            classList: merged.classes,
            hasReadableText: true,
            isGhostSignature: isGhost,
            isHitTestable: hitTestable,
            allowUnmarkedOverlay: allowUnmarkedOverlay,
            frameQuartz: merged.frame
        )
    }

    func hasReadableTextDescendant(_ root: AXUIElement) -> Bool {
        var queue: [(element: AXUIElement, depth: Int)] = [(root, 0)]
        var cursor = 0
        while cursor < queue.count && cursor < Self.readableTextScanMaxNodes {
            let current = queue[cursor]
            cursor += 1
            if hasOwnReadableText(current.element) {
                return true
            }
            guard current.depth < Self.readableTextScanMaxDepth else { continue }
            for child in WindowGeometryProbe.readAXChildrenAttribute(current.element) {
                if queue.count >= Self.readableTextScanMaxNodes { break }
                queue.append((child, current.depth + 1))
            }
        }
        return false
    }

    /// 供内联定点探测复用的只读幽灵签名与中心可命中性校验（兼容外层 `:r*:` 包装与内层 `agy-overlay` 结构）
    func resolveInlineGhostHitStatus(
        for element: AXUIElement,
        metadata: PortalNodeMetadata,
        pid: pid_t
    ) -> (isGhost: Bool, isHitTestable: Bool) {
        let ownSignature = ComposerHoverGhostSignature(domId: metadata.domId, frameQuartz: metadata.frame)
        var isGhost = staleHoverGhostSignatures.contains(ownSignature)
        if !isGhost,
           let parent = WindowGeometryProbe.readAXElementAttribute(element, attribute: kAXParentAttribute),
           let parentDomId = WindowGeometryProbe.readAXStringAttribute(parent, attribute: "AXDOMIdentifier"),
           !parentDomId.isEmpty {
            let parentSignature = ComposerHoverGhostSignature(domId: parentDomId, frameQuartz: metadata.frame)
            isGhost = staleHoverGhostSignatures.contains(parentSignature)
        }
        guard isGhost else { return (false, false) }
        let isTooltip = ComposerPopupOverlapGeometry.isTooltipSemantics(
            role: metadata.role,
            subrole: metadata.subrole,
            roleDescription: metadata.roleDescription,
            domId: metadata.domId,
            classList: metadata.classes
        )
        let isHitTestable = isTooltip ? false : isElementHitTestableAtCenter(element, frameQuartz: metadata.frame, pid: pid)
        return (true, isHitTestable)
    }
}

private extension ComposerGeometryProbe {
    func mergeOverlayMetadata(
        _ element: AXUIElement,
        base: PortalNodeMetadata,
        query: OverlapQuery
    ) -> PortalNodeMetadata {
        var subrole = base.subrole
        var roleDesc = base.roleDescription
        var classes = base.classes
        var seen = Set(classes)

        for child in WindowGeometryProbe.readAXChildrenAttribute(element).prefix(Self.hoverMetadataChildLimit) {
            guard let childFrame = WindowGeometryProbe.readAXFrameQuartz(child),
                  isChildOverlayMetadataCompatible(childFrame, parentFrame: base.frame, query: query) else {
                continue
            }
            if subrole.isEmpty {
                subrole = WindowGeometryProbe.readAXStringAttribute(child, attribute: kAXSubroleAttribute) ?? ""
            }
            if roleDesc.isEmpty {
                roleDesc = WindowGeometryProbe.readAXStringAttribute(child, attribute: kAXRoleDescriptionAttribute) ?? ""
            }
            for cls in WindowGeometryProbe.readAXStringArrayAttribute(child, attribute: "AXDOMClassList")
                where seen.insert(cls).inserted {
                classes.append(cls)
            }
        }
        return PortalNodeMetadata(
            role: base.role,
            subrole: subrole,
            roleDescription: roleDesc,
            domId: base.domId,
            classes: classes,
            frame: base.frame
        )
    }

    func isChildOverlayMetadataCompatible(
        _ childFrame: CGRect,
        parentFrame: CGRect,
        query: OverlapQuery
    ) -> Bool {
        let maxAllowedWidth = max(query.hostQuartz.width * 0.85, query.composerQuartz.width + 24)
        guard childFrame.width <= maxAllowedWidth,
              childFrame.height <= query.hostQuartz.height * 0.50 else {
            return false
        }
        let matchesParent = abs(childFrame.minX - parentFrame.minX) <= 16
            && abs(childFrame.minY - parentFrame.minY) <= 16
            && abs(childFrame.width - parentFrame.width) <= 24
            && abs(childFrame.height - parentFrame.height) <= 24
        return matchesParent || childFrame.intersects(query.expectedZone.insetBy(dx: -4, dy: -2))
    }

    func recordStaleGhostIfFarFromPointer(
        _ element: AXUIElement,
        merged: PortalNodeMetadata,
        signature: ComposerHoverGhostSignature,
        query: OverlapQuery
    ) -> Bool {
        guard let pointerQuartz = query.pointerQuartz,
              merged.frame.width >= 24,
              merged.frame.height >= 16,
              !ComposerPopupOverlapGeometry.isPointerNearHoverOverlay(
                  pointerQuartz: pointerQuartz,
                  overlayFrameQuartz: merged.frame,
                  composerQuartz: query.composerQuartz
              ) else {
            return false
        }
        let hasStyleOrSemantic = ComposerPopupOverlapGeometry.isHoverOverlayStyleClassList(merged.classes)
            || ComposerPopupOverlapGeometry.isTooltipSemantics(
                role: merged.role,
                subrole: merged.subrole,
                roleDescription: merged.roleDescription,
                domId: merged.domId,
                classList: merged.classes
            )
        if hasStyleOrSemantic || hasReadableTextDescendant(element) {
            if staleHoverGhostSignatures.count >= Self.maxGhostSignatures {
                staleHoverGhostSignatures.removeAll()
            }
            staleHoverGhostSignatures.insert(signature)
        }
        return true
    }

    func hasOwnReadableText(_ element: AXUIElement) -> Bool {
        let role = WindowGeometryProbe.readAXStringAttribute(element, attribute: kAXRoleAttribute) ?? ""
        if role == "AXStaticText",
           let value = WindowGeometryProbe.readAXStringAttribute(element, attribute: kAXValueAttribute),
           !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        for attr in [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute] {
            if let text = WindowGeometryProbe.readAXStringAttribute(element, attribute: attr),
               !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return true
            }
        }
        return false
    }

    func isElementHitTestableAtCenter(
        _ element: AXUIElement,
        frameQuartz: CGRect,
        pid: pid_t
    ) -> Bool {
        guard pid > 0 else { return false }
        let appElement = AXUIElementCreateApplication(pid)
        var hitElement: AXUIElement?
        let err = AXUIElementCopyElementAtPosition(
            appElement,
            Float(frameQuartz.midX),
            Float(frameQuartz.midY),
            &hitElement
        )
        guard err == .success, let hitElement else { return false }

        var cursor: AXUIElement? = hitElement
        for _ in 0 ..< Self.hitTestAncestorDepth {
            guard let node = cursor else { break }
            if CFEqual(node, element) { return true }
            cursor = WindowGeometryProbe.readAXElementAttribute(node, attribute: kAXParentAttribute)
        }
        return false
    }
}
