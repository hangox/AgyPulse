import XCTest
@testable import AgyPulseCore

/// 抽屉悬停明细浮层（触发区 + 浮窗双区域）状态机单测
final class ComposerStatusBarDrawerTooltipHoverTests: XCTestCase {
    func testHoveringTriggerActivatesAndLeavingCardSchedulesDismissGracefully() {
        var machine = DrawerTooltipHoverStateMachine()

        XCTAssertEqual(machine.setTriggerHovered(.session, isHovered: true), .cancelPendingDismiss)
        XCTAssertEqual(machine.activeTooltip, .session)

        // 浮窗弹出后盖住触发区导致触发区触发 false，此时进入 trigger 宽限期
        let leaveTriggerCmd = machine.setTriggerHovered(.session, isHovered: false)
        guard case let .scheduleDismiss(triggerGen, triggerDelay) = leaveTriggerCmd else {
            return XCTFail("Expected scheduleDismiss after leaving trigger")
        }
        XCTAssertEqual(triggerDelay, DrawerTooltipHoverStateMachine.triggerLeaveGraceSec, accuracy: 0.001)
        XCTAssertEqual(machine.activeTooltip, .session)

        // 在宽限期内鼠标进入浮窗区域，取消关闭并忽略旧 generation
        XCTAssertEqual(machine.setCardHovered(.session, isHovered: true), .cancelPendingDismiss)
        XCTAssertFalse(machine.fireScheduledDismiss(generation: triggerGen))
        XCTAssertEqual(machine.activeTooltip, .session)

        // 离开浮窗后进入较短的 card 宽限期，匹配 generation 到期时关闭
        let leaveCardCmd = machine.setCardHovered(.session, isHovered: false)
        guard case let .scheduleDismiss(cardGen, cardDelay) = leaveCardCmd else {
            return XCTFail("Expected scheduleDismiss after leaving card")
        }
        XCTAssertEqual(cardDelay, DrawerTooltipHoverStateMachine.cardLeaveGraceSec, accuracy: 0.001)
        XCTAssertTrue(machine.fireScheduledDismiss(generation: cardGen))
        XCTAssertNil(machine.activeTooltip)
    }

    func testTriggerReentryOrSwitchingTooltipCancelsPendingDismissImmediately() {
        var machine = DrawerTooltipHoverStateMachine()

        XCTAssertEqual(machine.setTriggerHovered(.weekly, isHovered: true), .cancelPendingDismiss)
        guard case let .scheduleDismiss(oldGen, _) = machine.setTriggerHovered(.weekly, isHovered: false) else {
            return XCTFail("Expected scheduleDismiss")
        }

        // 快速移到「今日消耗」触发区，立即切换且作废旧定时
        XCTAssertEqual(machine.setTriggerHovered(.today, isHovered: true), .cancelPendingDismiss)
        XCTAssertEqual(machine.activeTooltip, .today)
        XCTAssertFalse(machine.fireScheduledDismiss(generation: oldGen))

        // 如果未激活卡片上报 card hover，直接忽略
        XCTAssertEqual(machine.setCardHovered(.weekly, isHovered: true), .none)
        XCTAssertEqual(machine.activeTooltip, .today)
    }

    func testLeavingCardWhileTriggerStillHoveredKeepsTooltipOpenAndResetInvalidatesTimers() {
        var machine = DrawerTooltipHoverStateMachine()

        _ = machine.setTriggerHovered(.context, isHovered: true)
        _ = machine.setCardHovered(.context, isHovered: true)
        XCTAssertEqual(machine.setCardHovered(.context, isHovered: false), .none)
        XCTAssertEqual(machine.activeTooltip, .context)

        guard case let .scheduleDismiss(pendingGen, _) = machine.setTriggerHovered(.context, isHovered: false) else {
            return XCTFail("Expected scheduleDismiss")
        }
        machine.reset()
        XCTAssertNil(machine.activeTooltip)
        XCTAssertTrue(machine.hoveredTriggers.isEmpty)
        XCTAssertTrue(machine.hoveredCards.isEmpty)
        XCTAssertFalse(machine.fireScheduledDismiss(generation: pendingGen))
    }
}
