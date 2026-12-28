import ApplicationServices
import Foundation

/// 同一次祖先访问使用一次跨进程请求。句柄只在探针所在串行队列内使用，不跨帧缓存。
struct AXNodeSnapshot {
    private static let keys = [
        kAXRoleAttribute, "AXDOMClassList", "AXDOMIdentifier", kAXParentAttribute, "AXFrame",
        kAXSubroleAttribute, kAXModalAttribute, kAXFocusedAttribute, "AXHidden", kAXEnabledAttribute, kAXRoleDescriptionAttribute
    ]
    private static let treeKeys = keys + [kAXChildrenAttribute, kAXExpandedAttribute, "AXHasPopup"]
    let roleDescription: String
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
        let status = AXUIElementCopyMultipleAttributeValues(element, keys as CFArray, [], &result)
        if status == .success,
           let values = result as? [AnyObject], values.count == keys.count {
            return values
        }
        // 宿主超时、权限丢失或节点已销毁时，逐项重试只会重复同一个失败。
        guard permitsSingleReads(after: status), !Task.isCancelled else {
            return Array(repeating: nil, count: keys.count)
        }
        return keys.map { key in
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
            return value
        }
    }

    static func permitsSingleReads(after status: AXError) -> Bool {
        status == .success || status == .notImplemented || status == .attributeUnsupported || status == .illegalArgument
    }

    static func elementValue(_ value: AnyObject?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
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
        roleDescription = values[10] as? String ?? ""
        children = includeChildren ? (values[11] as? [AXUIElement] ?? []) : []
        expandedPopup = includeChildren && (values[12] as? NSNumber)?.boolValue == true
            && (role == "AXPopUpButton" || role == "AXMenuButton" || (values[13] as? NSNumber)?.boolValue == true)
        if let single = values[1] as? String, !single.isEmpty {
            classes = [single]
        } else {
            classes = values[1] as? [String] ?? []
        }
        domId = values[2] as? String ?? ""
        parent = Self.elementValue(values[3])
        bounds = Self.rectValue(values[4])
    }

    static func rectValue(_ value: AnyObject?) -> CGRect? {
        var rect = CGRect.zero
        guard let value, CFGetTypeID(value) == AXValueGetTypeID(),
              AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cgRect, &rect) else { return nil }
        return rect
    }
}

/// 仅在同一轮同步探测内复用属性，不跨队列或跨交互缓存节点的可见状态。
final class AXProbeNodes {
    private var entries: [AXUIElement: AXNodeSnapshot] = [:]

    func cached(_ element: AXUIElement) -> AXNodeSnapshot? { entries[element] }

    private var shallow: Set<AXUIElement> = []

    /// 祖先和兄弟只需语义与位置，避免顺带传回整棵消息列表。下探时才补齐子节点。
    func read(_ element: AXUIElement, includeChildren: Bool = true) -> AXNodeSnapshot {
        if let value = entries[element], !includeChildren || !shallow.contains(element) { return value }
        let value = AXNodeSnapshot(element, includeChildren: includeChildren)
        if entries.count < 192 || entries[element] != nil {
            entries[element] = value
            if includeChildren { shallow.remove(element) } else { shallow.insert(element) }
        }
        return value
    }
}
