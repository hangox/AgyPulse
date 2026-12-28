import AgyPulseCore
import ApplicationServices
import Foundation

extension WindowGeometryProbe {
    private static let ignoredSubtreeRoles: Set<String> = [
        "AXOutline", "AXTable", "AXMenu", "AXMenuBar",
        "AXToolbar", "AXStaticText", "AXImage", "AXButton",
    ]

    /// 兜底 `AXWebArea` 候选的已读缓存项（消除重复 IPC 与三元组）
    struct FallbackWebAreaEntry {
        let element: AXUIElement
        let urlText: String
        let hasChildren: Bool
    }

    /// 候选 `AXWebArea` 分类结果（区分本地宿主页、外站浏览器页与无 URL 兜底页）
    public struct AXWebAreaClassification {
        let primaryHostAreas: [AXUIElement]
        let secondaryHttpAreas: [AXUIElement]
        let secondaryHttpKnownURLs: [String]
        let fallbackAreas: [AXUIElement]
        let primaryHostCandidates: [HostWebAreaRouteCandidate]
        let primaryHostKnownURLs: [String]
        let fallbackEntries: [FallbackWebAreaEntry]

        var orderedCandidates: [AXUIElement] { primaryHostAreas + secondaryHttpAreas + fallbackAreas }

        var match: HostWebAreaMatch {
            if !primaryHostAreas.isEmpty { return .primaryHost }
            if !fallbackAreas.isEmpty { return .fallbackOnly }
            if !secondaryHttpAreas.isEmpty { return .externalWebOnly }
            return .absent
        }

        init(
            primaryHostAreas: [AXUIElement],
            secondaryHttpAreas: [AXUIElement],
            fallbackAreas: [AXUIElement],
            secondaryHttpKnownURLs: [String] = [],
            primaryHostCandidates: [HostWebAreaRouteCandidate] = [],
            primaryHostKnownURLs: [String] = [],
            fallbackEntries: [FallbackWebAreaEntry] = []
        ) {
            self.primaryHostAreas = primaryHostAreas
            self.secondaryHttpAreas = secondaryHttpAreas
            self.secondaryHttpKnownURLs = secondaryHttpKnownURLs
            self.fallbackAreas = fallbackAreas
            self.primaryHostCandidates = primaryHostCandidates
            self.primaryHostKnownURLs = primaryHostKnownURLs
            self.fallbackEntries = fallbackEntries
        }
    }

    /// 浅层有界 BFS 分类收集候选 AXWebArea（按宿主描述符优先匹配主宿主页，复用已读元信息避免重复 IPC）
    static func classifyCandidateAXWebAreas(
        from windowElement: AXUIElement,
        descriptor: any HostPlatformDescriptor = AntigravityPlatformDescriptor.shared,
        windowFrameQuartz: CGRect? = nil,
        windowTitle: String? = nil
    ) -> AXWebAreaClassification {
        let maxDepth = 12
        let maxVisitedNodes = 150
        var queue: [(element: AXUIElement, depth: Int)] = [(windowElement, 0)]
        var visited: Set<AXUIElement> = [windowElement]
        var cursor = 0
        var primaryEntries: [(element: AXUIElement, urlText: String)] = []
        var secondaryEntries: [(element: AXUIElement, urlText: String)] = []
        var fallbackEntries: [FallbackWebAreaEntry] = []

        while !Task.isCancelled && cursor < queue.count && cursor < maxVisitedNodes {
            let current = queue[cursor]
            cursor += 1
            let fields = AXNodeSnapshot.attributes(current.element, keys: [kAXRoleAttribute, kAXChildrenAttribute, kAXURLAttribute])
            let role = fields[0] as? String
            let children = fields[1] as? [AXUIElement] ?? []
            if role == "AXWebArea" {
                let urlText = urlString(fields[2]) ?? readAXURLStringAttribute(current.element) ?? ""
                if descriptor.isPrimaryHostWebAreaURL(urlText) {
                    primaryEntries.append((current.element, urlText))
                } else if descriptor.isEmbeddedPreviewWebAreaURL(urlText) {
                    secondaryEntries.append((current.element, urlText))
                } else if !HostWindowCandidateEvaluator.isIgnoredNonHostWebAreaURL(urlText),
                          !children.isEmpty {
                    fallbackEntries.append(FallbackWebAreaEntry(element: current.element, urlText: urlText, hasChildren: true))
                }
                continue
            }
            if let role, ignoredSubtreeRoles.contains(role) { continue }
            guard current.depth < maxDepth else { continue }
            for child in children {
                if queue.count >= maxVisitedNodes { break }
                guard visited.insert(child).inserted else { continue }
                queue.append((child, current.depth + 1))
            }
        }
        let sorted = sortPrimaryHostEntries(
            primaryEntries,
            windowElement: windowElement,
            descriptor: descriptor,
            windowFrameQuartz: windowFrameQuartz,
            windowTitle: windowTitle
        )
        return AXWebAreaClassification(
            primaryHostAreas: sorted.areas,
            secondaryHttpAreas: secondaryEntries.map(\.element),
            fallbackAreas: fallbackEntries.map(\.element),
            secondaryHttpKnownURLs: secondaryEntries.map(\.urlText),
            primaryHostCandidates: sorted.candidates,
            primaryHostKnownURLs: sorted.urls,
            fallbackEntries: fallbackEntries
        )
    }

    private struct SortedPrimaryHostEntries {
        let areas: [AXUIElement]
        let urls: [String]
        let candidates: [HostWebAreaRouteCandidate]
    }

    private static func sortPrimaryHostEntries(
        _ entries: [(element: AXUIElement, urlText: String)],
        windowElement: AXUIElement,
        descriptor: any HostPlatformDescriptor,
        windowFrameQuartz: CGRect?,
        windowTitle: String?
    ) -> SortedPrimaryHostEntries {
        guard entries.count > 1 && descriptor.supportsWindowURLRouteSignal else {
            return SortedPrimaryHostEntries(
                areas: entries.map(\.element),
                urls: entries.map(\.urlText),
                candidates: []
            )
        }
        let resolvedFrame = windowFrameQuartz ?? readAXFrameQuartz(windowElement)
        let resolvedTitle = windowTitle ?? readAXWindowTitle(windowElement)
        let candidates = entries.map { makeRouteCandidate(from: $0.element, knownURL: $0.urlText) }
        let ordered = HostWebAreaRouteSelector.orderedPrimaryHostIndices(
            from: candidates,
            windowFrameQuartz: resolvedFrame,
            windowTitle: resolvedTitle
        )
        return SortedPrimaryHostEntries(
            areas: ordered.map { entries[$0].element },
            urls: ordered.map { entries[$0].urlText },
            candidates: ordered.map { candidates[$0] }
        )
    }

    /// 按「主宿主页 > 第三方/内嵌页 > 无 URL 兜底页」顺序返回候选 AXWebArea
    static func collectCandidateAXWebAreas(
        from windowElement: AXUIElement,
        descriptor: any HostPlatformDescriptor = AntigravityPlatformDescriptor.shared
    ) -> [AXUIElement] {
        classifyCandidateAXWebAreas(from: windowElement, descriptor: descriptor).orderedCandidates
    }

    /// 从主窗口 AXWebArea.AXURL 择优提取当前活跃会话路由信号（避免内嵌 localhost 子页短路吞掉真实路由与重复 IPC）
    static func readAXWebAreaRouteSignal(
        from windowElement: AXUIElement,
        windowFrameQuartz: CGRect? = nil,
        windowTitle: String? = nil,
        onSingleArea: ((AXUIElement, HostWebAreaRouteCandidate) -> Void)? = nil
    ) -> HostRouteSignal? {
        let resolvedWindowFrame = windowFrameQuartz ?? readAXFrameQuartz(windowElement)
        let resolvedWindowTitle = windowTitle ?? readAXWindowTitle(windowElement)
        let classification = classifyCandidateAXWebAreas(
            from: windowElement,
            windowFrameQuartz: resolvedWindowFrame,
            windowTitle: resolvedWindowTitle
        )
        let candidates: [HostWebAreaRouteCandidate]
        if !classification.primaryHostCandidates.isEmpty {
            candidates = classification.primaryHostCandidates
        } else if !classification.primaryHostAreas.isEmpty {
            candidates = zip(classification.primaryHostAreas, classification.primaryHostKnownURLs).map { element, urlText in
                makeRouteCandidate(from: element, knownURL: urlText)
            }
        } else if !classification.fallbackEntries.isEmpty {
            candidates = classification.fallbackEntries.map { entry in
                makeRouteCandidate(from: entry.element, knownURL: entry.urlText, knownHasChildren: entry.hasChildren)
            }
        } else {
            candidates = zip(classification.secondaryHttpAreas, classification.secondaryHttpKnownURLs).map { element, urlText in
                makeRouteCandidate(from: element, knownURL: urlText)
            }
        }
        guard !candidates.isEmpty else { return nil }
        if classification.primaryHostAreas.count == 1, let area = classification.primaryHostAreas.first {
            onSingleArea?(area, candidates[0])
        }
        return HostWebAreaRouteSelector.selectBestRouteSignal(
            from: candidates,
            windowFrameQuartz: resolvedWindowFrame,
            windowTitle: resolvedWindowTitle
        )
    }

    static func makeRouteCandidate(
        from webArea: AXUIElement,
        knownURL: String? = nil,
        knownHasChildren: Bool? = nil
    ) -> HostWebAreaRouteCandidate {
        var keys = [kAXTitleAttribute, "AXFrame", kAXChildrenAttribute]
        if knownURL == nil { keys.append(kAXURLAttribute) }
        let fields = AXNodeSnapshot.attributes(webArea, keys: keys)
        let url = knownURL ?? urlString(fields[3]) ?? readAXURLStringAttribute(webArea) ?? ""
        return HostWebAreaRouteCandidate(
            url: url,
            title: fields[0] as? String,
            frameQuartz: AXNodeSnapshot.rectValue(fields[1]) ?? readAXFrameQuartz(webArea),
            hasChildren: knownHasChildren ?? ((fields[2] as? [AXUIElement])?.isEmpty == false)
        )
    }
}
