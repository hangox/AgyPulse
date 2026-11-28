import XCTest
@testable import AgyPulseCore

/// M0 工程骨架冒烟测试：校验核心常量、锚点编解码与 Figma 动效规范值
final class AgyPulseCoreTests: XCTestCase {
    func testDefaultDockAnchorRoundTrip() throws {
        let anchor = DockAnchorPosition.defaultPosition
        XCTAssertEqual(anchor.corner, .bottomRight)
        XCTAssertEqual(anchor.dx, 20.0)
        XCTAssertEqual(anchor.dy, 20.0)
        XCTAssertEqual(anchor.preferredExpandDirection, .topLeft)

        let data = try JSONEncoder().encode(anchor)
        let decoded = try JSONDecoder().decode(DockAnchorPosition.self, from: data)
        XCTAssertEqual(decoded, anchor)
    }

    func testExpandDirectionFollowsCorner() {
        XCTAssertEqual(
            DockAnchorPosition(corner: .bottomLeft, dx: 20, dy: 20).preferredExpandDirection,
            .topRight
        )
        XCTAssertEqual(
            DockAnchorPosition(corner: .topRight, dx: 20, dy: 20).preferredExpandDirection,
            .bottomLeft
        )
        XCTAssertEqual(
            DockAnchorPosition(corner: .topLeft, dx: 20, dy: 20).preferredExpandDirection,
            .bottomRight
        )
    }

    func testMotionAndDragConstantsMatchSpec() {
        XCTAssertEqual(AgyMotion.dotToPillDuration, 0.28)
        XCTAssertEqual(AgyMotion.dotToPillBounce, 0.22)
        XCTAssertEqual(AgyMotion.hoverShowDuration, 0.22)
        XCTAssertEqual(AgyMotion.hoverShowBounce, 0.18)
        XCTAssertEqual(AgyMotion.hoverHideDuration, 0.16)
        XCTAssertEqual(AgyMotion.expandHudDuration, 0.30)
        XCTAssertEqual(AgyMotion.expandHudBounce, 0.14)
        XCTAssertEqual(AgyMotion.collapseHudDuration, 0.20)
        XCTAssertEqual(AgyMotion.hoverTriggerDelayMs, 150)
        XCTAssertEqual(AgyMotion.hoverExitGraceMs, 180)
        XCTAssertEqual(AgyMotion.windowFollowSpringResponse, 0.34)
        XCTAssertEqual(AgyMotion.windowFollowSpringDampingRatio, 0.78)
        XCTAssertEqual(AgyMotion.windowFollowSettleDebounceMs, 90)
        XCTAssertEqual(AgyMotion.windowFollowStopPositionEpsilon, 0.35)
        XCTAssertEqual(AgyMotion.windowFollowStopVelocityEpsilon, 4.0)
        XCTAssertEqual(AgyMotion.dragThresholdPx, 4.0)
        XCTAssertEqual(AgyMotion.edgePaddingPx, 8.0)
        XCTAssertEqual(AgyMotion.snapThresholdPx, 16.0)
    }
}

/// 时间轴分页步长、冷却重试、预加载与会话切换重置单元测试
final class TimelinePaginationPlannerTests: XCTestCase {
    func testNextStepLimitAdvancesByIncrementAndRespectsMaxLimit() {
        XCTAssertEqual(
            TimelinePaginationPlanner.nextStepLimit(
                currentLimit: 40,
                loadedCount: 40,
                hasMoreSteps: true,
                isLoadingMore: false
            ),
            80
        )
        XCTAssertEqual(
            TimelinePaginationPlanner.nextStepLimit(
                currentLimit: 1980,
                loadedCount: 1980,
                hasMoreSteps: true,
                isLoadingMore: false
            ),
            2000
        )
    }

    func testNextStepLimitReturnsNilWhenBlockedOrExhausted() {
        XCTAssertNil(
            TimelinePaginationPlanner.nextStepLimit(
                currentLimit: 2000,
                loadedCount: 2000,
                hasMoreSteps: true,
                isLoadingMore: false
            )
        )
        XCTAssertNil(
            TimelinePaginationPlanner.nextStepLimit(
                currentLimit: 80,
                loadedCount: 80,
                hasMoreSteps: false,
                isLoadingMore: false
            )
        )
        XCTAssertNil(
            TimelinePaginationPlanner.nextStepLimit(
                currentLimit: 80,
                loadedCount: 80,
                hasMoreSteps: true,
                isLoadingMore: true
            )
        )
    }

    func testCooldownBlocksAutoRetryButAllowsUserInitiatedClick() {
        XCTAssertTrue(
            TimelinePaginationPlanner.canTriggerLoadMore(
                userInitiated: false,
                nowUptimeSec: 100.0,
                lastFailureUptimeSec: nil
            )
        )
        XCTAssertFalse(
            TimelinePaginationPlanner.canTriggerLoadMore(
                userInitiated: false,
                nowUptimeSec: 100.3,
                lastFailureUptimeSec: 100.0
            )
        )
        XCTAssertTrue(
            TimelinePaginationPlanner.canTriggerLoadMore(
                userInitiated: true,
                nowUptimeSec: 100.3,
                lastFailureUptimeSec: 100.0
            )
        )
        XCTAssertTrue(
            TimelinePaginationPlanner.canTriggerLoadMore(
                userInitiated: false,
                nowUptimeSec: 100.65,
                lastFailureUptimeSec: 100.0
            )
        )
    }

    func testPrefetchTriggerSelectsFifthStepFromBottom() {
        let steps80 = (0 ..< 80).reversed().map { makeStep(idx: $0) }
        XCTAssertEqual(
            TimelinePaginationPlanner.prefetchTriggerStepIdx(inReversedSteps: steps80, hasMoreSteps: true),
            4
        )

        let steps3 = (0 ..< 3).reversed().map { makeStep(idx: $0) }
        XCTAssertEqual(
            TimelinePaginationPlanner.prefetchTriggerStepIdx(inReversedSteps: steps3, hasMoreSteps: true),
            2
        )

        XCTAssertNil(
            TimelinePaginationPlanner.prefetchTriggerStepIdx(inReversedSteps: steps80, hasMoreSteps: false)
        )
        XCTAssertNil(
            TimelinePaginationPlanner.prefetchTriggerStepIdx(inReversedSteps: [], hasMoreSteps: true)
        )
    }

    func testShouldResetStepLimitOnSessionSwitch() {
        XCTAssertFalse(
            TimelinePaginationPlanner.shouldResetStepLimit(previousSessionKey: nil, nextSessionKey: "conv-a")
        )
        XCTAssertFalse(
            TimelinePaginationPlanner.shouldResetStepLimit(previousSessionKey: "conv-a", nextSessionKey: "conv-a")
        )
        XCTAssertTrue(
            TimelinePaginationPlanner.shouldResetStepLimit(previousSessionKey: "conv-a", nextSessionKey: "conv-b")
        )
        XCTAssertTrue(
            TimelinePaginationPlanner.shouldResetStepLimit(previousSessionKey: "conv-a", nextSessionKey: "__blank__")
        )
    }

    private func makeStep(idx: Int) -> StepMetrics {
        StepMetrics(
            idx: idx,
            modelId: 1001,
            modelLabel: "Claude Opus",
            ttftSec: 0.5,
            streamSec: 1.0,
            totalSec: 1.5,
            inputTokens: 100,
            cachedTokens: 0,
            contextTokens: 100,
            thinkingTokens: 0,
            candidateTokens: 50,
            outputTokens: 50,
            streamTps: 50.0,
            e2eTps: 33.3,
            displayTps: 50.0,
            isOneShot: false,
            actions: [],
            thinkingPreview: ""
        )
    }
}
