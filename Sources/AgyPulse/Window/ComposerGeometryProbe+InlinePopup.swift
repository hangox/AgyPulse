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
    func detectComposerInlinePopups(query: OverlapQuery, tree: inout PopupTree) -> Bool {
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
        while !Task.isCancelled && cursor < queue.count && cursor < maxNodes {
            let current = queue[cursor]
            cursor += 1
            let info = tree.read(current.element)
            if current.depth > 0, tree.firstVisit(current.element), evaluateInlinePopupNode(info, query: query) {
                return true
            }
            guard current.depth < maxDepth else { continue }
            for child in info.children {
                if queue.count >= maxNodes { break }
                if queue.contains(where: { CFEqual($0.element, child) }) { continue }
                if Self.inlinePopupSkipRoles.contains(tree.read(child).role) { continue }
                queue.append((child, current.depth + 1))
            }
        }
        return false
    }

    /// 通道 6：在状态条预期区域做轻量定点 AX 命中兜底，识别直接覆盖状态条区域的浮层列表与悬停气泡
    func detectPointHitInlinePopup(pid: pid_t, query: OverlapQuery, plan: ComposerPopupGate.Plan, tree: inout PopupTree) -> Bool {
        guard let target = ComposerHostHitTarget(pid: pid) else { return false }
        let sampleXs = plan.sampleXs
        let sampleY = Float(max(query.hostQuartz.minY + 12, query.expectedZone.midY))

        var hits: Set<AXUIElement> = []
        for sampleX in sampleXs {
            guard !Task.isCancelled else { return false }
            // 同一个命中节点只需要沿父链做一次遮挡分类。
            guard let hitElement = target.element(x: sampleX, y: sampleY), hits.insert(hitElement).inserted else { continue }
            if hasInlinePopupAncestor(startingAt: hitElement, query: query, tree: &tree) {
                return true
            }
        }
        return false
    }

    /// 通道 3：追踪当前焦点元素祖先链中的弹出面板/触发按钮
    func detectFocusedPopupAncestor(pid: pid_t, query: OverlapQuery, tree: inout PopupTree) -> Bool {
        guard pid > 0,
              let focused = WindowGeometryProbe.readAXElementAttribute(
                  AXUIElementCreateApplication(pid),
                  attribute: kAXFocusedUIElementAttribute
              ) else {
            return false
        }
        // 聚焦的是已绑定的编辑区时，单独的按钮、内联菜单与命中探测已经覆盖其余分支。
        if let field = cachedTextFieldElement, CFEqual(focused, field) { return false }
        return scanFocusedAncestors(focused, query: query, tree: &tree)
    }

    private func scanFocusedAncestors(_ focused: AXUIElement, query: OverlapQuery, tree: inout PopupTree) -> Bool {
        // 展开态、所属输入框、几何和语义共用一次祖先遍历，不再按属性重复爬树。
        var cursor: AXUIElement? = focused
        var expanded = false
        var inside = false
        var control = false
        var checkCards = true
        for depth in 0 ..< 10 {
            guard let node = cursor, !Task.isCancelled else { break }
            let info = tree.read(node, includeChildren: depth < 3)
            if ["AXWebArea", "AXWindow", "AXApplication"].contains(info.role) { break }
            if depth == 0 { control = Self.popupControlRoles.contains(info.role) }
            if depth < 3 && info.expandedPopup { expanded = true }
            if depth < 8, let composer = cachedComposerElement, CFEqual(node, composer) { inside = true }
            if expanded && inside { return true }
            if checkCards, let frame = info.frame {
                checkCards = !frame.insetBy(dx: -8, dy: -8).contains(query.composerQuartz)
                if checkCards && isPopupCardNode(info, frame: frame, focusedIsPopupControl: control, query: query) { return true }
            }
            if !checkCards && depth >= 2 && (!expanded || depth >= 7) { break }
            cursor = info.parent
        }
        return false
    }
}

extension ComposerGeometryProbe {
    static func buildPointHitSampleXs(for expectedZone: CGRect) -> [Float] {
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
}

private extension ComposerGeometryProbe {
    func evaluateInlinePopupNode(_ info: AXNodeSnapshot, query: OverlapQuery) -> Bool {
        let element = info.element
        // 先排除不可能覆盖状态条的节点，仍向下遍历，子菜单允许溢出父容器。
        guard let frame = info.frame,
              (frame.minY < query.composerQuartz.minY - 6 && query.overlapsPopupRect(frame))
                || shouldEvaluateInlineHoverText(frame: frame, query: query),
              !info.isHidden else { return false }
        let role = info.role
        if Self.inlinePopupSkipRoles.contains(role) {
            return false
        }
        let subrole = info.subrole
        let classList = info.classes
        guard !(role == "AXList" && subrole == "AXContentList"),
              !ComposerPopupOverlapGeometry.isScrollableMessageContainerClassList(classList) else { return false }
        guard !ComposerPopupOverlapGeometry.isHiddenByCSSClassList(
            classList,
            allowPointerEventsNone: false
        ),
        !ComposerPopupOverlapGeometry.isFloatingScrollBallClassList(classList),
        !isCompactFloatingControlNode(role: role, classList: classList, frame: frame, query: query) else {
            return false
        }

        let roleDesc = info.roleDescription
        let domId = info.domId
        let semantic = hasExplicitPopupSemantics(info)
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
        let isGhost = shouldCheckReadableText ? isInlineGhostSignature(for: element, metadata: metadata) : false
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
            isGhostSignature: isGhost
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

    func hasInlinePopupAncestor(
        startingAt startElement: AXUIElement, query: OverlapQuery, tree: inout PopupTree
    ) -> Bool {
        // 先沿父链收集至 WebArea 或输入框包络之前：若命中主消息滚动区或回底圆球，整条链直接排除
        let nodes = tree.nodes
        var candidates: [AXNodeSnapshot] = []
        let allowed = tree.paths.allows(startElement, limit: 10) { node in
            let info = nodes.read(node, includeChildren: false)
            let role = info.role
            if role == "AXWebArea" || role == "AXWindow" || role == "AXApplication" { return .boundary }
            let classes = info.classes
            if ComposerPopupOverlapGeometry.isScrollableMessageContainerClassList(classes)
                || ComposerPopupOverlapGeometry.isFloatingScrollBallClassList(classes) { return .blocked }
            if let frame = info.frame {
                if isCompactFloatingControlNode(role: role, classList: classes, frame: frame, query: query) {
                    return .blocked
                }
                if frame.insetBy(dx: -8, dy: -8).contains(query.composerQuartz) { return .boundary }
            }
            candidates.append(info)
            return .next(info.parent)
        }
        return allowed && candidates.contains { tree.firstVisit($0.element) && evaluateInlinePopupNode($0, query: query) }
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

    static let popupControlRoles: Set<String> = [
        "AXTextField", "AXSearchField", "AXMenuItem", "AXComboBox", "AXMenu", "AXPopUpButton", "AXRadioButton"
    ]

    func isPopupCardNode(
        _ info: AXNodeSnapshot,
        frame: CGRect,
        focusedIsPopupControl: Bool,
        query: OverlapQuery
    ) -> Bool {
        guard query.overlapsPopupRect(frame) else { return false }
        let semantic = hasExplicitPopupSemantics(info)
        let card = focusedIsPopupControl
            && info.role != "AXScrollArea"
            && frame.width >= 140
            && frame.width <= min(520, query.hostQuartz.width * 0.85)
            && frame.height >= 60
        return semantic || card
    }
}
