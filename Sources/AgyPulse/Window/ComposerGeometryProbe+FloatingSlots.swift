import AgyPulseCore
import ApplicationServices
import CoreGraphics
import Foundation

extension ComposerGeometryProbe {
    struct SiblingSearchContext {
        let parent: AXUIElement
        let level: Int
        let effectiveQuartz: CGRect
        let hostFrameQuartz: CGRect
    }

    /// 通道 2：近邻底部浮层槽与同级分支 BFS 备选扫描（覆盖非按钮或坐标擦边场景）
    func scanNeighborhoodOverlaySlots(
        hostFrameQuartz: CGRect,
        effectiveQuartz: CGRect,
        expectedZone: CGRect
    ) -> CGRect? {
        let candidateRoots = collectFloatingControlRoots(
            effectiveQuartz: effectiveQuartz,
            hostFrameQuartz: hostFrameQuartz
        )
        guard !candidateRoots.isEmpty else { return nil }

        var queue: [(element: AXUIElement, depth: Int)] = candidateRoots.map { ($0, 0) }
        var cursor = 0
        while !Task.isCancelled && cursor < queue.count && cursor < Self.floatingScanMaxNodes {
            let current = queue[cursor]
            cursor += 1
            let role = WindowGeometryProbe.readAXStringAttribute(current.element, attribute: kAXRoleAttribute) ?? ""
            if let hit = evaluateFloatingBallCandidate(
                current.element,
                role: role,
                expectedZone: expectedZone,
                effectiveQuartz: effectiveQuartz
            ) {
                rememberBall(current.element)
                return hit
            }
            guard current.depth < Self.floatingScanMaxDepth,
                  shouldDescendFloatingNode(current.element, role: role) else {
                continue
            }
            enqueueTrailingChildren(current.element, nextDepth: current.depth + 1, into: &queue)
        }
        return nil
    }

    func shouldDescendFloatingNode(_ element: AXUIElement, role: String) -> Bool {
        guard role != "AXButton",
              WindowGeometryProbe.readAXBoolAttribute(element, attribute: "AXHidden") != true else {
            return false
        }
        let classList = WindowGeometryProbe.readAXStringArrayAttribute(element, attribute: "AXDOMClassList")
        return !ComposerPopupOverlapGeometry.isHiddenByCSSClassList(classList, allowPointerEventsNone: true)
    }

    func enqueueTrailingChildren(
        _ element: AXUIElement,
        nextDepth: Int,
        into queue: inout [(element: AXUIElement, depth: Int)]
    ) {
        let children = WindowGeometryProbe.readAXChildrenAttribute(element)
        if let rect = WindowGeometryProbe.readAXFrameQuartz(element),
           rect.height > 240,
           children.count > 4 {
            return
        }
        for child in children.suffix(8).reversed() {
            if queue.count >= Self.floatingScanMaxNodes { break }
            queue.append((child, nextDepth))
        }
    }

    func collectFloatingControlRoots(
        effectiveQuartz: CGRect,
        hostFrameQuartz: CGRect
    ) -> [AXUIElement] {
        guard let baseNode = cachedStackWrapperElement ?? cachedComposerElement else {
            return []
        }
        var roots: [AXUIElement] = []
        var cursor: AXUIElement? = baseNode

        for level in 0 ..< 4 {
            guard let node = cursor,
                  let parent = WindowGeometryProbe.readAXElementAttribute(node, attribute: kAXParentAttribute) else {
                break
            }
            let parentRole = WindowGeometryProbe.readAXStringAttribute(parent, attribute: kAXRoleAttribute) ?? ""
            if parentRole == "AXWebArea" || parentRole == "AXWindow" {
                break
            }
            let context = SiblingSearchContext(
                parent: parent,
                level: level,
                effectiveQuartz: effectiveQuartz,
                hostFrameQuartz: hostFrameQuartz
            )
            collectRootsFromSiblings(of: node, context: context, into: &roots)
            cursor = parent
        }
        return roots
    }

    func collectRootsFromSiblings(
        of node: AXUIElement,
        context: SiblingSearchContext,
        into roots: inout [AXUIElement]
    ) {
        for sibling in WindowGeometryProbe.readAXChildrenAttribute(context.parent) where !CFEqual(sibling, node) {
            if let composer = cachedComposerElement, CFEqual(sibling, composer) {
                continue
            }
            if context.level == 0 {
                appendUniqueRoot(sibling, into: &roots)
                continue
            }
            guard let rect = WindowGeometryProbe.readAXFrameQuartz(sibling) else { continue }
            if isAdjacentMessageColumn(rect, effectiveQuartz: context.effectiveQuartz, hostFrameQuartz: context.hostFrameQuartz) {
                appendOverlaySlots(from: sibling, containerRect: rect, effectiveQuartz: context.effectiveQuartz, into: &roots)
            } else if isCompactBorderSibling(rect, effectiveQuartz: context.effectiveQuartz) {
                appendUniqueRoot(sibling, into: &roots)
            }
        }
    }

    func isAdjacentMessageColumn(_ rect: CGRect, effectiveQuartz: CGRect, hostFrameQuartz: CGRect) -> Bool {
        rect.maxY <= effectiveQuartz.minY + 12
            && rect.maxY >= effectiveQuartz.minY - 64
            && rect.width >= effectiveQuartz.width * 0.5
            && rect.width <= hostFrameQuartz.width + 8
    }

    func isCompactBorderSibling(_ rect: CGRect, effectiveQuartz: CGRect) -> Bool {
        rect.height <= 120
            && rect.maxY >= effectiveQuartz.minY - 24
            && rect.minY <= effectiveQuartz.minY + 24
    }

    func appendOverlaySlots(
        from column: AXUIElement,
        containerRect: CGRect,
        effectiveQuartz: CGRect,
        into roots: inout [AXUIElement]
    ) {
        let subChildren = WindowGeometryProbe.readAXChildrenAttribute(column)
        for sub in subChildren.suffix(4).reversed() {
            guard let subRect = WindowGeometryProbe.readAXFrameQuartz(sub) else { continue }
            if subRect.height <= 140 && subRect.maxY >= effectiveQuartz.minY - 24 {
                appendUniqueRoot(sub, into: &roots)
                continue
            }
            // 对非滚动大包装层（如 relative flex flex-col flex-1 grow）向下多探测一层，跳过 overflow-y-auto 主滚动体
            let subClasses = WindowGeometryProbe.readAXStringArrayAttribute(sub, attribute: "AXDOMClassList")
            let nested = WindowGeometryProbe.readAXChildrenAttribute(sub)
            if !hasOverflowScrollClass(subClasses), nested.count <= 6 {
                appendCompactNestedSlots(nested, effectiveQuartz: effectiveQuartz, into: &roots)
            }
        }
        if subChildren.isEmpty || containerRect.height <= 140 {
            appendUniqueRoot(column, into: &roots)
        }
    }

    func appendCompactNestedSlots(
        _ nested: [AXUIElement],
        effectiveQuartz: CGRect,
        into roots: inout [AXUIElement]
    ) {
        for item in nested.suffix(4).reversed() {
            let classes = WindowGeometryProbe.readAXStringArrayAttribute(item, attribute: "AXDOMClassList")
            guard !hasOverflowScrollClass(classes),
                  let rect = WindowGeometryProbe.readAXFrameQuartz(item),
                  rect.height <= 140,
                  rect.maxY >= effectiveQuartz.minY - 24 else {
                continue
            }
            appendUniqueRoot(item, into: &roots)
        }
    }

    func hasOverflowScrollClass(_ classList: [String]) -> Bool {
        classList.contains { cls in
            let lower = cls.lowercased()
            return lower.contains("overflow-y-auto") || lower.contains("overflow-y-scroll")
        }
    }

    func appendUniqueRoot(_ element: AXUIElement, into roots: inout [AXUIElement]) {
        guard !roots.contains(where: { CFEqual($0, element) }) else { return }
        roots.append(element)
    }
}
