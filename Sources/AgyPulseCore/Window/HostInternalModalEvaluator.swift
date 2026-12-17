import CoreGraphics
import Foundation

/// 宿主应用无障碍节点快照描述符，供纯算法内部模态判定器独立测试与复用
public struct HostInternalModalNodeDescriptor: Equatable, Sendable {
    public let role: String
    public let subrole: String
    public let domId: String
    public let classList: [String]
    public let frameQuartz: CGRect?
    public let isModalAttribute: Bool
    public let hasVisibleContentChild: Bool

    public init(
        role: String,
        subrole: String,
        domId: String,
        classList: [String],
        frameQuartz: CGRect?,
        isModalAttribute: Bool = false,
        hasVisibleContentChild: Bool = false
    ) {
        self.role = role
        self.subrole = subrole
        self.domId = domId
        self.classList = classList
        self.frameQuartz = frameQuartz
        self.isModalAttribute = isModalAttribute
        self.hasVisibleContentChild = hasVisibleContentChild
    }
}

/// 宿主内部应用级模态弹窗（如图片预览 Lightbox 遮罩、居中 Dialog、原生 Sheet）纯逻辑判定器
public enum HostInternalModalEvaluator: Sendable {
    public static let fullscreenCoverageRatio: CGFloat = 0.80
    private static let modalBackdropKeywords: [String] = [
        "backdrop", "lightbox", "modal", "dialog-popup", "scrim", "dimmer", "image-preview",
    ]

    /// 判断矩形是否接近铺满当前宿主窗口（默认宽高均达宿主 80% 以上）
    public static func isFullscreenOverlayRect(_ rect: CGRect, hostQuartz: CGRect) -> Bool {
        guard hostQuartz.width >= 200, hostQuartz.height >= 160 else {
            return false
        }
        return rect.width >= hostQuartz.width * fullscreenCoverageRatio
            && rect.height >= hostQuartz.height * fullscreenCoverageRatio
    }

    /// 过滤空占位组、无障碍播报节点以及非模态 Toast 浮条视口，避免误判隐藏全量伴随 UI
    public static func isToastOrIgnoredPortal(_ node: HostInternalModalNodeDescriptor) -> Bool {
        if ComposerPopupOverlapGeometry.shouldIgnorePortalNode(
            role: node.role,
            subrole: node.subrole,
            domId: node.domId,
            classList: node.classList
        ) {
            return true
        }
        let combined = "\(node.domId) \(node.classList.joined(separator: " "))".lowercased()
        if combined.contains("toast-viewport") {
            return true
        }
        return node.subrole == "AXLandmarkRegion" && combined.contains("toast")
    }

    /// 判定节点是否为明确的应用级模态对话框，且排除宽度较窄的非全屏局部 Popover（如 Search Projects）
    public static func isExplicitModalDialog(
        _ node: HostInternalModalNodeDescriptor,
        hostQuartz: CGRect
    ) -> Bool {
        guard let frame = node.frameQuartz, frame.width >= 180, frame.height >= 100 else {
            return false
        }
        let isDialogRole = node.role == "AXDialog" || node.role == "AXSheet" || node.role == "AXWebDialog"
        let isAlertSubrole = node.subrole == "AXApplicationAlertDialog"
        if node.isModalAttribute || isDialogRole || isAlertSubrole {
            return true
        }
        let isAppDialogSubrole = node.subrole == "AXApplicationDialog" || node.subrole == "AXDialog"
        guard isAppDialogSubrole else {
            return false
        }
        return isFullscreenOverlayRect(frame, hostQuartz: hostQuartz)
            || frame.width >= 340
            || hasModalBackdropKeyword(domId: node.domId, classList: node.classList)
    }

    /// 判定 `body` 级 Portal 节点是否为图片灯箱遮罩、居中 Dialog 或全屏模态覆盖层
    public static func isPortalBackdropOverlay(
        _ node: HostInternalModalNodeDescriptor,
        hostQuartz: CGRect
    ) -> Bool {
        guard !isToastOrIgnoredPortal(node) else {
            return false
        }
        if isExplicitModalDialog(node, hostQuartz: hostQuartz) {
            return true
        }
        guard let frame = node.frameQuartz,
              isFullscreenOverlayRect(frame, hostQuartz: hostQuartz) else {
            return false
        }
        return node.hasVisibleContentChild
            || hasModalBackdropKeyword(domId: node.domId, classList: node.classList)
            || hasFixedFullscreenClass(node.classList)
    }

    /// 当主应用 `#root` 顶层主干同一层级同时存在 2 个及以上铺满屏幕的可见子树时，视为叠加了全屏内部弹窗
    public static func isRootStackSecondaryFullscreenOverlay(fullscreenSiblingCount: Int) -> Bool {
        fullscreenSiblingCount >= 2
    }

    /// 判定当前焦点祖先链上的节点是否为全屏模态浮层或模态对话框，并严格排除 Antigravity 自身主壳层容器
    public static func isFocusedFullscreenModalAncestor(
        _ node: HostInternalModalNodeDescriptor,
        hostQuartz: CGRect
    ) -> Bool {
        if isExplicitModalDialog(node, hostQuartz: hostQuartz) {
            return true
        }
        guard let frame = node.frameQuartz,
              isFullscreenOverlayRect(frame, hostQuartz: hostQuartz) else {
            return false
        }
        let normalizedId = node.domId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard normalizedId != "root" else {
            return false
        }
        let joinedClasses = node.classList.joined(separator: " ").lowercased()
        guard !joinedClasses.contains("theme-standalone"),
              !joinedClasses.contains("agy-inset-shell") else {
            return false
        }
        return hasModalBackdropKeyword(domId: node.domId, classList: node.classList)
            || hasFixedFullscreenClass(node.classList)
    }

    /// 判断节点 ID 或类名中是否包含模态遮罩/灯箱语义关键词
    public static func hasModalBackdropKeyword(domId: String, classList: [String]) -> Bool {
        let combined = "\(domId) \(classList.joined(separator: " "))".lowercased()
        return modalBackdropKeywords.contains { combined.contains($0) }
    }

    /// 判定节点是否带有非阻断点击穿透类 `pointer-events-none`（且未覆写 `pointer-events-auto`）
    public static func isPointerPassthroughLayer(_ classList: [String]) -> Bool {
        let tokens = Set(
            classList
                .flatMap { $0.split(whereSeparator: { $0.isWhitespace }) }
                .map { $0.lowercased() }
        )
        return tokens.contains("pointer-events-none") && !tokens.contains("pointer-events-auto")
    }

    private static func hasFixedFullscreenClass(_ classList: [String]) -> Bool {
        let tokens = Set(classList.flatMap { $0.lowercased().split(separator: " ").map(String.init) })
        let hasFloatingPosition = tokens.contains("fixed") || tokens.contains("absolute")
        guard hasFloatingPosition else {
            return false
        }
        let hasScreenDimension = tokens.contains("w-screen")
            && (tokens.contains("h-screen") || tokens.contains("h-[100dvh]") || tokens.contains("h-dvh"))
        return tokens.contains("inset-0") || hasScreenDimension
    }
}
