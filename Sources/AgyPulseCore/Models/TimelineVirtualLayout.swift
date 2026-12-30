import CoreGraphics
import Foundation

/// 时间轴确定高度前缀和布局与视口虚拟区间求解器（消除 LazyVStack 滚动期估算高度漂移）
public struct TimelineVirtualLayout: Equatable, Sendable {
    public static let modelStepCardHeight: CGFloat = 47
    public static let singleLineCardHeight: CGFloat = 30
    public static let transitionDividerHeight: CGFloat = 20
    public static let rowBottomPadding: CGFloat = 2
    public static let cardOuterVerticalPadding: CGFloat = 4
    public static let transitionSpacing: CGFloat = 2
    public static let directRenderThreshold: Int = 40

    public let offsets: [CGFloat]
    public let count: Int

    public var totalHeight: CGFloat {
        offsets.last ?? 0
    }

    /// 计算单个时间轴条目在折叠态下的精确占位总高度
    public static func collapsedRowHeight(for item: TimelineRenderItem) -> CGFloat {
        var height: CGFloat
        switch item.kind {
        case .modelStep:
            height = modelStepCardHeight + rowBottomPadding
        case .userInput:
            height = singleLineCardHeight + cardOuterVerticalPadding + rowBottomPadding
        case .compactStep:
            let cardHeight = item.compactDisplay?.showsSubMetadataRow == true
                ? modelStepCardHeight
                : singleLineCardHeight
            height = cardHeight + cardOuterVerticalPadding + rowBottomPadding
        }
        if item.transitionAfter != nil {
            height += transitionSpacing + transitionDividerHeight
        }
        return height
    }

    public init(items: [TimelineRenderItem], heightOverrides: [Int: CGFloat] = [:]) {
        self.count = items.count
        var prefix: [CGFloat] = []
        prefix.reserveCapacity(items.count + 1)
        prefix.append(0)
        var running: CGFloat = 0
        for item in items {
            if let override = heightOverrides[item.id], override > 0 {
                running += override
            } else {
                running += Self.collapsedRowHeight(for: item)
            }
            prefix.append(running)
        }
        self.offsets = prefix
    }

    /// 根据当前视口纵向范围与滞回边界计算需要挂载的索引区间（绝大部分微幅滚动直接复用原区间）
    public func resolveVisibleRange(
        visibleMinY: CGFloat,
        visibleMaxY: CGFloat,
        currentRange: Range<Int>?,
        overscan: CGFloat = 480,
        hysteresisMargin: CGFloat = 180
    ) -> Range<Int> {
        guard count > 0 else { return 0..<0 }
        guard count > Self.directRenderThreshold else { return 0..<count }
        guard visibleMaxY > visibleMinY else { return 0..<min(count, 32) }

        if let currentRange,
           !currentRange.isEmpty,
           currentRange.lowerBound >= 0,
           currentRange.upperBound <= count {
            let currentTop = offsets[currentRange.lowerBound]
            let currentBottom = offsets[currentRange.upperBound]
            let topCovered = currentRange.lowerBound == 0 || currentTop <= visibleMinY - hysteresisMargin
            let bottomCovered = currentRange.upperBound == count || currentBottom >= visibleMaxY + hysteresisMargin
            if topCovered && bottomCovered {
                return currentRange
            }
        }

        let targetMinY = max(0, visibleMinY - overscan)
        let targetMaxY = min(totalHeight, visibleMaxY + overscan)
        let lower = findLowerIndex(forY: targetMinY)
        let upper = max(lower + 1, findUpperIndex(forY: targetMaxY))
        return max(0, min(lower, count - 1))..<max(1, min(upper, count))
    }

    public func topSpacerHeight(for range: Range<Int>) -> CGFloat {
        guard count > 0, !range.isEmpty else { return 0 }
        let clampedLower = max(0, min(range.lowerBound, count))
        return offsets[clampedLower]
    }

    public func bottomSpacerHeight(for range: Range<Int>) -> CGFloat {
        guard count > 0, !range.isEmpty else { return 0 }
        let clampedUpper = max(0, min(range.upperBound, count))
        return max(0, totalHeight - offsets[clampedUpper])
    }

    /// 二分查找最后一个 bottom > y 的行索引（即首条进入可视区或缓冲区的行）
    private func findLowerIndex(forY y: CGFloat) -> Int {
        var low = 0
        var high = count
        while low < high {
            let mid = (low + high) / 2
            if offsets[mid + 1] <= y {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return min(low, max(0, count - 1))
    }

    /// 二分查找第一个 top >= y 的行索引（开区间上界）
    private func findUpperIndex(forY y: CGFloat) -> Int {
        var low = 0
        var high = count
        while low < high {
            let mid = (low + high) / 2
            if offsets[mid] < y {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return max(1, min(low, count))
    }
}
