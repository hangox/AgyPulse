import CoreGraphics
import Foundation

/// 输入框内联弹窗（`/` 斜杠命令、`@` 补全菜单）几何上下文
public struct ComposerInlinePopupGeometry: Sendable {
    public let subrole: String
    public let frameQuartz: CGRect
    public let expectedBarZone: CGRect
    public let composerQuartz: CGRect
    public let hostQuartz: CGRect

    public init(
        subrole: String = "",
        frameQuartz: CGRect,
        expectedBarZone: CGRect,
        composerQuartz: CGRect,
        hostQuartz: CGRect
    ) {
        self.subrole = subrole
        self.frameQuartz = frameQuartz
        self.expectedBarZone = expectedBarZone
        self.composerQuartz = composerQuartz
        self.hostQuartz = hostQuartz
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

    /// 判定输入框子树内或定点命中的节点是否为需要避让的 `/` 斜杠或 `@` 内联补全菜单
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
              ),
              isPopupOverlayRect(
                  geometry.frameQuartz,
                  overlapping: geometry.expectedBarZone,
                  composerQuartz: geometry.composerQuartz,
                  hostQuartz: geometry.hostQuartz
              ) else {
            return false
        }
        // 必须真正延伸到输入框顶缘上方，排除输入框内部常规按钮或编辑区域
        guard geometry.frameQuartz.minY < geometry.composerQuartz.minY - 6 else {
            return false
        }
        if isStrongPopupRole(role) || hasExplicitSemantic {
            return true
        }
        return isFloatingOverlayCSSClassList(classList)
            && geometry.frameQuartz.width >= 140
            && geometry.frameQuartz.height >= 56
    }
}
