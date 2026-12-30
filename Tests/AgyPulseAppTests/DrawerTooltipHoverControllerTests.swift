@testable import AgyPulse
import AgyPulseCore
import XCTest

@MainActor
final class DrawerTooltipHoverControllerTests: XCTestCase {
    func testTriggerAndContextBindingsDriveActiveTooltipAndResetCleanly() {
        let controller = DrawerTooltipHoverController()

        controller.triggerBinding(for: .weekly).wrappedValue = true
        XCTAssertEqual(controller.activeTooltip, .weekly)
        XCTAssertTrue(controller.triggerBinding(for: .weekly).wrappedValue)
        XCTAssertFalse(controller.triggerBinding(for: .session).wrappedValue)

        controller.triggerBinding(for: .session).wrappedValue = true
        XCTAssertEqual(controller.activeTooltip, .session)

        controller.triggerBinding(for: .today).wrappedValue = true
        XCTAssertEqual(controller.activeTooltip, .today)

        controller.contextCategoryBinding.wrappedValue = .toolOutput
        XCTAssertEqual(controller.hoveredContextCategory, .toolOutput)
        XCTAssertEqual(controller.activeTooltip, .context)

        // 分类清零但轨道仍处于悬停时，上下文浮层应保持开启
        controller.contextTrackBinding.wrappedValue = true
        controller.contextCategoryBinding.wrappedValue = nil
        XCTAssertEqual(controller.activeTooltip, .context)
        XCTAssertTrue(controller.isContextTrackHovered)

        controller.reset()
        XCTAssertNil(controller.activeTooltip)
        XCTAssertNil(controller.hoveredContextCategory)
        XCTAssertFalse(controller.isContextTrackHovered)
        XCTAssertTrue(controller.machine.hoveredTriggers.isEmpty)
        XCTAssertTrue(controller.machine.hoveredCards.isEmpty)
    }

    func testUnifiedPanelInsetsAvoidHeaderOrFooterProperly() {
        let drawerInsets = DrawerTooltipOverlayInsets.unifiedPanel(pinned: false, headerHeight: 26)
        XCTAssertLessThan(drawerInsets.contextTop, 100)
        XCTAssertGreaterThanOrEqual(drawerInsets.weeklyBottom, 46)
        XCTAssertEqual(drawerInsets.sessionTopCompact, 12)
        XCTAssertEqual(drawerInsets.sessionTopWithDerived, 8)
        XCTAssertEqual(drawerInsets.todayTop, 12)

        let pinnedInsets = DrawerTooltipOverlayInsets.unifiedPanel(pinned: true, headerHeight: 26)
        XCTAssertGreaterThanOrEqual(pinnedInsets.sessionTopCompact, 44)
        XCTAssertGreaterThanOrEqual(pinnedInsets.sessionTopWithDerived, 44)
        XCTAssertGreaterThanOrEqual(pinnedInsets.todayTop, 44)
        XCTAssertEqual(pinnedInsets.weeklyBottom, 14)
        XCTAssertEqual(pinnedInsets.contextTop, pinnedInsets.todayTop + 78)
    }
}
