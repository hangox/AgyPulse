import AgyPulseCore
import ApplicationServices
import Foundation

extension WindowGeometryProbe {
    private static let ignoredSubtreeRoles: Set<String> = [
        "AXOutline", "AXTable", "AXMenu", "AXMenuBar",
        "AXToolbar", "AXStaticText", "AXImage", "AXButton",
    ]

    /// 候选 `AXWebArea` 分类结果（区分本地宿主页、外站浏览器页与无 URL 兜底页）
    public struct AXWebAreaClassification {
        let primaryHostAreas: [AXUIElement]
        let secondaryHttpAreas: [AXUIElement]
        let fallbackAreas: [AXUIElement]

        var orderedCandidates: [AXUIElement] { primaryHostAreas + secondaryHttpAreas + fallbackAreas }

        var match: HostWebAreaMatch {
            if !primaryHostAreas.isEmpty { return .primaryHost }
            if !fallbackAreas.isEmpty { return .fallbackOnly }
            if !secondaryHttpAreas.isEmpty { return .externalWebOnly }
            return .absent
        }
    }

    /// 浅层有界 BFS 分类收集候选 AXWebArea（按宿主描述符优先匹配主宿主页）
    static func classifyCandidateAXWebAreas(
        from windowElement: AXUIElement,
        descriptor: any HostPlatformDescriptor = AntigravityPlatformDescriptor.shared
    ) -> AXWebAreaClassification {
        let maxDepth = 12
        let maxVisitedNodes = 150
        var queue: [(element: AXUIElement, depth: Int)] = [(windowElement, 0)]
        var cursor = 0
        var primaryHostAreas: [AXUIElement] = []
        var secondaryHttpAreas: [AXUIElement] = []
        var fallbackAreas: [AXUIElement] = []

        while cursor < queue.count && cursor < maxVisitedNodes {
            let current = queue[cursor]
            cursor += 1
            let role = readAXStringAttribute(current.element, attribute: kAXRoleAttribute)
            if role == "AXWebArea" {
                let urlText = readAXURLStringAttribute(current.element) ?? ""
                if descriptor.isPrimaryHostWebAreaURL(urlText) {
                    primaryHostAreas.append(current.element)
                } else if descriptor.isEmbeddedPreviewWebAreaURL(urlText) {
                    secondaryHttpAreas.append(current.element)
                } else if !HostWindowCandidateEvaluator.isIgnoredNonHostWebAreaURL(urlText),
                          !readAXChildrenAttribute(current.element).isEmpty {
                    fallbackAreas.append(current.element)
                }
                continue
            }
            if let role, ignoredSubtreeRoles.contains(role) { continue }
            guard current.depth < maxDepth else { continue }
            for child in readAXChildrenAttribute(current.element) {
                if queue.count >= maxVisitedNodes { break }
                queue.append((child, current.depth + 1))
            }
        }
        return AXWebAreaClassification(
            primaryHostAreas: primaryHostAreas,
            secondaryHttpAreas: secondaryHttpAreas,
            fallbackAreas: fallbackAreas
        )
    }

    /// 按「主宿主页 > 第三方/内嵌页 > 无 URL 兜底页」顺序返回候选 AXWebArea
    static func collectCandidateAXWebAreas(
        from windowElement: AXUIElement,
        descriptor: any HostPlatformDescriptor = AntigravityPlatformDescriptor.shared
    ) -> [AXUIElement] {
        classifyCandidateAXWebAreas(from: windowElement, descriptor: descriptor).orderedCandidates
    }

    /// 从主窗口 AXWebArea.AXURL 提取当前活跃会话路由信号
    static func readAXWebAreaRouteSignal(from windowElement: AXUIElement) -> HostRouteSignal? {
        for webArea in collectCandidateAXWebAreas(from: windowElement) {
            if let urlText = readAXURLStringAttribute(webArea),
               let signal = ActiveSessionResolver.parseHostRouteSignal(fromAXURL: urlText) {
                return signal
            }
        }
        return nil
    }
}
