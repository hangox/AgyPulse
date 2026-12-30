import XCTest
@testable import AgyPulseCore

final class TimelineVirtualLayoutTests: XCTestCase {
    func testCollapsedHeightsAndPrefixSumTotalMatchRowSpecs() {
        let model = makeModelItem(idx: 1)
        let modelWithTransition = makeModelItem(idx: 2, hasTransition: true)
        let user = makeUserItem(idx: 3)
        let compactSingle = makeCompactItem(idx: 4, hasSubRow: false)
        let compactDouble = makeCompactItem(idx: 5, hasSubRow: true)

        XCTAssertEqual(TimelineVirtualLayout.collapsedRowHeight(for: model), 49)
        XCTAssertEqual(TimelineVirtualLayout.collapsedRowHeight(for: modelWithTransition), 71)
        XCTAssertEqual(TimelineVirtualLayout.collapsedRowHeight(for: user), 36)
        XCTAssertEqual(TimelineVirtualLayout.collapsedRowHeight(for: compactSingle), 36)
        XCTAssertEqual(TimelineVirtualLayout.collapsedRowHeight(for: compactDouble), 53)

        let items = [model, modelWithTransition, user, compactSingle, compactDouble]
        let layout = TimelineVirtualLayout(items: items)
        XCTAssertEqual(layout.offsets, [0, 49, 120, 156, 192, 245])
        XCTAssertEqual(layout.totalHeight, 245)
    }

    func testEmptyAndShortListsBypassVirtualization() {
        let emptyLayout = TimelineVirtualLayout(items: [])
        XCTAssertEqual(emptyLayout.resolveVisibleRange(visibleMinY: 0, visibleMaxY: 300, currentRange: nil), 0..<0)
        XCTAssertEqual(emptyLayout.totalHeight, 0)

        let shortItems = (0..<40).map { makeModelItem(idx: $0) }
        let shortLayout = TimelineVirtualLayout(items: shortItems)
        XCTAssertEqual(shortLayout.resolveVisibleRange(visibleMinY: 0, visibleMaxY: 200, currentRange: nil), 0..<40)
    }

    func testLongListMaintainsExactTotalHeightAndHysteresisStability() {
        let items = (0..<500).map { makeModelItem(idx: $0) }
        let layout = TimelineVirtualLayout(items: items)
        XCTAssertEqual(layout.totalHeight, 500 * 49)

        // 首帧无有效可视区时应返回顶部固定窗口
        let initial = layout.resolveVisibleRange(visibleMinY: 0, visibleMaxY: 0, currentRange: nil)
        XCTAssertEqual(initial, 0..<32)

        // 中部视口应只挂载窗口+上下缓冲区，且上下占位+可见段总和恒等于 totalHeight
        let midRange = layout.resolveVisibleRange(visibleMinY: 10_000, visibleMaxY: 10_500, currentRange: nil)
        XCTAssertGreaterThan(midRange.lowerBound, 150)
        XCTAssertLessThan(midRange.upperBound, 250)
        let visibleHeight = layout.offsets[midRange.upperBound] - layout.offsets[midRange.lowerBound]
        XCTAssertEqual(
            layout.topSpacerHeight(for: midRange) + visibleHeight + layout.bottomSpacerHeight(for: midRange),
            layout.totalHeight,
            accuracy: 0.001
        )

        // 在滞回安全区内小幅滑动应复用完全相同的区间，避免无谓 SwiftUI diff
        let slightMove = layout.resolveVisibleRange(visibleMinY: 10_120, visibleMaxY: 10_620, currentRange: midRange)
        XCTAssertEqual(slightMove, midRange)

        // 越过滞回安全区后应平滑推进区间
        let bigMove = layout.resolveVisibleRange(visibleMinY: 10_950, visibleMaxY: 11_450, currentRange: midRange)
        XCTAssertNotEqual(bigMove, midRange)
        XCTAssertGreaterThan(bigMove.upperBound, midRange.upperBound)
    }

    func testHeightOverridesUpdateTotalHeightAndRevertCleanly() {
        let items = (0..<5).map { makeModelItem(idx: $0) }
        let baseLayout = TimelineVirtualLayout(items: items)
        XCTAssertEqual(baseLayout.totalHeight, 245)

        let expandedLayout = TimelineVirtualLayout(items: items, heightOverrides: [2: 120])
        XCTAssertEqual(expandedLayout.totalHeight, 245 - 49 + 120)
        XCTAssertEqual(expandedLayout.offsets[2], 98)
        XCTAssertEqual(expandedLayout.offsets[3], 218)

        let revertedLayout = TimelineVirtualLayout(items: items, heightOverrides: [:])
        XCTAssertEqual(revertedLayout.totalHeight, baseLayout.totalHeight)
    }

    private func makeModelItem(idx: Int, hasTransition: Bool = false) -> TimelineRenderItem {
        let transition = hasTransition
            ? TimelineTransitionDisplay(
                toPhase: .executing,
                primaryLabel: "切换执行",
                cacheBadge: nil,
                tooltip: ""
            )
            : nil
        return TimelineRenderItem(
            stepIdx: idx, kind: .modelStep, primaryKind: .tool, primaryBadge: "终端", primaryText: "cmd",
            extraActionCount: 0, copyPayload: nil, copyButtonLabel: nil, rateText: "100 tok/s", isStreamRate: true,
            outputTokens: 10, contextText: "10k", compactTimeText: "1s", fullTimeText: "1s",
            orchestratorPhase: nil, modelBadgeText: nil, modelTooltip: "",
            transitionAfter: transition, isPrefetchTrigger: false
        )
    }

    private func makeUserItem(idx: Int) -> TimelineRenderItem {
        TimelineRenderItem(
            stepIdx: idx, kind: .userInput, primaryKind: .reply, primaryBadge: "用户", primaryText: "hello",
            extraActionCount: 0, copyPayload: "hello", copyButtonLabel: "复制", rateText: "", isStreamRate: false,
            outputTokens: 0, contextText: "", compactTimeText: "", fullTimeText: "",
            orchestratorPhase: nil, modelBadgeText: nil, modelTooltip: "",
            transitionAfter: nil, isPrefetchTrigger: false
        )
    }

    private func makeCompactItem(idx: Int, hasSubRow: Bool) -> TimelineRenderItem {
        let display = TimelineCompactDisplay(
            badgeText: "自动压缩", headlineText: "100k → 20k", durationText: "10s",
            modelTag: hasSubRow ? "Pro" : nil, modelTooltip: "", metricsText: hasSubRow ? "出 100" : "",
            cacheDisplay: nil, detailTooltip: "", retentionMetaText: "", summaryPreview: "", hasExpandableDetail: false
        )
        return TimelineRenderItem(
            stepIdx: idx, kind: .compactStep, primaryKind: .think, primaryBadge: "压缩", primaryText: "100k → 20k",
            extraActionCount: 0, copyPayload: nil, copyButtonLabel: nil, rateText: "10s", isStreamRate: false,
            outputTokens: 0, contextText: "", compactTimeText: "", fullTimeText: "",
            orchestratorPhase: nil, modelBadgeText: nil, modelTooltip: "",
            transitionAfter: nil, isPrefetchTrigger: false, compactDisplay: display
        )
    }
}
