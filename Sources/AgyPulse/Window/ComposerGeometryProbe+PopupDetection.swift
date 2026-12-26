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
        let throttleNs = cachedPopupObscured ? Self.popupRecoveryThrottleNs : Self.popupProbeThrottleNs
        let dueByThrottle = lastPopupProbeUptimeNs == 0
            || nowNs < lastPopupProbeUptimeNs
            || (nowNs - lastPopupProbeUptimeNs) >= throttleNs
        let forcedAllowed = options.forcePopupCheck && (
            options.forceRebind
                || lastPopupProbeUptimeNs == 0
                || nowNs < lastPopupProbeUptimeNs
                || (nowNs - lastPopupProbeUptimeNs) >= Self.minForcedPopupIntervalNs
        )
        if forcedAllowed || ((options.isHostActive || cachedPopupObscured) && dueByThrottle) {
            cachedPopupObscured = detectPopupOverlap(
                pid: pid,
                hostWindowID: hostWindowID,
                hostFrameQuartz: hostFrameQuartz,
                composerQuartz: effectiveQuartz,
                options: options
            )
            lastPopupProbeUptimeNs = nowNs
        }
        return cachedPopupObscured
    }

    func detectPopupOverlap(
        pid: pid_t,
        hostWindowID: Int,
        hostFrameQuartz: CGRect,
        composerQuartz: CGRect,
        options: ProbeOptions
    ) -> Bool {
        let expectedZone = ComposerPopupOverlapGeometry.expectedBarZoneQuartz(
            composerQuartz: composerQuartz, barHeight: options.expectedBarHeight
        )
        let query = OverlapQuery(
            pid: pid,
            expectedZone: expectedZone,
            composerQuartz: composerQuartz,
            hostQuartz: hostFrameQuartz,
            pointerQuartz: options.pointerQuartz,
            isPointerOnStatusBar: options.isPointerOnStatusBar
        )
        if detectFrontChildPopupWindow(pid: pid, hostWindowID: hostWindowID, query: query) {
            return true
        }
        // 连续滚动和键入优先命中当前焦点与实际覆盖区。仅对同一位置的阴性结果合并全树补查。
        if detectFocusedPopupAncestor(pid: pid, query: query) || detectPointHitInlinePopup(pid: pid, query: query) {
            return true
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard cachedPopupObscured || options.forceRebind || lastPopupTreeScan != expectedZone
            || now - lastPopupTreeScanTime >= 1.5 else { return false }
        lastPopupTreeScan = expectedZone
        lastPopupTreeScanTime = now
        var tree = PopupTree()
        return detectExpandedComposerPopupTrigger(tree: &tree) || detectComposerInlinePopups(query: query, tree: &tree)
            || detectPortalOrSiblingPopup(query: query)
    }

    /// 同一轮检测的按钮与内联菜单遍历共享节点快照。离开探测后释放全部句柄。
    struct PopupTree {
        private var nodes: [AXUIElement: AXNodeSnapshot] = [:]

        mutating func read(_ element: AXUIElement) -> AXNodeSnapshot {
            if let node = nodes[element] { return node }
            let node = AXNodeSnapshot(element, includeChildren: true)
            nodes[element] = node
            return node
        }
    }

    func hasExplicitPopupSemantics(
        _ element: AXUIElement,
        role: String,
        subrole: String? = nil,
        domId: String? = nil,
        classes: [String]? = nil,
        roleDescription: String? = nil
    ) -> Bool {
        let resolvedSubrole = subrole ?? WindowGeometryProbe.readAXStringAttribute(element, attribute: kAXSubroleAttribute) ?? ""
        if Self.popupRoles.contains(role) {
            // Markdown 正文无序/有序列表为 AXList + AXContentList，绝非浮层弹窗
            if role == "AXList" && resolvedSubrole == "AXContentList" {
                return false
            }
            return true
        }
        let roleDesc = roleDescription ?? WindowGeometryProbe.readAXStringAttribute(element, attribute: kAXRoleDescriptionAttribute) ?? ""
        let resolvedDomId = domId ?? WindowGeometryProbe.readAXStringAttribute(element, attribute: "AXDOMIdentifier") ?? ""
        let resolvedClasses = (classes ?? WindowGeometryProbe.readAXStringArrayAttribute(element, attribute: "AXDOMClassList"))
            .joined(separator: " ")
        let combined = "\(resolvedSubrole) \(roleDesc) \(resolvedDomId) \(resolvedClasses)".lowercased()
        guard !combined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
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

    func isExpandedPopupTrigger(_ node: AXUIElement, role: String? = nil) -> Bool {
        guard WindowGeometryProbe.readAXBoolAttribute(node, attribute: kAXExpandedAttribute) == true else {
            return false
        }
        let resolvedRole = role ?? WindowGeometryProbe.readAXStringAttribute(node, attribute: kAXRoleAttribute) ?? ""
        if resolvedRole == "AXPopUpButton" || resolvedRole == "AXMenuButton" {
            return true
        }
        return WindowGeometryProbe.readAXBoolAttribute(node, attribute: "AXHasPopup") == true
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
        let topChildren = WindowGeometryProbe.readAXChildrenAttribute(webArea)
        let rootList = topChildren.count == 1
            ? WindowGeometryProbe.readAXChildrenAttribute(topChildren[0])
            : topChildren
        guard !rootList.isEmpty else { return false }

        let (nonRootNodes, skippedAppRoot) = partitionPortalRootNodes(from: rootList, query: query)
        var frontier = buildPortalFrontier(from: nonRootNodes)
        var cursor = 0
        let maxVisited = 64

        while !Task.isCancelled && cursor < frontier.count && cursor < maxVisited {
            let current = frontier[cursor]
            cursor += 1
            switch evaluatePortalNode(current.element, allowUnmarkedOverlay: skippedAppRoot, query: query) {
            case .ignore:
                continue
            case .matched:
                return true
            case .continueScan:
                guard current.depth < 5 else { continue }
                for child in WindowGeometryProbe.readAXChildrenAttribute(current.element).suffix(10).reversed() {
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
            let info = AXNodeSnapshot(element)
            let domId = info.domId
            let frame = info.frame
            let isPopup = hasExplicitPopupSemantics(
                element, role: info.role, subrole: info.subrole, domId: domId, classes: info.classes
            )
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
        _ element: AXUIElement,
        allowUnmarkedOverlay: Bool,
        query: OverlapQuery
    ) -> PortalNodeOutcome {
        let info = AXNodeSnapshot(element)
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
        let isSemantic = hasExplicitPopupSemantics(element, role: role, subrole: subrole, domId: domId, classes: classes)
        if (isSemantic || allowUnmarkedOverlay) && overlapsStandard {
            let hasInteractive = Self.popupRoles.contains(role) || hasInteractiveOrPopupDescendant(element)
            if ComposerPopupOverlapGeometry.shouldTreatPortalNodeAsPopup(role: role, hasInteractiveDescendant: hasInteractive) {
                return .matched
            }
        }
        let roleDesc = WindowGeometryProbe.readAXStringAttribute(element, attribute: kAXRoleDescriptionAttribute) ?? ""
        let metadata = PortalNodeMetadata(
            role: role, subrole: subrole, roleDescription: roleDesc, domId: domId, classes: classes, frame: frame
        )
        if evaluateReadOnlyHoverPortalNode(element, metadata: metadata, allowUnmarkedOverlay: allowUnmarkedOverlay, query: query) {
            return .matched
        }
        return WindowGeometryProbe.readAXChildrenAttribute(element).isEmpty ? .ignore : .continueScan
    }

    func scanWrapperSiblingPopups(wrapper: AXUIElement, query: OverlapQuery) -> Bool {
        guard let parent = WindowGeometryProbe.readAXElementAttribute(wrapper, attribute: kAXParentAttribute) else {
            return false
        }
        for sibling in WindowGeometryProbe.readAXChildrenAttribute(parent) {
            if CFEqual(sibling, wrapper) { continue }
            if let composer = cachedComposerElement, CFEqual(sibling, composer) { continue }
            let role = WindowGeometryProbe.readAXStringAttribute(sibling, attribute: kAXRoleAttribute) ?? ""
            guard hasExplicitPopupSemantics(sibling, role: role),
                  let frame = WindowGeometryProbe.readAXFrameQuartz(sibling) else {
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
            if current.depth > 0 {
                let role = WindowGeometryProbe.readAXStringAttribute(current.element, attribute: kAXRoleAttribute) ?? ""
                if Self.interactiveOrPopupDescendantRoles.contains(role) {
                    return true
                }
                let subrole = WindowGeometryProbe.readAXStringAttribute(current.element, attribute: kAXSubroleAttribute) ?? ""
                if subrole == "AXDialog" || subrole == "AXFloatingWindow" || subrole == "AXPopover" {
                    return true
                }
            }
            guard current.depth < 8 else { continue }
            for child in WindowGeometryProbe.readAXChildrenAttribute(current.element) {
                if queue.count >= maxVisited { break }
                queue.append((child, current.depth + 1))
            }
        }
        return false
    }
}
