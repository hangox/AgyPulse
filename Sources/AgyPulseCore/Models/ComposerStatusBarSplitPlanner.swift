import CoreGraphics
import Foundation

/// 状态条被底部居中悬浮按钮（如回到底部 ↓ 球）劈开后的中间透明通道区间（相对状态条左缘）
public struct ComposerStatusBarSplitGap: Equatable, Sendable {
    public let gapMinXInBar: CGFloat
    public let gapMaxXInBar: CGFloat

    public init(gapMinXInBar: CGFloat, gapMaxXInBar: CGFloat) {
        let clampedMin = max(0, gapMinXInBar)
        self.gapMinXInBar = clampedMin
        self.gapMaxXInBar = max(clampedMin, gapMaxXInBar)
    }

    /// 中间透明通道宽度（pt）
    public var gapWidth: CGFloat {
        max(0, gapMaxXInBar - gapMinXInBar)
    }

    /// 中间透明通道中心 X（相对状态条左缘）
    public var gapCenterXInBar: CGFloat {
        (gapMinXInBar + gapMaxXInBar) * 0.5
    }

    /// 中间透明通道半宽（pt）
    public var gapHalfWidth: CGFloat {
        gapWidth * 0.5
    }

    /// 左侧翼可用最大宽度（pt）
    public var leftWingMaxWidth: CGFloat {
        gapMinXInBar
    }

    /// 右侧翼可用最大宽度（pt）
    public func rightWingMaxWidth(totalBarWidth: CGFloat) -> CGFloat {
        max(0, totalBarWidth - gapMaxXInBar)
    }
}

/// 裂开状态下单个逻辑行在左右两翼之间的分段分配
public struct ComposerStatusBarSplitRow: Equatable, Sendable, Identifiable {
    public let id: String
    public let leftSegments: [ComposerStatusBarSegment]
    public let rightSegments: [ComposerStatusBarSegment]

    public init(
        id: String,
        leftSegments: [ComposerStatusBarSegment],
        rightSegments: [ComposerStatusBarSegment]
    ) {
        self.id = id
        self.leftSegments = leftSegments
        self.rightSegments = rightSegments
    }
}

/// 动态裂开后的完整双翼视觉与命中盒规划（SwiftUI 渲染与 NSPanel 鼠标穿透共用同一真源）
public struct ComposerStatusBarSplitPlan: Equatable, Sendable {
    public let rows: [ComposerStatusBarSplitRow]
    public let leftWingWidth: CGFloat
    public let rightWingWidth: CGFloat
    public let gap: ComposerStatusBarSplitGap

    public init(
        rows: [ComposerStatusBarSplitRow],
        leftWingWidth: CGFloat,
        rightWingWidth: CGFloat,
        gap: ComposerStatusBarSplitGap
    ) {
        self.rows = rows
        self.leftWingWidth = leftWingWidth
        self.rightWingWidth = rightWingWidth
        self.gap = gap
    }
}

/// 纯几何与保序装箱规划器：求解透明通道区间并将状态条分段无重叠切分至左右两翼
public enum ComposerStatusBarSplitPlanner: Sendable {
    public static let defaultSafetyMargin: CGFloat = 5.5
    public static let minGapWidth: CGFloat = 45
    public static let minLeftWingWidth: CGFloat = 108
    public static let minRightWingWidth: CGFloat = 88

    private static let dropOrderPriority: [String] = ["session", "compact", "cache"]

    /// 根据障碍物（如 ↓ 圆球）在 Cocoa 全局坐标下的矩形求解状态条内裂口；不冲突或过窄切不开时返回 nil
    public static func resolveSplitGap(
        obstacleRectCocoa: CGRect?,
        barFrameCocoa: CGRect,
        safetyMargin: CGFloat = ComposerStatusBarSplitPlanner.defaultSafetyMargin
    ) -> ComposerStatusBarSplitGap? {
        guard let obstacle = obstacleRectCocoa,
              barFrameCocoa.width > 0,
              barFrameCocoa.height > 0 else {
            return nil
        }
        guard obstacle.maxY > barFrameCocoa.minY - 6,
              obstacle.minY < barFrameCocoa.maxY + 6,
              obstacle.maxX > barFrameCocoa.minX,
              obstacle.minX < barFrameCocoa.maxX else {
            return nil
        }

        let obstacleMidX = obstacle.midX - barFrameCocoa.minX
        let rawHalf = max(obstacle.width * 0.5 + safetyMargin, minGapWidth * 0.5)
        let gapMin = roundToHalfPoint(obstacleMidX - rawHalf)
        let gapMax = roundToHalfPoint(obstacleMidX + rawHalf)

        guard gapMin >= minLeftWingWidth,
              barFrameCocoa.width - gapMax >= minRightWingWidth else {
            return nil
        }
        return ComposerStatusBarSplitGap(gapMinXInBar: gapMin, gapMaxXInBar: gapMax)
    }

    /// 确定性估算单段文本宽度（区分 CJK 与等宽 ASCII 字符，确保 SwiftUI 渲染与命中框一致）
    public static func estimateSegmentWidth(
        _ segment: ComposerStatusBarSegment,
        style: ComposerStatusBarStyleSpec
    ) -> CGFloat {
        var total: CGFloat = 0
        var partCount = 0
        if !segment.label.isEmpty {
            total += estimateTextWidth(segment.label, fontSize: style.labelFontSize)
            partCount += 1
        }
        if !segment.value.isEmpty {
            total += estimateTextWidth(segment.value, fontSize: style.fontSize)
            partCount += 1
        }
        if let detail = segment.detail, !detail.isEmpty {
            total += estimateTextWidth(detail, fontSize: style.detailFontSize)
            partCount += 1
        }
        if partCount > 1 {
            total += CGFloat(partCount - 1) * (3.5 * style.uiScale)
        }
        return total + 1.5 * style.uiScale
    }

    /// 将多行/单行 DisplayModel 按从左到右原始顺序保序切分为左右双翼，超窄翼自动裁 detail 或省略低优分段
    public static func planSplit(
        displayModel: ComposerStatusBarDisplayModel,
        barWidth: CGFloat,
        gap: ComposerStatusBarSplitGap
    ) -> ComposerStatusBarSplitPlan {
        let style = displayModel.style.clamped()
        let leftCap = max(0, gap.leftWingMaxWidth)
        let rightCap = max(0, gap.rightWingMaxWidth(totalBarWidth: barWidth))

        var splitRows: [ComposerStatusBarSplitRow] = []

        for (index, row) in displayModel.rows.enumerated() {
            let showDot = (index == 0) && style.showActivityDot
            let splitRow = packSingleRow(
                row,
                showDot: showDot,
                style: style,
                leftCap: leftCap,
                rightCap: rightCap
            )
            splitRows.append(splitRow)
        }

        // 紧致双翼：两翼外缘与单条态齐平，内缘直接延伸至圆球左右 5.5pt 呼吸隙处，避免产生大空洞
        let finalLeft = roundToHalfPoint(leftCap)
        let finalRight = roundToHalfPoint(rightCap)

        return ComposerStatusBarSplitPlan(
            rows: splitRows,
            leftWingWidth: finalLeft,
            rightWingWidth: finalRight,
            gap: gap
        )
    }
}

private extension ComposerStatusBarSplitPlanner {
    static func packSingleRow(
        _ row: ComposerStatusBarRow,
        showDot: Bool,
        style: ComposerStatusBarStyleSpec,
        leftCap: CGFloat,
        rightCap: CGFloat
    ) -> ComposerStatusBarSplitRow {
        let ordered = row.leading + row.trailing
        guard !ordered.isEmpty else {
            return ComposerStatusBarSplitRow(id: row.id, leftSegments: [], rightSegments: [])
        }
        if ordered.count == 1 {
            let trimmed = trimSegmentDetailIfNeeded(
                ordered[0], showDot: showDot, style: style, capacity: leftCap
            )
            return ComposerStatusBarSplitRow(id: row.id, leftSegments: [trimmed], rightSegments: [])
        }

        let trailingIDs = Set(row.trailing.map(\.id))
        let maxLeftCount = resolveMaxLeftCandidateCount(
            ordered: ordered, trailingIDs: trailingIDs
        )

        var leftSegs: [ComposerStatusBarSegment] = []
        var cursor = 0
        while cursor < maxLeftCount {
            let seg = ordered[cursor]
            let candidateList = leftSegs + [seg]
            let w = wingContentWidth(segments: candidateList, showDot: showDot, style: style)
            if w <= leftCap {
                leftSegs.append(seg)
                cursor += 1
            } else if leftSegs.isEmpty {
                leftSegs.append(
                    trimSegmentDetailIfNeeded(seg, showDot: showDot, style: style, capacity: leftCap)
                )
                cursor += 1
                break
            } else {
                // 若仅去掉 detail 就能装进左翼且不会把尾部独占段推掉，优先保留完整段落分布
                let trimmed = withoutDetail(seg)
                if trimmed != seg,
                   wingContentWidth(segments: leftSegs + [trimmed], showDot: showDot, style: style) <= leftCap {
                    leftSegs.append(trimmed)
                    cursor += 1
                }
                break
            }
        }

        let rightCandidates = Array(ordered.dropFirst(cursor))
        let fittedRight = fitRightWingSegments(
            rightCandidates,
            trailingIDs: trailingIDs,
            style: style,
            capacity: rightCap
        )
        return ComposerStatusBarSplitRow(id: row.id, leftSegments: leftSegs, rightSegments: fittedRight)
    }

    static func resolveMaxLeftCandidateCount(
        ordered: [ComposerStatusBarSegment],
        trailingIDs: Set<String>
    ) -> Int {
        guard !trailingIDs.isEmpty else {
            return max(1, ordered.count - 1)
        }
        // 只要存在多个分段，至少把最后一个 trailing 段留给右翼
        if let firstTrailingIndex = ordered.firstIndex(where: { trailingIDs.contains($0.id) }),
           firstTrailingIndex >= 1 {
            return firstTrailingIndex
        }
        return max(1, ordered.count - 1)
    }

    static func fitRightWingSegments(
        _ candidates: [ComposerStatusBarSegment],
        trailingIDs: Set<String>,
        style: ComposerStatusBarStyleSpec,
        capacity: CGFloat
    ) -> [ComposerStatusBarSegment] {
        guard !candidates.isEmpty else { return [] }
        if wingContentWidth(segments: candidates, showDot: false, style: style) <= capacity {
            return candidates
        }
        // 优先淘汰低优先级分段（session / compact / cache），保住周配额剩余天数 detail，仍超宽再剥 detail 与兜底淘汰
        var current = candidates
        dropNamedLowPrioritySegments(&current, trailingIDs: trailingIDs, style: style, capacity: capacity)
        if wingContentWidth(segments: current, showDot: false, style: style) <= capacity {
            return current
        }
        stripDetailsInOrder(&current, trailingIDs: trailingIDs, style: style, capacity: capacity)
        if wingContentWidth(segments: current, showDot: false, style: style) > capacity {
            dropRemainingNonTrailingSegments(&current, trailingIDs: trailingIDs, style: style, capacity: capacity)
        }
        if current.count == 1 {
            current[0] = trimSegmentDetailIfNeeded(current[0], showDot: false, style: style, capacity: capacity)
        }
        return current
    }

    static func stripDetailsInOrder(
        _ current: inout [ComposerStatusBarSegment],
        trailingIDs: Set<String>,
        style: ComposerStatusBarStyleSpec,
        capacity: CGFloat
    ) {
        for idx in current.indices where !trailingIDs.contains(current[idx].id) {
            let trimmed = withoutDetail(current[idx])
            guard trimmed != current[idx] else { continue }
            current[idx] = trimmed
            if wingContentWidth(segments: current, showDot: false, style: style) <= capacity {
                return
            }
        }
    }

    static func dropNamedLowPrioritySegments(
        _ current: inout [ComposerStatusBarSegment],
        trailingIDs: Set<String>,
        style: ComposerStatusBarStyleSpec,
        capacity: CGFloat
    ) {
        for dropId in dropOrderPriority {
            if let idx = current.firstIndex(where: { $0.id == dropId && !trailingIDs.contains($0.id) }),
               current.count > 1 {
                current.remove(at: idx)
                if wingContentWidth(segments: current, showDot: false, style: style) <= capacity {
                    return
                }
            }
        }
    }

    static func dropRemainingNonTrailingSegments(
        _ current: inout [ComposerStatusBarSegment],
        trailingIDs: Set<String>,
        style: ComposerStatusBarStyleSpec,
        capacity: CGFloat
    ) {
        while current.count > 1,
              wingContentWidth(segments: current, showDot: false, style: style) > capacity {
            if let removeIdx = current.firstIndex(where: { !trailingIDs.contains($0.id) }) {
                current.remove(at: removeIdx)
            } else {
                current.removeFirst()
            }
        }
    }

    static func wingContentWidth(
        segments: [ComposerStatusBarSegment],
        showDot: Bool,
        style: ComposerStatusBarStyleSpec
    ) -> CGFloat {
        guard !segments.isEmpty else { return 0 }
        var width = style.horizontalPadding * 2
        if showDot {
            width += 6.0 * style.uiScale + style.itemSpacing
        }
        for (idx, seg) in segments.enumerated() {
            if idx > 0 {
                width += style.itemSpacing
                if style.showDividers {
                    width += 0.5 + style.itemSpacing
                }
            }
            width += estimateSegmentWidth(seg, style: style)
        }
        return width
    }

    static func trimSegmentDetailIfNeeded(
        _ segment: ComposerStatusBarSegment,
        showDot: Bool,
        style: ComposerStatusBarStyleSpec,
        capacity: CGFloat
    ) -> ComposerStatusBarSegment {
        let w = wingContentWidth(segments: [segment], showDot: showDot, style: style)
        guard w > capacity else { return segment }
        return withoutDetail(segment)
    }

    static func withoutDetail(_ segment: ComposerStatusBarSegment) -> ComposerStatusBarSegment {
        guard segment.detail != nil else { return segment }
        return ComposerStatusBarSegment(
            id: segment.id,
            label: segment.label,
            value: segment.value,
            detail: nil,
            tone: segment.tone,
            labelColorHex: segment.labelColorHex,
            valueColorHex: segment.valueColorHex,
            detailColorHex: segment.detailColorHex
        )
    }

    static func estimateTextWidth(_ text: String, fontSize: CGFloat) -> CGFloat {
        var width: CGFloat = 0
        for scalar in text.unicodeScalars {
            if scalar.value >= 0x2E80 {
                width += fontSize * 1.02
            } else {
                width += fontSize * 0.63
            }
        }
        return width
    }

    static func roundToHalfPoint(_ value: CGFloat) -> CGFloat {
        (value * 2.0).rounded() / 2.0
    }
}
