import AgyPulseCore
import ApplicationServices
import CoreGraphics
import Foundation

/// 聊天输入框跨 WebArea 候选采集、浅层语义特征识别与全局择优扩展
extension ComposerGeometryProbe {
    private static let semanticScanMaxNodes = 48
    private static let semanticScanMaxDepth = 8
    private static let localTextScanMaxNodes = 16
    private static let localTextScanMaxDepth = 2

    struct TierMatch {
        let element: AXUIElement
        let wrapper: AXUIElement?
        let tier: ComposerMatchTier
    }

    struct AncestorScanResult {
        var tier1Match: (AXUIElement, AXUIElement?)?
        var tier2Match: (AXUIElement, AXUIElement?)?
        var anyFocusedInAncestors: Bool
    }

    func inspectComposerSemantics(
        composerElement: AXUIElement,
        textField: AXUIElement,
        nodeSignalAccumulator: (AXUIElement, inout ComposerSemanticSignals) -> Void,
        textSignalAccumulator: (AXUIElement, inout ComposerSemanticSignals) -> Void
    ) -> ComposerSemanticSignals {
        var signals = ComposerSemanticSignals()
        scanLocalTextFieldSignals(
            from: textField,
            into: &signals,
            nodeSignalAccumulator: nodeSignalAccumulator,
            textSignalAccumulator: textSignalAccumulator
        )
        if signals.hasSubagentPlaceholder {
            return signals
        }

        var queue: [(element: AXUIElement, depth: Int)] = [(composerElement, 0)]
        var cursor = 0
        while cursor < queue.count && cursor < Self.semanticScanMaxNodes {
            let current = queue[cursor]
            cursor += 1
            nodeSignalAccumulator(current.element, &signals)
            if signals.hasSubagentPlaceholder {
                return signals
            }
            guard current.depth < Self.semanticScanMaxDepth else { continue }
            for child in WindowGeometryProbe.readAXChildrenAttribute(current.element) {
                if queue.count >= Self.semanticScanMaxNodes { break }
                queue.append((child, current.depth + 1))
            }
        }
        return signals
    }

    private func scanLocalTextFieldSignals(
        from textField: AXUIElement,
        into signals: inout ComposerSemanticSignals,
        nodeSignalAccumulator: (AXUIElement, inout ComposerSemanticSignals) -> Void,
        textSignalAccumulator: (AXUIElement, inout ComposerSemanticSignals) -> Void
    ) {
        textSignalAccumulator(textField, &signals)
        guard !signals.hasSubagentPlaceholder,
              let directParent = WindowGeometryProbe.readAXElementAttribute(textField, attribute: kAXParentAttribute) else {
            return
        }
        var queue: [(element: AXUIElement, depth: Int)] = [(directParent, 0)]
        var cursor = 0
        while cursor < queue.count && cursor < Self.localTextScanMaxNodes {
            let current = queue[cursor]
            cursor += 1
            nodeSignalAccumulator(current.element, &signals)
            if signals.hasSubagentPlaceholder { return }
            guard current.depth < Self.localTextScanMaxDepth else { continue }
            for child in WindowGeometryProbe.readAXChildrenAttribute(current.element) {
                if CFEqual(child, textField) { continue }
                if queue.count >= Self.localTextScanMaxNodes { break }
                queue.append((child, current.depth + 1))
            }
        }
    }

    /// 节流读取宿主输入框控制栏的零延迟辅助信号（不支持实时线索的宿主返回 nil）
    func resolveLiveHintsWithThrottle(
        composer: AXUIElement,
        stackWrapper: AXUIElement?,
        force: Bool
    ) -> CodexComposerLiveHints? {
        let nowNs = DispatchTime.now().uptimeNanoseconds
        if !force,
           lastCodexHintsProbeUptimeNs > 0,
           nowNs >= lastCodexHintsProbeUptimeNs,
           (nowNs - lastCodexHintsProbeUptimeNs) < Self.codexLiveHintsThrottleNs {
            return cachedCodexLiveHints
        }
        let parsed = hostProvider.readLiveHintsIfSupported(composer: composer, stackWrapper: stackWrapper)
        cachedCodexLiveHints = parsed
        lastCodexHintsProbeUptimeNs = nowNs
        return parsed
    }

    /// 解析目标宿主窗口及其活跃聊天输入框 AXTextArea 句柄（优先复用有效缓存，失效时即时重绑）
    func resolveTargetTextField(
        pid: pid_t,
        hostWindowID: Int,
        hostFrameQuartz: CGRect
    ) -> (hostWindow: AXUIElement?, textField: AXUIElement)? {
        guard pid > 0, hostWindowID > 0 else { return nil }
        let appElement = AXUIElementCreateApplication(pid)
        _ = hostProvider.activateAccessibility(appElement: appElement, pid: pid)
        let hostWindow = findMatchingAXWindow(from: appElement, hostFrameQuartz: hostFrameQuartz)

        if cachedPID == pid,
           cachedHostWindowID == hostWindowID,
           let cachedTF = cachedTextFieldElement,
           WindowGeometryProbe.readAXFrameQuartz(cachedTF) != nil {
            return (hostWindow, cachedTF)
        }
        guard rebindComposerNodes(pid: pid, hostWindowID: hostWindowID, hostFrameQuartz: hostFrameQuartz),
              let reboundTF = cachedTextFieldElement else {
            return nil
        }
        return (hostWindow, reboundTF)
    }

    func searchComposerTextFields(in webArea: AXUIElement) -> [AXUIElement] {
        let predicate: [String: Any] = [
            "AXDirection": "AXDirectionNext",
            "AXImmediateDescendantsOnly": false,
            "AXResultsLimit": 24,
            "AXSearchKey": "AXTextFieldSearchKey",
        ]
        var resultRef: CFTypeRef?
        let err = AXUIElementCopyParameterizedAttributeValue(
            webArea,
            "AXUIElementsForSearchPredicate" as CFString,
            predicate as CFDictionary,
            &resultRef
        )
        guard err == .success, let found = resultRef as? [AXUIElement] else {
            return []
        }
        return found
    }

    func isValidComposerFrame(_ rect: CGRect, insideHostQuartz host: CGRect) -> Bool {
        guard rect.width >= Self.minValidWidth,
              rect.height >= Self.minValidHeight,
              rect.width <= host.width + 8,
              rect.height <= host.height + 8 else {
            return false
        }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        return host.insetBy(dx: -8, dy: -8).contains(center)
    }

    func findMatchingAXWindow(
        from appElement: AXUIElement,
        hostFrameQuartz: CGRect
    ) -> AXUIElement? {
        let windows = WindowGeometryProbe.copyOrderedHostAXWindows(
            from: appElement,
            descriptor: hostProvider.core.descriptor
        )
        var bestWin: AXUIElement?
        var bestDist = CGFloat.greatestFiniteMagnitude
        for win in windows {
            guard let bounds = WindowGeometryProbe.readAXFrameQuartz(win) else { continue }
            let dist = WindowGeometryProbe.geometryDistance(bounds, hostFrameQuartz)
            if dist <= WindowGeometryProbe.maxAXGeometryMatchDistance && dist < bestDist {
                bestDist = dist
                bestWin = win
            }
        }
        if let bestWin {
            return bestWin
        }
        return windows.count == 1 ? windows.first : nil
    }
}
