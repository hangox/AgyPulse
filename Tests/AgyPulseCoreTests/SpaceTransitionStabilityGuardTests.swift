import CoreGraphics
import XCTest
@testable import AgyPulseCore

final class SpaceTransitionStabilityGuardTests: XCTestCase {
    private let singleScreen = CGRect(x: 0, y: 0, width: 2560, height: 1440)
    private let multiScreens = [
        CGRect(x: 0, y: 0, width: 1920, height: 1080),
        CGRect(x: 1920, y: 0, width: 1920, height: 1080),
        CGRect(x: -2560, y: 0, width: 2560, height: 1440),
    ]

    func testTrackedWindowStateHidesOverlayDuringSpaceTransition() {
        let suppressed = TrackedWindowState(
            isAntigravityActive: true,
            hostWindowID: 121_122,
            hostFrameCocoa: CGRect(x: 0, y: 0, width: 2560, height: 1410),
            windowTitle: "Antigravity",
            isAccessibilityTrusted: true,
            isSpaceTransitionActive: true
        )
        XCTAssertFalse(suppressed.shouldShowOverlay)
    }

    func testSingleScreenCoverageRatioDetectsHalfOffScreenAndMultiScreenSeamSliding() {
        let halfLeftWindow = CGRect(x: -1130, y: 0, width: 2560, height: 1410)
        let leftRatio = SpaceTransitionStabilityGuard.bestSingleScreenCoverageRatio(
            windowFrame: halfLeftWindow,
            screenFrames: [singleScreen]
        )
        XCTAssertLessThan(leftRatio, SpaceTransitionStabilityGuard.minInScreenCoverageRatio)

        let farLeftWindow = CGRect(x: -1730, y: 0, width: 2560, height: 1410)
        let farRatio = SpaceTransitionStabilityGuard.bestSingleScreenCoverageRatio(
            windowFrame: farLeftWindow,
            screenFrames: [singleScreen]
        )
        XCTAssertLessThan(farRatio, 0.40)

        // 三屏并排时横跨 ASUS(0..1920) 与 DELL(1920..3840) 缝隙滑行，单屏覆盖占比必须小于 85%
        let seamSlidingWindow = CGRect(x: 900, y: 0, width: 1920, height: 1050)
        let seamRatio = SpaceTransitionStabilityGuard.bestSingleScreenCoverageRatio(
            windowFrame: seamSlidingWindow,
            screenFrames: multiScreens
        )
        XCTAssertLessThan(seamRatio, SpaceTransitionStabilityGuard.minInScreenCoverageRatio)
        XCTAssertGreaterThan(seamRatio, 0.50)
    }

    func testReappearanceAtHalfOffScreenCoordsSuppressesUntilSettledInsideScreen() {
        var guardState = SpaceTransitionStabilityGuard()
        let ms: UInt64 = 1_000_000
        let t0: UInt64 = 10_000 * ms

        // 第一帧从不可见重现，抓到 -1730 半截离屏坐标 -> 抑制
        let d1 = guardState.evaluate(makeInput(
            frame: CGRect(x: -1730, y: 0, width: 2560, height: 1410),
            wasShowing: false,
            nowNs: t0
        ))
        guard case .suppress = d1 else { return XCTFail("首帧重现应进入稳态抑制") }

        // 70ms 后还在滑行到 -1130 -> 抑制
        let d2 = guardState.evaluate(makeInput(
            frame: CGRect(x: -1130, y: 0, width: 2560, height: 1410),
            wasShowing: false,
            nowNs: t0 + 70 * ms
        ))
        guard case .suppress = d2 else { return XCTFail("滑行途中坐标变化应继续抑制") }

        // 140ms 到位 (0, 0) 刚落位尚未满 90ms 静止窗口 -> 抑制
        let d3 = guardState.evaluate(makeInput(
            frame: CGRect(x: 0, y: 0, width: 2560, height: 1410),
            wasShowing: false,
            nowNs: t0 + 140 * ms
        ))
        guard case .suppress = d3 else { return XCTFail("刚落位尚未静止满 90ms 应继续抑制") }

        // 200ms（静止仅 60ms < 90ms）-> 仍抑制
        let d4 = guardState.evaluate(makeInput(
            frame: CGRect(x: 0, y: 0, width: 2560, height: 1410),
            wasShowing: false,
            nowNs: t0 + 200 * ms
        ))
        guard case .suppress = d4 else { return XCTFail("静止未满 90ms 不应提前放行") }

        // 235ms（静止 95ms >= 90ms）-> 放行
        let d5 = guardState.evaluate(makeInput(
            frame: CGRect(x: 0, y: 0, width: 2560, height: 1410),
            wasShowing: false,
            nowNs: t0 + 235 * ms
        ))
        XCTAssertEqual(d5, .allow)
        XCTAssertFalse(guardState.isSuppressing)
    }

    func testBeginSpaceTransitionHoldsMinCooldownEvenWhenFrameUnchanged() {
        var guardState = SpaceTransitionStabilityGuard()
        let ms: UInt64 = 1_000_000
        let t0: UInt64 = 20_000 * ms

        guardState.beginSpaceTransition(nowNs: t0)
        XCTAssertTrue(guardState.isSuppressing)

        // 120ms 仍在 320ms 最小冷却期内，哪怕抓到完整坐标也继续抑制
        let d1 = guardState.evaluate(makeInput(
            frame: CGRect(x: 0, y: 0, width: 2560, height: 1410),
            wasShowing: false,
            nowNs: t0 + 120 * ms
        ))
        guard case .suppress = d1 else { return XCTFail("冷却期内不得放行") }

        // 260ms 仍在冷却期内，持续稳定采样
        let d2 = guardState.evaluate(makeInput(
            frame: CGRect(x: 0, y: 0, width: 2560, height: 1410),
            wasShowing: false,
            nowNs: t0 + 260 * ms
        ))
        guard case .suppress = d2 else { return XCTFail("冷却期内不得提前放行") }

        // 330ms 冷却期结束且已连续静止 (330-120=210ms >= 90ms)，立即放行
        let d3 = guardState.evaluate(makeInput(
            frame: CGRect(x: 0, y: 0, width: 2560, height: 1410),
            wasShowing: false,
            nowNs: t0 + 330 * ms
        ))
        XCTAssertEqual(d3, .allow)
    }

    func testNonDragOffScreenSlideSuppressesWhileMouseDragCrossScreenAllowsImmediately() {
        var guardState = SpaceTransitionStabilityGuard()
        let ms: UInt64 = 1_000_000
        let t0: UInt64 = 30_000 * ms

        // 同 Space 已可见态正常切焦点：零延迟放行
        let steady = guardState.evaluate(makeInput(
            frame: CGRect(x: 0, y: 0, width: 2560, height: 1410),
            wasShowing: true,
            nowNs: t0
        ))
        XCTAssertEqual(steady, .allow)

        // 按住左键拖拽跨屏时不误杀隐藏
        let dragging = guardState.evaluate(makeInput(
            frame: CGRect(x: 900, y: 0, width: 1920, height: 1050),
            screens: multiScreens,
            wasShowing: true,
            isMouseDown: true,
            nowNs: t0 + 40 * ms
        ))
        XCTAssertEqual(dragging, .allow)

        // 未按鼠标左键却突然半截滑出屏幕（Ctrl+左/右离开首帧）-> 立即抑制
        let slideOut = guardState.evaluate(makeInput(
            frame: CGRect(x: 1100, y: 0, width: 2560, height: 1410),
            wasShowing: true,
            isMouseDown: false,
            nowNs: t0 + 100 * ms
        ))
        guard case .suppress = slideOut else { return XCTFail("非拖窗下大幅离屏应立即抑制") }
    }

    func testDeliberatePartialOffScreenAndContinuousJitterSafetyFallbacksAllowDisplay() {
        var guardState = SpaceTransitionStabilityGuard()
        let ms: UInt64 = 1_000_000
        let t0: UInt64 = 40_000 * ms
        let edgeWindow = CGRect(x: 960, y: 0, width: 1920, height: 1050)

        // 用户刻意将非全屏窗停在跨屏正中（覆盖率 50% < 85%）：静止未满 240ms 抑制，满 240ms 自动放行
        _ = guardState.evaluate(makeInput(frame: edgeWindow, screens: multiScreens, wasShowing: false, nowNs: t0))
        let mid = guardState.evaluate(makeInput(frame: edgeWindow, screens: multiScreens, wasShowing: false, nowNs: t0 + 180 * ms))
        guard case .suppress = mid else { return XCTFail("部分越界静止未满 240ms 应暂抑制") }
        let settled = guardState.evaluate(makeInput(frame: edgeWindow, screens: multiScreens, wasShowing: false, nowNs: t0 + 250 * ms))
        XCTAssertEqual(settled, .allow)

        // 极端连续微幅抖动到达 1.2s 硬上限（第 12 步，累计 1200ms）后强制放行，绝不永久隐身
        guardState.beginSpaceTransition(nowNs: t0 + 1_000 * ms)
        var xOffset: CGFloat = 10
        var lastDecision: HostWindowStabilityDecision = .allow
        for step in 1...12 {
            xOffset += 5
            lastDecision = guardState.evaluate(makeInput(
                frame: CGRect(x: xOffset, y: 0, width: 2560, height: 1410),
                wasShowing: false,
                nowNs: t0 + (1_000 + UInt64(step) * 100) * ms
            ))
        }
        XCTAssertEqual(lastDecision, .allow)
    }

    func testLateActiveSpaceDidChangeNotificationDoesNotFlickerSettledOverlay() {
        var guardState = SpaceTransitionStabilityGuard()
        let ms: UInt64 = 1_000_000
        let t0: UInt64 = 50_000 * ms
        let settledFrame = CGRect(x: 0, y: 0, width: 2560, height: 1410)

        // 先模拟从其他 Space 切回：半路重现 -> 到位 -> 静止满 90ms 放行
        _ = guardState.evaluate(makeInput(frame: CGRect(x: -1100, y: 0, width: 2560, height: 1410), wasShowing: false, nowNs: t0))
        _ = guardState.evaluate(makeInput(frame: settledFrame, wasShowing: false, nowNs: t0 + 70 * ms))
        let allowDecision = guardState.evaluate(makeInput(frame: settledFrame, wasShowing: false, nowNs: t0 + 165 * ms))
        XCTAssertEqual(allowDecision, .allow)
        XCTAssertFalse(guardState.isSuppressing)

        // 100ms 后才到达系统的迟到 activeSpaceDidChangeNotification，仍是同一窗口且静止在单屏内 -> 不得打灭
        let lateNotif = guardState.evaluateSpaceDidChangeNotification(
            makeInput(frame: settledFrame, wasShowing: true, nowNs: t0 + 265 * ms)
        )
        XCTAssertEqual(lateNotif, .allow)
        XCTAssertFalse(guardState.isSuppressing)
    }

    func testSpaceDidChangeNotificationDuringPendingSettlePreservesElapsedHoldAndSuppressesOnRealSwitch() {
        var guardState = SpaceTransitionStabilityGuard()
        let ms: UInt64 = 1_000_000
        let t0: UInt64 = 60_000 * ms
        let settledFrame = CGRect(x: 0, y: 0, width: 2560, height: 1410)

        // 抑制期内宿主已落位静止 50ms，此时收到 Space 通知不得重开 320ms 冷却，再等剩余 ~45ms 即放行
        _ = guardState.evaluate(makeInput(frame: settledFrame, wasShowing: false, nowNs: t0))
        let mid = guardState.evaluateSpaceDidChangeNotification(
            makeInput(frame: settledFrame, wasShowing: false, nowNs: t0 + 50 * ms)
        )
        guard case .suppress = mid else { return XCTFail("未满 90ms 应继续等待剩余时间") }
        let released = guardState.evaluate(makeInput(frame: settledFrame, wasShowing: false, nowNs: t0 + 95 * ms))
        XCTAssertEqual(released, .allow)

        // 真实切走（宿主不可见）、切去另一个宿主窗口或半截离屏时，必须立刻进入抑制
        let switchedAway = guardState.evaluateSpaceDidChangeNotification(
            makeInput(windowID: nil, frame: nil, wasShowing: true, nowNs: t0 + 300 * ms)
        )
        guard case .suppress = switchedAway else { return XCTFail("切去无宿主 Space 应立刻抑制") }
        XCTAssertTrue(guardState.isSuppressing)

        _ = guardState.evaluate(makeInput(windowID: 121_122, frame: settledFrame, wasShowing: false, nowNs: t0 + 700 * ms))
        _ = guardState.evaluate(makeInput(windowID: 121_122, frame: settledFrame, wasShowing: false, nowNs: t0 + 800 * ms))
        let switchedWindow = guardState.evaluateSpaceDidChangeNotification(
            makeInput(windowID: 999_001, frame: settledFrame, wasShowing: true, nowNs: t0 + 900 * ms)
        )
        guard case .suppress = switchedWindow else { return XCTFail("切换到另一个宿主窗口应立刻抑制") }
    }

    func testSettledPartiallyOffScreenWindowDoesNotReEnterSuppressionLoop() {
        var guardState = SpaceTransitionStabilityGuard()
        let t0: UInt64 = 70_000_000_000, ms: UInt64 = 1_000_000
        let offScreen = CGRect(x: -196, y: -255, width: 1920, height: 1003)

        let cov = SpaceTransitionStabilityGuard.bestSingleScreenCoverageRatio(
            windowFrame: offScreen, screenFrames: multiScreens
        )
        XCTAssertLessThan(cov, SpaceTransitionStabilityGuard.minInScreenCoverageRatio)
        let d0 = guardState.evaluate(makeInput(frame: offScreen, screens: multiScreens, wasShowing: false, nowNs: t0))
        guard case .suppress = d0 else { return XCTFail("首次重现应进入抑制") }
        let d1 = guardState.evaluate(makeInput(frame: offScreen, screens: multiScreens, wasShowing: false, nowNs: t0 + 260 * ms))
        XCTAssertEqual(d1, .allow)
        XCTAssertFalse(guardState.isSuppressing)

        for step in 1...5 {
            let now = t0 + (260 + UInt64(step) * 500) * ms
            XCTAssertEqual(guardState.evaluate(makeInput(frame: offScreen, screens: multiScreens, wasShowing: true, nowNs: now)), .allow)
            XCTAssertFalse(guardState.isSuppressing)
        }

        let moved = CGRect(x: -900, y: -255, width: 1920, height: 1003)
        let slideAway = guardState.evaluate(makeInput(frame: moved, screens: multiScreens, wasShowing: true, nowNs: t0 + 3_500 * ms))
        guard case .suppress = slideAway else { return XCTFail("未拖窗却大幅滑走时仍须立刻抑制") }
        XCTAssertTrue(guardState.isSuppressing)
    }

    func testMouseDragReleaseAtPartiallyOffScreenPositionDoesNotFlicker() {
        var guardState = SpaceTransitionStabilityGuard()
        let t0: UInt64 = 80_000_000_000, ms: UInt64 = 1_000_000
        let offScreen = CGRect(x: -196, y: -255, width: 1920, height: 1003)

        let drag = guardState.evaluate(makeInput(frame: offScreen, screens: multiScreens, wasShowing: true, isMouseDown: true, nowNs: t0))
        XCTAssertEqual(drag, .allow)
        XCTAssertFalse(guardState.isSuppressing)

        let releaseFrames = [
            offScreen, CGRect(x: -195.5, y: -255, width: 1920, height: 1003), CGRect(x: -196, y: -254.5, width: 1920, height: 1003),
        ]
        for (idx, frame) in releaseFrames.enumerated() {
            let now = t0 + UInt64(idx + 1) * 500 * ms
            XCTAssertEqual(guardState.evaluate(makeInput(frame: frame, screens: multiScreens, wasShowing: true, nowNs: now)), .allow)
            XCTAssertFalse(guardState.isSuppressing)
        }
    }

    private func makeInput(
        windowID: Int? = 121_122,
        frame: CGRect?,
        screens: [CGRect]? = nil,
        wasShowing: Bool,
        isMouseDown: Bool = false,
        nowNs: UInt64
    ) -> HostWindowStabilityInput {
        HostWindowStabilityInput(
            snapshotWindowID: windowID,
            snapshotFrameCocoa: frame,
            screenFramesCocoa: screens ?? [singleScreen],
            wasOverlayShowingHost: wasShowing,
            isLeftMouseButtonPressed: isMouseDown,
            nowNs: nowNs
        )
    }
}
