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

    func collectComposerCandidates(
        in webArea: AXUIElement,
        hostFrameQuartz: CGRect,
        startingID: Int
    ) -> [CandidateMatch] {
        let fields = searchComposerTextFields(in: webArea)
        var collected: [CandidateMatch] = []
        for field in fields {
            let candidateID = startingID + collected.count
            if let match = evaluateCandidate(
                from: field,
                in: webArea,
                hostFrameQuartz: hostFrameQuartz,
                candidateID: candidateID
            ) {
                collected.append(match)
            }
        }
        return collected
    }

    func selectGlobalBestCandidate(
        from matches: [CandidateMatch],
        hostFrameQuartz: CGRect
    ) -> CandidateMatch? {
        guard !matches.isEmpty else { return nil }
        let descriptors = matches.map(\.descriptor)
        guard let winnerID = ComposerCandidateEvaluator.selectBestCandidateIndex(
            from: descriptors,
            hostFrameQuartz: hostFrameQuartz
        ) else {
            return nil
        }
        return matches.first { $0.descriptor.id == winnerID }
    }

    private func evaluateCandidate(
        from textField: AXUIElement,
        in webArea: AXUIElement,
        hostFrameQuartz: CGRect,
        candidateID: Int
    ) -> CandidateMatch? {
        let scan = scanParentHierarchy(from: textField)
        guard let matched = resolveTierMatch(from: textField, scan: scan),
              let frame = WindowGeometryProbe.readAXFrameQuartz(matched.element),
              isValidComposerFrame(frame, insideHostQuartz: hostFrameQuartz) else {
            return nil
        }

        let signals = inspectComposerSemantics(composerElement: matched.element, textField: textField)
        let descriptor = ComposerCandidateDescriptor(
            id: candidateID,
            tier: matched.tier,
            frameQuartz: frame,
            isFocused: scan.anyFocusedInAncestors,
            signals: signals
        )
        return CandidateMatch(
            webArea: webArea,
            composerElement: matched.element,
            stackWrapperElement: matched.wrapper,
            descriptor: descriptor
        )
    }

    private func scanParentHierarchy(from textField: AXUIElement) -> AncestorScanResult {
        var anyFocused = WindowGeometryProbe.readAXBoolAttribute(textField, attribute: kAXFocusedAttribute) == true
        var current: AXUIElement? = textField
        var tier1: (AXUIElement, AXUIElement?)?
        var tier2: (AXUIElement, AXUIElement?)?

        for _ in 0 ..< Self.parentAncestorSearchDepth {
            guard let node = current,
                  let parent = WindowGeometryProbe.readAXElementAttribute(node, attribute: kAXParentAttribute) else {
                break
            }
            if WindowGeometryProbe.readAXBoolAttribute(parent, attribute: kAXFocusedAttribute) == true {
                anyFocused = true
            }
            let domId = WindowGeometryProbe.readAXStringAttribute(parent, attribute: "AXDOMIdentifier") ?? ""
            let classList = WindowGeometryProbe.readAXStringArrayAttribute(parent, attribute: "AXDOMClassList")
            let grandParent = WindowGeometryProbe.readAXElementAttribute(parent, attribute: kAXParentAttribute)

            if domId == Self.composerDOMIdentifier {
                tier1 = (parent, grandParent)
                break
            }
            if tier2 == nil && classList.contains(where: { $0.contains(Self.composerCSSClassHint) }) {
                tier2 = (parent, grandParent)
            }
            current = parent
        }
        return AncestorScanResult(tier1Match: tier1, tier2Match: tier2, anyFocusedInAncestors: anyFocused)
    }

    private func resolveTierMatch(
        from textField: AXUIElement,
        scan: AncestorScanResult
    ) -> TierMatch? {
        if let (el, wrapper) = scan.tier1Match {
            return TierMatch(element: el, wrapper: wrapper, tier: .primaryDOMId)
        }
        if let (el, wrapper) = scan.tier2Match {
            return TierMatch(element: el, wrapper: wrapper, tier: .surfaceClass)
        }
        let desc = WindowGeometryProbe.readAXStringAttribute(textField, attribute: kAXDescriptionAttribute) ?? ""
        let role = WindowGeometryProbe.readAXStringAttribute(textField, attribute: kAXRoleAttribute) ?? ""
        if role == "AXTextArea",
           desc.localizedCaseInsensitiveContains("Message input")
               || desc.localizedCaseInsensitiveContains("Ask anything")
               || desc.localizedCaseInsensitiveContains("Message subagent") {
            return TierMatch(element: textField, wrapper: nil, tier: .textAreaFallback)
        }
        return nil
    }

    private func inspectComposerSemantics(
        composerElement: AXUIElement,
        textField: AXUIElement
    ) -> ComposerSemanticSignals {
        var signals = ComposerSemanticSignals()
        scanLocalTextFieldSignals(from: textField, into: &signals)
        if signals.hasSubagentPlaceholder {
            return signals
        }

        var queue: [(element: AXUIElement, depth: Int)] = [(composerElement, 0)]
        var cursor = 0
        while cursor < queue.count && cursor < Self.semanticScanMaxNodes {
            let current = queue[cursor]
            cursor += 1
            accumulateNodeSignals(current.element, into: &signals)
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

    /// 紧邻 textField 直接父节点向下浅扫，防止外层包壳嵌套加深导致 placeholder 文本越出主 BFS 深度上限
    private func scanLocalTextFieldSignals(from textField: AXUIElement, into signals: inout ComposerSemanticSignals) {
        accumulateTextSignals(from: textField, into: &signals)
        guard !signals.hasSubagentPlaceholder,
              let directParent = WindowGeometryProbe.readAXElementAttribute(textField, attribute: kAXParentAttribute) else {
            return
        }
        var queue: [(element: AXUIElement, depth: Int)] = [(directParent, 0)]
        var cursor = 0
        while cursor < queue.count && cursor < Self.localTextScanMaxNodes {
            let current = queue[cursor]
            cursor += 1
            accumulateNodeSignals(current.element, into: &signals)
            if signals.hasSubagentPlaceholder { return }
            guard current.depth < Self.localTextScanMaxDepth else { continue }
            for child in WindowGeometryProbe.readAXChildrenAttribute(current.element) {
                if CFEqual(child, textField) { continue }
                if queue.count >= Self.localTextScanMaxNodes { break }
                queue.append((child, current.depth + 1))
            }
        }
    }

    private func accumulateNodeSignals(_ element: AXUIElement, into signals: inout ComposerSemanticSignals) {
        let role = WindowGeometryProbe.readAXStringAttribute(element, attribute: kAXRoleAttribute) ?? ""
        if role == "AXPopUpButton" || role == "AXButton" || role == "AXMenuButton" {
            let desc = WindowGeometryProbe.readAXStringAttribute(element, attribute: kAXDescriptionAttribute) ?? ""
            let title = WindowGeometryProbe.readAXStringAttribute(element, attribute: kAXTitleAttribute) ?? ""
            let label = "\(desc) \(title)"
            if ComposerSemanticSignals.isModelSelectorDescription(label) {
                signals.hasModelSelector = true
            }
            if ComposerSemanticSignals.isPermissionSelectorDescription(label) {
                signals.hasPermissionSelector = true
            }
            return
        }
        if role == "AXStaticText" || role == "AXTextArea" {
            accumulateTextSignals(from: element, into: &signals)
        }
    }

    private func accumulateTextSignals(from element: AXUIElement, into signals: inout ComposerSemanticSignals) {
        let candidates = [
            WindowGeometryProbe.readAXStringAttribute(element, attribute: kAXValueAttribute),
            WindowGeometryProbe.readAXStringAttribute(element, attribute: kAXPlaceholderValueAttribute),
            WindowGeometryProbe.readAXStringAttribute(element, attribute: kAXDescriptionAttribute),
        ]
        for raw in candidates {
            guard let text = raw, !text.isEmpty else { continue }
            if ComposerSemanticSignals.isSubagentComposerPlaceholder(text) {
                signals.hasSubagentPlaceholder = true
            }
            if ComposerSemanticSignals.isMainComposerPlaceholder(text) {
                signals.hasMainPlaceholder = true
            }
        }
    }
}
