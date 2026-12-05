import CoreGraphics
import Foundation

/// 从 Antigravity AX 树探测到的聊天输入框位置与遮挡快照（Cocoa 全局坐标系）
public struct ComposerAnchorSnapshot: Equatable, Sendable {
    public let composerFrameCocoa: CGRect
    public let hostWindowID: Int
    public let isObscuredByPopup: Bool
    /// 输入框正上方居中的底部悬浮控制球（如「回到底部 ↓」）在 Cocoa 全局坐标系下的矩形
    public let floatingCenterControlFrameCocoa: CGRect?

    public init(
        composerFrameCocoa: CGRect,
        hostWindowID: Int,
        isObscuredByPopup: Bool = false,
        floatingCenterControlFrameCocoa: CGRect? = nil
    ) {
        self.composerFrameCocoa = composerFrameCocoa
        self.hostWindowID = hostWindowID
        self.isObscuredByPopup = isObscuredByPopup
        self.floatingCenterControlFrameCocoa = floatingCenterControlFrameCocoa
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

    public init(
        barFrameCocoa: CGRect,
        panelEnvelopeFrame: CGRect,
        barRectInPanel: CGRect,
        availableWidth: CGFloat,
        splitGap: ComposerStatusBarSplitGap? = nil,
        interactiveRectsInPanel: [CGRect]? = nil,
        verticalAvoidanceOffset: CGFloat = 0
    ) {
        self.barFrameCocoa = barFrameCocoa
        self.panelEnvelopeFrame = panelEnvelopeFrame
        self.barRectInPanel = barRectInPanel
        self.availableWidth = availableWidth
        self.splitGap = splitGap
        self.interactiveRectsInPanel = interactiveRectsInPanel ?? [barRectInPanel]
        self.verticalAvoidanceOffset = verticalAvoidanceOffset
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
        splitWingWidthsProvider: ((CGFloat, ComposerStatusBarSplitGap) -> (left: CGFloat, right: CGFloat))? = nil
    ) -> ComposerStatusBarLayout? {
        guard composerFrameCocoa.width >= minComposerWidth,
              composerFrameCocoa.height >= minComposerHeight,
              hostFrameCocoa.width >= minComposerWidth,
              hostFrameCocoa.height >= barHeight + hostTopChromeSafeInset + minComposerHeight else {
            return nil
        }
        guard composerFrameCocoa.maxX > hostFrameCocoa.minX,
              composerFrameCocoa.minX < hostFrameCocoa.maxX else {
            return nil
        }

        let maxAllowedHostWidth = hostFrameCocoa.width - hostSideSafeInset * 2
        guard maxAllowedHostWidth >= 200 else {
            return nil
        }

        let desiredWidth = min(max(composerFrameCocoa.width - horizontalInset * 2, 200), maxBarWidth)
        let barWidth = roundToHalfPoint(min(desiredWidth, maxAllowedHostWidth))
        let minAllowedX = hostFrameCocoa.minX + hostSideSafeInset
        let maxAllowedX = hostFrameCocoa.maxX - hostSideSafeInset - barWidth
        let centeredX = composerFrameCocoa.midX - barWidth / 2.0
        let barMinX = roundToHalfPoint(min(max(centeredX, minAllowedX), maxAllowedX))
        let baseBarMinY = roundToHalfPoint(composerFrameCocoa.maxY + verticalGap)
        let baseBarFrame = CGRect(x: barMinX, y: baseBarMinY, width: barWidth, height: barHeight)

        var resolvedBarMinY = baseBarMinY
        var verticalOffset: CGFloat = 0
        var resolvedSplitGap: ComposerStatusBarSplitGap?
        resolveFloatingControlAdjustment(
            floatingControlFrameCocoa: floatingControlFrameCocoa,
            baseBarFrame: baseBarFrame,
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

        let barFrame = CGRect(x: barMinX, y: resolvedBarMinY, width: barWidth, height: barHeight)
        return buildSolvedLayout(
            barFrame: barFrame,
            splitGap: resolvedSplitGap,
            verticalOffset: verticalOffset,
            extraTopBleed: extraTopBleed,
            splitWingWidthsProvider: splitWingWidthsProvider
        )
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

    private static func buildSolvedLayout(
        barFrame: CGRect,
        splitGap: ComposerStatusBarSplitGap?,
        verticalOffset: CGFloat,
        extraTopBleed: CGFloat,
        splitWingWidthsProvider: ((CGFloat, ComposerStatusBarSplitGap) -> (CGFloat, CGFloat))?
    ) -> ComposerStatusBarLayout {
        let clampedTop = max(0, extraTopBleed)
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
            splitGap: splitGap,
            splitWingWidthsProvider: splitWingWidthsProvider
        )
        return ComposerStatusBarLayout(
            barFrameCocoa: barFrame,
            panelEnvelopeFrame: envelopeFrame,
            barRectInPanel: rectInPanel,
            availableWidth: barFrame.width,
            splitGap: splitGap,
            interactiveRectsInPanel: interactiveRects,
            verticalAvoidanceOffset: verticalOffset
        )
    }

    private static func hasFloatingControlOverlap(obstacle: CGRect, barFrame: CGRect) -> Bool {
        obstacle.maxY > barFrame.minY - 6
            && obstacle.minY < barFrame.maxY + 6
            && obstacle.maxX > barFrame.minX
            && obstacle.minX < barFrame.maxX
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

/// 状态条文本的语义强调等级
public enum ComposerStatusBarTone: Equatable, Sendable {
    case neutral
    case accent
    case healthy
    case warning
    case critical
    case compacting
}

/// 状态条中的单个紧凑遥测分段
public struct ComposerStatusBarSegment: Equatable, Sendable, Identifiable {
    public let id: String
    public let label: String
    public let value: String
    public let detail: String?
    public let tone: ComposerStatusBarTone
    public let labelColorHex: ComposerStatusBarAdaptiveHex?
    public let valueColorHex: ComposerStatusBarAdaptiveHex?
    public let detailColorHex: ComposerStatusBarAdaptiveHex?

    public init(
        id: String,
        label: String,
        value: String,
        detail: String? = nil,
        tone: ComposerStatusBarTone,
        labelColorHex: ComposerStatusBarAdaptiveHex? = nil,
        valueColorHex: ComposerStatusBarAdaptiveHex? = nil,
        detailColorHex: ComposerStatusBarAdaptiveHex? = nil
    ) {
        self.id = id
        self.label = label
        self.value = value
        self.detail = detail
        self.tone = tone
        self.labelColorHex = labelColorHex
        self.valueColorHex = valueColorHex
        self.detailColorHex = detailColorHex
    }
}

/// 状态条单行布局模型（区分左侧序列与右对齐尾部序列）
public struct ComposerStatusBarRow: Equatable, Sendable, Identifiable {
    public let id: String
    public let leading: [ComposerStatusBarSegment]
    public let trailing: [ComposerStatusBarSegment]

    public init(
        id: String,
        leading: [ComposerStatusBarSegment],
        trailing: [ComposerStatusBarSegment] = []
    ) {
        self.id = id
        self.leading = leading
        self.trailing = trailing
    }
}

/// 输入框顶部状态条完整渲染模型（支持单行/多行、样式规范与来源标注）与悬停详情文本
public struct ComposerStatusBarDisplayModel: Equatable, Sendable {
    public let rows: [ComposerStatusBarRow]
    public let style: ComposerStatusBarStyleSpec
    public let tooltipText: String
    public let activityState: LiveActivityState
    public let source: ComposerStatusBarRenderSource

    /// 扁平返回所有行的全部段落（兼容既有单行消费方与单元测试）
    public var segments: [ComposerStatusBarSegment] {
        rows.flatMap { $0.leading + $0.trailing }
    }

    /// 结合行数与行高计算最终状态条本体高度（单行精确取 rowHeight，多行夹紧在 22...96pt）
    public var computedBarHeight: CGFloat {
        let clampedStyle = style.clamped()
        if rows.count <= 1 {
            return clampedStyle.rowHeight
        }
        let rowsHeight = clampedStyle.rowHeight * CGFloat(rows.count)
        let gapsHeight = clampedStyle.rowSpacing * CGFloat(rows.count - 1)
        let total = rowsHeight + gapsHeight + clampedStyle.verticalPadding * 2
        return min(144, max(22, total))
    }

    public init(
        rows: [ComposerStatusBarRow],
        style: ComposerStatusBarStyleSpec = .defaultStyle,
        tooltipText: String,
        activityState: LiveActivityState,
        source: ComposerStatusBarRenderSource = .builtInDefault
    ) {
        self.rows = rows
        self.style = style.clamped()
        self.tooltipText = tooltipText
        self.activityState = activityState
        self.source = source
    }

    /// 兼容构造器：从单行分段列表自动按 `"speed"` 分割左右两侧组装单行模型
    public init(
        segments: [ComposerStatusBarSegment],
        tooltipText: String,
        activityState: LiveActivityState,
        style: ComposerStatusBarStyleSpec = .defaultStyle,
        source: ComposerStatusBarRenderSource = .builtInDefault
    ) {
        let leading = segments.filter { $0.id != "speed" }
        let trailing = segments.filter { $0.id == "speed" }
        self.rows = [ComposerStatusBarRow(id: "row-0", leading: leading, trailing: trailing)]
        self.style = style.clamped()
        self.tooltipText = tooltipText
        self.activityState = activityState
        self.source = source
    }
}

/// 宿主窗口与输入框状态条相对运动时的显隐与跟随动作
public enum ComposerStatusBarMotionAction: Sendable, Equatable {
    case hideDuringHostTransition
    case revealAfterHostSettled
    case trackRealtimeImmediately
}

/// 纯决策器：宿主窗口移动/缩放时静默淡出、稳定后淡入；仅内部输入变化时零延迟实时跟随
public enum ComposerStatusBarMotionPolicy: Sendable {
    public static func decide(
        isHostFrameChanged: Bool,
        isInHostTransition: Bool,
        isHostSettledReveal: Bool
    ) -> ComposerStatusBarMotionAction {
        if isHostFrameChanged {
            return .hideDuringHostTransition
        }
        if isHostSettledReveal {
            return .revealAfterHostSettled
        }
        if isInHostTransition {
            return .hideDuringHostTransition
        }
        return .trackRealtimeImmediately
    }
}
