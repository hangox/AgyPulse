import CoreGraphics

public extension DockAnchorCalculator {
    /// 单行任务微条最大宽度 240pt，预留 6pt 间距、36pt 行高及四边阴影。
    static let compactPanelEnvelopeSize = CGSize(
        width: DropletTaskHintLayoutPlanner.compactSingleLineDefaultMaxWidth + panelShadowBleed * 2,
        height: miniDotSize.height + 6 + 36 + panelShadowBleed * 2
    )

    /// 紧凑态带多行任务卡时预留最大卡宽和 168pt 内容高度。
    /// 同时容纳标题、五行正文、两行元信息和内边距，步骤切换期间保持静态。
    static let timelinePanelEnvelopeSize = CGSize(
        width: DropletTaskHintLayoutPlanner.defaultCardWidth + panelShadowBleed * 2,
        height: miniDotSize.height + 6 + 168 + panelShadowBleed * 2
    )
}
