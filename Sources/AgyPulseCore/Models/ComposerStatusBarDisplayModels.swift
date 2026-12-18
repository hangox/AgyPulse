import CoreGraphics
import Foundation

/// 状态条文本的语义强调等级
public enum ComposerStatusBarTone: Equatable, Sendable {
    case neutral
    case muted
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

    /// 结合行数与行高计算最终状态条本体高度（单行精确取 rowHeight，多行夹紧在 22...144pt）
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
