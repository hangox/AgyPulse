import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// ScreenCoordinateConverter、DockAnchorCalculator 与 DockAnchorStore 单元测试
final class DockAnchorCalculatorTests: XCTestCase {
    func testSingleAndMultiMonitorQuartzCocoaBidirectionalConversion() {
        let primaryHeight: CGFloat = 1080

        // 1. 主屏常规窗口: Quartz (100, 200, 800, 600) <-> Cocoa (100, 280, 800, 600)
        let primaryQuartz = CGRect(x: 100, y: 200, width: 800, height: 600)
        let primaryCocoa = ScreenCoordinateConverter.quartzToCocoa(
            rect: primaryQuartz,
            primaryScreenHeight: primaryHeight
        )
        XCTAssertEqual(primaryCocoa, CGRect(x: 100, y: 280, width: 800, height: 600))
        XCTAssertEqual(
            ScreenCoordinateConverter.cocoaToQuartz(
                rect: primaryCocoa,
                primaryScreenHeight: primaryHeight
            ),
            primaryQuartz
        )

        // 2. 主屏上方副屏负 Y 坐标 + 左侧副屏负 X 坐标: Quartz (-1200, -900, 1000, 700)
        let upperLeftQuartz = CGRect(x: -1200, y: -900, width: 1000, height: 700)
        let upperLeftCocoa = ScreenCoordinateConverter.quartzToCocoa(
            rect: upperLeftQuartz,
            primaryScreenHeight: primaryHeight
        )
        XCTAssertEqual(upperLeftCocoa, CGRect(x: -1200, y: 1280, width: 1000, height: 700))
        XCTAssertEqual(
            ScreenCoordinateConverter.cocoaToQuartz(
                rect: upperLeftCocoa,
                primaryScreenHeight: primaryHeight
            ),
            upperLeftQuartz
        )

        // 3. 点坐标互逆性验证
        let ptQuartz = CGPoint(x: -320, y: -450)
        let ptCocoa = ScreenCoordinateConverter.quartzToCocoa(
            point: ptQuartz,
            primaryScreenHeight: primaryHeight
        )
        XCTAssertEqual(ptCocoa, CGPoint(x: -320, y: 1530))
        XCTAssertEqual(
            ScreenCoordinateConverter.cocoaToQuartz(
                point: ptCocoa,
                primaryScreenHeight: primaryHeight
            ),
            ptQuartz
        )
    }

    func testEightPixelClampingAndTinyHostWindowSafety() {
        let dotSize = DockAnchorCalculator.miniDotSize
        let host = CGRect(x: 100, y: 50, width: 1200, height: 800)

        // 超出左下角与右上角时严格夹紧在 8pt 安全留白内
        let clampedLow = DockAnchorCalculator.clampOrigin(
            CGPoint(x: 10, y: 0),
            itemSize: dotSize,
            in: host
        )
        XCTAssertEqual(clampedLow, CGPoint(x: 108, y: 58))

        let clampedHigh = DockAnchorCalculator.clampOrigin(
            CGPoint(x: 2000, y: 2000),
            itemSize: dotSize,
            in: host
        )
        XCTAssertEqual(
            clampedHigh,
            CGPoint(x: 1300 - 8 - dotSize.width, y: 850 - 8 - dotSize.height)
        )

        // 超小宿主窗口（比 42×42 水滴本身还窄小）：安全居中兜底且绝不改写原持久化偏好
        let userAnchor = DockAnchorPosition(corner: .bottomRight, dx: 24, dy: 28)
        let tinyHost = CGRect(x: 200, y: 200, width: 30, height: 20)
        let tinySolved = DockAnchorCalculator.solvePanelAndAnchorLayout(
            hostFrame: tinyHost,
            anchorSize: dotSize,
            anchor: userAnchor
        )
        XCTAssertEqual(tinySolved.anchorFrame.midX, tinyHost.midX, accuracy: 0.001)
        XCTAssertEqual(tinySolved.anchorFrame.midY, tinyHost.midY, accuracy: 0.001)
        XCTAssertEqual(userAnchor, DockAnchorPosition(corner: .bottomRight, dx: 24, dy: 28))

        // 宿主窗口恢复正常尺寸后，精确还原用户原始 (24, 28) 偏移
        let restored = DockAnchorCalculator.solvePanelAndAnchorLayout(
            hostFrame: host,
            anchorSize: dotSize,
            anchor: userAnchor
        )
        XCTAssertEqual(restored.anchorFrame.maxX, host.maxX - 24, accuracy: 0.001)
        XCTAssertEqual(restored.anchorFrame.minY, host.minY + 28, accuracy: 0.001)
    }

    func testMagneticSnapAndFourQuadrantSwitching() {
        let host = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let dotSize = DockAnchorCalculator.miniDotSize

        // 1. 距右下边缘 14pt (<= 16pt) -> 磁吸对齐至 8pt 安全轨，识别为 bottomRight
        let snapBR = DockAnchorCalculator.anchorPositionAfterDrag(
            draggedOrigin: CGPoint(x: 1000 - dotSize.width - 14, y: 12),
            anchorSize: dotSize,
            hostFrame: host
        )
        XCTAssertEqual(snapBR, DockAnchorPosition(corner: .bottomRight, dx: 8, dy: 8))

        // 2. 距左下边缘 30pt (> 16pt) -> 保持自由偏移 (30, 40)，识别为 bottomLeft
        let freeBL = DockAnchorCalculator.anchorPositionAfterDrag(
            draggedOrigin: CGPoint(x: 30, y: 40),
            anchorSize: dotSize,
            hostFrame: host
        )
        XCTAssertEqual(freeBL, DockAnchorPosition(corner: .bottomLeft, dx: 30, dy: 40))

        // 3. 拖至左上象限距左 10pt、距顶 16pt -> 磁吸至 (8, 8)，识别为 topLeft
        let snapTL = DockAnchorCalculator.anchorPositionAfterDrag(
            draggedOrigin: CGPoint(x: 10, y: 800 - dotSize.height - 16),
            anchorSize: dotSize,
            hostFrame: host
        )
        XCTAssertEqual(snapTL, DockAnchorPosition(corner: .topLeft, dx: 8, dy: 8))

        // 4. 拖至右上象限距右 25pt、距顶 35pt -> 识别为 topRight 并可无损反解回原坐标
        let targetOriginTR = CGPoint(
            x: 1000 - dotSize.width - 25,
            y: 800 - dotSize.height - 35
        )
        let freeTR = DockAnchorCalculator.anchorPositionAfterDrag(
            draggedOrigin: targetOriginTR,
            anchorSize: dotSize,
            hostFrame: host
        )
        XCTAssertEqual(freeTR, DockAnchorPosition(corner: .topRight, dx: 25, dy: 35))
        let solvedTR = DockAnchorCalculator.solvePanelAndAnchorLayout(
            hostFrame: host,
            anchorSize: dotSize,
            anchor: freeTR
        )
        XCTAssertEqual(solvedTR.anchorFrame.origin, targetOriginTR)
        XCTAssertEqual(solvedTR.expandDirection, .bottomLeft)
        XCTAssertTrue(solvedTR.panelEnvelopeFrame.contains(solvedTR.anchorFrame))
    }

    func testFourCornerShadowBleedAndExpandedHUDEnvelopeClearance() {
        let host = CGRect(x: 100, y: 100, width: 1400, height: 900)
        let dotSize = DockAnchorCalculator.miniDotSize
        let hudSize = DockAnchorCalculator.expandedHudSize
        let bleed = DockAnchorCalculator.panelShadowBleed
        let bridgeGap: CGFloat = 8

        for corner in AnchorCorner.allCases {
            let anchor = DockAnchorPosition(corner: corner, dx: 20, dy: 20)
            let solved = DockAnchorCalculator.solvePanelAndAnchorLayout(
                hostFrame: host,
                anchorSize: dotSize,
                anchor: anchor
            )
            let env = solved.panelEnvelopeFrame
            let anchorInPanel = solved.anchorFrameInPanel

            // 校验水滴自身四边距包络边界均留有至少 28pt 透明阴影出血余量
            XCTAssertGreaterThanOrEqual(anchorInPanel.minX, bleed)
            XCTAssertGreaterThanOrEqual(anchorInPanel.minY, bleed)
            XCTAssertLessThanOrEqual(anchorInPanel.maxX, env.width - bleed)
            XCTAssertLessThanOrEqual(anchorInPanel.maxY, env.height - bleed)

            // 校验展开 380×492 大面板后四边同样保留至少 28pt 阴影出血余量（零刀切）
            let hudMinX = (solved.expandDirection == .topLeft || solved.expandDirection == .bottomLeft)
                ? anchorInPanel.maxX - hudSize.width
                : anchorInPanel.minX
            let hudMinY = (solved.expandDirection == .topLeft || solved.expandDirection == .topRight)
                ? anchorInPanel.maxY + bridgeGap
                : anchorInPanel.minY - bridgeGap - hudSize.height
            let hudRect = CGRect(origin: CGPoint(x: hudMinX, y: hudMinY), size: hudSize)

            XCTAssertGreaterThanOrEqual(hudRect.minX, bleed)
            XCTAssertGreaterThanOrEqual(hudRect.minY, bleed)
            XCTAssertLessThanOrEqual(hudRect.maxX, env.width - bleed)
            XCTAssertLessThanOrEqual(hudRect.maxY, env.height - bleed)
        }
    }

    func testDockAnchorStorePersistenceAndReset() throws {
        let suiteName = "com.agypulse.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = DockAnchorStore(userDefaults: defaults)
        XCTAssertEqual(store.load(), .defaultPosition)

        let custom = DockAnchorPosition(corner: .topLeft, dx: 42, dy: 56)
        store.save(custom)
        XCTAssertEqual(store.load(), custom)

        let resetVal = store.resetToDefault()
        XCTAssertEqual(resetVal, .defaultPosition)
        XCTAssertEqual(store.load(), .defaultPosition)
    }

    func testFloatingPointerPassthroughAndHoverBridgePolicy() {
        let dotRect = CGRect(x: 370, y: 28, width: 42, height: 42)
        let cardRect = CGRect(x: 32, y: 78, width: 380, height: 492)

        // 1. 仅圆点态下：命中 42×42 内部才捕获，440×600 透明空白区一律内核穿透
        XCTAssertTrue(
            FloatingPointerPassthroughPolicy.shouldCapturePointer(
                pointInPanel: CGPoint(x: 390, y: 48),
                interactiveRects: [dotRect],
                isDraggingOrPressed: false
            )
        )
        XCTAssertFalse(
            FloatingPointerPassthroughPolicy.shouldCapturePointer(
                pointInPanel: CGPoint(x: 200, y: 40),
                interactiveRects: [dotRect],
                isDraggingOrPressed: false
            )
        )

        // 2. 精确窄桥接条（不吞噬水滴左侧空角）
        let topBridge = FloatingPointerPassthroughPolicy.hoverBridgeRect(between: dotRect, and: cardRect)
        XCTAssertEqual(topBridge, CGRect(x: 370, y: 70, width: 42, height: 8))

        let expandedRects = [dotRect, tryBridge(topBridge), cardRect]
        XCTAssertTrue(
            FloatingPointerPassthroughPolicy.shouldCapturePointer(
                pointInPanel: CGPoint(x: 388, y: 74),
                interactiveRects: expandedRects,
                isDraggingOrPressed: false
            )
        )
        // 原 union 会错误挡住的左下空角（例如 x=120, y=45，即 Antigravity 输入区上方），现在严格放行
        XCTAssertFalse(
            FloatingPointerPassthroughPolicy.shouldCapturePointer(
                pointInPanel: CGPoint(x: 120, y: 45),
                interactiveRects: expandedRects,
                isDraggingOrPressed: false
            )
        )

        // 3. 向下展开方向的桥接条同样精准贴合垂直间隙
        let topDot = CGRect(x: 28, y: 530, width: 42, height: 42)
        let bottomCard = CGRect(x: 28, y: 30, width: 380, height: 492)
        let downBridge = FloatingPointerPassthroughPolicy.hoverBridgeRect(between: topDot, and: bottomCard)
        XCTAssertEqual(downBridge, CGRect(x: 28, y: 522, width: 42, height: 8))

        // 4. 按压/拖拽中即使指针暂离矩形也保持捕获不断拖
        XCTAssertTrue(
            FloatingPointerPassthroughPolicy.shouldCapturePointer(
                pointInPanel: CGPoint(x: 10, y: 10),
                interactiveRects: [dotRect],
                isDraggingOrPressed: true
            )
        )
    }

    func testScaledHudEnvelopeClearanceAndCornerDragDirections() {
        XCTAssertEqual(
            DockAnchorCalculator.panelEnvelopeSize(forHudScale: 1.0),
            DockAnchorCalculator.defaultPanelEnvelopeSize
        )

        let bleed = DockAnchorCalculator.panelShadowBleed
        for scale in [0.65, 1.35] {
            let hudSize = DockAnchorCalculator.scaledHudSize(for: scale)
            let envSize = DockAnchorCalculator.panelEnvelopeSize(forHudScale: scale)
            XCTAssertGreaterThanOrEqual(envSize.width, hudSize.width + bleed * 2)
            XCTAssertGreaterThanOrEqual(envSize.height, hudSize.height + 8 + DockAnchorCalculator.miniDotSize.height + bleed * 2)
        }

        // 四角方向校验（Cocoa y 向上为正）：向外扩张增大、向内拖拽缩小，且严格夹紧于 0.65 ... 1.35
        let topLeftGrow = DockAnchorCalculator.hudScaleAfterCornerDrag(
            startScale: 1.0,
            screenDelta: CGPoint(x: -76, y: 98.4),
            expandDirection: .topLeft
        )
        XCTAssertEqual(topLeftGrow, 1.2, accuracy: 0.01)

        let topRightShrink = DockAnchorCalculator.hudScaleAfterCornerDrag(
            startScale: 1.0,
            screenDelta: CGPoint(x: -76, y: -98.4),
            expandDirection: .topRight
        )
        XCTAssertEqual(topRightShrink, 0.8, accuracy: 0.01)

        let bottomLeftGrowClamped = DockAnchorCalculator.hudScaleAfterCornerDrag(
            startScale: 1.2,
            screenDelta: CGPoint(x: -500, y: -500),
            expandDirection: .bottomLeft
        )
        XCTAssertEqual(bottomLeftGrowClamped, 1.35, accuracy: 0.0001)

        let bottomRightShrinkClamped = DockAnchorCalculator.hudScaleAfterCornerDrag(
            startScale: 0.8,
            screenDelta: CGPoint(x: -500, y: 500),
            expandDirection: .bottomRight
        )
        XCTAssertEqual(bottomRightShrinkClamped, 0.65, accuracy: 0.0001)
    }

    private func tryBridge(_ rect: CGRect?) -> CGRect {
        rect ?? .zero
    }
}

final class FloatingPointerOutsideClickTests: XCTestCase {
    func testOutsideClickIgnoresOwnWindowsAndControlCenterDismissGrace() {
        let interactiveRects = [
            CGRect(x: 370, y: 28, width: 42, height: 42),
            CGRect(x: 32, y: 78, width: 380, height: 492),
        ]
        let insidePoint = CGPoint(x: 200, y: 200)
        let outsidePoint = CGPoint(x: 10, y: 10)
        let grace = FloatingPointerPassthroughPolicy.controlCenterDismissGraceNs

        func eval(
            point: CGPoint = outsidePoint,
            insideOtherOwnWindow: Bool = false,
            controlCenterVisible: Bool = false,
            elapsedNs: UInt64? = nil
        ) -> Bool {
            FloatingPointerPassthroughPolicy.shouldTriggerOutsideClick(
                context: OutsideClickContext(
                    isPanelVisible: true,
                    isResizingHud: false,
                    isInsideOtherOwnWindow: insideOtherOwnWindow,
                    isControlCenterVisible: controlCenterVisible,
                    elapsedSinceControlCenterDismissNs: elapsedNs
                ),
                pointInPanel: point,
                interactiveRects: interactiveRects
            )
        }

        XCTAssertFalse(eval(point: insidePoint))
        XCTAssertTrue(eval())
        XCTAssertFalse(eval(insideOtherOwnWindow: true))
        XCTAssertFalse(eval(controlCenterVisible: true))
        XCTAssertFalse(eval(elapsedNs: grace - 1))
        XCTAssertTrue(eval(elapsedNs: grace))
    }

    func testHitTestHudResizeZoneCoversFourCornersAndHorizontalEdges() {
        let hudRect = CGRect(x: 30, y: 78, width: 380, height: 492)

        func hit(_ point: CGPoint, direction: HUDExpandDirection) -> HudResizeZone? {
            FloatingPointerPassthroughPolicy.hitTestHudResizeZone(
                pointInPanel: point,
                hudRectInPanel: hudRect,
                direction: direction
            )
        }

        // 1. 四个方向远离水滴的外角命中
        XCTAssertEqual(hit(CGPoint(x: hudRect.minX + 10, y: hudRect.maxY - 10), direction: .topLeft), .corner(.topLeft))
        XCTAssertEqual(hit(CGPoint(x: hudRect.maxX - 8, y: hudRect.maxY - 8), direction: .topRight), .corner(.topRight))
        XCTAssertEqual(hit(CGPoint(x: hudRect.minX + 10, y: hudRect.minY + 10), direction: .bottomLeft), .corner(.bottomLeft))
        XCTAssertEqual(hit(CGPoint(x: hudRect.maxX - 10, y: hudRect.minY + 10), direction: .bottomRight), .corner(.bottomRight))

        // 2. .topRight 外角热区收紧为 16pt 以避让顶栏右上按钮
        XCTAssertEqual(FloatingPointerPassthroughPolicy.cornerResizeHitSize(for: .topRight), 16)
        XCTAssertNil(hit(CGPoint(x: hudRect.maxX - 20, y: hudRect.maxY - 20), direction: .topRight))

        // 3. 四个方向自由水平边命中，水滴同侧对应边不误触发
        XCTAssertEqual(hit(CGPoint(x: hudRect.midX, y: hudRect.maxY - 5), direction: .topLeft), .verticalEdge(.topLeft))
        XCTAssertEqual(hit(CGPoint(x: hudRect.midX, y: hudRect.maxY - 5), direction: .topRight), .verticalEdge(.topRight))
        XCTAssertEqual(hit(CGPoint(x: hudRect.midX, y: hudRect.minY + 5), direction: .bottomLeft), .verticalEdge(.bottomLeft))
        XCTAssertEqual(hit(CGPoint(x: hudRect.midX, y: hudRect.minY + 5), direction: .bottomRight), .verticalEdge(.bottomRight))
        XCTAssertNil(hit(CGPoint(x: hudRect.midX, y: hudRect.minY + 5), direction: .topLeft))

        // 4. 面板中心内容区返回 nil，外角优先于边缘
        XCTAssertNil(hit(CGPoint(x: hudRect.midX, y: hudRect.midY), direction: .topLeft))
        XCTAssertEqual(hit(CGPoint(x: hudRect.minX + 12, y: hudRect.maxY - 4), direction: .topLeft), .corner(.topLeft))
    }
}
