import AgyPulseCore
import ApplicationServices
import CoreGraphics
import Foundation

/// 输入框内联浮层菜单探针（覆盖挂在输入框自身子树内的 `/` 斜杠命令、`@` 补全菜单及定点命中校验）
extension ComposerGeometryProbe {
    private static let inlinePopupScanMaxNodes = 24
    private static let inlinePopupScanMaxDepth = 2
    private static let hoverInlinePopupScanMaxNodes = 36
    private static let hoverInlinePopupScanMaxDepth = 4
    private static let inlinePopupSkipRoles: Set<String> = [
        "AXTextArea", "AXStaticText", "AXImage", "AXScrollBar",
    ]

    /// 扫描输入框与外层包装节点的浅层子树，捕捉直接挂在 `surface-composer` 内的 `bottom-full` 斜杠/`@` 菜单及悬停 Tooltip
    func detectComposerInlinePopups(query: OverlapQuery) -> Bool {
        var roots: [AXUIElement] = []
        if let composer = cachedComposerElement {
            roots.append(composer)
        }
        if let wrapper = cachedStackWrapperElement,
           !roots.contains(where: { CFEqual($0, wrapper) }) {
            roots.append(wrapper)
        }
        guard !roots.isEmpty else { return false }

        let allowHoverDepth = query.pointerQuartz != nil && !query.isPointerOnStatusBar
        let maxNodes = allowHoverDepth ? Self.hoverInlinePopupScanMaxNodes : Self.inlinePopupScanMaxNodes
        let maxDepth = allowHoverDepth ? Self.hoverInlinePopupScanMaxDepth : Self.inlinePopupScanMaxDepth

        var queue: [(element: AXUIElement, depth: Int)] = roots.map { ($0, 0) }
        var cursor = 0
        while cursor < queue.count && cursor < maxNodes {
            let current = queue[cursor]
            cursor += 1
            if current.depth > 0, evaluateInlinePopupNode(current.element, query: query) {
                return true
            }
            guard current.depth < maxDepth else { continue }
            for child in WindowGeometryProbe.readAXChildrenAttribute(current.element) {
                if queue.count >= maxNodes { break }
                let role = WindowGeometryProbe.readAXStringAttribute(child, attribute: kAXRoleAttribute) ?? ""
                if Self.inlinePopupSkipRoles.contains(role) { continue }
                queue.append((child, current.depth + 1))
            }
        }
        return false
    }

    /// 通道 6：在状态条预期区域做轻量定点 AX 命中兜底，识别直接覆盖状态条区域的浮层列表与悬停气泡
    func detectPointHitInlinePopup(pid: pid_t, query: OverlapQuery) -> Bool {
        guard pid > 0 else { return false }
        let appElement = AXUIElementCreateApplication(pid)
        let sampleXs = buildPointHitSampleXs(for: query.expectedZone)
        let sampleY = Float(max(query.hostQuartz.minY + 12, query.expectedZone.midY))

        for sampleX in sampleXs {
            var hitElement: AXUIElement?
            let err = AXUIElementCopyElementAtPosition(appElement, sampleX, sampleY, &hitElement)
            guard err == .success, let hitElement else { continue }
            if hasInlinePopupAncestor(startingAt: hitElement, query: query) {
                return true
            }
        }
        return false
    }

    /// 通道 3：追踪当前焦点元素祖先链中的弹出面板/触发按钮
    func detectFocusedPopupAncestor(pid: pid_t, query: OverlapQuery) -> Bool {
        guard pid > 0,
              let focused = WindowGeometryProbe.readAXElementAttribute(
                  AXUIElementCreateApplication(pid),
                  attribute: kAXFocusedUIElementAttribute
              ) else {
            return false
        }
        if isElementInsideCachedComposer(focused),
           isFocusedTriggerOrAncestorExpanded(focused) {
            return true
        }

        let focusedIsPopupControl = isFocusedControlInsidePopup(focused)
        return scanPopupAncestors(startingAt: focused, focusedIsPopupControl: focusedIsPopupControl, query: query)
    }
}

private extension ComposerGeometryProbe {
    func buildPointHitSampleXs(for expectedZone: CGRect) -> [Float] {
        let minAllowed = expectedZone.minX + 4
        let maxAllowed = expectedZone.maxX - 4
        guard maxAllowed >= minAllowed else {
            return [Float(expectedZone.midX)]
        }
        let rawXs = [
            expectedZone.minX + 16,
            expectedZone.minX + 48,
            expectedZone.midX,
            expectedZone.maxX - 48,
            expectedZone.maxX - 16,
        ]
        var result: [Float] = []
        for rawX in rawXs {
            let clamped = Float(min(maxAllowed, max(minAllowed, rawX)))
            if !result.contains(where: { abs($0 - clamped) < 1.0 }) {
                result.append(clamped)
            }
        }
        return result
    }

    func evaluateInlinePopupNode(_ element: AXUIElement, query: OverlapQuery) -> Bool {
        guard WindowGeometryProbe.readAXBoolAttribute(element, attribute: "AXHidden") != true else {
            return false
        }
        let role = WindowGeometryProbe.readAXStringAttribute(element, attribute: kAXRoleAttribute) ?? ""
        if Self.inlinePopupSkipRoles.contains(role) {
            return false
        }
        let subrole = WindowGeometryProbe.readAXStringAttribute(element, attribute: kAXSubroleAttribute) ?? ""
        let classList = WindowGeometryProbe.readAXStringArrayAttribute(element, attribute: "AXDOMClassList")
        guard !ComposerPopupOverlapGeometry.isHiddenByCSSClassList(
            classList,
            allowPointerEventsNone: false
        ),
        !ComposerPopupOverlapGeometry.isFloatingScrollBallClassList(classList),
        let frame = WindowGeometryProbe.readAXFrameQuartz(element),
        !isCompactFloatingControlNode(role: role, classList: classList, frame: frame, query: query) else {
            return false
        }

        let roleDesc = WindowGeometryProbe.readAXStringAttribute(element, attribute: kAXRoleDescriptionAttribute) ?? ""
        let domId = WindowGeometryProbe.readAXStringAttribute(element, attribute: "AXDOMIdentifier") ?? ""
        let semantic = hasExplicitPopupSemantics(
            element, role: role, subrole: subrole, domId: domId, classes: classList
        )
        let meta = PortalNodeMetadata(
            role: role, subrole: subrole, roleDescription: roleDesc,
            domId: domId, classes: classList, frame: frame
        )
        let geometry = buildInlinePopupGeometry(element, metadata: meta, query: query)
        return ComposerPopupOverlapGeometry.isComposerInlinePopupCandidate(
            role: role,
            classList: classList,
            hasExplicitSemantic: semantic,
            geometry: geometry
        )
    }

    func buildInlinePopupGeometry(
        _ element: AXUIElement,
        metadata: PortalNodeMetadata,
        query: OverlapQuery
    ) -> ComposerInlinePopupGeometry {
        let hasInteractive = ComposerPopupOverlapGeometry.isStrongPopupRole(metadata.role)
            || hasInteractiveOrPopupDescendant(element)
        let shouldCheckReadableText = !hasInteractive && shouldEvaluateInlineHoverText(frame: metadata.frame, query: query)
        let hasReadableText = shouldCheckReadableText ? hasReadableTextDescendant(element) : false
        let ghostStatus: (isGhost: Bool, isHitTestable: Bool) = shouldCheckReadableText
            ? resolveInlineGhostHitStatus(for: element, metadata: metadata, pid: query.pid)
            : (false, false)
        return ComposerInlinePopupGeometry(
            subrole: metadata.subrole,
            roleDescription: metadata.roleDescription,
            domId: metadata.domId,
            frameQuartz: metadata.frame,
            expectedBarZone: query.expectedZone,
            composerQuartz: query.composerQuartz,
            hostQuartz: query.hostQuartz,
            pointerQuartz: query.pointerQuartz,
            isPointerOnStatusBar: query.isPointerOnStatusBar,
            hasReadableText: hasReadableText,
            hasInteractiveDescendant: hasInteractive,
            isGhostSignature: ghostStatus.isGhost,
            isHitTestable: ghostStatus.isHitTestable
        )
    }

    func shouldEvaluateInlineHoverText(frame: CGRect, query: OverlapQuery) -> Bool {
        guard !query.isPointerOnStatusBar,
              let pointerQuartz = query.pointerQuartz,
              frame.minY < query.composerQuartz.minY - 2,
              query.overlapsHoverTooltipRect(frame) else {
            return false
        }
        return ComposerPopupOverlapGeometry.isPointerNearHoverOverlay(
            pointerQuartz: pointerQuartz,
            overlayFrameQuartz: frame,
            composerQuartz: query.composerQuartz
        )
    }

    func hasInlinePopupAncestor(startingAt startElement: AXUIElement, query: OverlapQuery) -> Bool {
        // 先沿父链收集至 WebArea 或输入框包络之前：若命中主消息滚动区或回底圆球，整条链直接排除
        var candidates: [AXUIElement] = []
        var cursor: AXUIElement? = startElement
        for _ in 0 ..< 10 {
            guard let node = cursor else { break }
            let role = WindowGeometryProbe.readAXStringAttribute(node, attribute: kAXRoleAttribute) ?? ""
            if role == "AXWebArea" || role == "AXWindow" || role == "AXApplication" {
                break
            }
            let classList = WindowGeometryProbe.readAXStringArrayAttribute(node, attribute: "AXDOMClassList")
            if ComposerPopupOverlapGeometry.isScrollableMessageContainerClassList(classList)
                || ComposerPopupOverlapGeometry.isFloatingScrollBallClassList(classList) {
                return false
            }
            if let frame = WindowGeometryProbe.readAXFrameQuartz(node) {
                if isCompactFloatingControlNode(role: role, classList: classList, frame: frame, query: query) {
                    return false
                }
                if frame.insetBy(dx: -8, dy: -8).contains(query.composerQuartz) {
                    break
                }
            }
            candidates.append(node)
            cursor = WindowGeometryProbe.readAXElementAttribute(node, attribute: kAXParentAttribute)
        }
        return candidates.contains { evaluateInlinePopupNode($0, query: query) }
    }

    func isCompactFloatingControlNode(
        role: String,
        classList: [String],
        frame: CGRect,
        query: OverlapQuery
    ) -> Bool {
        if ComposerPopupOverlapGeometry.isFloatingBottomScrollButtonRect(
            frame,
            expectedBarZone: query.expectedZone,
            composerQuartz: query.composerQuartz
        ) || ComposerPopupOverlapGeometry.isCenteredFloatingScrollBallRect(
            frame,
            expectedBarZone: query.expectedZone,
            composerQuartz: query.composerQuartz
        ) {
            return true
        }
        let isSmallRoundControl = frame.width <= 64 && frame.height <= 64
        let isRoundClass = classList.contains { $0.lowercased().contains("rounded-full") }
        return isSmallRoundControl && (role == "AXButton" || isRoundClass)
    }

    func isFocusedTriggerOrAncestorExpanded(_ element: AXUIElement) -> Bool {
        var cursor: AXUIElement? = element
        for _ in 0 ..< 3 {
            guard let node = cursor else { break }
            if isExpandedPopupTrigger(node) {
                return true
            }
            cursor = WindowGeometryProbe.readAXElementAttribute(node, attribute: kAXParentAttribute)
        }
        return false
    }

    func scanPopupAncestors(
        startingAt startElement: AXUIElement,
        focusedIsPopupControl: Bool,
        query: OverlapQuery
    ) -> Bool {
        var cursor: AXUIElement? = startElement
        for _ in 0 ..< 10 {
            guard let node = cursor else { break }
            let role = WindowGeometryProbe.readAXStringAttribute(node, attribute: kAXRoleAttribute) ?? ""
            if role == "AXWebArea" || role == "AXWindow" || role == "AXApplication" { break }
            if let frame = WindowGeometryProbe.readAXFrameQuartz(node) {
                if frame.insetBy(dx: -8, dy: -8).contains(query.composerQuartz) { break }
                if isPopupCardNode(node, role: role, frame: frame, focusedIsPopupControl: focusedIsPopupControl, query: query) {
                    return true
                }
            }
            cursor = WindowGeometryProbe.readAXElementAttribute(node, attribute: kAXParentAttribute)
        }
        return false
    }

    func isPopupCardNode(
        _ node: AXUIElement,
        role: String,
        frame: CGRect,
        focusedIsPopupControl: Bool,
        query: OverlapQuery
    ) -> Bool {
        let semantic = hasExplicitPopupSemantics(node, role: role)
        let card = focusedIsPopupControl
            && role != "AXScrollArea"
            && frame.width >= 140
            && frame.width <= min(520, query.hostQuartz.width * 0.85)
            && frame.height >= 60
        guard semantic || card else { return false }
        return query.overlapsPopupRect(frame)
    }

    func isElementInsideCachedComposer(_ element: AXUIElement) -> Bool {
        guard let composer = cachedComposerElement else { return false }
        var cursor: AXUIElement? = element
        for _ in 0 ..< 8 {
            guard let node = cursor else { break }
            if CFEqual(node, composer) { return true }
            cursor = WindowGeometryProbe.readAXElementAttribute(node, attribute: kAXParentAttribute)
        }
        return false
    }

    func isFocusedControlInsidePopup(_ element: AXUIElement) -> Bool {
        let role = WindowGeometryProbe.readAXStringAttribute(element, attribute: kAXRoleAttribute) ?? ""
        return ["AXTextField", "AXSearchField", "AXMenuItem", "AXComboBox", "AXMenu", "AXPopUpButton", "AXRadioButton"]
            .contains(role)
    }
}
