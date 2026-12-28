@testable import AgyPulse
import AppKit
import XCTest

@MainActor
final class PointerBurstTests: XCTestCase {
    func testGeometryBurstPreservesLeadingTrailingDragAndWindowSwitch() async throws {
        let gate = AXGeometryBurst()
        var seen: [Int] = []
        for _ in 0..<30 { gate.submit(windowID: 1, dragging: false) { seen.append(1) } }
        XCTAssertEqual(seen, [1])
        try await Task.sleep(for: .milliseconds(130))
        XCTAssertEqual(seen, [1, 1])
        gate.submit(windowID: 1, dragging: true) { seen.append(2) }
        gate.submit(windowID: 1, dragging: false) { seen.append(-1) }
        gate.submit(windowID: 2, dragging: false) { seen.append(3) }
        gate.submit(windowID: 2, dragging: false) { seen.append(-2) }
        gate.cancel()
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(seen, [1, 1, 2, 3])
    }

    func testBurstReadsOnlyLeadingAndLatestPoint() async throws {
        var point = CGPoint(x: -8, y: 9)
        var events: [CGPoint] = []
        let hub = OverlayPointerMonitor(observeSystemMotion: false) { point }
        let token = hub.observe(includingDrags: false) { events.append($0) }
        defer { hub.remove(token) }
        let start = CACurrentMediaTime()
        hub.handlePointerEvent(.mouseMoved, now: start)
        for index in 1...100 {
            point.x = CGFloat(index)
            hub.handlePointerEvent(.mouseMoved, now: start + 0.001)
        }
        XCTAssertEqual(events, [CGPoint(x: -8, y: 9)])
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(events, [CGPoint(x: -8, y: 9), point])
    }

    func testNativeMotionUsesLatestEventCoordinatesWithoutPolling() async throws {
        let hub = OverlayPointerMonitor(observeSystemMotion: false) {
            XCTFail("原生移动事件已有坐标，无需重新查询鼠标位置")
            return .zero
        }
        var received: [CGPoint] = []
        let token = hub.observe(includingDrags: false) { received.append($0) }
        defer { hub.remove(token) }
        let start = CACurrentMediaTime()
        let leftScreen = CGPoint(x: -120, y: 920)
        hub.handlePointerEvent(.mouseMoved, point: .zero, now: start)
        hub.handlePointerEvent(.mouseMoved, point: CGPoint(x: -3, y: 1), now: start + 0.001)
        hub.handlePointerEvent(.mouseMoved, point: leftScreen, now: start + 0.002)
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(received, [.zero, leftScreen])
    }

    func testDragAndUnsubscribeCancelTrailingMotion() async throws {
        let hub = OverlayPointerMonitor(observeSystemMotion: false) { .zero }
        var moves = 0
        var drags = 0
        let token = hub.observe(includingDrags: false) { _ in moves += 1 }
        let drag = hub.observeLeftMouseDragged { drags += 1 }
        defer { hub.remove(drag) }
        let start = CACurrentMediaTime()
        hub.handlePointerEvent(.mouseMoved, now: start)
        hub.handlePointerEvent(.mouseMoved, now: start + 0.001)
        hub.handlePointerEvent(.leftMouseDragged, now: start + 0.002)
        XCTAssertEqual(drags, 1)
        XCTAssertEqual(moves, 1)
        hub.handlePointerEvent(.mouseMoved, now: start + 0.003)
        hub.handlePointerEvent(.mouseMoved, now: start + 0.004)
        hub.remove(token)
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(moves, 2)
    }
}

extension PointerBurstTests {
    func testMotionSamplingPreservesTailPausesOnPressAndStopsOnRemoval() async {
        var point = CGPoint(x: 42, y: 8)
        var received: [CGPoint] = []
        let hub = OverlayPointerMonitor(observeSystemMotion: false) { point }
        let token = hub.observe(includingDrags: false) { received.append($0) }
        hub.beginMotion(at: .zero, now: 1)
        hub.beginMotion(at: .zero, now: 1.001)
        hub.sampleMotion(now: 1.009, pressed: false)
        hub.sampleMotion(now: 1.018, pressed: false)
        hub.sampleMotion(now: 1.27, pressed: false)
        XCTAssertEqual(received, [.zero, point])
        point.x = -12
        hub.sampleMotion(now: 1.29, pressed: false)
        XCTAssertEqual(received.count, 2)
        hub.beginMotion(at: point, now: 2)
        point.x = 7
        hub.sampleMotion(now: 2.01, pressed: true)
        hub.sampleMotion(now: 2.02, pressed: false)
        hub.sampleMotion(now: 2.30, pressed: false)
        XCTAssertEqual(received.count, 3)
        hub.beginMotion(at: point, now: 3)
        hub.remove(token)
        point.x = 8
        hub.sampleMotion(now: 3.01, pressed: false)
        XCTAssertEqual(received.count, 4)
    }

    func testPopupVisitsAreLocalToSingleQuery() async {
        let element = AXUIElementCreateApplication(getpid())
        var tree = ComposerGeometryProbe.PopupTree()
        XCTAssertTrue(tree.firstVisit(element))
        XCTAssertFalse(tree.firstVisit(element))
        var next = ComposerGeometryProbe.PopupTree()
        XCTAssertTrue(next.firstVisit(element))
    }
}

extension PointerBurstTests {
    func testAmbientFrameBatchesViewsAndHonorsCancellationDuringTick() async {
        let view = NSView()
        var ticks: [Int] = []
        var second: Timer?
        let first = OverlayRestPolicy.ambientTimer(for: view) { _ in
            ticks.append(1)
            second?.invalidate()
        }
        second = OverlayRestPolicy.ambientTimer(for: view) { _ in ticks.append(2) }
        let third = OverlayRestPolicy.ambientTimer(for: view) { _ in ticks.append(3) }
        OverlayRestPolicy.tickAmbientViews()
        XCTAssertEqual(ticks, [1, 3])
        first.invalidate()
        third.invalidate()
        OverlayRestPolicy.tickAmbientViews()
        XCTAssertEqual(ticks, [1, 3])
    }
}

extension PointerBurstTests {
    func testScrollBurstPreservesFirstTailWrapAndUnsubscribe() async {
        let hub = OverlayPointerMonitor(observeSystemMotion: false)
        var seen = 0
        let token = hub.observeScrollWheel { seen += 1 }
        hub.beginScroll(count: .max)
        hub.beginScroll(count: .max)
        XCTAssertEqual(seen, 1)
        hub.sampleScroll { 0 }
        XCTAssertEqual(seen, 2)
        var counts: [UInt32] = [0, 4]
        hub.sampleScroll { counts.removeFirst() }
        XCTAssertEqual(seen, 3)
        hub.sampleScroll { 4 }
        hub.sampleScroll { XCTFail("停表后不应继续读取计数器"); return 5 }
        hub.beginScroll(count: 6)
        hub.remove(token)
        hub.sampleScroll { XCTFail("最后一个订阅者移除后不应继续采样"); return 7 }
        XCTAssertEqual(seen, 4)
        XCTAssertEqual(hub.activeGlobalMonitorCount, 0)
    }
}

extension PointerBurstTests {
    func testStationaryGraceRetainsTapAcrossClicksAndDragThenStops() async {
        var point = CGPoint.zero
        let hub = OverlayPointerMonitor(observeSystemMotion: false) { point }
        var moves: [CGPoint] = []
        var dragCount = 0
        let token = hub.observe(includingDrags: false) { moves.append($0) }
        let drag = hub.observeLeftMouseDragged { dragCount += 1 }
        defer { hub.remove(token); hub.remove(drag) }
        let start = CACurrentMediaTime()
        hub.beginMotion(at: point, now: start)
        XCTAssertEqual(hub.samplingInterval, 1.0 / 120)
        hub.sampleMotion(now: start + 0.07, pressed: false)
        XCTAssertEqual(hub.samplingInterval, 1.0 / 60)
        hub.dispatchMouseDown(type: .leftMouseDown)
        point.x = 20
        hub.handlePointerEvent(.leftMouseDragged, point: point)
        hub.sampleMotion(now: start + 0.1, pressed: true)
        XCTAssertEqual(dragCount, 1)
        XCTAssertEqual(moves, [.zero])
        XCTAssertEqual(hub.samplingInterval, 1.0 / 60)
        hub.dispatchLeftMouseUp()
        XCTAssertEqual(hub.samplingInterval, 1.0 / 120)
        point.x = 23
        hub.sampleMotion(now: start + 0.15, pressed: false)
        XCTAssertEqual(moves, [.zero, point])
        hub.sampleMotion(now: start + 0.43, pressed: false)
        XCTAssertNil(hub.samplingInterval)
    }

    func testLateTailKeepsCurrentSamplingSessionAndLastRemovalStopsIt() async {
        var point = CGPoint.zero
        let hub = OverlayPointerMonitor(observeSystemMotion: false) { point }
        var received: [CGPoint] = []
        let token = hub.observe(includingDrags: false) { received.append($0) }
        hub.beginMotion(at: point, now: 0)
        hub.sampleMotion(now: 0.1, pressed: false)
        point.x = -123
        hub.sampleMotion(now: 0.26, pressed: false)
        XCTAssertEqual(received, [.zero, point])
        XCTAssertEqual(hub.samplingInterval, 1.0 / 120)
        hub.beginMotion(at: .zero, now: 0.28)
        XCTAssertEqual(received, [.zero, point])
        hub.remove(token)
        XCTAssertNil(hub.samplingInterval)
    }
}
