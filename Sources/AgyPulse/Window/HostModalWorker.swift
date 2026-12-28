import AgyPulseCore
import ApplicationServices
import Foundation

struct HostModalProbeContext: Sendable {
    let pid: pid_t
    let hostWindowID: Int
    let hostFrameQuartz: CGRect
    let onScreenWindows: [ScreenWindowEntry]
}

actor ModalWorker {
    private let hostProvider: any HostWindowProvider
    private var cachedHostAXWindow: AXUIElement?
    private var cachedPrimaryWebArea: AXUIElement?
    private var nodes = AXProbeNodes()

    init(provider: any HostWindowProvider) { hostProvider = provider }

    func detect(_ context: HostModalProbeContext) -> Bool {
        guard !Task.isCancelled, context.pid != ProcessInfo.processInfo.processIdentifier else { return false }
        // 单次同步检测复用同一节点的几何、语义和子节点。返回、取消、切窗后均不保留本轮快照。
        defer { nodes = AXProbeNodes() }
        let appElement = AXUIElementCreateApplication(context.pid)
        _ = hostProvider.activateAccessibility(appElement: appElement, pid: context.pid)
        guard let hostWindow = resolveHostAXWindow(appElement: appElement, context: context) else {
            return false
        }
        // 一次读取应用级窗口和焦点，保证同轮原生弹窗和网页祖先检查使用相同的焦点快照。
        let fields = AXNodeSnapshot.attributes(appElement, keys: [
            kAXWindowsAttribute, kAXFocusedWindowAttribute, kAXMainWindowAttribute, kAXFocusedUIElementAttribute
        ])
        if detectNativeModalWindow(fields: fields, hostWindow: hostWindow, context: context) {
            return true
        }
        if let children = resolvePrimaryChildren(hostWindow: hostWindow, hostFrameQuartz: context.hostFrameQuartz) {
            let (portalMatched, primaryRoot) = detectBodyPortalModal(
                in: children,
                hostFrameQuartz: context.hostFrameQuartz
            )
            if portalMatched {
                return true
            }
            if let primaryRoot,
               detectRootStackFullscreenModal(from: primaryRoot, hostFrameQuartz: context.hostFrameQuartz) {
                return true
            }
        }
        guard let focused = AXNodeSnapshot.elementValue(fields[3]) else { return false }
        return detectFocusedModalAncestor(focused, hostFrameQuartz: context.hostFrameQuartz)
    }

}

private extension ModalWorker {
    func resolveHostAXWindow(appElement: AXUIElement, context: HostModalProbeContext) -> AXUIElement? {
        if let cached = cachedHostAXWindow {
            let values = AXNodeSnapshot.attributes(cached, keys: [kAXMinimizedAttribute, "AXFrame"])
            if (values[0] as? NSNumber)?.boolValue != true,
               let bounds = AXNodeSnapshot.rectValue(values[1]) ?? WindowGeometryProbe.readAXFrameQuartz(cached),
               WindowGeometryProbe.geometryDistance(bounds, context.hostFrameQuartz) <= WindowGeometryProbe.maxAXGeometryMatchDistance {
                return cached
            }
        }
        let windows = WindowGeometryProbe.collectOrderedHostEntries(
            from: appElement,
            onScreenWindows: context.onScreenWindows,
            pid: context.pid, requireOnScreenMatch: false,
            descriptor: hostProvider.core.descriptor
        )
        let matched = windows.min { lhs, rhs in
            WindowGeometryProbe.geometryDistance(lhs.descriptor.frameQuartz, context.hostFrameQuartz)
                < WindowGeometryProbe.geometryDistance(rhs.descriptor.frameQuartz, context.hostFrameQuartz)
        }?.element
        cachedHostAXWindow = matched
        cachedPrimaryWebArea = nil
        return matched
    }

    func resolvePrimaryChildren(hostWindow: AXUIElement, hostFrameQuartz: CGRect) -> [AXUIElement]? {
        if let cached = cachedPrimaryWebArea {
            let values = AXNodeSnapshot.attributes(cached, keys: [kAXChildrenAttribute, "AXFrame"])
            if let top = values[0] as? [AXUIElement], !top.isEmpty,
               let rect = AXNodeSnapshot.rectValue(values[1]) ?? WindowGeometryProbe.readAXFrameQuartz(cached),
               rect.width >= hostFrameQuartz.width * 0.75 {
                return top
            }
        }
        let candidates = WindowGeometryProbe.collectCandidateAXWebAreas(
            from: hostWindow,
            descriptor: hostProvider.core.descriptor
        )
        var bestArea: AXUIElement?
        var bestScore = Int.min
        var bestChildren: [AXUIElement]?
        for candidate in candidates {
            let top = WindowGeometryProbe.readAXChildrenAttribute(candidate)
            guard !top.isEmpty else { continue }
            var score = 0
            if let rect = WindowGeometryProbe.readAXFrameQuartz(candidate),
               rect.width >= hostFrameQuartz.width * 0.85,
               rect.height >= hostFrameQuartz.height * 0.85 {
                score += 100
            }
            if top.count == 1,
               WindowGeometryProbe.readAXStringArrayAttribute(top[0], attribute: "AXDOMClassList").contains("theme-standalone") {
                score += 200
            }
            if score > bestScore {
                bestScore = score
                bestArea = candidate
                bestChildren = top
            }
        }
        cachedPrimaryWebArea = bestArea
        return bestChildren
    }

    func detectNativeModalWindow(fields: [AnyObject?], hostWindow: AXUIElement, context: HostModalProbeContext) -> Bool {
        var sheetsRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(hostWindow, "AXSheets" as CFString, &sheetsRef) == .success,
           let sheets = sheetsRef as? [AXUIElement], !sheets.isEmpty {
            return true
        }
        guard let allWindows = fields[0] as? [AXUIElement],
              allWindows.contains(where: { !CFEqual($0, hostWindow) }) else { return false }
        let focusedWin = AXNodeSnapshot.elementValue(fields[1])
        let mainWin = AXNodeSnapshot.elementValue(fields[2])
        let descContext = AXWindowDescriptorContext(
            pid: context.pid,
            focusedElement: focusedWin,
            mainElement: mainWin,
            onScreenWindows: context.onScreenWindows
        )
        let hostZIndex = context.onScreenWindows.firstIndex(where: { $0.windowID == context.hostWindowID })

        for (idx, win) in allWindows.enumerated() where !CFEqual(win, hostWindow) {
            if isSiblingModalOrFilePanel(
                win,
                index: idx,
                descContext: descContext,
                hostZIndex: hostZIndex,
                context: context
            ) {
                return true
            }
        }
        return false
    }

    func isSiblingModalOrFilePanel(
        _ win: AXUIElement,
        index: Int,
        descContext: AXWindowDescriptorContext,
        hostZIndex: Int?,
        context: HostModalProbeContext
    ) -> Bool {
        guard let baseDesc = WindowGeometryProbe.buildAXWindowDescriptor(
            win, index: index, context: descContext, probeWebArea: false
        ) else {
            return false
        }
        let sibZ = WindowGeometryProbe.screenZOrderIndex(
            pid: context.pid,
            preferredQuartzRect: baseDesc.frameQuartz,
            in: context.onScreenWindows
        )
        let isAhead = sibZ.flatMap { sz in hostZIndex.map { sz < $0 } } ?? false
        if HostWindowCandidateEvaluator.isNativeModalOrFilePanelSibling(
            baseDesc, hostFrameQuartz: context.hostFrameQuartz, isAheadOfHostInZOrder: isAhead
        ) {
            return true
        }
        let needsWebAreaCheck = !baseDesc.isMinimized
            && baseDesc.frameQuartz.width >= 180
            && baseDesc.frameQuartz.height >= 100
            && baseDesc.frameQuartz.intersects(context.hostFrameQuartz)
            && (baseDesc.isFocusedWindow || isAhead)
        guard needsWebAreaCheck else {
            return false
        }
        let enriched = baseDesc.withHasWebArea(WindowGeometryProbe.hasAXWebArea(in: win, descriptor: hostProvider.core.descriptor))
        return HostWindowCandidateEvaluator.isNativeModalOrFilePanelSibling(
            enriched, hostFrameQuartz: context.hostFrameQuartz, isAheadOfHostInZOrder: isAhead
        )
    }

}

private extension ModalWorker {
    func detectBodyPortalModal(
        in topChildren: [AXUIElement],
        hostFrameQuartz: CGRect
    ) -> (matched: Bool, primaryRoot: AXUIElement?) {
        let rootList = topChildren.count == 1 ? WindowGeometryProbe.readAXChildrenAttribute(topChildren[0]) : topChildren
        guard !rootList.isEmpty else { return (false, nil) }

        let modalPolicy = hostProvider.core.modalPolicy
        var nonRootNodes: [AXUIElement] = []
        var primaryRoot: AXUIElement?
        var skippedAppRoot = false

        for (index, element) in rootList.enumerated() {
            let desc = readDescriptor(element, hostFrameQuartz: hostFrameQuartz, checkVisibleChildIfFullscreen: false)
            if isPrimaryAppContainer(desc, isFirstChild: index == 0, hostFrameQuartz: hostFrameQuartz) {
                primaryRoot = primaryRoot ?? element
                skippedAppRoot = true
                continue
            }
            nonRootNodes.append(element)
        }
        guard !nonRootNodes.isEmpty else { return (false, primaryRoot) }

        var frontier: [(element: AXUIElement, depth: Int)] = nonRootNodes.reversed().map { ($0, 0) }
        var cursor = 0
        let maxVisited = 48
        while !Task.isCancelled && cursor < frontier.count && cursor < maxVisited {
            let current = frontier[cursor]
            cursor += 1
            let desc = readDescriptor(current.element, hostFrameQuartz: hostFrameQuartz, checkVisibleChildIfFullscreen: true)
            if modalPolicy.shouldIgnorePortalNode(desc) { continue }
            if HostInternalModalEvaluator.isExplicitModalDialog(desc, hostQuartz: hostFrameQuartz)
                || (skippedAppRoot && modalPolicy.isPortalBackdropOverlay(desc, hostQuartz: hostFrameQuartz)) {
                return (true, primaryRoot)
            }
            guard current.depth < 4 else { continue }
            for child in nodes.read(current.element).children.suffix(10).reversed() {
                if frontier.count >= maxVisited { break }
                frontier.append((child, current.depth + 1))
            }
        }
        return (false, primaryRoot)
    }

    func detectRootStackFullscreenModal(from primaryRoot: AXUIElement, hostFrameQuartz: CGRect) -> Bool {
        let modalPolicy = hostProvider.core.modalPolicy
        var cursor: AXUIElement? = primaryRoot
        for _ in 0 ..< 4 {
            guard let node = cursor else { break }
            let children = nodes.read(node).children
            var fullscreenSiblingCount = 0
            var nextSpineCandidate: AXUIElement?

            for child in children.prefix(12) {
                let desc = readDescriptor(child, hostFrameQuartz: hostFrameQuartz, checkVisibleChildIfFullscreen: true)
                if modalPolicy.shouldIgnorePortalNode(desc) { continue }
                if HostInternalModalEvaluator.isExplicitModalDialog(desc, hostQuartz: hostFrameQuartz) { return true }
                if let frame = desc.frameQuartz,
                   HostInternalModalEvaluator.isFullscreenOverlayRect(frame, hostQuartz: hostFrameQuartz) {
                    nextSpineCandidate = nextSpineCandidate ?? child
                    if modalPolicy.shouldCountRootStackFullscreenSibling(desc) { fullscreenSiblingCount += 1 }
                }
            }
            if HostInternalModalEvaluator.isRootStackSecondaryFullscreenOverlay(fullscreenSiblingCount: fullscreenSiblingCount) {
                return true
            }
            cursor = nextSpineCandidate
        }
        return false
    }

    func detectFocusedModalAncestor(_ focused: AXUIElement, hostFrameQuartz: CGRect) -> Bool {
        let modalPolicy = hostProvider.core.modalPolicy
        var cursor: AXUIElement? = focused
        for _ in 0 ..< 12 {
            guard let node = cursor else { break }
            let info = nodes.cached(node) ?? AXNodeSnapshot(node)
            let role = info.role
            if role == "AXWebArea" || role == "AXWindow" || role == "AXApplication" { break }
            let desc = readDescriptor(node, snapshot: info, hostFrameQuartz: hostFrameQuartz, checkVisibleChildIfFullscreen: false)
            if modalPolicy.isFocusedFullscreenModalAncestor(desc, hostQuartz: hostFrameQuartz) { return true }
            cursor = info.parent
        }
        return false
    }

    func isPrimaryAppContainer(_ desc: HostInternalModalNodeDescriptor, isFirstChild: Bool, hostFrameQuartz: CGRect) -> Bool {
        let normalizedId = desc.domId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalizedId == "root" || normalizedId == "app" || normalizedId == "__next" {
            return true
        }
        guard isFirstChild,
              !HostInternalModalEvaluator.isExplicitModalDialog(desc, hostQuartz: hostFrameQuartz),
              let frame = desc.frameQuartz else {
            return false
        }
        return frame.width >= hostFrameQuartz.width * 0.85 && frame.height >= hostFrameQuartz.height * 0.85
    }

    func readDescriptor(
        _ element: AXUIElement,
        snapshot: AXNodeSnapshot? = nil,
        hostFrameQuartz: CGRect,
        checkVisibleChildIfFullscreen: Bool
    ) -> HostInternalModalNodeDescriptor {
        let info = snapshot ?? nodes.read(element)
        let frame = info.frame
        let hasContent = checkVisibleChildIfFullscreen
            && frame.map { HostInternalModalEvaluator.isFullscreenOverlayRect($0, hostQuartz: hostFrameQuartz) } == true
            && hasVisibleModalContentChild(in: element)
        return HostInternalModalNodeDescriptor(
            role: info.role, subrole: info.subrole, domId: info.domId, classList: info.classes,
            frameQuartz: frame, isModalAttribute: info.isModal, hasVisibleContentChild: hasContent
        )
    }

    func hasVisibleModalContentChild(in container: AXUIElement) -> Bool {
        for child in nodes.read(container).children.prefix(4) {
            if isVisibleNonIgnoredContentElement(child) { return true }
            for grandChild in nodes.read(child).children.prefix(3)
                where isVisibleNonIgnoredContentElement(grandChild) {
                return true
            }
        }
        return false
    }

    func isVisibleNonIgnoredContentElement(_ element: AXUIElement) -> Bool {
        let info = nodes.read(element)
        guard let frame = info.frame,
              frame.width >= 40, frame.height >= 24 else {
            return false
        }
        let desc = readDescriptor(element, snapshot: info, hostFrameQuartz: .zero, checkVisibleChildIfFullscreen: false)
        return !HostInternalModalEvaluator.isToastOrIgnoredPortal(desc)
    }
}
