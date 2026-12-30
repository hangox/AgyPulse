import AgyPulseCore
import ApplicationServices
import CoreGraphics
import Foundation

/// 输入框上方浮层弹窗五通道协同探针（覆盖子浮窗、展开触发按钮、焦点弹窗链、Portal 尾节点与同级弹层）
extension ComposerGeometryProbe {
    private static let popupSemanticKeywords: [String] = [
        "dialog", "popover", "popup", "menu", "dropdown",
        "listbox", "radix", "floating", "portal", "overlay", "picker",
        "base-ui", "typeahead", "combobox", "submenu", "tooltip",
    ]
    private static let popupRoles: Set<String> = [
        "AXList", "AXMenu", "AXPopover", "AXDialog", "AXSheet", "AXMenuBarItem",
    ]
    private static let interactiveOrPopupDescendantRoles: Set<String> = [
        "AXList", "AXMenu", "AXMenuItem", "AXButton", "AXPopUpButton", "AXMenuButton",
        "AXTextField", "AXSearchField", "AXComboBox", "AXRadioButton", "AXCheckBox",
        "AXLink", "AXRow", "AXDialog", "AXPopover", "AXSheet",
        "AXTabGroup", "AXSlider", "AXSwitch",
    ]
    private static let composerTriggerSkipRoles: Set<String> = [
        "AXTextArea", "AXStaticText", "AXImage", "AXScrollBar",
    ]
    private static let expandedCheckableTriggerRoles: Set<String> = [
        "AXPopUpButton", "AXMenuButton", "AXButton", "AXComboBox", "AXDisclosureTriangle",
    ]

    func resolvePopupOverlapWithThrottle(
        pid: pid_t, hostWindowID: Int, hostFrameQuartz: CGRect, effectiveQuartz: CGRect, options: ProbeOptions
    ) -> Bool {
        let nowNs = DispatchTime.now().uptimeNanoseconds
        let zone = ComposerPopupOverlapGeometry.expectedBarZoneQuartz(
            composerQuartz: effectiveQuartz, barHeight: options.expectedBarHeight
        )
        guard !Task.isCancelled else { return cachedPopupObscured }
        if let plan = popupScan.plan(
            zone: zone, now: nowNs, previous: lastPopupProbeUptimeNs, obscured: cachedPopupObscured, options: options
        ) {
            let query = OverlapQuery(
                pid: pid, expectedZone: plan.zone, composerQuartz: effectiveQuartz, hostQuartz: hostFrameQuartz,
                pointerQuartz: options.pointerQuartz, isPointerOnStatusBar: options.isPointerOnStatusBar
            )
            let obscured = detectPopupOverlap(hostWindowID: hostWindowID, query: query, plan: plan)
            guard !Task.isCancelled else { return cachedPopupObscured }
            cachedPopupObscured = obscured
            lastPopupProbeUptimeNs = nowNs
        }
        return cachedPopupObscured
    }

    func detectPopupOverlap(hostWindowID: Int, query: OverlapQuery, plan: ComposerPopupGate.Plan) -> Bool {
        let pid = query.pid
        if detectFrontChildPopupWindow(pid: pid, hostWindowID: hostWindowID, query: query) {
            return true
        }
        // 原生子窗与焦点链优先。阴性结果只能复用于同一区域，菜单与恢复始终覆盖五点。
        var tree = PopupTree(nodes: roundNodes)
        if detectFocusedPopupAncestor(pid: pid, query: query, tree: &tree)
            || detectPointHitInlinePopup(pid: pid, query: query, plan: plan, tree: &tree) {
            return true
        }
        guard plan.scanTree else { return false }
        return detectExpandedComposerPopupTrigger(tree: &tree) || detectComposerInlinePopups(query: query, tree: &tree)
            || detectPortalOrSiblingPopup(query: query)
    }

    /// 同一轮检测的按钮与内联菜单遍历共享节点快照。离开探测后释放全部句柄。
    struct PopupTree {
        let nodes: AXProbeNodes
        var paths = PopupAncestorPaths<AXUIElement>()

        init(nodes: AXProbeNodes = AXProbeNodes()) {
            self.nodes = nodes
        }

        private var evaluated: Set<AXUIElement> = []

        // 任一阳性都会结束整轮查询。仅在相同指针和遮挡区内跳过已排除的共同祖先。
        mutating func firstVisit(_ element: AXUIElement) -> Bool {
            evaluated.insert(element).inserted
        }

        func read(_ element: AXUIElement, includeChildren: Bool = true) -> AXNodeSnapshot {
            nodes.read(element, includeChildren: includeChildren)
        }
    }

    func hasExplicitPopupSemantics(_ info: AXNodeSnapshot) -> Bool {
        if Self.popupRoles.contains(info.role) {
            // 消息正文中的 Markdown 列表不是弹窗。
            return info.role != "AXList" || info.subrole != "AXContentList"
        }
        let combined = [info.subrole, info.roleDescription, info.domId, info.classes.joined(separator: " ")]
            .joined(separator: " ").lowercased()
        return Self.popupSemanticKeywords.contains { combined.contains($0) }
    }

    struct OverlapQuery {
        let pid: pid_t
        let expectedZone: CGRect
        let composerQuartz: CGRect
        let hostQuartz: CGRect
        let pointerQuartz: CGPoint?
        let isPointerOnStatusBar: Bool

        func overlapsPopupRect(_ rect: CGRect) -> Bool {
            ComposerPopupOverlapGeometry.isPopupOverlayRect(
                rect, overlapping: expectedZone, composerQuartz: composerQuartz, hostQuartz: hostQuartz
            )
        }

        func overlapsHoverTooltipRect(_ rect: CGRect) -> Bool {
            ComposerPopupOverlapGeometry.isHoverTooltipOverlayRect(
                rect, overlapping: expectedZone, composerQuartz: composerQuartz, hostQuartz: hostQuartz
            )
        }
    }
}

private extension ComposerGeometryProbe {
    enum PortalNodeOutcome {
        case ignore
        case matched
        case continueScan
    }

    func detectFrontChildPopupWindow(pid: pid_t, hostWindowID: Int, query: OverlapQuery) -> Bool {
        for entry in WindowGeometryProbe.readOnScreenWindowsFrontToBack() {
            if entry.windowID == hostWindowID { break }
            guard entry.ownerPID == Int32(pid), entry.alpha > 0.05 else { continue }
            if query.overlapsPopupRect(entry.boundsQuartz) { return true }
        }
        return false
    }

    func detectExpandedComposerPopupTrigger(tree: inout PopupTree) -> Bool {
        guard let root = cachedStackWrapperElement ?? cachedComposerElement else {
            return false
        }
        var queue: [(element: AXUIElement, depth: Int)] = [(root, 0)]
        var cursor = 0
        let maxVisited = 40
        while !Task.isCancelled && cursor < queue.count && cursor < maxVisited {
            let current = queue[cursor]
            cursor += 1
            let info = tree.read(current.element)
            if Self.composerTriggerSkipRoles.contains(info.role) {
                continue
            }
            if Self.expandedCheckableTriggerRoles.contains(info.role), info.expandedPopup {
                return true
            }
            guard current.depth < 5 else { continue }
            for child in info.children {
                if queue.count >= maxVisited { break }
                queue.append((child, current.depth + 1))
            }
        }
        return false
    }

    func detectPortalOrSiblingPopup(query: OverlapQuery) -> Bool {
        if let webArea = cachedWebArea, scanWebAreaPortalNodes(webArea: webArea, query: query) {
            return true
        }
        if let wrapper = cachedStackWrapperElement, scanWrapperSiblingPopups(wrapper: wrapper, query: query) {
            return true
        }
        return false
    }

    func scanWebAreaPortalNodes(webArea: AXUIElement, query: OverlapQuery) -> Bool {
        let topChildren = roundNodes.read(webArea).children
        let rootList = topChildren.count == 1
            ? roundNodes.read(topChildren[0]).children
            : topChildren
        guard !rootList.isEmpty else { return false }

        let (nonRootNodes, skippedAppRoot) = partitionPortalRootNodes(from: rootList, query: query)
        var frontier = buildPortalFrontier(from: nonRootNodes)
        var cursor = 0
        let maxVisited = 64

        while !Task.isCancelled && cursor < frontier.count && cursor < maxVisited {
            let current = frontier[cursor]
            cursor += 1
            let info = roundNodes.read(current.element)
            switch evaluatePortalNode(info, allowUnmarkedOverlay: skippedAppRoot, query: query) {
            case .ignore:
                continue
            case .matched:
                return true
            case .continueScan:
                guard current.depth < 5 else { continue }
                for child in info.children.suffix(10).reversed() {
                    if frontier.count >= maxVisited { break }
                    frontier.append((child, current.depth + 1))
                }
            }
        }
        return false
    }

    func partitionPortalRootNodes(
        from rootList: [AXUIElement],
        query: OverlapQuery
    ) -> (candidates: [AXUIElement], skippedAppRoot: Bool) {
        var candidates: [AXUIElement] = []
        var skippedAppRoot = false
        for (index, element) in rootList.enumerated() {
            let info = roundNodes.read(element)
            let domId = info.domId
            let frame = info.frame
            let isPopup = hasExplicitPopupSemantics(info)
            if ComposerPopupOverlapGeometry.isPrimaryAppRootContainer(
                domId: domId, frameQuartz: frame, composerQuartz: query.composerQuartz,
                hostQuartz: query.hostQuartz, isFirstChild: index == 0, hasExplicitPopupSemantics: isPopup
            ) {
                skippedAppRoot = true
                continue
            }
            candidates.append(element)
        }
        return (candidates, skippedAppRoot)
    }

    func buildPortalFrontier(from nonRootNodes: [AXUIElement]) -> [(element: AXUIElement, depth: Int)] {
        var frontier: [(element: AXUIElement, depth: Int)] = []
        for candidate in nonRootNodes.suffix(24).reversed() + nonRootNodes.prefix(8)
            where !frontier.contains(where: { CFEqual($0.element, candidate) }) {
            frontier.append((candidate, 0))
        }
        return frontier
    }

    func evaluatePortalNode(
        _ info: AXNodeSnapshot,
        allowUnmarkedOverlay: Bool,
        query: OverlapQuery
    ) -> PortalNodeOutcome {
        let element = info.element
        let role = info.role
        let subrole = info.subrole
        let domId = info.domId
        let classes = info.classes
        if ComposerPopupOverlapGeometry.shouldIgnorePortalNode(role: role, subrole: subrole, domId: domId, classList: classes) {
            return .ignore
        }
        guard let frame = info.frame else {
            return .continueScan
        }
        let overlapsStandard = query.overlapsPopupRect(frame)
        let overlapsHover = query.overlapsHoverTooltipRect(frame)
        guard overlapsStandard || overlapsHover else {
            return .continueScan
        }
        if ComposerPopupOverlapGeometry.isFloatingBottomScrollButtonRect(
            frame, expectedBarZone: query.expectedZone, composerQuartz: query.composerQuartz
        ) {
            return .ignore
        }
        let isSemantic = hasExplicitPopupSemantics(info)
        if (isSemantic || allowUnmarkedOverlay) && overlapsStandard {
            let hasInteractive = Self.popupRoles.contains(role) || hasInteractiveOrPopupDescendant(element)
            if ComposerPopupOverlapGeometry.shouldTreatPortalNodeAsPopup(role: role, hasInteractiveDescendant: hasInteractive) {
                return .matched
            }
        }
        let roleDesc = info.roleDescription
        let metadata = PortalNodeMetadata(
            role: role, subrole: subrole, roleDescription: roleDesc, domId: domId, classes: classes, frame: frame
        )
        if evaluateReadOnlyHoverPortalNode(element, metadata: metadata, allowUnmarkedOverlay: allowUnmarkedOverlay, query: query) {
            return .matched
        }
        return info.children.isEmpty ? .ignore : .continueScan
    }

    func scanWrapperSiblingPopups(wrapper: AXUIElement, query: OverlapQuery) -> Bool {
        guard let parent = roundNodes.read(wrapper).parent else {
            return false
        }
        for sibling in roundNodes.read(parent).children {
            if CFEqual(sibling, wrapper) { continue }
            if let composer = cachedComposerElement, CFEqual(sibling, composer) { continue }
            let info = roundNodes.read(sibling, includeChildren: false)
            guard hasExplicitPopupSemantics(info), let frame = info.frame else {
                continue
            }
            let isFloatingBall = ComposerPopupOverlapGeometry.isFloatingBottomScrollButtonRect(
                frame, expectedBarZone: query.expectedZone, composerQuartz: query.composerQuartz
            )
            if !isFloatingBall && query.overlapsPopupRect(frame) { return true }
        }
        return false
    }
}

extension ComposerGeometryProbe {
    func hasInteractiveOrPopupDescendant(_ root: AXUIElement) -> Bool {
        var queue: [(element: AXUIElement, depth: Int)] = [(root, 0)]
        var cursor = 0
        let maxVisited = 48
        while !Task.isCancelled && cursor < queue.count && cursor < maxVisited {
            let current = queue[cursor]
            cursor += 1
            let info = roundNodes.read(current.element)
            if current.depth > 0 {
                let role = info.role
                if Self.interactiveOrPopupDescendantRoles.contains(role) {
                    return true
                }
                let subrole = info.subrole
                if subrole == "AXDialog" || subrole == "AXFloatingWindow" || subrole == "AXPopover" {
                    return true
                }
            }
            guard current.depth < 8 else { continue }
            for child in info.children {
                if queue.count >= maxVisited { break }
                queue.append((child, current.depth + 1))
            }
        }
        return false
    }
}
