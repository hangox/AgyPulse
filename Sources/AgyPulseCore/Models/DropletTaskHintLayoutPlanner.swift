import CoreGraphics
import Foundation

/// 水滴头顶浮层卡片自适应布局求解输出
public struct DropletTaskHintLayoutSpec: Equatable, Sendable {
    /// 多行卡片（会话回顾卡 / 迷你时间轴卡）目标逻辑宽度（按离散黄金档位沿空白通道自适应）
    public let cardWidth: CGFloat
    /// 宽度较窄（`< 300pt`）时精简顶栏元信息（隐藏 workspace 名，仅保留相对时间）
    public let compactHeader: Bool
    /// 极窄宽（`< 240pt`）时将 `[回顾]` 与时间提到独立眉栏，标题独立顶格排版，避免两行缩进悬空
    public let stackedHeader: Bool
    /// 叙事回顾正文最大行数（按等字数面积随宽度收窄从 3 行动态增高至最多 7 行）
    public let narrativeLineLimit: Int
    /// 迷你时间轴卡正文最大行数（随宽度收窄从 2 行动态增高至最多 5 行）
    public let timelineBodyLineLimit: Int
    /// 问答兜底模式单条问/答最大行数（窄宽下从 1 行增至 2 行）
    public let qaLineLimit: Int
    /// 标题与底部元信息最大行数（极窄宽下允许折成 2 行，避免标题和上下文百分比被截断）
    public let headerAndFooterLineLimit: Int
    /// 当前卡片宽度是否超出可用空白通道（为 true 时激活鼠标靠近自动淡出让行）
    public let mayOverlapContent: Bool
    /// 测得的水滴侧真实可用空白通道宽度（仅用于调试与单测验证）
    public let availableGutterWidth: CGFloat?

    public init(
        cardWidth: CGFloat,
        compactHeader: Bool,
        stackedHeader: Bool = false,
        narrativeLineLimit: Int,
        timelineBodyLineLimit: Int = DropletTaskHintLayoutPlanner.defaultTimelineBodyLineLimit,
        qaLineLimit: Int = 1,
        headerAndFooterLineLimit: Int = 1,
        mayOverlapContent: Bool,
        availableGutterWidth: CGFloat?
    ) {
        self.cardWidth = cardWidth
        self.compactHeader = compactHeader
        self.stackedHeader = stackedHeader
        self.narrativeLineLimit = narrativeLineLimit
        self.timelineBodyLineLimit = timelineBodyLineLimit
        self.qaLineLimit = qaLineLimit
        self.headerAndFooterLineLimit = headerAndFooterLineLimit
        self.mayOverlapContent = mayOverlapContent
        self.availableGutterWidth = availableGutterWidth
    }

    /// 默认宽裕布局（冷启动未获取宿主几何前兜底）
    public static let defaultFull = DropletTaskHintLayoutSpec(
        cardWidth: DropletTaskHintLayoutPlanner.defaultCardWidth,
        compactHeader: false,
        stackedHeader: false,
        narrativeLineLimit: DropletTaskHintLayoutPlanner.defaultNarrativeLineLimit,
        timelineBodyLineLimit: DropletTaskHintLayoutPlanner.defaultTimelineBodyLineLimit,
        qaLineLimit: 1,
        headerAndFooterLineLimit: 1,
        mayOverlapContent: false,
        availableGutterWidth: nil
    )

    /// 供普通单行任务微条（非回顾卡）使用的最大宽度上限
    public var compactPillMaxWidth: CGFloat {
        min(DropletTaskHintLayoutPlanner.compactSingleLineDefaultMaxWidth, cardWidth)
    }
}

/// 水滴头顶浮层卡片窄屏自适应求解器（离散档位避让正文 + 等容量动态增高，减少拖拽期频繁重排）
public enum DropletTaskHintLayoutPlanner {
    /// 宽屏默认完整卡片宽度
    public static let defaultCardWidth: CGFloat = 360
    /// 由大到小排列的离散黄金宽度档位（只在跨越档位时触发一次干净变形）
    public static let widthTiers: [CGFloat] = [360, 300, 260, 220, 180]
    /// 卡片左右水平内边距之和（11pt × 2）
    public static let horizontalContentPadding: CGFloat = 22
    /// 顶栏元信息精简阈值（低于此宽度时优先隐藏 workspace 名，仅保留相对时间）
    public static let compactHeaderThreshold: CGFloat = 300
    /// 问答兜底放宽至 2 行的宽度阈值
    public static let expandedQALineLimitThreshold: CGFloat = 280
    /// 启用眉栏+独立标题排版以及底部指标 2 行折行的宽度阈值
    public static let stackedHeaderThreshold: CGFloat = 240
    /// 多行卡片最小可读保底宽度（窄于此值不再继续压扁，改由鼠标靠近淡出保护阅读）
    public static let minCardWidth: CGFloat = 180
    /// 宽屏默认叙事正文最大行数与窄屏上限
    public static let defaultNarrativeLineLimit: Int = 3
    public static let maxNarrativeLineLimit: Int = 7
    /// 宽屏默认时间轴正文最大行数与窄屏上限
    public static let defaultTimelineBodyLineLimit: Int = 2
    public static let maxTimelineBodyLineLimit: Int = 5
    /// 常规单行任务微条默认最大宽度
    public static let compactSingleLineDefaultMaxWidth: CGFloat = 240
    /// 卡片与中间正文/输入框区域之间的最小呼吸间距
    public static let safeContentGap: CGFloat = 12
    /// 未探测到输入框时的估算正文居中宽度（用于按宿主窗口宽度平滑兜底）
    public static let fallbackContentColumnWidth: CGFloat = 760

    /// 根据宿主窗口、输入框几何、水滴锚点与展开方向求解卡片最佳宽度与补偿行数
    public static func plan(
        hostFrame: CGRect?,
        composerFrame: CGRect?,
        anchorFrame: CGRect?,
        expandDirection: HUDExpandDirection,
        envelopeWidth: CGFloat = DockAnchorCalculator.defaultPanelEnvelopeSize.width
    ) -> DropletTaskHintLayoutSpec {
        guard let availableGutter = resolveAvailableGutterWidth(
            hostFrame: hostFrame,
            composerFrame: composerFrame,
            anchorFrame: anchorFrame,
            expandDirection: expandDirection
        ) else {
            return .defaultFull
        }

        let maxEnvelopeCardWidth = max(
            minCardWidth,
            envelopeWidth - DockAnchorCalculator.panelShadowBleed * 2
        )
        let upperBound = min(defaultCardWidth, maxEnvelopeCardWidth)
        let targetWidth = selectWidthTier(availableGutter: availableGutter, upperBound: upperBound)

        let baselineTextWidth = defaultCardWidth - horizontalContentPadding
        let currentTextWidth = max(120, targetWidth - horizontalContentPadding)

        let narrativeLineLimit = resolvedDynamicLineLimit(
            baselineLines: defaultNarrativeLineLimit,
            maxLines: maxNarrativeLineLimit,
            baselineTextWidth: baselineTextWidth,
            currentTextWidth: currentTextWidth
        )
        let timelineBodyLineLimit = resolvedDynamicLineLimit(
            baselineLines: defaultTimelineBodyLineLimit,
            maxLines: maxTimelineBodyLineLimit,
            baselineTextWidth: baselineTextWidth,
            currentTextWidth: currentTextWidth
        )

        let compactHeader = targetWidth < compactHeaderThreshold
        let stackedHeader = targetWidth < stackedHeaderThreshold
        let qaLineLimit = targetWidth < expandedQALineLimitThreshold ? 2 : 1
        let headerAndFooterLineLimit = stackedHeader ? 2 : 1
        let mayOverlapContent = availableGutter < targetWidth

        return DropletTaskHintLayoutSpec(
            cardWidth: targetWidth,
            compactHeader: compactHeader,
            stackedHeader: stackedHeader,
            narrativeLineLimit: narrativeLineLimit,
            timelineBodyLineLimit: timelineBodyLineLimit,
            qaLineLimit: qaLineLimit,
            headerAndFooterLineLimit: headerAndFooterLineLimit,
            mayOverlapContent: mayOverlapContent,
            availableGutterWidth: availableGutter
        )
    }

    /// 选取不超过可用留白与物理上限的最大离散档位（若留白不足最小档则锁定 minCardWidth）
    static func selectWidthTier(availableGutter: CGFloat, upperBound: CGFloat) -> CGFloat {
        let ceiling = min(availableGutter, upperBound)
        if let matched = widthTiers.first(where: { $0 <= ceiling }) {
            return matched
        }
        return min(upperBound, minCardWidth)
    }

    /// 按等字数容量计算当前宽度下应提供的行数，使变窄后通过增加高度完整保留信息
    static func resolvedDynamicLineLimit(
        baselineLines: Int,
        maxLines: Int,
        baselineTextWidth: CGFloat,
        currentTextWidth: CGFloat
    ) -> Int {
        guard currentTextWidth < baselineTextWidth - 1 else {
            return baselineLines
        }
        let scaled = Int(ceil(CGFloat(baselineLines) * baselineTextWidth / max(1, currentTextWidth)))
        return min(maxLines, max(baselineLines, scaled))
    }

    /// 计算水滴所在一侧到中间正文区边界的真实可用空白宽度
    static func resolveAvailableGutterWidth(
        hostFrame: CGRect?,
        composerFrame: CGRect?,
        anchorFrame: CGRect?,
        expandDirection: HUDExpandDirection
    ) -> CGFloat? {
        let expandsLeft = expandsTowardsLeft(expandDirection)

        if let composerFrame, composerFrame.width > 80 {
            if expandsLeft {
                guard let rightEdge = anchorFrame?.maxX ?? hostFrame.map({ $0.maxX - CGFloat(AgyMotion.edgePaddingPx) }) else {
                    return nil
                }
                return max(0, rightEdge - composerFrame.maxX - safeContentGap)
            } else {
                guard let leftEdge = anchorFrame?.minX ?? hostFrame.map({ $0.minX + CGFloat(AgyMotion.edgePaddingPx) }) else {
                    return nil
                }
                return max(0, composerFrame.minX - leftEdge - safeContentGap)
            }
        }

        guard let hostFrame, hostFrame.width > 0 else {
            return nil
        }

        let estimatedSideMargin = max(0, (hostFrame.width - fallbackContentColumnWidth) * 0.5)
        let edgeInset: CGFloat
        if let anchorFrame {
            let insetFromHostEdge = expandsLeft
                ? max(0, hostFrame.maxX - anchorFrame.maxX)
                : max(0, anchorFrame.minX - hostFrame.minX)
            edgeInset = insetFromHostEdge
        } else {
            edgeInset = CGFloat(AgyMotion.edgePaddingPx)
        }
        return max(0, estimatedSideMargin - edgeInset - safeContentGap)
    }

    private static func expandsTowardsLeft(_ direction: HUDExpandDirection) -> Bool {
        switch direction {
        case .topLeft, .bottomLeft:
            return true
        case .topRight, .bottomRight:
            return false
        }
    }
}
