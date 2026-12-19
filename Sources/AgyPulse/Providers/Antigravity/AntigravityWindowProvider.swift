import AgyPulseCore
import ApplicationServices
import CoreGraphics

/// Antigravity 桌面客户端 AppKit 层无障碍激活与输入框探测实现
@MainActor
public final class AntigravityWindowProvider: HostWindowProvider {
    public static let shared = AntigravityWindowProvider()

    public let core: any HostCoreProvider = AntigravityHostCoreProvider.shared

    private init() {}

    public func activateAccessibility(appElement: AXUIElement, pid: pid_t) -> Bool {
        WindowGeometryProbe.enableManualAccessibility(
            appElement: appElement,
            pid: pid,
            allowEnhancedUIFallback: false
        )
    }

    public func selectCandidateWebAreas(
        from classification: WindowGeometryProbe.AXWebAreaClassification
    ) -> [AXUIElement] {
        classification.orderedCandidates
    }

    public func collectComposerCandidates(
        in webArea: AXUIElement,
        hostFrameQuartz: CGRect,
        startingID: Int,
        probe: ComposerGeometryProbe
    ) -> [ComposerGeometryProbe.CandidateMatch] {
        let fields = probe.searchComposerTextFields(in: webArea)
        var collected: [ComposerGeometryProbe.CandidateMatch] = []
        for field in fields {
            let candidateID = startingID + collected.count
            if let match = evaluateCandidate(
                from: field,
                in: webArea,
                hostFrameQuartz: hostFrameQuartz,
                candidateID: candidateID,
                probe: probe
            ) {
                collected.append(match)
            }
        }
        return collected
    }

    public func readLiveHintsIfSupported(
        composer: AXUIElement,
        stackWrapper: AXUIElement?
    ) -> CodexComposerLiveHints? {
        _ = composer
        _ = stackWrapper
        return nil
    }

    public func isComposerExposureElement(_ node: AXUIElement, domId: String, classList: [String]) -> Bool {
        _ = node
        if domId == ComposerGeometryProbe.composerDOMIdentifier {
            return true
        }
        return classList.contains { $0.contains(ComposerGeometryProbe.composerCSSClassHint) }
    }
}

private extension AntigravityWindowProvider {
    func evaluateCandidate(
        from textField: AXUIElement,
        in webArea: AXUIElement,
        hostFrameQuartz: CGRect,
        candidateID: Int,
        probe: ComposerGeometryProbe
    ) -> ComposerGeometryProbe.CandidateMatch? {
        let scan = scanParentHierarchy(from: textField)
        guard let matched = resolveTierMatch(from: textField, scan: scan),
              let frame = WindowGeometryProbe.readAXFrameQuartz(matched.element),
              probe.isValidComposerFrame(frame, insideHostQuartz: hostFrameQuartz) else {
            return nil
        }
        let signals = probe.inspectComposerSemantics(
            composerElement: matched.element,
            textField: textField
        ) { element, intoSignals in
            self.accumulateNodeSignals(element, into: &intoSignals)
        } textSignalAccumulator: { element, intoSignals in
            self.accumulateTextSignals(element, into: &intoSignals)
        }
        let descriptor = ComposerCandidateDescriptor(
            id: candidateID,
            tier: matched.tier,
            frameQuartz: frame,
            isFocused: scan.anyFocusedInAncestors,
            signals: signals
        )
        return ComposerGeometryProbe.CandidateMatch(
            webArea: webArea,
            composerElement: matched.element,
            textFieldElement: textField,
            stackWrapperElement: matched.wrapper,
            descriptor: descriptor
        )
    }

    func scanParentHierarchy(from textField: AXUIElement) -> ComposerGeometryProbe.AncestorScanResult {
        var anyFocused = WindowGeometryProbe.readAXBoolAttribute(textField, attribute: kAXFocusedAttribute) == true
        var current: AXUIElement? = textField
        var tier1: (AXUIElement, AXUIElement?)?
        var tier2: (AXUIElement, AXUIElement?)?

        for _ in 0 ..< ComposerGeometryProbe.parentAncestorSearchDepth {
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

            if domId == ComposerGeometryProbe.composerDOMIdentifier {
                tier1 = (parent, grandParent)
                break
            }
            if tier2 == nil && classList.contains(where: { $0.contains(ComposerGeometryProbe.composerCSSClassHint) }) {
                tier2 = (parent, grandParent)
            }
            current = parent
        }
        return ComposerGeometryProbe.AncestorScanResult(
            tier1Match: tier1,
            tier2Match: tier2,
            anyFocusedInAncestors: anyFocused
        )
    }

    func resolveTierMatch(
        from textField: AXUIElement,
        scan: ComposerGeometryProbe.AncestorScanResult
    ) -> ComposerGeometryProbe.TierMatch? {
        if let (el, wrapper) = scan.tier1Match {
            return ComposerGeometryProbe.TierMatch(element: el, wrapper: wrapper, tier: .primaryDOMId)
        }
        if let (el, wrapper) = scan.tier2Match {
            return ComposerGeometryProbe.TierMatch(element: el, wrapper: wrapper, tier: .surfaceClass)
        }
        let desc = WindowGeometryProbe.readAXStringAttribute(textField, attribute: kAXDescriptionAttribute) ?? ""
        let role = WindowGeometryProbe.readAXStringAttribute(textField, attribute: kAXRoleAttribute) ?? ""
        if role == "AXTextArea",
           desc.localizedCaseInsensitiveContains("Message input")
               || desc.localizedCaseInsensitiveContains("Ask anything")
               || desc.localizedCaseInsensitiveContains("Message subagent") {
            return ComposerGeometryProbe.TierMatch(element: textField, wrapper: nil, tier: .textAreaFallback)
        }
        return nil
    }

    func accumulateNodeSignals(_ element: AXUIElement, into signals: inout ComposerSemanticSignals) {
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
            accumulateTextSignals(element, into: &signals)
        }
    }

    func accumulateTextSignals(_ element: AXUIElement, into signals: inout ComposerSemanticSignals) {
        let candidates = [
            WindowGeometryProbe.readAXStringAttribute(element, attribute: kAXValueAttribute),
            WindowGeometryProbe.readAXStringAttribute(element, attribute: kAXPlaceholderValueAttribute),
            WindowGeometryProbe.readAXStringAttribute(element, attribute: kAXDescriptionAttribute),
            WindowGeometryProbe.readAXStringAttribute(element, attribute: kAXTitleAttribute),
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
