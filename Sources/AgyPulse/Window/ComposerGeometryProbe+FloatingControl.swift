import AgyPulseCore
import ApplicationServices
import CoreGraphics
import Foundation

/// 对话区底部居中悬浮球（如「回到底部 ↓」）双通道高速探针（坐标定点穿透命中 + 近邻浮层槽备查）
extension ComposerGeometryProbe {
    private static let floatingScanMaxNodes = 28
    private static let floatingScanMaxDepth = 4
    private static let hitTestVerticalOffsets: [CGFloat] = [22, 36, 12]

    func resolveFloatingControlWithThrottle(
        pid: pid_t,
        hostFrameQuartz: CGRect,
        effectiveQuartz: CGRect,
        options: ProbeOptions
    ) -> CGRect? {
        let nowNs = DispatchTime.now().uptimeNanoseconds
        let throttleNs = cachedFloatingControlQuartz != nil
            ? Self.floatingControlActiveThrottleNs
            : Self.floatingControlProbeThrottleNs
        let dueByThrottle = lastFloatingControlProbeUptimeNs == 0
            || nowNs < lastFloatingControlProbeUptimeNs
            || (nowNs - lastFloatingControlProbeUptimeNs) >= throttleNs
        let forcedAllowed = options.forceFloatingControlCheck && (
            options.forceRebind
                || lastFloatingControlProbeUptimeNs == 0
                || nowNs < lastFloatingControlProbeUptimeNs
                || (nowNs - lastFloatingControlProbeUptimeNs) >= Self.minForcedFloatingIntervalNs
        )
        let shouldProbe = forcedAllowed
            || (options.isHostActive && dueByThrottle)
            || (cachedFloatingControlQuartz != nil && dueByThrottle)
        if shouldProbe {
            cachedFloatingControlQuartz = detectFloatingBottomScrollButton(
                pid: pid,
                hostFrameQuartz: hostFrameQuartz,
                effectiveQuartz: effectiveQuartz,
                expectedBarHeight: options.expectedBarHeight
            )
            lastFloatingControlProbeUptimeNs = nowNs
        }
        return cachedFloatingControlQuartz
    }

    func detectFloatingBottomScrollButton(
        pid: pid_t,
        hostFrameQuartz: CGRect,
        effectiveQuartz: CGRect,
        expectedBarHeight: CGFloat
    ) -> CGRect? {
        let expectedZone = ComposerPopupOverlapGeometry.expectedBarZoneQuartz(
            composerQuartz: effectiveQuartz,
            barHeight: expectedBarHeight
        )
        if let directHit = hitTestFloatingScrollBall(
            pid: pid,
            effectiveQuartz: effectiveQuartz,
            expectedZone: expectedZone
        ) {
            return directHit
        }
        return scanNeighborhoodOverlaySlots(
            hostFrameQuartz: hostFrameQuartz,
            effectiveQuartz: effectiveQuartz,
            expectedZone: expectedZone
        )
    }
}

private extension ComposerGeometryProbe {
    struct SiblingSearchContext {
        let parent: AXUIElement
        let level: Int
        let effectiveQuartz: CGRect
        let hostFrameQuartz: CGRect
    }

    /// 通道 1：通过 AXUIElementCopyElementAtPosition 直接穿透浮窗命中输入框居中上方热区并向上爬升 4 层校验
    func hitTestFloatingScrollBall(
        pid: pid_t,
        effectiveQuartz: CGRect,
        expectedZone: CGRect
    ) -> CGRect? {
        guard pid > 0 else { return nil }
        let appElement = AXUIElementCreateApplication(pid)
        let sampleX = Float(effectiveQuartz.midX)

        for offsetY in Self.hitTestVerticalOffsets {
            let sampleY = Float(effectiveQuartz.minY - offsetY)
            var hitElement: AXUIElement?
            let err = AXUIElementCopyElementAtPosition(appElement, sampleX, sampleY, &hitElement)
            guard err == .success, let hitElement else { continue }
            if let matched = matchFloatingBallAlongAncestors(
                startingAt: hitElement,
                expectedZone: expectedZone,
                effectiveQuartz: effectiveQuartz
            ) {
                return matched
            }
        }
        return nil
    }

    func matchFloatingBallAlongAncestors(
        startingAt startElement: AXUIElement,
        expectedZone: CGRect,
        effectiveQuartz: CGRect
    ) -> CGRect? {
        var cursor: AXUIElement? = startElement
        for _ in 0 ..< 4 {
            guard let node = cursor else { break }
            let role = WindowGeometryProbe.readAXStringAttribute(node, attribute: kAXRoleAttribute) ?? ""
            if role == "AXWebArea" || role == "AXWindow" || role == "AXApplication" {
                break
            }
            if let rect = evaluateFloatingBallCandidate(
                node,
                role: role,
                expectedZone: expectedZone,
                effectiveQuartz: effectiveQuartz
            ) {
                return rect
            }
            cursor = WindowGeometryProbe.readAXElementAttribute(node, attribute: kAXParentAttribute)
        }
        return nil
    }

    func evaluateFloatingBallCandidate(
        _ element: AXUIElement,
        role: String,
        expectedZone: CGRect,
        effectiveQuartz: CGRect
    ) -> CGRect? {
        guard WindowGeometryProbe.readAXBoolAttribute(element, attribute: "AXHidden") != true else {
            return nil
        }
        let classList = WindowGeometryProbe.readAXStringArrayAttribute(element, attribute: "AXDOMClassList")
        let isButton = role == "AXButton"
        guard !ComposerPopupOverlapGeometry.isHiddenByCSSClassList(
            classList,
            allowPointerEventsNone: !isButton
        ) else {
            return nil
        }

        if isButton {
            return evaluateButtonBall(
                element,
                expectedZone: expectedZone,
                effectiveQuartz: effectiveQuartz
            )
        }
        if role == "AXGroup" {
            return evaluateGroupFallbackBall(
                element,
                classList: classList,
                expectedZone: expectedZone,
                effectiveQuartz: effectiveQuartz
            )
        }
        return nil
    }

    func evaluateButtonBall(
        _ element: AXUIElement,
        expectedZone: CGRect,
        effectiveQuartz: CGRect
    ) -> CGRect? {
        guard WindowGeometryProbe.readAXBoolAttribute(element, attribute: kAXEnabledAttribute) != false,
              let rect = WindowGeometryProbe.readAXFrameQuartz(element),
              ComposerPopupOverlapGeometry.isCenteredFloatingScrollBallRect(
                  rect,
                  expectedBarZone: expectedZone,
                  composerQuartz: effectiveQuartz
              ) else {
            return nil
        }
        return rect
    }

    func evaluateGroupFallbackBall(
        _ element: AXUIElement,
        classList: [String],
        expectedZone: CGRect,
        effectiveQuartz: CGRect
    ) -> CGRect? {
        guard !hasOverflowScrollClass(classList),
              !ComposerPopupOverlapGeometry.isHiddenByCSSClassList(classList, allowPointerEventsNone: false),
              let rect = WindowGeometryProbe.readAXFrameQuartz(element),
              abs(rect.width - rect.height) <= 6,
              ComposerPopupOverlapGeometry.isCenteredFloatingScrollBallRect(
                  rect,
                  expectedBarZone: expectedZone,
                  composerQuartz: effectiveQuartz
              ) else {
            return nil
        }
        if ComposerPopupOverlapGeometry.isFloatingBallFallbackGroupClassList(classList) {
            return rect
        }
        if let parent = WindowGeometryProbe.readAXElementAttribute(element, attribute: kAXParentAttribute) {
            let parentClasses = WindowGeometryProbe.readAXStringArrayAttribute(
                parent,
                attribute: "AXDOMClassList"
            )
            if ComposerPopupOverlapGeometry.isFloatingBallFallbackGroupClassList(parentClasses) {
                return rect
            }
        }
        return nil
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
        while cursor < queue.count && cursor < Self.floatingScanMaxNodes {
            let current = queue[cursor]
            cursor += 1
            let role = WindowGeometryProbe.readAXStringAttribute(current.element, attribute: kAXRoleAttribute) ?? ""
            if let hit = evaluateFloatingBallCandidate(
                current.element,
                role: role,
                expectedZone: expectedZone,
                effectiveQuartz: effectiveQuartz
            ) {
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
