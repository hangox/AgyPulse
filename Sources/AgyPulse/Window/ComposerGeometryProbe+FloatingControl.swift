import AgyPulseCore
import ApplicationServices
import CoreGraphics
import Foundation

/// 对话区底部居中悬浮球（如「回到底部 ↓」）双通道高速探针（坐标定点穿透命中 + 近邻浮层槽备查）
extension ComposerGeometryProbe {
    static let floatingScanMaxNodes = 28
    static let floatingScanMaxDepth = 4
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
            if options.forceRebind || options.forceFloatingControlCheck { cachedScrollButton = nil }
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
        // 只复用仍可见、位置匹配的短期句柄；周期性重新命中，避免复用已脱离树的旧节点。
        if let button = cachedScrollButton, let since = cachedScrollButtonSince,
           ProcessInfo.processInfo.systemUptime - since < 0.9,
           let match = evaluateFloatingBallCandidate(
               button, role: WindowGeometryProbe.readAXStringAttribute(button, attribute: kAXRoleAttribute) ?? "",
               expectedZone: expectedZone, effectiveQuartz: effectiveQuartz
           ) { return match }
        cachedScrollButton = nil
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

extension ComposerGeometryProbe {
    /// 通道 1：通过 AXUIElementCopyElementAtPosition 直接穿透浮窗命中输入框居中上方热区并向上爬升 4 层校验
    func hitTestFloatingScrollBall(
        pid: pid_t,
        effectiveQuartz: CGRect,
        expectedZone: CGRect
    ) -> CGRect? {
        guard let target = ComposerHostHitTarget(pid: pid) else { return nil }
        let sampleX = Float(effectiveQuartz.midX)

        var visited: [AXUIElement: AXUIElement?] = [:]
        for offsetY in Self.hitTestVerticalOffsets {
            guard !Task.isCancelled else { return nil }
            let sampleY = Float(effectiveQuartz.minY - offsetY)
            guard let hitElement = target.element(x: sampleX, y: sampleY) else { continue }
            if let matched = matchFloatingBallAlongAncestors(
                startingAt: hitElement, visited: &visited,
                expectedZone: expectedZone,
                effectiveQuartz: effectiveQuartz
            ) {
                return matched
            }
        }
        return nil
    }

    func matchFloatingBallAlongAncestors(
        startingAt startElement: AXUIElement, visited: inout [AXUIElement: AXUIElement?],
        expectedZone: CGRect,
        effectiveQuartz: CGRect
    ) -> CGRect? {
        var cursor: AXUIElement? = startElement
        for _ in 0 ..< 4 {
            guard let node = cursor else { break }
            // 坐标命中同一祖先时只验证一次，但保留后续向上查找的深度。
            if let parent = visited[node] {
                cursor = parent
                continue
            }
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
                rememberBall(node)
                return rect
            }
            cursor = WindowGeometryProbe.readAXElementAttribute(node, attribute: kAXParentAttribute)
            visited.updateValue(cursor, forKey: node)
        }
        return nil
    }

    func rememberBall(_ element: AXUIElement) {
        cachedScrollButton = element
        cachedScrollButtonSince = ProcessInfo.processInfo.systemUptime
    }

    func evaluateFloatingBallCandidate(
        _ element: AXUIElement,
        role: String,
        expectedZone: CGRect,
        effectiveQuartz: CGRect
    ) -> CGRect? {
        guard role == "AXButton" || role == "AXGroup",
              WindowGeometryProbe.readAXBoolAttribute(element, attribute: "AXHidden") != true else {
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
}
