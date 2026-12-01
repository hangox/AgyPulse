import CoreGraphics
import Foundation

/// 输入框内联弹窗（`/` 斜杠命令、`@` 补全菜单及紧凑悬停 Tooltip）几何上下文
public struct ComposerInlinePopupGeometry: Sendable {
    public let subrole: String
    public let roleDescription: String
    public let domId: String
    public let frameQuartz: CGRect
    public let expectedBarZone: CGRect
    public let composerQuartz: CGRect
    public let hostQuartz: CGRect
    public let pointerQuartz: CGPoint?
    public let isPointerOnStatusBar: Bool
    public let hasReadableText: Bool

    public init(
        subrole: String = "",
        roleDescription: String = "",
        domId: String = "",
        frameQuartz: CGRect,
        expectedBarZone: CGRect,
        composerQuartz: CGRect,
        hostQuartz: CGRect,
        pointerQuartz: CGPoint? = nil,
        isPointerOnStatusBar: Bool = false,
        hasReadableText: Bool = false
    ) {
        self.subrole = subrole
        self.roleDescription = roleDescription
        self.domId = domId
        self.frameQuartz = frameQuartz
        self.expectedBarZone = expectedBarZone
        self.composerQuartz = composerQuartz
        self.hostQuartz = hostQuartz
        self.pointerQuartz = pointerQuartz
        self.isPointerOnStatusBar = isPointerOnStatusBar
        self.hasReadableText = hasReadableText
    }
}

/// 扩展输入框内联弹窗纯几何/样式判定规则（与 `ComposerPopupOverlapGeometry` 协同，避免单类型超长）
public extension ComposerPopupOverlapGeometry {
    /// 判定节点是否属于主消息流滚动容器，避免定点命中穿透至对话正文时误判为浮层弹窗
    static func isScrollableMessageContainerClassList(_ classList: [String]) -> Bool {
        let tokens = Set(
            classList
                .flatMap { $0.split(whereSeparator: { $0.isWhitespace }) }
                .map { $0.lowercased() }
        )
        return tokens.contains("md-table-bleed")
            || (tokens.contains("overflow-y-auto") && tokens.contains("scrollbar-hide"))
    }

    /// 判定节点是否属于「回到底部」居中悬浮小圆球控件
    static func isFloatingScrollBallClassList(_ classList: [String]) -> Bool {
        let tokens = Set(
            classList
                .flatMap { $0.split(whereSeparator: { $0.isWhitespace }) }
                .map { $0.lowercased() }
        )
        return tokens.contains("agy-scroll-bottom")
    }

    /// 判定候选容器是否具备向上浮出定位特征（如 `absolute bottom-full` 补全列表；显式排除 `rounded-full` 圆形控件）
    static func isFloatingOverlayCSSClassList(_ classList: [String]) -> Bool {
        let tokens = Set(
            classList
                .flatMap { $0.split(whereSeparator: { $0.isWhitespace }) }
                .map { $0.lowercased() }
        )
        guard !tokens.contains("rounded-full"),
              !tokens.contains("agy-scroll-bottom") else {
            return false
        }
        return tokens.contains("bottom-full")
            && (tokens.contains("absolute") || tokens.contains("fixed"))
    }

    /// 判定输入框子树内或定点命中的节点是否为需要避让的 `/` 斜杠、`@` 补全菜单或紧凑悬停 Tooltip
    static func isComposerInlinePopupCandidate(
        role: String,
        classList: [String],
        hasExplicitSemantic: Bool,
        geometry: ComposerInlinePopupGeometry
    ) -> Bool {
        // Markdown 正文列表（<ul>/<ol> -> AXContentList）与回底圆球绝非弹出菜单
        if role == "AXList" && geometry.subrole == "AXContentList" {
            return false
        }
        guard !isScrollableMessageContainerClassList(classList),
              !isFloatingScrollBallClassList(classList),
              !isFloatingBottomScrollButtonRect(
                  geometry.frameQuartz,
                  expectedBarZone: geometry.expectedBarZone,
                  composerQuartz: geometry.composerQuartz
              ),
              !isCenteredFloatingScrollBallRect(
                  geometry.frameQuartz,
                  expectedBarZone: geometry.expectedBarZone,
                  composerQuartz: geometry.composerQuartz
              ) else {
            return false
        }

        if isCompactInlineHoverTooltip(role: role, classList: classList, geometry: geometry) {
            return true
        }

        guard isPopupOverlayRect(
                  geometry.frameQuartz,
                  overlapping: geometry.expectedBarZone,
                  composerQuartz: geometry.composerQuartz,
                  hostQuartz: geometry.hostQuartz
              ),
              // 必须真正延伸到输入框顶缘上方，排除输入框内部常规按钮或编辑区域
              geometry.frameQuartz.minY < geometry.composerQuartz.minY - 6 else {
            return false
        }
        if isStrongPopupRole(role) || hasExplicitSemantic {
            return true
        }
        return isFloatingOverlayCSSClassList(classList)
            && geometry.frameQuartz.width >= 140
            && geometry.frameQuartz.height >= 56
    }

    private static func isCompactInlineHoverTooltip(
        role: String,
        classList: [String],
        geometry: ComposerInlinePopupGeometry
    ) -> Bool {
        guard geometry.frameQuartz.minY < geometry.composerQuartz.minY - 2,
              !geometry.isPointerOnStatusBar,
              let pointerQuartz = geometry.pointerQuartz,
              geometry.hasReadableText else {
            return false
        }
        let descriptor = ComposerReadOnlyOverlayDescriptor(
            role: role,
            subrole: geometry.subrole,
            roleDescription: geometry.roleDescription,
            domId: geometry.domId,
            classList: classList,
            hasReadableText: geometry.hasReadableText,
            isGhostSignature: false,
            isHitTestable: false,
            allowUnmarkedOverlay: false,
            frameQuartz: geometry.frameQuartz
        )
        let context = ComposerHoverOverlayContext(
            pointerQuartz: pointerQuartz,
            isPointerOnStatusBar: geometry.isPointerOnStatusBar,
            expectedBarZone: geometry.expectedBarZone,
            composerQuartz: geometry.composerQuartz,
            hostQuartz: geometry.hostQuartz
        )
        if shouldTreatReadOnlyOverlayAsHoverPopup(descriptor, context: context) {
            return true
        }
        return isFloatingOverlayCSSClassList(classList)
            && isHoverTooltipOverlayRect(
                geometry.frameQuartz,
                overlapping: geometry.expectedBarZone,
                composerQuartz: geometry.composerQuartz,
                hostQuartz: geometry.hostQuartz
            )
            && isPointerNearHoverOverlay(
                pointerQuartz: pointerQuartz,
                overlayFrameQuartz: geometry.frameQuartz,
                composerQuartz: geometry.composerQuartz
            )
    }
}
