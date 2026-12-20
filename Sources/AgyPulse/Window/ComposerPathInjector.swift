import AgyPulseCore
import AppKit
import ApplicationServices
import os

struct ComposerPathInjectionTarget {
    let pid: pid_t
    let hostWindowID: Int
    let hostFrameCocoa: CGRect
    let probe: ComposerGeometryProbe
}

@MainActor
enum ComposerPathInjector {
    private static let logger = Logger(subsystem: "com.hangox.AgyPulse", category: "pathdrop")
    private static let transaction = ComposerClipboardTransaction(board: PathPasteboard())

    static func inject(
        items: [ComposerDroppedItem], target: ComposerPathInjectionTarget, expectedVersion: Int?
    ) async -> ComposerInjectionResult {
        let result = await transaction.run(count: items.count, expectedVersion: expectedVersion) {
            let fallback = ComposerPathDropFormatter.formatInsertionPayload(items: items, textBeforeCursor: "", textAfterCursor: "")
            guard let field = resolveTargetTextField(target) else {
                logger.info("注入降级 stage=resolveFailed count=\(items.count)")
                return PathPasteRequest(payload: fallback)
            }
            guard await activateAndFocusComposer(field) else {
                logger.info("注入降级 stage=focusFailed count=\(items.count)")
                return PathPasteRequest(payload: fallback)
            }
            guard let before = field.text else {
                logger.info("注入降级 stage=readBeforeFailed count=\(items.count)")
                return PathPasteRequest(payload: fallback)
            }
            let range = readSelectedRange(field.input)
            let slices = splitText(before, around: range ?? CFRange(location: before.utf16.count, length: 0))
            let payload = ComposerPathDropFormatter.formatInsertionPayload(
                items: items, textBeforeCursor: slices.before, textAfterCursor: slices.after
            )
            return PathPasteRequest(payload: payload) { version in
                guard let paste = findPasteMenuItem(in: field.application),
                      WindowGeometryProbe.readAXBoolAttribute(paste, attribute: kAXEnabledAttribute) == true,
                      field.text == before, field.isFocused, NSPasteboard.general.changeCount == version,
                      AXUIElementPerformAction(paste, kAXPressAction as CFString) == .success else {
                    logger.info("注入降级 stage=pasteMenuUnavailable count=\(items.count)")
                    return false
                }
                for _ in 0..<5 {
                    try? await Task.sleep(for: .milliseconds(40))
                    if ComposerPathDropFormatter.confirmsInsertion(
                        before: before, after: field.text, payload: payload, prefix: slices.before, suffix: slices.after
                    ) { return true }
                }
                logger.info("注入降级 stage=confirmFailed count=\(items.count)")
                return false
            }
        }
        logger.info("注入结果 count=\(items.count) result=\(String(describing: result))")
        return result
    }

    @MainActor
    private struct Field {
        let pid: pid_t
        let application: AXUIElement
        let window: AXUIElement
        let input: AXUIElement

        var text: String? { WindowGeometryProbe.readAXStringAttribute(input, attribute: kAXValueAttribute) }

        var isFocused: Bool {
            guard let focusedWindow = WindowGeometryProbe.readAXElementAttribute(application, attribute: kAXFocusedWindowAttribute),
                  CFEqual(focusedWindow, window),
                  let parent = WindowGeometryProbe.readAXElementAttribute(input, attribute: kAXWindowAttribute),
                  CFEqual(parent, window) else { return false }
            let focused = WindowGeometryProbe.readAXElementAttribute(application, attribute: kAXFocusedUIElementAttribute)
            let matches = focused.map { CFEqual($0, input) }
                ?? (WindowGeometryProbe.readAXBoolAttribute(input, attribute: kAXFocusedAttribute) == true)
            return matches && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        }
    }

    /// 仅按目标窗口号核实归属和实时位置，重叠窗口无法唯一匹配时拒绝自动填入。
    private static func resolveTargetTextField(_ target: ComposerPathInjectionTarget) -> Field? {
        guard target.pid > 0, target.hostWindowID > 0, !target.hostFrameCocoa.isEmpty,
              let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(target.hostWindowID)) as? [[String: Any]],
              let entry = info.first, entry[kCGWindowOwnerPID as String] as? pid_t == target.pid,
              let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
        let expected = ScreenCoordinateConverter.cocoaToQuartz(
            rect: target.hostFrameCocoa, primaryScreenHeight: WindowGeometryProbe.primaryScreenHeight()
        )
        guard WindowGeometryProbe.geometryDistance(frame, expected) <= 4 else { return nil }
        let app = AXUIElementCreateApplication(target.pid)
        _ = target.probe.hostProvider.activateAccessibility(appElement: app, pid: target.pid)
        let matches = WindowGeometryProbe.copyOrderedHostAXWindows(
            from: app, descriptor: target.probe.hostProvider.core.descriptor
        ).filter {
            guard let rect = WindowGeometryProbe.readAXFrameQuartz($0) else { return false }
            return WindowGeometryProbe.geometryDistance(rect, frame) <= 4
        }
        guard matches.count == 1, let window = matches.first,
              target.probe.rebindComposerNodes(pid: target.pid, hostWindowID: target.hostWindowID, hostFrameQuartz: frame),
              let input = target.probe.cachedTextFieldElement,
              let parent = WindowGeometryProbe.readAXElementAttribute(input, attribute: kAXWindowAttribute),
              CFEqual(parent, window), let rect = WindowGeometryProbe.readAXFrameQuartz(input),
              target.probe.isValidComposerFrame(rect, insideHostQuartz: frame) else { return nil }
        return Field(pid: target.pid, application: app, window: window, input: input)
    }

    private static func activateAndFocusComposer(_ field: Field) async -> Bool {
        guard let app = NSRunningApplication(processIdentifier: field.pid) else { return false }
        app.activate()
        AXUIElementPerformAction(field.window, kAXRaiseAction as CFString)
        for _ in 0..<16 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == field.pid { break }
            try? await Task.sleep(for: .milliseconds(15))
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == field.pid else { return false }
        for attempt in 0..<8 {
            AXUIElementSetAttributeValue(field.input, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            if attempt == 2 {
                AXUIElementPerformAction(field.input, kAXPressAction as CFString)
            }
            if field.isFocused { return true }
            try? await Task.sleep(for: .milliseconds(15))
        }
        return false
    }

    private static func findPasteMenuItem(in app: AXUIElement) -> AXUIElement? {
        guard let bar = WindowGeometryProbe.readAXElementAttribute(app, attribute: kAXMenuBarAttribute) else { return nil }
        for top in WindowGeometryProbe.readAXChildrenAttribute(bar) {
            let title = WindowGeometryProbe.readAXStringAttribute(top, attribute: kAXTitleAttribute) ?? ""
            guard ["Edit", "编辑", "編輯"].contains(title) else { continue }
            if let menu = WindowGeometryProbe.readAXChildrenAttribute(top).first {
                return WindowGeometryProbe.readAXChildrenAttribute(menu).first { item in
                    let label = WindowGeometryProbe.readAXStringAttribute(item, attribute: kAXTitleAttribute) ?? ""
                    return ["Paste", "粘贴", "貼上"].contains(label)
                        && WindowGeometryProbe.readAXStringAttribute(item, attribute: "AXMenuItemCmdChar")?.uppercased() == "V"
                        && readAXIntAttribute(item, attribute: "AXMenuItemCmdModifiers") == 0
                }
            }
        }
        return nil
    }

    private static func readAXIntAttribute(_ element: AXUIElement, attribute: String) -> Int? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &ref) == .success,
              let number = ref as? NSNumber else {
            return nil
        }
        return number.intValue
    }

    private static func readSelectedRange(_ element: AXUIElement) -> CFRange? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element,
            kAXSelectedTextRangeAttribute as CFString,
            &ref
        ) == .success,
              let axRef = ref,
              CFGetTypeID(axRef) == AXValueGetTypeID() else {
            return nil
        }
        let axValue = unsafeDowncast(axRef, to: AXValue.self)
        var range = CFRange(location: 0, length: 0)
        return AXValueGetValue(axValue, .cfRange, &range) ? range : nil
    }

    private static func splitText(_ text: String, around range: CFRange) -> (before: String, after: String) {
        let utf16 = text.utf16
        let count = utf16.count
        guard range.location >= 0, range.length >= 0, range.location <= count, range.length <= count - range.location else {
            return (text, "")
        }
        let startUTF16 = utf16.index(utf16.startIndex, offsetBy: range.location)
        let endOffset = min(count, range.location + range.length)
        let endUTF16 = utf16.index(utf16.startIndex, offsetBy: endOffset)
        guard let startIndex = String.Index(startUTF16, within: text),
              let endIndex = String.Index(endUTF16, within: text) else {
            return (text, "")
        }
        return (String(text[..<startIndex]), String(text[endIndex...]))
    }
}
