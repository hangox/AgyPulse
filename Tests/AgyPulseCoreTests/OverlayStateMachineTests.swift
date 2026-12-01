import XCTest
@testable import AgyPulseCore

/// OverlayStateMachine 纯水滴 3 态流转、悬停直达大面板、拖拽抑制与常驻防收起全路径单测
final class OverlayStateMachineTests: XCTestCase {
    func testDefaultStartsInMiniDotAndHoverDirectlyExpandsHud() {
        var machine = OverlayStateMachine()
        XCTAssertEqual(machine.phase, .miniDot)
        XCTAssertTrue(machine.isCompact)

        // 悬停水滴直接进入大块详情面板，移出后恢复 42×42 3D 水滴
        machine.onHoverChanged(true)
        XCTAssertEqual(machine.phase, .expandedTransient)
        XCTAssertTrue(machine.isExpanded)
        XCTAssertTrue(machine.isHoverExpanded)

        machine.onHoverChanged(false)
        XCTAssertEqual(machine.phase, .miniDot)
        XCTAssertFalse(machine.isHoverExpanded)
    }

    func testClickOnHoverExpandedAnchorPromotesToClickLockThenCollapses() {
        var machine = OverlayStateMachine()
        machine.onHoverChanged(true)
        XCTAssertEqual(machine.phase, .expandedTransient)
        XCTAssertTrue(machine.isHoverExpanded)

        // 悬停展开期间单击水滴：升级为点击锁定，移出鼠标不再自动收起
        machine.onPointerDown()
        machine.onPointerUpOnAnchor()
        XCTAssertEqual(machine.phase, .expandedTransient)
        XCTAssertFalse(machine.isHoverExpanded)

        machine.onHoverChanged(false)
        XCTAssertEqual(machine.phase, .expandedTransient)

        // 再次单击水滴则收起回水滴
        machine.onPointerDown()
        machine.onPointerUpOnAnchor()
        XCTAssertEqual(machine.phase, .miniDot)
    }

    func testClickOnMiniDotDirectlyExpandsHudAndOutsideClickCollapses() {
        var machine = OverlayStateMachine()
        machine.onPointerDown()
        XCTAssertFalse(machine.onPointerDrag(deltaX: 2.4, deltaY: 3.0))
        machine.onPointerUpOnAnchor()
        XCTAssertEqual(machine.phase, .expandedTransient)
        XCTAssertFalse(machine.isHoverExpanded)

        machine.onOutsideClick()
        XCTAssertEqual(machine.phase, .miniDot)
    }

    func testDragThresholdCollapsesHoverHudAndSuppressesClickOnRelease() {
        var machine = OverlayStateMachine()
        machine.onHoverChanged(true)
        XCTAssertEqual(machine.phase, .expandedTransient)

        // 拖拽超过 4pt：立即收敛回水滴并屏蔽松手点击
        machine.onPointerDown()
        XCTAssertTrue(machine.onPointerDrag(deltaX: 3.0, deltaY: 3.5))
        XCTAssertTrue(machine.isDragging)
        XCTAssertEqual(machine.phase, .miniDot)
        XCTAssertFalse(machine.isHoverExpanded)

        // 拖拽期间悬停信号被屏蔽
        machine.onHoverChanged(true)
        XCTAssertEqual(machine.phase, .miniDot)

        machine.onPointerUpOnAnchor()
        XCTAssertFalse(machine.isDragging)
        XCTAssertEqual(machine.phase, .miniDot)
    }

    func testPinnedExpandedAndCollapseTransientBehavior() {
        var machine = OverlayStateMachine()
        machine.onHoverChanged(true)
        XCTAssertEqual(machine.phase, .expandedTransient)

        // 宿主窗口拖动期间仅收敛临时展开大面板
        machine.collapseTransientIfNeeded()
        XCTAssertEqual(machine.phase, .miniDot)

        // 常驻模式下不因 hover 移开、外部点击或 collapseTransientIfNeeded 收起
        machine.expandDetails()
        machine.togglePinned()
        XCTAssertTrue(machine.isPinned)
        XCTAssertEqual(machine.phase, .expandedPinned)

        machine.onHoverChanged(false)
        machine.onOutsideClick()
        machine.collapseTransientIfNeeded()
        XCTAssertEqual(machine.phase, .expandedPinned)

        // Esc 或主动 collapse 仍可收起并保持 📌 偏好
        machine.onEscapePressed()
        XCTAssertEqual(machine.phase, .miniDot)

        machine.onHoverChanged(true)
        XCTAssertEqual(machine.phase, .expandedPinned)
        XCTAssertFalse(machine.isHoverExpanded)

        machine.collapse()
        XCTAssertEqual(machine.phase, .miniDot)
    }

    func testDoubleClickOnAnchorTogglesPinnedExpandedAndCancels() {
        var machine = OverlayStateMachine()

        // 模拟从水滴态双击：第 1 下单击展开，第 2 下双击升级为常驻固定大面板
        machine.onPointerDown()
        machine.onPointerUpOnAnchor(clickCount: 1)
        XCTAssertEqual(machine.phase, .expandedTransient)
        XCTAssertFalse(machine.isPinned)

        machine.onPointerDown()
        machine.onPointerUpOnAnchor(clickCount: 2)
        XCTAssertTrue(machine.isPinned)
        XCTAssertEqual(machine.phase, .expandedPinned)
        XCTAssertFalse(machine.isHoverExpanded)

        // 固定后外部点击与移开鼠标不会收起
        machine.onHoverChanged(false)
        machine.onOutsideClick()
        XCTAssertEqual(machine.phase, .expandedPinned)

        // 再次双击水滴：先收起并彻底取消常驻固定
        machine.onPointerDown()
        machine.onPointerUpOnAnchor(clickCount: 1)
        machine.onPointerDown()
        machine.onPointerUpOnAnchor(clickCount: 2)
        XCTAssertFalse(machine.isPinned)
        XCTAssertEqual(machine.phase, .miniDot)

        // 拖拽超过阈值后即使附带 clickCount >= 2 也不应误触发固定
        machine.onPointerDown()
        XCTAssertTrue(machine.onPointerDrag(deltaX: 6.0, deltaY: 0.0))
        machine.onPointerUpOnAnchor(clickCount: 2)
        XCTAssertFalse(machine.isPinned)
        XCTAssertEqual(machine.phase, .miniDot)
    }

    func testExpandFromStatusBarWithCollapseOnHoverExit() {
        var machine = OverlayStateMachine()
        machine.expandDetails(collapseOnHoverExit: true)
        XCTAssertEqual(machine.phase, .expandedTransient)
        XCTAssertTrue(machine.collapseAfterHoverExit)
        XCTAssertFalse(machine.hasEnteredExpandedSinceReveal)

        // 尚未移入面板前收到移出事件不应误收起
        machine.onHoverChanged(false)
        XCTAssertEqual(machine.phase, .expandedTransient)

        // 鼠标移入后再移出应自动收起回水滴态
        machine.onHoverChanged(true)
        XCTAssertTrue(machine.hasEnteredExpandedSinceReveal)
        machine.onHoverChanged(false)
        XCTAssertEqual(machine.phase, .miniDot)
        XCTAssertFalse(machine.collapseAfterHoverExit)
        XCTAssertFalse(machine.hasEnteredExpandedSinceReveal)

        // 若期间开启常驻盯屏，移出鼠标不应收起
        machine.expandDetails(collapseOnHoverExit: true)
        machine.setPinned(true)
        XCTAssertEqual(machine.phase, .expandedPinned)
        XCTAssertFalse(machine.collapseAfterHoverExit)
        machine.onHoverChanged(true)
        machine.onHoverChanged(false)
        XCTAssertEqual(machine.phase, .expandedPinned)

        // 临时展开后点击外部或按 Esc 仍正常收起
        machine.setPinned(false)
        machine.collapse()
        machine.expandDetails(collapseOnHoverExit: true)
        machine.onOutsideClick()
        XCTAssertEqual(machine.phase, .miniDot)

        machine.expandDetails(collapseOnHoverExit: true)
        machine.onEscapePressed()
        XCTAssertEqual(machine.phase, .miniDot)

        // 默认 expandDetails() 不随移入移出自动收起
        machine.expandDetails()
        machine.onHoverChanged(true)
        machine.onHoverChanged(false)
        XCTAssertEqual(machine.phase, .expandedTransient)
    }
}
