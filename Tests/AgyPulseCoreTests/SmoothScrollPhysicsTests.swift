import XCTest
@testable import AgyPulseCore

final class SmoothScrollPhysicsTests: XCTestCase {
    func testWheelAccumulatesAndConvergesCleanlyToTarget() {
        var physics = SmoothScrollPhysics(stepPerLine: 40, responseRate: 16, snapThreshold: 0.35)

        // flipped 坐标系中负数 scrollingDeltaY 表示向下滚
        XCTAssertTrue(physics.applyWheelDelta(-1, isFlipped: true, currentOriginY: 100, minY: 0, maxY: 600))
        XCTAssertTrue(physics.applyWheelDelta(-2, isFlipped: true, currentOriginY: 100, minY: 0, maxY: 600))
        XCTAssertEqual(physics.targetY, 220, accuracy: 0.001)
        XCTAssertTrue(physics.isActive)

        var lastY = physics.currentY
        var finished = false
        for _ in 0..<180 {
            let result = physics.step(dt: 1.0 / 120.0, minY: 0, maxY: 600)
            XCTAssertGreaterThanOrEqual(result.y, lastY)
            lastY = result.y
            if result.finished {
                finished = true
                break
            }
        }
        XCTAssertTrue(finished)
        XCTAssertFalse(physics.isActive)
        XCTAssertEqual(physics.currentY, 220, accuracy: 0.001)
    }

    func testReverseWheelTurnsAroundImmediatelyWithoutOvershoot() {
        var physics = SmoothScrollPhysics(stepPerLine: 40, responseRate: 16, snapThreshold: 0.35)

        XCTAssertTrue(physics.applyWheelDelta(-5, isFlipped: true, currentOriginY: 100, minY: 0, maxY: 600))
        let mid = physics.step(dt: 1.0 / 60.0, minY: 0, maxY: 600)
        XCTAssertFalse(mid.finished)
        XCTAssertGreaterThan(mid.y, 100)
        XCTAssertLessThan(mid.y, 300)

        // 反向滚动应从当前实际位置折返，而不是继续叠加到旧目标 300
        XCTAssertTrue(physics.applyWheelDelta(1, isFlipped: true, currentOriginY: mid.y, minY: 0, maxY: 600))
        XCTAssertEqual(physics.targetY, mid.y - 40, accuracy: 0.001)
    }

    func testBoundaryClampingAndOutOfRangeScrollDoNotStartAnimation() {
        var physics = SmoothScrollPhysics(stepPerLine: 40, responseRate: 16, snapThreshold: 0.35)

        // 已在底部继续向下滚应直接返回 false
        XCTAssertFalse(physics.applyWheelDelta(-1, isFlipped: true, currentOriginY: 500, minY: 0, maxY: 500))
        XCTAssertFalse(physics.isActive)

        // 接近底部滚动应钳制到 maxY
        XCTAssertTrue(physics.applyWheelDelta(-3, isFlipped: true, currentOriginY: 480, minY: 0, maxY: 500))
        XCTAssertEqual(physics.targetY, 500, accuracy: 0.001)

        // 不可滚内容直接返回 false
        XCTAssertFalse(physics.applyWheelDelta(-1, isFlipped: true, currentOriginY: 0, minY: 0, maxY: 0))
    }

    func testExternalOriginChangeResyncsBaseline() {
        var physics = SmoothScrollPhysics(stepPerLine: 40, responseRate: 16, snapThreshold: 0.35)

        XCTAssertTrue(physics.applyWheelDelta(-2, isFlipped: true, currentOriginY: 0, minY: 0, maxY: 1000))
        XCTAssertEqual(physics.targetY, 80, accuracy: 0.001)

        // 用户拖动滚动条至 400 后再滚一下，应从 400 重新出发
        XCTAssertTrue(physics.applyWheelDelta(-1, isFlipped: true, currentOriginY: 400, minY: 0, maxY: 1000))
        XCTAssertEqual(physics.currentY, 400, accuracy: 0.001)
        XCTAssertEqual(physics.targetY, 440, accuracy: 0.001)
    }

    func testConvergenceIsFrameRateIndependentBetween60HzAnd120Hz() {
        var p60 = SmoothScrollPhysics(stepPerLine: 40, responseRate: 16, snapThreshold: 0.35)
        var p120 = SmoothScrollPhysics(stepPerLine: 40, responseRate: 16, snapThreshold: 0.35)

        _ = p60.applyWheelDelta(-4, isFlipped: true, currentOriginY: 0, minY: 0, maxY: 600)
        _ = p120.applyWheelDelta(-4, isFlipped: true, currentOriginY: 0, minY: 0, maxY: 600)

        for _ in 0..<12 {
            _ = p60.step(dt: 1.0 / 60.0, minY: 0, maxY: 600)
        }
        for _ in 0..<24 {
            _ = p120.step(dt: 1.0 / 120.0, minY: 0, maxY: 600)
        }
        XCTAssertEqual(p60.currentY, p120.currentY, accuracy: 0.001)
    }

    func testNonFlippedCoordinateDirectionMatchesAppKitConvention() {
        var physics = SmoothScrollPhysics(stepPerLine: 40, responseRate: 16, snapThreshold: 0.35)

        // 非 flipped 坐标系中向下滚（负数 scrollingDeltaY）应减小 origin.y
        XCTAssertTrue(physics.applyWheelDelta(-1, isFlipped: false, currentOriginY: 200, minY: 0, maxY: 500))
        XCTAssertEqual(physics.targetY, 160, accuracy: 0.001)

        XCTAssertTrue(physics.applyWheelDelta(2, isFlipped: false, currentOriginY: 160, minY: 0, maxY: 500))
        XCTAssertEqual(physics.targetY, 240, accuracy: 0.001)
    }
}
