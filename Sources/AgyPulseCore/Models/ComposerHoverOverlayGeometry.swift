import CoreGraphics
import Foundation

/// 非悬停态仍驻留 DOM 的只读 HoverCard 幽灵指纹（domId + 2pt 量化矩形抵御亚像素抖动）
public struct ComposerHoverGhostSignature: Hashable, Sendable {
    public let domId: String
    public let quantizedMinX: Int
    public let quantizedMinY: Int
    public let quantizedWidth: Int
    public let quantizedHeight: Int

    public init(domId: String, frameQuartz: CGRect) {
        self.domId = domId
        self.quantizedMinX = Int((frameQuartz.minX / 2.0).rounded())
        self.quantizedMinY = Int((frameQuartz.minY / 2.0).rounded())
        self.quantizedWidth = Int((frameQuartz.width / 2.0).rounded())
        self.quantizedHeight = Int((frameQuartz.height / 2.0).rounded())
    }
}

/// 悬停浮层避让判定所需的指针与输入框几何上下文（Quartz 坐标系）
public struct ComposerHoverOverlayContext: Sendable {
    public let pointerQuartz: CGPoint?
    public let isPointerOnStatusBar: Bool
    public let expectedBarZone: CGRect
    public let composerQuartz: CGRect
    public let hostQuartz: CGRect

    public init(
        pointerQuartz: CGPoint?,
        isPointerOnStatusBar: Bool,
        expectedBarZone: CGRect,
        composerQuartz: CGRect,
        hostQuartz: CGRect
    ) {
        self.pointerQuartz = pointerQuartz
        self.isPointerOnStatusBar = isPointerOnStatusBar
        self.expectedBarZone = expectedBarZone
        self.composerQuartz = composerQuartz
        self.hostQuartz = hostQuartz
    }
}

/// 待评估的只读浮层节点描述（避免跨模块传递过长参数列表）
public struct ComposerReadOnlyOverlayDescriptor: Sendable {
    public let role: String
    public let subrole: String
    public let roleDescription: String
    public let domId: String
    public let classList: [String]
    public let hasReadableText: Bool
    public let isGhostSignature: Bool
    public let allowUnmarkedOverlay: Bool
    public let frameQuartz: CGRect

    public init(
        role: String,
        subrole: String,
        roleDescription: String,
        domId: String,
        classList: [String],
        hasReadableText: Bool,
        isGhostSignature: Bool,
        allowUnmarkedOverlay: Bool,
        frameQuartz: CGRect
    ) {
        self.role = role
        self.subrole = subrole
        self.roleDescription = roleDescription
        self.domId = domId
        self.classList = classList
        self.hasReadableText = hasReadableText
        self.isGhostSignature = isGhostSignature
        self.allowUnmarkedOverlay = allowUnmarkedOverlay
        self.frameQuartz = frameQuartz
    }
}

/// 悬停气泡（Tooltip / HoverCard）纯几何、样式与防幽灵判定扩展
public extension ComposerPopupOverlapGeometry {
    /// 识别节点是否具备明确 Tooltip 语义（含系统 AXHelpTag / Tooltip 子角色或类名提示）
    static func isTooltipSemantics(
        role: String,
        subrole: String,
        roleDescription: String,
        domId: String,
        classList: [String]
    ) -> Bool {
        if role == "AXHelpTag"
            || subrole == "AXUserInterfaceTooltip"
            || subrole == "AXApplicationTooltip" {
            return true
        }
        let combined = "\(subrole) \(roleDescription) \(domId) \(classList.joined(separator: " "))".lowercased()
        return combined.contains("tooltip") || combined.contains("工具提示")
    }

    /// 识别具备悬浮卡片/气泡视觉特征的 Tailwind 或组件库类名（显式排除 Toast 容器与回底圆球）
    static func isHoverOverlayStyleClassList(_ classList: [String]) -> Bool {
        let tokens = Set(
            classList
                .flatMap { $0.split(whereSeparator: { $0.isWhitespace }) }
                .map { $0.lowercased() }
        )
        let excludedTokens = ["toast-viewport", "agy-scroll-bottom", "sr-only"]
        if excludedTokens.contains(where: { tokens.contains($0) }) {
            return false
        }
        let explicitOverlayTokens = [
            "agy-overlay", "surface-glass", "tooltip", "popover",
            "floating", "radix", "base-ui", "tippy",
        ]
        if explicitOverlayTokens.contains(where: { tokens.contains($0) }) {
            return true
        }
        let hasShadowOrZIndex = tokens.contains { $0.hasPrefix("shadow") || $0.hasPrefix("z-") }
        let hasRounded = tokens.contains { $0 == "rounded" || $0.hasPrefix("rounded-") }
        return hasShadowOrZIndex && hasRounded
    }

    /// 校验只读悬停气泡矩形尺寸与位置是否覆盖状态条预期区域（允许窄至 24×16pt 的单行文件名气泡）
    static func isHoverTooltipOverlayRect(
        _ candidate: CGRect,
        overlapping expectedBarZone: CGRect,
        composerQuartz: CGRect,
        hostQuartz: CGRect
    ) -> Bool {
        let maxAllowedWidth = max(hostQuartz.width * 0.85, composerQuartz.width + 24)
        guard candidate.width >= 24,
              candidate.height >= 16,
              candidate.width <= maxAllowedWidth,
              candidate.height <= hostQuartz.height * 0.50 else {
            return false
        }
        if candidate.insetBy(dx: -8, dy: -8).contains(composerQuartz) {
            return false
        }
        if isFloatingBottomScrollButtonRect(
            candidate,
            expectedBarZone: expectedBarZone,
            composerQuartz: composerQuartz
        ) || isCenteredFloatingScrollBallRect(
            candidate,
            expectedBarZone: expectedBarZone,
            composerQuartz: composerQuartz
        ) {
            return false
        }
        return candidate.intersects(expectedBarZone.insetBy(dx: -4, dy: -2))
    }

    /// 识别从左侧边栏向右伸出并与输入框左缘重叠的只读大尺寸 HoverCard（如侧栏会话预览卡）
    static func isSidebarHoverCardRect(
        _ overlayFrameQuartz: CGRect,
        composerQuartz: CGRect
    ) -> Bool {
        overlayFrameQuartz.minX < composerQuartz.minX - 4
            && overlayFrameQuartz.width >= 200
            && overlayFrameQuartz.height >= 72
    }

    /// 校验当前鼠标指针是否位于悬停浮层或其紧邻触发控件范围内
    static func isPointerNearHoverOverlay(
        pointerQuartz: CGPoint,
        overlayFrameQuartz: CGRect,
        composerQuartz: CGRect
    ) -> Bool {
        if isSidebarHoverCardRect(overlayFrameQuartz, composerQuartz: composerQuartz) {
            let maxTriggerX = min(overlayFrameQuartz.minX + 12, composerQuartz.minX - 2)
            guard pointerQuartz.x >= overlayFrameQuartz.minX - 240,
                  pointerQuartz.x <= maxTriggerX else {
                return false
            }
            return pointerQuartz.y >= overlayFrameQuartz.minY - 72
                && pointerQuartz.y <= overlayFrameQuartz.maxY + 72
        }
        guard pointerQuartz.x >= overlayFrameQuartz.minX - 96,
              pointerQuartz.x <= overlayFrameQuartz.maxX + 96 else {
            return false
        }
        let minY = overlayFrameQuartz.minY - 72
        let maxY = min(overlayFrameQuartz.maxY + 180, max(overlayFrameQuartz.maxY + 120, composerQuartz.maxY))
        return pointerQuartz.y >= minY && pointerQuartz.y <= maxY
    }

    /// 计算触发悬停避让高频监测的 Cocoa 热区（覆盖输入框、状态条及左侧外延附件区域）
    static func hoverAvoidanceHotZoneCocoa(
        composerFrameCocoa: CGRect,
        barScreenFrameCocoa: CGRect?
    ) -> CGRect {
        let base = barScreenFrameCocoa.map { composerFrameCocoa.union($0) } ?? composerFrameCocoa
        return CGRect(
            x: base.minX - 80,
            y: base.minY - 16,
            width: base.width + 120,
            height: base.height + 80
        )
    }

    /// 综合文本、指针近邻、悬停样式与幽灵签名判断只读浮层是否需要状态条避让
    static func shouldTreatReadOnlyOverlayAsHoverPopup(
        _ descriptor: ComposerReadOnlyOverlayDescriptor,
        context: ComposerHoverOverlayContext
    ) -> Bool {
        guard !context.isPointerOnStatusBar,
              let pointerQuartz = context.pointerQuartz,
              descriptor.hasReadableText,
              !isScrollableMessageContainerClassList(descriptor.classList),
              !isFloatingScrollBallClassList(descriptor.classList),
              isHoverTooltipOverlayRect(
                  descriptor.frameQuartz,
                  overlapping: context.expectedBarZone,
                  composerQuartz: context.composerQuartz,
                  hostQuartz: context.hostQuartz
              ),
              isPointerNearHoverOverlay(
                  pointerQuartz: pointerQuartz,
                  overlayFrameQuartz: descriptor.frameQuartz,
                  composerQuartz: context.composerQuartz
              ) else {
            return false
        }
        let isTooltip = isTooltipSemantics(
            role: descriptor.role,
            subrole: descriptor.subrole,
            roleDescription: descriptor.roleDescription,
            domId: descriptor.domId,
            classList: descriptor.classList
        )
        if descriptor.isGhostSignature && !isTooltip {
            return false
        }
        return isTooltip
            || isHoverOverlayStyleClassList(descriptor.classList)
            || (descriptor.allowUnmarkedOverlay && descriptor.frameQuartz.height <= 240)
    }
}
