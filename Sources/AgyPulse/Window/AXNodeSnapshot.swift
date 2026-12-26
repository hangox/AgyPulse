import ApplicationServices
import Foundation

/// 同一次祖先访问使用一次跨进程请求。句柄只在探针所在串行队列内使用，不跨帧缓存。
struct AXNodeSnapshot {
    private static let keys = [
        kAXRoleAttribute, "AXDOMClassList", "AXDOMIdentifier", kAXParentAttribute, "AXFrame",
        kAXSubroleAttribute, kAXModalAttribute, kAXFocusedAttribute, "AXHidden", kAXEnabledAttribute
    ]
    let subrole: String
    let isModal: Bool
    let isFocused: Bool
    let role: String
    let classes: [String]
    let domId: String
    let parent: AXUIElement?
    let isHidden: Bool
    let isDisabled: Bool
    let element: AXUIElement
    private let bounds: CGRect?

    var frame: CGRect? { bounds ?? WindowGeometryProbe.readAXFrameQuartz(element) }

    /// 仅查询语义识别所需的属性，缺失项保留原下标，不支持批读的宿主回退到单读。
    static func strings(_ element: AXUIElement, keys: [String]) -> [String?] {
        var result: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, keys as CFArray, [], &result) == .success,
              let values = result as? [AnyObject], values.count == keys.count else {
            return keys.map { WindowGeometryProbe.readAXStringAttribute(element, attribute: $0) }
        }
        return values.map { $0 as? String }
    }

    init(_ element: AXUIElement) {
        self.element = element
        var result: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, Self.keys as CFArray, [], &result) == .success,
              let values = result as? [AnyObject], values.count == Self.keys.count else {
            role = WindowGeometryProbe.readAXStringAttribute(element, attribute: kAXRoleAttribute) ?? ""
            classes = WindowGeometryProbe.readAXStringArrayAttribute(element, attribute: "AXDOMClassList")
            domId = WindowGeometryProbe.readAXStringAttribute(element, attribute: "AXDOMIdentifier") ?? ""
            parent = WindowGeometryProbe.readAXElementAttribute(element, attribute: kAXParentAttribute)
            subrole = WindowGeometryProbe.readAXStringAttribute(element, attribute: kAXSubroleAttribute) ?? ""
            isModal = WindowGeometryProbe.readAXBoolAttribute(element, attribute: kAXModalAttribute) == true
            isFocused = WindowGeometryProbe.readAXBoolAttribute(element, attribute: kAXFocusedAttribute) == true
            isHidden = WindowGeometryProbe.readAXBoolAttribute(element, attribute: "AXHidden") == true
            isDisabled = WindowGeometryProbe.readAXBoolAttribute(element, attribute: kAXEnabledAttribute) == false
            bounds = nil
            return
        }
        isHidden = (values[8] as? NSNumber)?.boolValue == true
        isDisabled = (values[9] as? NSNumber)?.boolValue == false
        subrole = values[5] as? String ?? ""
        isModal = (values[6] as? NSNumber)?.boolValue == true
        isFocused = (values[7] as? NSNumber)?.boolValue == true
        role = values[0] as? String ?? ""
        if let single = values[1] as? String, !single.isEmpty {
            classes = [single]
        } else {
            classes = values[1] as? [String] ?? []
        }
        domId = values[2] as? String ?? ""
        parent = CFGetTypeID(values[3]) == AXUIElementGetTypeID() ? unsafeDowncast(values[3], to: AXUIElement.self) : nil
        var rect = CGRect.zero
        if CFGetTypeID(values[4]) == AXValueGetTypeID(),
           AXValueGetValue(unsafeDowncast(values[4], to: AXValue.self), .cgRect, &rect) {
            bounds = rect
        } else {
            bounds = nil
        }
    }
}
