import ApplicationServices
import Foundation

/// 同一次祖先访问使用一次跨进程请求。句柄只在探针所在串行队列内使用，不跨帧缓存。
struct AXNodeSnapshot {
    private static let keys = [
        kAXRoleAttribute, "AXDOMClassList", "AXDOMIdentifier", kAXParentAttribute, "AXFrame",
        kAXSubroleAttribute, kAXModalAttribute, kAXFocusedAttribute, "AXHidden", kAXEnabledAttribute
    ]
    private static let treeKeys = keys + [kAXChildrenAttribute, kAXExpandedAttribute, "AXHasPopup"]
    let children: [AXUIElement]
    let expandedPopup: Bool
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
        attributes(element, keys: keys).map { $0 as? String }
    }

    static func attributes(_ element: AXUIElement, keys: [String]) -> [AnyObject?] {
        var result: CFArray?
        if AXUIElementCopyMultipleAttributeValues(element, keys as CFArray, [], &result) == .success,
           let values = result as? [AnyObject], values.count == keys.count {
            return values
        }
        return keys.map { key in
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
            return value
        }
    }

    init(_ element: AXUIElement, includeChildren: Bool = false) {
        let keys = includeChildren ? Self.treeKeys : Self.keys
        self.element = element
        let values = Self.attributes(element, keys: keys)
        isHidden = (values[8] as? NSNumber)?.boolValue == true
        isDisabled = (values[9] as? NSNumber)?.boolValue == false
        subrole = values[5] as? String ?? ""
        isModal = (values[6] as? NSNumber)?.boolValue == true
        isFocused = (values[7] as? NSNumber)?.boolValue == true
        role = values[0] as? String ?? ""
        children = includeChildren ? (values[10] as? [AXUIElement] ?? []) : []
        expandedPopup = includeChildren && (values[11] as? NSNumber)?.boolValue == true
            && (role == "AXPopUpButton" || role == "AXMenuButton" || (values[12] as? NSNumber)?.boolValue == true)
        if let single = values[1] as? String, !single.isEmpty {
            classes = [single]
        } else {
            classes = values[1] as? [String] ?? []
        }
        domId = values[2] as? String ?? ""
        parent = values[3].flatMap { value in
            CFGetTypeID(value) == AXUIElementGetTypeID() ? unsafeDowncast(value, to: AXUIElement.self) : nil
        }
        var rect = CGRect.zero
        if let value = values[4], CFGetTypeID(value) == AXValueGetTypeID(),
           AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cgRect, &rect) {
            bounds = rect
        } else {
            bounds = nil
        }
    }
}
