import AgyPulseCore
import ApplicationServices
import CoreGraphics

/// ChatGPT (Codex) 桌面客户端 AppKit 层无障碍激活、输入框探测与实时控制栏信号采集实现
final class CodexWindowProvider: HostWindowProvider {
    static let shared = CodexWindowProvider()
    static let composerClassPrefix = "ComposerLayoutBody"
    static let clippedBodyClassPrefix = "ClippedBody"
    static let messagingAncestorSearchDepth = 14

    let core: any HostCoreProvider = CodexHostCoreProvider.shared

    private init() {}

    func activateAccessibility(appElement: AXUIElement, pid: pid_t) -> Bool {
        WindowGeometryProbe.enableEnhancedUserInterface(appElement: appElement, pid: pid)
    }

    func selectCandidateWebAreas(
        from classification: WindowGeometryProbe.AXWebAreaClassification
    ) -> [AXUIElement] {
        classification.primaryHostAreas.isEmpty ? classification.orderedCandidates : classification.primaryHostAreas
    }

    func collectComposerCandidates(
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

    func readLiveHintsIfSupported(
        composer: AXUIElement,
        stackWrapper: AXUIElement?
    ) -> CodexComposerLiveHints? {
        _ = stackWrapper
        var hints = CodexComposerLiveHints.empty
        var queue: [(element: AXUIElement, depth: Int)] = [(composer, 0)]
        var cursor = 0
        let maxVisited = 28

        // 只读取控件元数据，不查询输入框内容。叶层无需取子节点。
        let labels = [kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute]
        let branch = labels + [kAXChildrenAttribute]
        while !Task.isCancelled && cursor < queue.count && cursor < maxVisited {
            let current = queue[cursor]
            cursor += 1
            let fields = AXNodeSnapshot.attributes(current.element, keys: current.depth < 3 ? branch : labels)
            for child in Self.consumeHintFields(fields, into: &hints) {
                if queue.count >= maxVisited { break }
                queue.append((child, current.depth + 1))
            }
        }
        return hints
    }

    static func consumeHintFields(_ fields: [AnyObject?], into hints: inout CodexComposerLiveHints) -> [AXUIElement] {
        guard fields.count >= 3 else { return [] }
        let role = fields[0] as? String ?? ""
        guard role != "AXTextArea" else { return [] }
        accumulateCodexLiveHint(
            title: fields[1] as? String ?? "", desc: fields[2] as? String ?? "", role: role, into: &hints
        )
        guard fields.count > 3 else { return [] }
        return fields[3] as? [AXUIElement] ?? []
    }

    func isComposerExposureElement(_ node: AXUIElement, domId: String, classList: [String]) -> Bool {
        _ = node
        _ = domId
        return classList.contains { $0.hasPrefix(Self.composerClassPrefix) }
    }

    func isCachedComposerExcluded(_ composer: AXUIElement) -> Bool {
        isInsideNonSessionMessagingContainer(from: composer)
    }
}

private extension CodexWindowProvider {
    func evaluateCandidate(
        from textField: AXUIElement,
        in webArea: AXUIElement,
        hostFrameQuartz: CGRect,
        candidateID: Int,
        probe: ComposerGeometryProbe
    ) -> ComposerGeometryProbe.CandidateMatch? {
        let role = WindowGeometryProbe.readAXStringAttribute(textField, attribute: kAXRoleAttribute) ?? ""
        guard role == "AXTextArea" else { return nil }
        guard !isInsideNonSessionMessagingContainer(from: textField) else { return nil }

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
        if isPureMessagingTextField(textField, signals: signals) {
            return nil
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

    func isInsideNonSessionMessagingContainer(from element: AXUIElement) -> Bool {
        var current: AXUIElement? = element
        for _ in 0 ... Self.messagingAncestorSearchDepth {
            guard let node = current else { break }
            let snapshot = AXNodeSnapshot(node)
            if ComposerSemanticSignals.isCodexNonSessionMessagingAncestorClassList(snapshot.classes) {
                return true
            }
            current = snapshot.parent
        }
        return false
    }

    func isPureMessagingTextField(_ textField: AXUIElement, signals: ComposerSemanticSignals) -> Bool {
        let desc = WindowGeometryProbe.readAXStringAttribute(textField, attribute: kAXDescriptionAttribute)
            ?? WindowGeometryProbe.readAXStringAttribute(textField, attribute: kAXTitleAttribute)
            ?? ""
        let rawPlaceholder = WindowGeometryProbe.readAXStringAttribute(textField, attribute: kAXPlaceholderValueAttribute) ?? ""
        let placeholder: String
        if !rawPlaceholder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            placeholder = rawPlaceholder
        } else {
            let trimmedValue = (WindowGeometryProbe.readAXStringAttribute(textField, attribute: kAXValueAttribute) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            placeholder = (!trimmedValue.contains("\n") && trimmedValue.count <= 32) ? trimmedValue : ""
        }
        return ComposerSemanticSignals.isCodexPureMessagingComposer(
            signals: signals,
            textFieldDescription: desc,
            textFieldPlaceholder: placeholder
        )
    }

    func scanParentHierarchy(from textField: AXUIElement) -> ComposerGeometryProbe.AncestorScanResult {
        let fieldSnapshot = AXNodeSnapshot(textField)
        var anyFocused = fieldSnapshot.isFocused
        var current = fieldSnapshot.parent
        var tier1: (AXUIElement, AXUIElement?)?
        var tier2: (AXUIElement, AXUIElement?)?

        for _ in 0 ..< ComposerGeometryProbe.parentAncestorSearchDepth {
            guard let parent = current else { break }
            let snapshot = AXNodeSnapshot(parent)
            if snapshot.isFocused {
                anyFocused = true
            }
            let classList = snapshot.classes
            let grandParent = snapshot.parent

            if classList.contains(where: { $0.hasPrefix(Self.composerClassPrefix) }) {
                tier1 = (parent, resolveStackWrapper(above: parent) ?? grandParent)
                break
            }
            if tier2 == nil && classList.contains(where: {
                $0.hasPrefix(Self.clippedBodyClassPrefix) || $0.localizedCaseInsensitiveContains("composer")
            }) {
                tier2 = (parent, grandParent)
            }
            current = grandParent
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
        let classes = WindowGeometryProbe.readAXStringArrayAttribute(textField, attribute: "AXDOMClassList")
        if classes.contains("ProseMirror") || ComposerSemanticSignals.isCodexMainComposerPlaceholder(desc) {
            return ComposerGeometryProbe.TierMatch(element: textField, wrapper: nil, tier: .textAreaFallback)
        }
        return nil
    }

    func resolveStackWrapper(above composerElement: AXUIElement) -> AXUIElement? {
        var cursor = AXNodeSnapshot(composerElement).parent
        var candidate: AXUIElement?
        for _ in 0 ..< 3 {
            guard let parent = cursor else { break }
            let snapshot = AXNodeSnapshot(parent)
            if snapshot.classes.contains("flex-col") {
                return parent
            }
            candidate = parent
            cursor = snapshot.parent
        }
        return candidate
    }

    func accumulateNodeSignals(_ element: AXUIElement, into signals: inout ComposerSemanticSignals) {
        let role = WindowGeometryProbe.readAXStringAttribute(element, attribute: kAXRoleAttribute) ?? ""
        if role == "AXPopUpButton" || role == "AXButton" || role == "AXMenuButton" {
            let labels = AXNodeSnapshot.strings(element, keys: [kAXDescriptionAttribute, kAXTitleAttribute])
            let desc = labels[0] ?? ""
            let title = labels[1] ?? ""
            let label = "\(desc) \(title)"
            if ComposerSemanticSignals.isModelSelectorDescription(label) {
                signals.hasModelSelector = true
            }
            if ComposerSemanticSignals.isPermissionSelectorDescription(label)
                || ComposerSemanticSignals.isCodexPermissionSelectorDescription(label) {
                signals.hasPermissionSelector = true
            } else if role == "AXPopUpButton", !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                signals.hasModelSelector = true
            }
            return
        }
        if role == "AXStaticText" || role == "AXTextArea" {
            accumulateTextSignals(element, into: &signals)
        }
    }

    func accumulateTextSignals(_ element: AXUIElement, into signals: inout ComposerSemanticSignals) {
        let candidates = AXNodeSnapshot.strings(element, keys: [
            kAXValueAttribute, kAXPlaceholderValueAttribute, kAXDescriptionAttribute, kAXTitleAttribute
        ])
        for raw in candidates {
            guard let text = raw, !text.isEmpty else { continue }
            if ComposerSemanticSignals.isSubagentComposerPlaceholder(text) {
                signals.hasSubagentPlaceholder = true
            }
            if ComposerSemanticSignals.isMainComposerPlaceholder(text)
                || ComposerSemanticSignals.isCodexMainComposerPlaceholder(text) {
                signals.hasMainPlaceholder = true
            }
        }
    }

    static func accumulateCodexLiveHint(
        title: String,
        desc: String,
        role: String,
        into hints: inout CodexComposerLiveHints
    ) {
        let combined = "\(title) \(desc)".trimmingCharacters(in: .whitespacesAndNewlines)

        if role == "AXButton" {
            if CodexComposerLiveHints.isStopGeneratingButtonLabel(title)
                || CodexComposerLiveHints.isStopGeneratingButtonLabel(desc) {
                hints.isGenerating = true
            }
            return
        }
        if role == "AXPopUpButton" || role == "AXMenuButton" {
            guard hints.selectedModelLabel == nil,
                  !ComposerSemanticSignals.isCodexPermissionSelectorDescription(combined),
                  !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return
            }
            let parsed = CodexComposerLiveHints.parseModelSelectorTitle(title)
            hints.selectedModelLabel = parsed.model
            hints.selectedEffortLabel = parsed.effort
            return
        }
        if role == "AXImage" || role == "AXStaticText" || role == "AXGroup",
           hints.contextUsagePercent == nil,
           let pct = CodexComposerLiveHints.parseContextUsagePercent(from: combined) {
            hints.contextUsagePercent = pct
        }
    }
}
