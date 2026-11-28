import AgyPulseCore
import SwiftUI

/// 单套段落保序物理滑行 Layout：固定顺序 [dot, segment_0...N-1, divider_1...N-1]，在单条与双翼间连续求解坐标
struct LiquidBridgeRowLayout: Layout {
    let orderedItems: [ComposerStatusBarMigrationItem]
    let progress: CGFloat
    let gapMaxX: CGFloat
    let horizontalPadding: CGFloat
    let itemSpacing: CGFloat
    let showDividers: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        _ = cache
        let maxHeight = subviews.reduce(CGFloat(0)) { current, subview in
            max(current, subview.sizeThatFits(.unspecified).height)
        }
        let width = proposal.width ?? subviews.reduce(CGFloat(0)) { sum, subview in
            sum + subview.sizeThatFits(.unspecified).width
        }
        return CGSize(width: max(0, width), height: max(0, maxHeight))
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        _ = proposal
        _ = cache
        let count = orderedItems.count
        let expectedSubviews = 1 + count + max(0, count - 1)
        guard count > 0, subviews.count >= expectedSubviews else { return }

        let dotSize = subviews[0].sizeThatFits(.unspecified)
        var itemSizes: [CGSize] = []
        var itemWidths: [CGFloat] = []
        itemSizes.reserveCapacity(count)
        itemWidths.reserveCapacity(count)
        for idx in 0..<count {
            let size = subviews[1 + idx].sizeThatFits(.unspecified)
            itemSizes.append(size)
            itemWidths.append(size.width)
        }

        let spec = ComposerStatusBarMigrationLayoutSpec(
            dotWidth: dotSize.width,
            barWidth: bounds.width,
            gapMaxX: gapMaxX,
            horizontalPadding: horizontalPadding,
            itemSpacing: itemSpacing,
            showDividers: showDividers
        )
        let geometry = ComposerStatusBarSplitPlanner.solveRowMigrationGeometry(
            orderedItems: orderedItems,
            itemWidths: itemWidths,
            spec: spec,
            progress: progress
        )

        placeCentered(subviews[0], x: bounds.minX + geometry.dotX, bounds: bounds, size: dotSize)
        for idx in 0..<count {
            let x = bounds.minX + geometry.itemX[idx]
            placeCentered(subviews[1 + idx], x: x, bounds: bounds, size: itemSizes[idx])
        }

        if count > 1 {
            let dividerOffset = 1 + count
            for divIdx in 0..<(count - 1) {
                let divSubview = subviews[dividerOffset + divIdx]
                let divSize = divSubview.sizeThatFits(.unspecified)
                let x = bounds.minX + geometry.dividerX[divIdx]
                placeCentered(divSubview, x: x, bounds: bounds, size: divSize)
            }
        }
    }

    private func placeCentered(
        _ subview: LayoutSubview,
        x: CGFloat,
        bounds: CGRect,
        size: CGSize
    ) {
        subview.place(
            at: CGPoint(x: x, y: bounds.midY),
            anchor: .leading,
            proposal: ProposedViewSize(size)
        )
    }
}
