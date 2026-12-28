import CoreGraphics
import Foundation

/// 从宿主 AX 树探测到的聊天输入框位置与遮挡快照（Cocoa 全局坐标系）
public struct ComposerAnchorSnapshot: Equatable, Sendable {
    public let composerFrameCocoa: CGRect
    public let hostWindowID: Int
    public let isObscuredByPopup: Bool
    /// 输入框正上方居中的底部悬浮控制球（如「回到底部 ↓」）在 Cocoa 全局坐标系下的矩形
    public let floatingCenterControlFrameCocoa: CGRect?
    /// ChatGPT (Codex) 宿主顺带提取的零延迟辅助线索（选定模型、停止生成态、上下文环占比）
    public let codexLiveHints: CodexComposerLiveHints?

    public init(
        composerFrameCocoa: CGRect,
        hostWindowID: Int,
        isObscuredByPopup: Bool = false,
        floatingCenterControlFrameCocoa: CGRect? = nil,
        codexLiveHints: CodexComposerLiveHints? = nil
    ) {
        self.composerFrameCocoa = composerFrameCocoa
        self.hostWindowID = hostWindowID
        self.isObscuredByPopup = isObscuredByPopup
        self.floatingCenterControlFrameCocoa = floatingCenterControlFrameCocoa
        self.codexLiveHints = codexLiveHints
    }
}

/// 输入框顶部状态条在屏幕与透明包络内的精确几何布局（Cocoa 全局坐标系）
public struct ComposerStatusBarLayout: Equatable, Sendable {
    /// 状态条本体在屏幕全局 Cocoa 坐标系中的矩形
    public let barFrameCocoa: CGRect
    /// 包含四周阴影出血区的 NSPanel 包络矩形
    public let panelEnvelopeFrame: CGRect
    /// 状态条本体在 NSPanel 局部坐标系（左下角原点）中的精确命中区域
    public let barRectInPanel: CGRect
    /// 供响应式分段裁剪使用的状态条本体可用宽度
    public let availableWidth: CGFloat
    /// 存在底部居中悬浮圆球时激活的透明裂口区间（nil 表示完整单条态）
    public let splitGap: ComposerStatusBarSplitGap?
    /// NSPanel 局部坐标系中真正拦截鼠标的交互矩形列表（裂开时为左/右两翼，中间通道 100% 穿透）
    public let interactiveRectsInPanel: [CGRect]
    /// 极窄窗口切不开双翼时回退上移避让的额外垂直偏移量（pt）
    public let verticalAvoidanceOffset: CGFloat

    /// 为一体式展开抽屉预留的顶部稳定透明包络高度（pt，动画期间保持 NSPanel 尺寸恒定）
    public let drawerEnvelopeTopReserve: CGFloat

    /// 仅改变顶部留白，保留屋顶跑道、两翼命中区与全局底缘。
    public func replacingDrawerReserve(_ height: CGFloat) -> Self {
        let reserve = max(0, height)
        var frame = panelEnvelopeFrame
        frame.size.height += reserve - drawerEnvelopeTopReserve
        return Self(
            barFrameCocoa: barFrameCocoa, panelEnvelopeFrame: frame,
            barRectInPanel: barRectInPanel, availableWidth: availableWidth,
            splitGap: splitGap, interactiveRectsInPanel: interactiveRectsInPanel,
            verticalAvoidanceOffset: verticalAvoidanceOffset, drawerEnvelopeTopReserve: reserve
        )
    }

    public init(
        barFrameCocoa: CGRect,
        panelEnvelopeFrame: CGRect,
        barRectInPanel: CGRect,
        availableWidth: CGFloat,
        splitGap: ComposerStatusBarSplitGap? = nil,
        interactiveRectsInPanel: [CGRect]? = nil,
        verticalAvoidanceOffset: CGFloat = 0,
        drawerEnvelopeTopReserve: CGFloat = 0
    ) {
        self.barFrameCocoa = barFrameCocoa
        self.panelEnvelopeFrame = panelEnvelopeFrame
        self.barRectInPanel = barRectInPanel
        self.availableWidth = availableWidth
        self.splitGap = splitGap
        self.interactiveRectsInPanel = interactiveRectsInPanel ?? [barRectInPanel]
        self.verticalAvoidanceOffset = verticalAvoidanceOffset
        self.drawerEnvelopeTopReserve = drawerEnvelopeTopReserve
    }
}

/// 一体式抽屉包络求解配置（默认不启用，保持既有状态条尺寸零回归）
public struct ComposerStatusBarDrawerEnvelopeConfig: Equatable, Sendable {
    public let uiScale: CGFloat
    public let petRoofHeight: CGFloat

    public init(uiScale: CGFloat = 1.0, petRoofHeight: CGFloat = 0) {
        self.uiScale = uiScale
        self.petRoofHeight = petRoofHeight
    }
}

/// 输入框顶部状态条几何求解器（纯函数、无 AppKit 副作用）
public enum ComposerStatusBarLayoutCalculator {
    public static let verticalGap: CGFloat = 6
    public static let horizontalInset: CGFloat = 6
    public static let barHeight: CGFloat = 26
    public static let panelShadowBleed: CGFloat = 14
    /// 启用屋顶 3D 萌宠时，NSPanel 顶部额外扩展的透明跑道出血高度（叠加 14pt 后共 84pt，完整容纳跨栏腾空、起跳仰角与高配饰不削头）
    public static let petRoofExtraBleed: CGFloat = 70
    public static let minComposerWidth: CGFloat = 220
    public static let minComposerHeight: CGFloat = 40
    public static let maxBarWidth: CGFloat = ComposerStatusBarStyleSpec.defaultMatchedMaxWidth
    public static let hostTopChromeSafeInset: CGFloat = 52
    public static let hostSideSafeInset: CGFloat = 8

    /// 根据输入框实时位置、宿主窗口框与可见屏幕区求解正上方状态条坐标；遇居中圆球自动裂开或窄窗上移避让，越界时返回 nil
    public static func solveLayout(
        composerFrameCocoa: CGRect,
        hostFrameCocoa: CGRect,
        visibleScreenFrame: CGRect? = nil,
        barHeight: CGFloat = ComposerStatusBarLayoutCalculator.barHeight,
        maxBarWidth: CGFloat = ComposerStatusBarLayoutCalculator.maxBarWidth,
        extraTopBleed: CGFloat = 0,
        floatingControlFrameCocoa: CGRect? = nil,
        drawerEnvelope: ComposerStatusBarDrawerEnvelopeConfig? = nil,
        splitWingWidthsProvider: ((CGFloat, ComposerStatusBarSplitGap) -> (left: CGFloat, right: CGFloat))? = nil
    ) -> ComposerStatusBarLayout? {
        guard let barFrame = resolveBaseBarFrame(
            composerFrameCocoa: composerFrameCocoa,
            hostFrameCocoa: hostFrameCocoa,
            barHeight: barHeight,
            maxBarWidth: maxBarWidth
        ) else {
            return nil
        }

        var resolvedBarMinY = barFrame.minY
        var verticalOffset: CGFloat = 0
        var resolvedSplitGap: ComposerStatusBarSplitGap?
        resolveFloatingControlAdjustment(
            floatingControlFrameCocoa: floatingControlFrameCocoa,
            baseBarFrame: barFrame,
            resolvedBarMinY: &resolvedBarMinY,
            verticalOffset: &verticalOffset,
            resolvedSplitGap: &resolvedSplitGap
        )

        if resolvedBarMinY + barHeight > hostFrameCocoa.maxY - hostTopChromeSafeInset
            || resolvedBarMinY < hostFrameCocoa.minY {
            return nil
        }
        if let visible = visibleScreenFrame,
           resolvedBarMinY < visible.minY || resolvedBarMinY + barHeight > visible.maxY {
            return nil
        }

        let finalBarFrame = CGRect(x: barFrame.minX, y: resolvedBarMinY, width: barFrame.width, height: barHeight)
        let drawerReserve = drawerEnvelope.map {
            ComposerStatusBarDrawerLayoutPlanner.stableDrawerTopReserve(
                barMinY: resolvedBarMinY,
                barHeight: barHeight,
                hostFrameCocoa: hostFrameCocoa,
                visibleScreenFrame: visibleScreenFrame,
                uiScale: $0.uiScale,
                petRoofHeight: $0.petRoofHeight
            )
        } ?? 0
        return buildSolvedLayout(
            SolvedLayoutRequest(
                barFrame: finalBarFrame,
                splitGap: resolvedSplitGap,
                verticalOffset: verticalOffset,
                extraTopBleed: max(0, extraTopBleed),
                drawerReserve: max(0, drawerReserve),
                splitWingWidthsProvider: splitWingWidthsProvider
            )
        )
    }

    private struct SolvedLayoutRequest {
        let barFrame: CGRect
        let splitGap: ComposerStatusBarSplitGap?
        let verticalOffset: CGFloat
        let extraTopBleed: CGFloat
        let drawerReserve: CGFloat
        let splitWingWidthsProvider: ((CGFloat, ComposerStatusBarSplitGap) -> (CGFloat, CGFloat))?
    }

    private static func resolveBaseBarFrame(
        composerFrameCocoa: CGRect,
        hostFrameCocoa: CGRect,
        barHeight: CGFloat,
        maxBarWidth: CGFloat
    ) -> CGRect? {
        guard composerFrameCocoa.width >= minComposerWidth,
              composerFrameCocoa.height >= minComposerHeight,
              hostFrameCocoa.width >= minComposerWidth,
              hostFrameCocoa.height >= barHeight + hostTopChromeSafeInset + minComposerHeight,
              composerFrameCocoa.maxX > hostFrameCocoa.minX,
              composerFrameCocoa.minX < hostFrameCocoa.maxX else {
            return nil
        }
        let maxAllowedHostWidth = hostFrameCocoa.width - hostSideSafeInset * 2
        guard maxAllowedHostWidth >= 200 else { return nil }
        let desiredWidth = min(max(composerFrameCocoa.width - horizontalInset * 2, 200), maxBarWidth)
        let barWidth = roundToHalfPoint(min(desiredWidth, maxAllowedHostWidth))
        let minAllowedX = hostFrameCocoa.minX + hostSideSafeInset
        let maxAllowedX = hostFrameCocoa.maxX - hostSideSafeInset - barWidth
        let centeredX = composerFrameCocoa.midX - barWidth / 2.0
        let barMinX = roundToHalfPoint(min(max(centeredX, minAllowedX), maxAllowedX))
        let baseBarMinY = roundToHalfPoint(composerFrameCocoa.maxY + verticalGap)
        return CGRect(x: barMinX, y: baseBarMinY, width: barWidth, height: barHeight)
    }

    private static func resolveFloatingControlAdjustment(
        floatingControlFrameCocoa: CGRect?,
        baseBarFrame: CGRect,
        resolvedBarMinY: inout CGFloat,
        verticalOffset: inout CGFloat,
        resolvedSplitGap: inout ComposerStatusBarSplitGap?
    ) {
        guard let obstacle = floatingControlFrameCocoa,
              hasFloatingControlOverlap(obstacle: obstacle, barFrame: baseBarFrame) else {
            return
        }
        if let gap = ComposerStatusBarSplitPlanner.resolveSplitGap(
            obstacleRectCocoa: obstacle,
            barFrameCocoa: baseBarFrame
        ) {
            resolvedSplitGap = gap
        } else {
            let raisedMinY = roundToHalfPoint(max(baseBarFrame.minY, obstacle.maxY + verticalGap))
            verticalOffset = max(0, raisedMinY - baseBarFrame.minY)
            resolvedBarMinY = raisedMinY
        }
    }

    private static func buildSolvedLayout(_ request: SolvedLayoutRequest) -> ComposerStatusBarLayout {
        let clampedTop = max(0, request.extraTopBleed) + max(0, request.drawerReserve)
        let barFrame = request.barFrame
        let envelopeFrame = CGRect(
            x: barFrame.minX - panelShadowBleed,
            y: barFrame.minY - panelShadowBleed,
            width: barFrame.width + panelShadowBleed * 2,
            height: barFrame.height + panelShadowBleed * 2 + clampedTop
        )
        let rectInPanel = CGRect(
            x: panelShadowBleed,
            y: panelShadowBleed,
            width: barFrame.width,
            height: barFrame.height
        )
        let interactiveRects = resolveInteractiveRectsInPanel(
            rectInPanel: rectInPanel,
            barWidth: barFrame.width,
            splitGap: request.splitGap,
            splitWingWidthsProvider: request.splitWingWidthsProvider
        )
        return ComposerStatusBarLayout(
            barFrameCocoa: barFrame,
            panelEnvelopeFrame: envelopeFrame,
            barRectInPanel: rectInPanel,
            availableWidth: barFrame.width,
            splitGap: request.splitGap,
            interactiveRectsInPanel: interactiveRects,
            verticalAvoidanceOffset: request.verticalOffset,
            drawerEnvelopeTopReserve: max(0, request.drawerReserve)
        )
    }

    private static func hasFloatingControlOverlap(obstacle: CGRect, barFrame: CGRect) -> Bool {
        obstacle.maxY > barFrame.minY - 6
            && obstacle.minY < barFrame.maxY + 6
            && obstacle.maxX > barFrame.minX
            && obstacle.minX < barFrame.maxX
    }

    /// 分栏后指标文字变化只影响双翼命中区。复用上次求解的窗口与缺口，不重新访问宿主。
    public static func updatingSplitHitRects(
        _ layout: ComposerStatusBarLayout,
        widths: ((CGFloat, ComposerStatusBarSplitGap) -> (left: CGFloat, right: CGFloat))?
    ) -> ComposerStatusBarLayout {
        guard layout.splitGap != nil else { return layout }
        let rects = resolveInteractiveRectsInPanel(
            rectInPanel: layout.barRectInPanel, barWidth: layout.barFrameCocoa.width,
            splitGap: layout.splitGap, splitWingWidthsProvider: widths
        )
        guard rects != layout.interactiveRectsInPanel else { return layout }
        return ComposerStatusBarLayout(
            barFrameCocoa: layout.barFrameCocoa, panelEnvelopeFrame: layout.panelEnvelopeFrame,
            barRectInPanel: layout.barRectInPanel, availableWidth: layout.availableWidth, splitGap: layout.splitGap,
            interactiveRectsInPanel: rects, verticalAvoidanceOffset: layout.verticalAvoidanceOffset,
            drawerEnvelopeTopReserve: layout.drawerEnvelopeTopReserve
        )
    }

    private static func resolveInteractiveRectsInPanel(
        rectInPanel: CGRect,
        barWidth: CGFloat,
        splitGap: ComposerStatusBarSplitGap?,
        splitWingWidthsProvider: ((CGFloat, ComposerStatusBarSplitGap) -> (left: CGFloat, right: CGFloat))?
    ) -> [CGRect] {
        guard let gap = splitGap else {
            return [rectInPanel]
        }
        let maxLeft = gap.leftWingMaxWidth
        let maxRight = gap.rightWingMaxWidth(totalBarWidth: barWidth)
        let requested = splitWingWidthsProvider?(barWidth, gap) ?? (left: maxLeft, right: maxRight)
        let leftWidth = min(maxLeft, max(16, roundToHalfPoint(requested.0)))
        let rightWidth = min(maxRight, max(16, roundToHalfPoint(requested.1)))

        let leftRect = CGRect(
            x: rectInPanel.minX,
            y: rectInPanel.minY,
            width: leftWidth,
            height: rectInPanel.height
        )
        let rightRect = CGRect(
            x: rectInPanel.maxX - rightWidth,
            y: rectInPanel.minY,
            width: rightWidth,
            height: rectInPanel.height
        )
        return [leftRect, rightRect]
    }

    /// 判定输入框顶部状态条是否展示外部悬浮投影（空白新会话页下方紧贴灰底外框时不叠阴影，已有对话会话页保留投影增强层次感）
    public static func shouldShowExternalShadow(
        hostRouteSignal: HostRouteSignal?,
        stats: ConversationStatsSnapshot
    ) -> Bool {
        if hostRouteSignal == .blankNewConversation {
            return false
        }
        return stats.exists && stats.totalSteps > 0
    }

    private static func roundToHalfPoint(_ value: CGFloat) -> CGFloat {
        (value * 2.0).rounded() / 2.0
    }
}
