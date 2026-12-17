import AgyPulseCore
import ApplicationServices
import CoreGraphics
import Foundation

/// Antigravity 宿主内部应用级模态弹窗（原生 Sheet、WebView 图片灯箱蒙层、居中 Dialog）四通道低开销探针
@MainActor
final class HostInternalModalProbe {
    private static let steadyProbeIntervalNs: UInt64 = 5_000_000_000
    private static let activeModalRecoveryIntervalNs: UInt64 = 800_000_000
    private static let forcedProbeMinIntervalNs: UInt64 = 150_000_000

    private let hostProvider: any HostWindowProvider
    private var cachedPID: pid_t = 0
    private var cachedHostWindowID: Int = 0
    private var cachedHostAXWindow: AXUIElement?
    private var cachedPrimaryWebArea: AXUIElement?
    private var lastProbeUptimeNs: UInt64 = 0
    private var lastResult = false
    private var forceNextProbe = false

    init(hostProvider: any HostWindowProvider = AntigravityWindowProvider.shared) {
        self.hostProvider = hostProvider
    }

    func reset() {
        cachedPID = 0
        cachedHostWindowID = 0
        cachedHostAXWindow = nil
        cachedPrimaryWebArea = nil
        lastProbeUptimeNs = 0
        lastResult = false
        forceNextProbe = false
    }

    func markNeedsImmediateProbe() {
        forceNextProbe = true
    }

    func detectInternalModal(
        pid: pid_t, hostWindowID: Int, hostFrameQuartz: CGRect,
        onScreenWindows: [ScreenWindowEntry] = [], force: Bool = false, isHostActive: Bool = true
    ) -> Bool {
        guard pid > 0, hostWindowID > 0 else {
            reset()
            return false
        }
        if cachedPID != pid || cachedHostWindowID != hostWindowID {
            reset()
            cachedPID = pid
            cachedHostWindowID = hostWindowID
        }

        let nowNs = DispatchTime.now().uptimeNanoseconds
        let isExplicitForce = force
        let hasPendingAXForce = forceNextProbe
        forceNextProbe = false
        let effectiveInterval = hasPendingAXForce
            ? Self.forcedProbeMinIntervalNs
            : (lastResult ? Self.activeModalRecoveryIntervalNs : Self.steadyProbeIntervalNs)
        if !isExplicitForce,
           lastProbeUptimeNs > 0,
           nowNs >= lastProbeUptimeNs,
           (nowNs - lastProbeUptimeNs) < effectiveInterval {
            return lastResult
        }

        let context = HostModalProbeContext(
            pid: pid, hostWindowID: hostWindowID,
            hostFrameQuartz: hostFrameQuartz, onScreenWindows: onScreenWindows
        )
        let detected = runFourChannelProbe(
            context: context,
            skipAXChannels: !isHostActive && !lastResult && !(isExplicitForce || hasPendingAXForce)
        )
        lastProbeUptimeNs = nowNs
        lastResult = detected
        return detected
    }
}

private struct HostModalProbeContext {
    let pid: pid_t; let hostWindowID: Int; let hostFrameQuartz: CGRect; let onScreenWindows: [ScreenWindowEntry]
}

private extension HostInternalModalProbe {
    func runFourChannelProbe(context: HostModalProbeContext, skipAXChannels: Bool) -> Bool {
        if HostWindowCandidateEvaluator.hasFrontSystemFilePanel(
            hostWindowID: context.hostWindowID,
            hostFrameQuartz: context.hostFrameQuartz,
            windowsFrontToBack: context.onScreenWindows
        ) {
            return true
        }
        if skipAXChannels {
            return false
        }
        let appElement = AXUIElementCreateApplication(context.pid)
        _ = hostProvider.activateAccessibility(appElement: appElement, pid: context.pid)
        guard let hostWindow = resolveHostAXWindow(appElement: appElement, context: context) else {
            return false
        }
        if detectNativeModalWindow(appElement: appElement, hostWindow: hostWindow, context: context) {
            return true
        }
        if let webArea = resolvePrimaryWebArea(hostWindow: hostWindow, hostFrameQuartz: context.hostFrameQuartz) {
            let (portalMatched, primaryRoot) = detectBodyPortalModal(
                in: webArea,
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
        return detectFocusedModalAncestor(appElement: appElement, hostFrameQuartz: context.hostFrameQuartz)
    }

    func resolveHostAXWindow(appElement: AXUIElement, context: HostModalProbeContext) -> AXUIElement? {
        if let cached = cachedHostAXWindow,
           WindowGeometryProbe.readAXBoolAttribute(cached, attribute: kAXMinimizedAttribute) != true,
           let bounds = WindowGeometryProbe.readAXFrameQuartz(cached),
           WindowGeometryProbe.geometryDistance(bounds, context.hostFrameQuartz)
               <= WindowGeometryProbe.maxAXGeometryMatchDistance {
            return cached
        }
        let windows = WindowGeometryProbe.copyOrderedHostAXWindows(
            from: appElement,
            onScreenWindows: context.onScreenWindows,
            pid: context.pid,
            descriptor: hostProvider.core.descriptor
        )
        let matched = windows.min { lhs, rhs in
            let d1 = WindowGeometryProbe.readAXFrameQuartz(lhs)
                .map { WindowGeometryProbe.geometryDistance($0, context.hostFrameQuartz) }
                ?? .greatestFiniteMagnitude
            let d2 = WindowGeometryProbe.readAXFrameQuartz(rhs)
                .map { WindowGeometryProbe.geometryDistance($0, context.hostFrameQuartz) }
                ?? .greatestFiniteMagnitude
            return d1 < d2
        }
        cachedHostAXWindow = matched
        cachedPrimaryWebArea = nil
        return matched
    }

    func resolvePrimaryWebArea(hostWindow: AXUIElement, hostFrameQuartz: CGRect) -> AXUIElement? {
        if let cached = cachedPrimaryWebArea,
           !WindowGeometryProbe.readAXChildrenAttribute(cached).isEmpty,
           let rect = WindowGeometryProbe.readAXFrameQuartz(cached),
           rect.width >= hostFrameQuartz.width * 0.75 {
            return cached
        }
        let candidates = WindowGeometryProbe.collectCandidateAXWebAreas(
            from: hostWindow,
            descriptor: hostProvider.core.descriptor
        )
        var bestArea: AXUIElement?
        var bestScore = Int.min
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
            }
        }
        cachedPrimaryWebArea = bestArea
        return bestArea
    }

    func detectNativeModalWindow(appElement: AXUIElement, hostWindow: AXUIElement, context: HostModalProbeContext) -> Bool {
        var sheetsRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(hostWindow, "AXSheets" as CFString, &sheetsRef) == .success,
           let sheets = sheetsRef as? [AXUIElement], !sheets.isEmpty {
            return true
        }
        var winsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &winsRef) == .success,
              let allWindows = winsRef as? [AXUIElement] else {
            return false
        }

        let focusedWin = WindowGeometryProbe.readAXElementAttribute(appElement, attribute: kAXFocusedWindowAttribute)
        let mainWin = WindowGeometryProbe.readAXElementAttribute(appElement, attribute: kAXMainWindowAttribute)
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

    func detectBodyPortalModal(
        in webArea: AXUIElement,
        hostFrameQuartz: CGRect
    ) -> (matched: Bool, primaryRoot: AXUIElement?) {
        let topChildren = WindowGeometryProbe.readAXChildrenAttribute(webArea)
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
        while cursor < frontier.count && cursor < maxVisited {
            let current = frontier[cursor]
            cursor += 1
            let desc = readDescriptor(current.element, hostFrameQuartz: hostFrameQuartz, checkVisibleChildIfFullscreen: true)
            if modalPolicy.shouldIgnorePortalNode(desc) { continue }
            if HostInternalModalEvaluator.isExplicitModalDialog(desc, hostQuartz: hostFrameQuartz)
                || (skippedAppRoot && modalPolicy.isPortalBackdropOverlay(desc, hostQuartz: hostFrameQuartz)) {
                return (true, primaryRoot)
            }
            guard current.depth < 4 else { continue }
            for child in WindowGeometryProbe.readAXChildrenAttribute(current.element).suffix(10).reversed() {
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
            let children = WindowGeometryProbe.readAXChildrenAttribute(node)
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

    func detectFocusedModalAncestor(appElement: AXUIElement, hostFrameQuartz: CGRect) -> Bool {
        guard let focused = WindowGeometryProbe.readAXElementAttribute(appElement, attribute: kAXFocusedUIElementAttribute) else {
            return false
        }
        let modalPolicy = hostProvider.core.modalPolicy
        var cursor: AXUIElement? = focused
        for _ in 0 ..< 12 {
            guard let node = cursor else { break }
            let role = WindowGeometryProbe.readAXStringAttribute(node, attribute: kAXRoleAttribute) ?? ""
            if role == "AXWebArea" || role == "AXWindow" || role == "AXApplication" { break }
            let desc = readDescriptor(node, roleOverride: role, hostFrameQuartz: hostFrameQuartz, checkVisibleChildIfFullscreen: false)
            if modalPolicy.isFocusedFullscreenModalAncestor(desc, hostQuartz: hostFrameQuartz) { return true }
            cursor = WindowGeometryProbe.readAXElementAttribute(node, attribute: kAXParentAttribute)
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
        roleOverride: String? = nil,
        hostFrameQuartz: CGRect,
        checkVisibleChildIfFullscreen: Bool
    ) -> HostInternalModalNodeDescriptor {
        let role = roleOverride ?? WindowGeometryProbe.readAXStringAttribute(element, attribute: kAXRoleAttribute) ?? ""
        let subrole = WindowGeometryProbe.readAXStringAttribute(element, attribute: kAXSubroleAttribute) ?? ""
        let domId = WindowGeometryProbe.readAXStringAttribute(element, attribute: "AXDOMIdentifier") ?? ""
        let classes = WindowGeometryProbe.readAXStringArrayAttribute(element, attribute: "AXDOMClassList")
        let frame = WindowGeometryProbe.readAXFrameQuartz(element)
        let isModal = WindowGeometryProbe.readAXBoolAttribute(element, attribute: kAXModalAttribute) == true
        let hasContent = checkVisibleChildIfFullscreen
            && frame.map { HostInternalModalEvaluator.isFullscreenOverlayRect($0, hostQuartz: hostFrameQuartz) } == true
            && hasVisibleModalContentChild(in: element)
        return HostInternalModalNodeDescriptor(
            role: role, subrole: subrole, domId: domId, classList: classes,
            frameQuartz: frame, isModalAttribute: isModal, hasVisibleContentChild: hasContent
        )
    }

    func hasVisibleModalContentChild(in container: AXUIElement) -> Bool {
        for child in WindowGeometryProbe.readAXChildrenAttribute(container).prefix(4) {
            if isVisibleNonIgnoredContentElement(child) { return true }
            for grandChild in WindowGeometryProbe.readAXChildrenAttribute(child).prefix(3)
                where isVisibleNonIgnoredContentElement(grandChild) {
                return true
            }
        }
        return false
    }

    func isVisibleNonIgnoredContentElement(_ element: AXUIElement) -> Bool {
        guard let frame = WindowGeometryProbe.readAXFrameQuartz(element),
              frame.width >= 40, frame.height >= 24 else {
            return false
        }
        let desc = readDescriptor(element, hostFrameQuartz: .zero, checkVisibleChildIfFullscreen: false)
        return !HostInternalModalEvaluator.isToastOrIgnoredPortal(desc)
    }
}
