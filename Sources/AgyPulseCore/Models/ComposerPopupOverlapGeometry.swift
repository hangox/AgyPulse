import CoreGraphics
import Foundation

/// 纯几何决策器：判定宿主内部弹窗/下拉菜单是否覆盖状态条位置（排除共同大父容器误判）
public enum ComposerPopupOverlapGeometry: Sendable {
    public static func expectedBarZoneQuartz(
        composerQuartz: CGRect,
        barHeight: CGFloat
    ) -> CGRect {
        let clampedHeight = min(96, max(20, barHeight))
        return CGRect(
            x: composerQuartz.minX + ComposerStatusBarLayoutCalculator.horizontalInset,
            y: composerQuartz.minY - (clampedHeight + ComposerStatusBarLayoutCalculator.verticalGap + 2),
            width: max(120, composerQuartz.width - ComposerStatusBarLayoutCalculator.horizontalInset * 2),
            height: clampedHeight + ComposerStatusBarLayoutCalculator.verticalGap
        )
    }

    public static func isPopupOverlayRect(
        _ candidate: CGRect,
        overlapping expectedBarZone: CGRect,
        composerQuartz: CGRect,
        hostQuartz: CGRect
    ) -> Bool {
        // 允许窄窗或单栏布局下与输入框等宽的斜杠/@ 补全菜单，同时拒绝整栏级或全屏容器
        let maxAllowedWidth = max(hostQuartz.width * 0.85, composerQuartz.width + 24)
        guard candidate.width >= 40,
              candidate.height >= 20,
              candidate.width <= maxAllowedWidth,
              candidate.height <= hostQuartz.height * 0.85,
              candidate.intersects(expectedBarZone) else {
            return false
        }
        // 同时完整包裹输入盒本身的父容器（如侧栏分栏根节点）绝非浮层弹窗
        if candidate.insetBy(dx: -8, dy: -8).contains(composerQuartz) {
            return false
        }
        return true
    }

    /// 识别宿主 WebArea 下的主应用根容器（如 `#root` / `#app` / `#__next` 或包围输入区的全屏首节点），避免扫描时挤占 Portal 配额
    public static func isPrimaryAppRootContainer(
        domId: String,
        frameQuartz: CGRect?,
        composerQuartz: CGRect,
        hostQuartz: CGRect,
        isFirstChild: Bool = false,
        hasExplicitPopupSemantics: Bool = false
    ) -> Bool {
        let normalizedId = domId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalizedId == "root" || normalizedId == "app" || normalizedId == "__next" {
            return true
        }
        guard isFirstChild, !hasExplicitPopupSemantics, let frameQuartz else {
            return false
        }
        return frameQuartz.width > hostQuartz.width * 0.85
            && frameQuartz.height > hostQuartz.height * 0.85
            && frameQuartz.insetBy(dx: -8, dy: -8).contains(composerQuartz)
    }

    /// 过滤空占位节点与无障碍播报隐藏节点，减少 Portal BFS 无效访问
    public static func shouldIgnorePortalNode(
        role: String,
        subrole: String,
        domId: String,
        classList: [String]
    ) -> Bool {
        _ = role
        if subrole == "AXEmptyGroup" {
            return true
        }
        let combined = "\(domId) \(classList.joined(separator: " "))".lowercased()
        return combined.contains("sr-only") || combined.contains("live-announcer")
    }

    private static let strongPopupRoles: Set<String> = [
        "AXList", "AXMenu", "AXPopover", "AXDialog", "AXSheet", "AXMenuBarItem",
    ]

    /// 判定与状态条区域重叠的 Portal 是否为需要避让的交互式菜单/强弹窗（过滤 HoverCard/Tooltip 等纯只读节点）
    public static func shouldTreatPortalNodeAsPopup(
        role: String,
        hasInteractiveDescendant: Bool
    ) -> Bool {
        if strongPopupRoles.contains(role) {
            return true
        }
        return hasInteractiveDescendant
    }

    /// 供跨文件扩展复用的强弹窗 AXRole 判定
    public static func isStrongPopupRole(_ role: String) -> Bool {
        strongPopupRoles.contains(role)
    }

    /// 判定紧贴输入框正上方堆叠的同级附属卡片（如 Queued Messages）是否应并入输入框包络高度
    public static func isStackedComposerAccessoryRect(
        _ candidate: CGRect,
        above currentEffectiveQuartz: CGRect,
        composerQuartz: CGRect,
        hostQuartz: CGRect,
        hostProfile: ComposerHostProfile = .antigravity,
        classes: [String] = [],
        hasMergedAccessory: Bool = false
    ) -> Bool {
        guard candidate.width >= 120,
              candidate.width <= composerQuartz.width + 24,
              candidate.height >= 20,
              candidate.height <= hostQuartz.height * 0.40 else {
            return false
        }
        let verticalGap = currentEffectiveQuartz.minY - candidate.maxY
        // Codex 的项目栏下缘藏在输入框背后；仅在未合并其他兄弟附件的第一层允许该重叠，并容忍 wrapper 顶边微小偏差。
        if verticalGap < -4 {
            return hostProfile == .codex
                && classes.contains { $0.hasPrefix("rail-") }
                && classes.contains { $0.hasPrefix("attached-") }
                && !hasMergedAccessory
                && abs(currentEffectiveQuartz.minY - composerQuartz.minY) <= 4
                && candidate.minX >= composerQuartz.minX && candidate.maxX <= composerQuartz.maxX
                && abs(candidate.midX - composerQuartz.midX) <= 12
                && candidate.width >= composerQuartz.width * 0.8
                && composerQuartz.minY - candidate.minY >= 20
                && candidate.maxY <= composerQuartz.midY
        }
        guard verticalGap <= 24 else {
            return false
        }
        let maxMidXDrift = max(36.0, composerQuartz.width * 0.15)
        return abs(candidate.midX - composerQuartz.midX) <= maxMidXDrift
    }

    /// 判定包裹在当前输入框包络外侧的紧贴视觉外壳（如带圆角边框与内边距的 workspace/branch 灰底外框）是否应并入包络
    public static func isEnclosingComposerShellRect(
        _ candidate: CGRect,
        enclosing currentEffectiveQuartz: CGRect,
        hostQuartz: CGRect
    ) -> Bool {
        guard candidate.width <= hostQuartz.width + 8,
              candidate.height <= hostQuartz.height * 0.65,
              candidate.minX <= currentEffectiveQuartz.minX + 2,
              candidate.maxX >= currentEffectiveQuartz.maxX - 2,
              candidate.minY <= currentEffectiveQuartz.minY + 2,
              candidate.maxY >= currentEffectiveQuartz.maxY - 2 else {
            return false
        }
        let leftPad = currentEffectiveQuartz.minX - candidate.minX
        let rightPad = candidate.maxX - currentEffectiveQuartz.maxX
        let topPad = currentEffectiveQuartz.minY - candidate.minY
        let bottomPad = candidate.maxY - currentEffectiveQuartz.maxY
        let widthDelta = candidate.width - currentEffectiveQuartz.width
        let heightDelta = candidate.height - currentEffectiveQuartz.height
        return leftPad <= 12 && rightPad <= 12 && topPad <= 14 && bottomPad <= 14
            && widthDelta >= -2 && widthDelta <= 24
            && heightDelta >= -2 && heightDelta <= 28
            && abs(candidate.midX - currentEffectiveQuartz.midX) <= 12
    }

    /// 判定候选控件是否为消息列表底部居中的悬浮小圆球（如「回到底部 ↓」按钮，排除普通边缘按钮与大面板）
    public static func isFloatingBottomScrollButtonRect(
        _ candidate: CGRect,
        expectedBarZone: CGRect,
        composerQuartz: CGRect
    ) -> Bool {
        guard candidate.width >= 20, candidate.width <= 64,
              candidate.height >= 20, candidate.height <= 64 else {
            return false
        }
        let aspectRatio = max(candidate.width / candidate.height, candidate.height / candidate.width)
        guard aspectRatio <= 1.8 else {
            return false
        }
        guard candidate.maxY >= expectedBarZone.minY - 8,
              candidate.minY <= expectedBarZone.maxY + 8,
              candidate.maxY <= composerQuartz.minY + 14 else {
            return false
        }
        return candidate.minX >= composerQuartz.minX + 36
            && candidate.maxX <= composerQuartz.maxX - 36
    }

    /// 判定候选控件是否为输入框正上方近似正圆且居中的回底悬浮球（覆盖略高于状态条顶缘场景）
    public static func isCenteredFloatingScrollBallRect(
        _ candidate: CGRect,
        expectedBarZone: CGRect,
        composerQuartz: CGRect
    ) -> Bool {
        guard candidate.width >= 22, candidate.width <= 56,
              candidate.height >= 22, candidate.height <= 56 else {
            return false
        }
        let aspectRatio = max(candidate.width / candidate.height, candidate.height / candidate.width)
        guard aspectRatio <= 1.35 else {
            return false
        }
        let maxCenterDrift = max(40.0, composerQuartz.width * 0.12)
        guard abs(candidate.midX - composerQuartz.midX) <= maxCenterDrift else {
            return false
        }
        return candidate.maxY >= expectedBarZone.minY - 12
            && candidate.minY <= expectedBarZone.maxY + 10
            && candidate.maxY <= composerQuartz.minY + 14
    }

    /// 判定非标准 AXGroup 回底圆球容器是否同时具备圆形与悬浮/交互 CSS 特征
    public static func isFloatingBallFallbackGroupClassList(_ classList: [String]) -> Bool {
        let tokens = classList
            .flatMap { $0.split(whereSeparator: { $0.isWhitespace }) }
            .map { $0.lowercased() }
        let tokenSet = Set(tokens)
        guard tokenSet.contains("rounded-full") else {
            return false
        }
        return tokenSet.contains("cursor-pointer")
            || tokenSet.contains("absolute")
            || tokenSet.contains("fixed")
            || tokenSet.contains("sticky")
            || tokens.contains { $0.hasPrefix("shadow") || $0.hasPrefix("z-") }
    }

    /// 判定节点是否被 Tailwind/CSS 隐藏类置为不可见或不可交互（祖先浮层槽允许自身带 pointer-events-none）
    public static func isHiddenByCSSClassList(
        _ classList: [String],
        allowPointerEventsNone: Bool
    ) -> Bool {
        let tokens = Set(
            classList
                .flatMap { $0.split(whereSeparator: { $0.isWhitespace }) }
                .map { $0.lowercased() }
        )
        if tokens.contains("opacity-0")
            || tokens.contains("invisible")
            || tokens.contains("hidden")
            || tokens.contains("sr-only")
            || tokens.contains("scale-0") {
            return true
        }
        if !allowPointerEventsNone,
           tokens.contains("pointer-events-none"),
           !tokens.contains("pointer-events-auto") {
            return true
        }
        return false
    }
}
