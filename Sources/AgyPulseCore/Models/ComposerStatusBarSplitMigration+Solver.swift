import CoreGraphics
import Foundation

/// 保序段落迁徙与防重叠渐隐求解器内部实现（保持主模型文件在 400 行以内）
extension ComposerStatusBarSplitPlanner {
    struct MigrationLayoutMetrics {
        let clampedP: CGFloat
        let dividerStride: CGFloat
        let dotAdvance: CGFloat
        let leftBounceOffset: CGFloat
        let spec: ComposerStatusBarMigrationLayoutSpec

        init(spec: ComposerStatusBarMigrationLayoutSpec, progress: CGFloat) {
            self.clampedP = max(0, progress)
            self.dividerStride = spec.showDividers ? (spec.itemSpacing * 2.0 + 0.5) : spec.itemSpacing
            self.dotAdvance = spec.dotWidth > 0.5 ? (spec.dotWidth + spec.itemSpacing) : 0
            self.leftBounceOffset = progress > 1.0 ? -(progress - 1.0) * 18.0 : 0.0
            self.spec = spec
        }
    }

    struct MigrationSolverContext {
        let orderedItems: [ComposerStatusBarMigrationItem]
        let itemWidths: [CGFloat]
        let singleX: [CGFloat]
        let metrics: MigrationLayoutMetrics
    }

    static func buildOrderedMigrationItems(
        origRow: ComposerStatusBarRow,
        leftByID: [String: ComposerStatusBarSegment],
        rightByID: [String: ComposerStatusBarSegment]
    ) -> [ComposerStatusBarMigrationItem] {
        var items: [ComposerStatusBarMigrationItem] = []
        items.reserveCapacity(origRow.leading.count + origRow.trailing.count)

        for seg in origRow.leading {
            let resolved: ComposerStatusBarSegment
            let role: ComposerStatusBarMigrationItemRole
            if let leftSeg = leftByID[seg.id] {
                resolved = leftSeg
                role = .left
            } else if let rightSeg = rightByID[seg.id] {
                resolved = rightSeg
                role = .migrating
            } else {
                resolved = seg
                role = .dropped
            }
            items.append(
                ComposerStatusBarMigrationItem(
                    id: seg.id,
                    segment: resolved,
                    role: role,
                    isOriginalTrailing: false
                )
            )
        }

        for seg in origRow.trailing {
            let resolved: ComposerStatusBarSegment
            let role: ComposerStatusBarMigrationItemRole
            if let rightSeg = rightByID[seg.id] {
                resolved = rightSeg
                role = .trailing
            } else if let leftSeg = leftByID[seg.id] {
                resolved = leftSeg
                role = .left
            } else {
                resolved = seg
                role = .dropped
            }
            items.append(
                ComposerStatusBarMigrationItem(
                    id: seg.id,
                    segment: resolved,
                    role: role,
                    isOriginalTrailing: true
                )
            )
        }

        return items
    }

    static func runMigrationGeometrySolver(
        orderedItems: [ComposerStatusBarMigrationItem],
        itemWidths: [CGFloat],
        spec: ComposerStatusBarMigrationLayoutSpec,
        progress: CGFloat
    ) -> ComposerStatusBarMigrationRowGeometry {
        let metrics = MigrationLayoutMetrics(spec: spec, progress: progress)
        let singleX = computeSingleLineX(
            orderedItems: orderedItems,
            itemWidths: itemWidths,
            metrics: metrics
        )
        let context = MigrationSolverContext(
            orderedItems: orderedItems,
            itemWidths: itemWidths,
            singleX: singleX,
            metrics: metrics
        )
        var currentX = computePrimaryItemX(context: context)
        var itemOpacities = Array(repeating: 1.0, count: orderedItems.count)

        resolveDroppedBlocks(
            context: context,
            currentX: &currentX,
            itemOpacities: &itemOpacities
        )
        let (dividerX, dividerOpacities) = computeDividers(
            context: context,
            currentX: currentX,
            itemOpacities: itemOpacities
        )

        return ComposerStatusBarMigrationRowGeometry(
            dotX: spec.horizontalPadding + metrics.leftBounceOffset,
            itemX: currentX,
            dividerX: dividerX,
            itemOpacities: itemOpacities,
            dividerOpacities: dividerOpacities
        )
    }

    private static func computeSingleLineX(
        orderedItems: [ComposerStatusBarMigrationItem],
        itemWidths: [CGFloat],
        metrics: MigrationLayoutMetrics
    ) -> [CGFloat] {
        var singleX = Array(repeating: CGFloat(0), count: orderedItems.count)
        var leadingCursor = metrics.spec.horizontalPadding + metrics.dotAdvance
        var trailingIndices: [Int] = []

        for index in orderedItems.indices {
            if orderedItems[index].isOriginalTrailing {
                trailingIndices.append(index)
            } else {
                singleX[index] = leadingCursor
                leadingCursor += itemWidths[index] + metrics.dividerStride
            }
        }

        if !trailingIndices.isEmpty {
            let totalTrailingW = trailingIndices.reduce(CGFloat(0)) { $0 + itemWidths[$1] }
                + CGFloat(max(0, trailingIndices.count - 1)) * metrics.dividerStride
            var trailingCursor = metrics.spec.barWidth - metrics.spec.horizontalPadding - totalTrailingW
            for index in trailingIndices {
                singleX[index] = trailingCursor
                trailingCursor += itemWidths[index] + metrics.dividerStride
            }
        }

        return singleX
    }

    private static func computePrimaryItemX(context: MigrationSolverContext) -> [CGFloat] {
        var currentX = context.singleX
        var migratingIndices: [Int] = []
        let items = context.orderedItems
        let metrics = context.metrics

        for index in items.indices {
            switch items[index].role {
            case .left:
                currentX[index] = context.singleX[index] + metrics.leftBounceOffset
            case .trailing:
                currentX[index] = context.singleX[index]
            case .migrating:
                migratingIndices.append(index)
            case .dropped:
                break
            }
        }

        guard !migratingIndices.isEmpty else { return currentX }

        let migTotalW = migratingIndices.reduce(CGFloat(0)) { $0 + context.itemWidths[$1] }
            + CGFloat(max(0, migratingIndices.count - 1)) * metrics.dividerStride
        let trailingAnchorIdx = items.firstIndex { $0.role == .trailing }
            ?? items.firstIndex(where: \.isOriginalTrailing)
        let trailingStartX = trailingAnchorIdx.map { context.singleX[$0] }
            ?? (metrics.spec.barWidth - metrics.spec.horizontalPadding)
        let rightInnerEdge = metrics.spec.gapMaxX + metrics.spec.horizontalPadding
        let maxGroupEndX = trailingAnchorIdx != nil
            ? (trailingStartX - metrics.dividerStride - migTotalW)
            : (metrics.spec.barWidth - metrics.spec.horizontalPadding - migTotalW)
        let groupEndX = max(rightInnerEdge, maxGroupEndX)
        let overshootRoom = max(0, max(groupEndX, maxGroupEndX) - groupEndX)

        var splitCursor = groupEndX
        for index in migratingIndices {
            currentX[index] = interpolatedMigratingX(
                startX: context.singleX[index],
                endX: splitCursor,
                progress: metrics.clampedP,
                rightWingMinX: rightInnerEdge,
                maxX: splitCursor + overshootRoom
            )
            splitCursor += context.itemWidths[index] + metrics.dividerStride
        }

        return currentX
    }

    private static func resolveDroppedBlocks(
        context: MigrationSolverContext,
        currentX: inout [CGFloat],
        itemOpacities: inout [Double]
    ) {
        let items = context.orderedItems
        var cursor = 0
        while cursor < items.count {
            guard items[cursor].role == .dropped else {
                cursor += 1
                continue
            }
            let blockStart = cursor
            var blockEnd = cursor
            while blockEnd + 1 < items.count && items[blockEnd + 1].role == .dropped {
                blockEnd += 1
            }
            placeAndFadeDroppedBlock(
                range: blockStart...blockEnd,
                context: context,
                currentX: &currentX,
                itemOpacities: &itemOpacities
            )
            cursor = blockEnd + 1
        }
    }

    private static func placeAndFadeDroppedBlock(
        range: ClosedRange<Int>,
        context: MigrationSolverContext,
        currentX: inout [CGFloat],
        itemOpacities: inout [Double]
    ) {
        let items = context.orderedItems
        let metrics = context.metrics
        let blockStart = range.lowerBound
        let prevIdx = (0..<blockStart).last { items[$0].role != .dropped }
        let nextIdx = ((range.upperBound + 1)..<items.count).first { items[$0].role != .dropped }

        let prevRight: CGFloat = prevIdx.map { currentX[$0] + context.itemWidths[$0] }
            ?? (metrics.spec.horizontalPadding + metrics.dotAdvance - metrics.dividerStride)
        let nextLeft: CGFloat = nextIdx.map { currentX[$0] }
            ?? (metrics.spec.barWidth - metrics.spec.horizontalPadding)
        let nextIsTrailing = nextIdx.map { items[$0].isOriginalTrailing } ?? false

        let blockContentW = range.reduce(CGFloat(0)) { $0 + context.itemWidths[$1] }
            + CGFloat(max(0, range.count - 1)) * metrics.dividerStride
        let blockStartX = items[blockStart].isOriginalTrailing
            ? (nextLeft - metrics.dividerStride - blockContentW)
            : (prevRight + metrics.dividerStride)

        var itemCursor = blockStartX
        for idx in range {
            currentX[idx] = itemCursor
            itemCursor += context.itemWidths[idx] + metrics.dividerStride
        }

        let singleNextLeft = nextIdx.map { context.singleX[$0] }
            ?? (metrics.spec.barWidth - metrics.spec.horizontalPadding)
        let opacity = droppedBlockOpacity(
            blockContentW: blockContentW,
            availableW: nextLeft - blockStartX,
            singleAvailable: singleNextLeft - context.singleX[blockStart],
            nextIsTrailing: nextIsTrailing,
            metrics: metrics
        )
        for idx in range {
            itemOpacities[idx] = opacity
        }
    }

    /// 严格在剩余空间足够容纳完整内容宽度（availableW > minSafeWidth）后才淡入，数学杜绝文字重叠
    private static func droppedBlockOpacity(
        blockContentW: CGFloat,
        availableW: CGFloat,
        singleAvailable: CGFloat,
        nextIsTrailing: Bool,
        metrics: MigrationLayoutMetrics
    ) -> Double {
        if metrics.clampedP <= 0.001 {
            return 1.0
        }
        if metrics.clampedP >= 0.28 {
            return 0.0
        }
        let minSafeW = min(blockContentW, max(0.0, singleAvailable))
        guard availableW > minSafeW else { return 0.0 }

        let neededW = blockContentW + (nextIsTrailing ? 6.0 : metrics.dividerStride)
        let targetFullW = max(minSafeW + 1.0, min(neededW, max(minSafeW, singleAvailable)))
        let progressFade = 1.0 - min(max(Double(metrics.clampedP) / 0.28, 0.0), 1.0)
        let spaceFade = min(max(Double((availableW - minSafeW) / (targetFullW - minSafeW)), 0.0), 1.0)
        return min(progressFade, spaceFade)
    }

    private struct DividerPassState {
        let firstMigIdx: Int?
        let lastMigIdx: Int?
        let leftFade: Double
        let rightFade: Double
        let context: MigrationSolverContext
        let currentX: [CGFloat]
        let itemOpacities: [Double]
    }

    private static func computeDividers(
        context: MigrationSolverContext,
        currentX: [CGFloat],
        itemOpacities: [Double]
    ) -> (dividerX: [CGFloat], dividerOpacities: [Double]) {
        let items = context.orderedItems
        guard items.count > 1 else { return ([], []) }

        let metrics = context.metrics
        let migratingIndices = items.indices.filter { items[$0].role == .migrating }
        let pass = DividerPassState(
            firstMigIdx: migratingIndices.first,
            lastMigIdx: migratingIndices.last,
            leftFade: 1.0 - min(max(Double(metrics.clampedP) / 0.30, 0.0), 1.0),
            rightFade: min(max((Double(metrics.clampedP) - 0.42) / 0.36, 0.0), 1.0),
            context: context,
            currentX: currentX,
            itemOpacities: itemOpacities
        )

        var dividerX = Array(repeating: CGFloat(0), count: items.count - 1)
        var dividerOpacities = Array(repeating: 0.0, count: items.count - 1)

        for k in 1..<items.count {
            let defaultX = currentX[k] - metrics.spec.itemSpacing - 0.5
            guard metrics.spec.showDividers else {
                dividerX[k - 1] = defaultX
                continue
            }
            let resolved = resolveSingleDivider(index: k, defaultX: defaultX, pass: pass)
            dividerX[k - 1] = resolved.x
            dividerOpacities[k - 1] = resolved.opacity
        }

        return (dividerX, dividerOpacities)
    }

    private static func resolveSingleDivider(
        index k: Int,
        defaultX: CGFloat,
        pass: DividerPassState
    ) -> (x: CGFloat, opacity: Double) {
        let items = pass.context.orderedItems
        let spacing = pass.context.metrics.spec.itemSpacing
        switch items[k].role {
        case .dropped:
            return (defaultX, pass.itemOpacities[k])
        case .left:
            return (defaultX, 1.0)
        case .migrating:
            if k == pass.firstMigIdx {
                let x = items[k - 1].role == .left
                    ? (pass.currentX[k - 1] + pass.context.itemWidths[k - 1] + spacing)
                    : defaultX
                return (x, pass.leftFade)
            }
            return (defaultX, 1.0)
        case .trailing:
            if items[k - 1].isOriginalTrailing {
                return (defaultX, 1.0)
            }
            if let lastMigIdx = pass.lastMigIdx {
                let x = pass.currentX[lastMigIdx] + pass.context.itemWidths[lastMigIdx] + spacing
                return (x, pass.rightFade)
            }
            return (defaultX, 0.0)
        }
    }
}
