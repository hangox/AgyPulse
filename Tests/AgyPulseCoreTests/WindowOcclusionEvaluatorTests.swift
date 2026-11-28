import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// 宿主窗口前层遮挡判定器单元测试（覆盖正常前台、置顶浮窗遮挡、分屏不遮挡、自身设置窗、30pt 辅助条与离屏）
final class WindowOcclusionEvaluatorTests: XCTestCase {
    private let hostPID: Int32 = 7878
    private let hostWindowID = 78903
    private let selfPID: Int32 = 9001
    private let companionWindowID = 93157
    private let anchorRect = CGRect(x: 2498, y: 1378, width: 42, height: 42)
    private let hostEntry = ScreenWindowEntry(
        windowID: 78903,
        ownerPID: 7878,
        ownerName: "Antigravity",
        layer: 0,
        alpha: 1.0,
        boundsQuartz: CGRect(x: 0, y: 30, width: 2560, height: 1410)
    )

    private var defaultContext: WindowOcclusionContext {
        WindowOcclusionContext(
            hostWindowID: hostWindowID,
            hostPID: hostPID,
            selfPID: selfPID,
            selfCompanionWindowID: companionWindowID
        )
    }

    func testUnoccludedHostWithSystemOverlaysAndSelfCompanion() {
        let windows: [ScreenWindowEntry] = [
            ScreenWindowEntry(
                windowID: 62, ownerPID: 1111, ownerName: "MonitorControl", layer: 1000, alpha: 0.01,
                boundsQuartz: CGRect(x: 2498, y: 1378, width: 50, height: 50)
            ),
            makeEntry(id: 92342, pid: 427, name: "Window Server", layer: 24, bounds: CGRect(x: 0, y: 0, width: 2560, height: 1440)),
            makeEntry(
                id: companionWindowID, pid: selfPID, name: "AgyPulse", layer: 3,
                bounds: CGRect(x: 2100, y: 820, width: 440, height: 600)
            ),
            hostEntry,
        ]
        XCTAssertFalse(WindowOcclusionEvaluator.isTargetOccluded(
            anchorRectQuartz: anchorRect, context: defaultContext, windowsFrontToBack: windows
        ))
    }

    func testOccludedByFrontNormalWindowAndFloatingWindow() {
        let normalFront = makeEntry(id: 91526, pid: 12586, name: "ChatGPT", bounds: CGRect(x: 1800, y: 800, width: 760, height: 640))
        XCTAssertTrue(WindowOcclusionEvaluator.isTargetOccluded(
            anchorRectQuartz: anchorRect, context: defaultContext, windowsFrontToBack: [normalFront, hostEntry]
        ))

        let floatingFront = makeEntry(
            id: 88001, pid: 3200, name: "PiPPlayer", layer: 3,
            bounds: CGRect(x: 2400, y: 1300, width: 200, height: 140)
        )
        XCTAssertTrue(WindowOcclusionEvaluator.isTargetOccluded(
            anchorRectQuartz: anchorRect, context: defaultContext, windowsFrontToBack: [floatingFront, hostEntry]
        ))
    }

    func testFrontWindowInOtherHalfOrTinyEdgeGrazeDoesNotOcclude() {
        let leftSplitWindow = makeEntry(id: 21526, pid: 5189, name: "iTerm2", bounds: CGRect(x: 0, y: 30, width: 1280, height: 1410))
        // 仅擦到右下角边缘 8px 宽（面积占比约 19% < 25%，且未包含中心点）
        let slightGrazeWindow = makeEntry(id: 21527, pid: 5189, name: "Notes", bounds: CGRect(x: 2200, y: 1200, width: 306, height: 220))
        XCTAssertFalse(WindowOcclusionEvaluator.isTargetOccluded(
            anchorRectQuartz: anchorRect, context: defaultContext, windowsFrontToBack: [leftSplitWindow, slightGrazeWindow, hostEntry]
        ))
    }

    func testSelfSettingsWindowOccludesOnlyWhenOverlappingAnchor() {
        let overlappingSettings = makeEntry(
            id: 93200, pid: selfPID, name: "AgyPulse",
            bounds: CGRect(x: 2200, y: 950, width: 460, height: 540)
        )
        XCTAssertTrue(WindowOcclusionEvaluator.isTargetOccluded(
            anchorRectQuartz: anchorRect, context: defaultContext, windowsFrontToBack: [overlappingSettings, hostEntry]
        ))

        let centeredSettings = makeEntry(
            id: 93200, pid: selfPID, name: "AgyPulse",
            bounds: CGRect(x: 1050, y: 450, width: 460, height: 540)
        )
        XCTAssertFalse(WindowOcclusionEvaluator.isTargetOccluded(
            anchorRectQuartz: anchorRect, context: defaultContext, windowsFrontToBack: [centeredSettings, hostEntry]
        ))
    }

    func testSameAppTopStripIgnoredButSameAppLargeModalOccludes() {
        let electronTopStrip = makeEntry(id: 92475, pid: hostPID, name: "Antigravity", bounds: CGRect(x: 0, y: 0, width: 2560, height: 30))
        let stripCoveredAnchor = CGRect(x: 2498, y: 12, width: 42, height: 42)
        XCTAssertFalse(WindowOcclusionEvaluator.isTargetOccluded(
            anchorRectQuartz: stripCoveredAnchor, context: defaultContext, windowsFrontToBack: [electronTopStrip, hostEntry]
        ))

        let hostOtherLargeWindow = makeEntry(
            id: 79000, pid: hostPID, name: "Antigravity",
            bounds: CGRect(x: 1800, y: 700, width: 800, height: 740)
        )
        XCTAssertTrue(WindowOcclusionEvaluator.isTargetOccluded(
            anchorRectQuartz: anchorRect, context: defaultContext, windowsFrontToBack: [hostOtherLargeWindow, hostEntry]
        ))
    }

    func testStatusBarRectOccludedByExternalFrontWindowWhileDropletRemainsUnoccluded() {
        let statusBarRect = CGRect(x: 693, y: 884, width: 784, height: 34)
        let dropletEntry = makeEntry(
            id: companionWindowID, pid: selfPID, name: "AgyPulse", layer: 0,
            bounds: CGRect(x: 1459, y: 135, width: 440, height: 857)
        )
        let statusBarEntry = makeEntry(
            id: 69068, pid: selfPID, name: "AgyPulse", layer: 0,
            bounds: CGRect(x: 693, y: 884, width: 784, height: 54)
        )
        let popoFront = makeEntry(
            id: 39577, pid: 4100, name: "网易POPO",
            bounds: CGRect(x: 0, y: 73, width: 1400, height: 980)
        )
        let context = WindowOcclusionContext(
            hostWindowID: hostWindowID,
            hostPID: hostPID,
            selfPID: selfPID,
            selfCompanionWindowID: companionWindowID,
            additionalCompanionWindowIDs: [statusBarEntry.windowID]
        )

        XCTAssertTrue(WindowOcclusionEvaluator.isTargetOccluded(
            anchorRectQuartz: statusBarRect,
            context: context,
            windowsFrontToBack: [statusBarEntry, dropletEntry, popoFront, hostEntry],
            minOverlapRatio: 0.15
        ))
        XCTAssertFalse(WindowOcclusionEvaluator.isTargetOccluded(
            anchorRectQuartz: anchorRect,
            context: context,
            windowsFrontToBack: [statusBarEntry, dropletEntry, popoFront, hostEntry]
        ))
        XCTAssertFalse(WindowOcclusionEvaluator.isTargetOccluded(
            anchorRectQuartz: statusBarRect,
            context: context,
            windowsFrontToBack: [statusBarEntry, dropletEntry, hostEntry, popoFront],
            minOverlapRatio: 0.15
        ))
    }

    func testMissingOrOffscreenHostWindowCountsAsOccluded() {
        let missingContext = WindowOcclusionContext(
            hostWindowID: nil,
            hostPID: hostPID,
            selfPID: selfPID,
            selfCompanionWindowID: companionWindowID
        )
        XCTAssertTrue(
            WindowOcclusionEvaluator.isTargetOccluded(
                anchorRectQuartz: anchorRect,
                context: missingContext,
                windowsFrontToBack: [hostEntry]
            )
        )

        let offscreenContext = WindowOcclusionContext(
            hostWindowID: 99999,
            hostPID: hostPID,
            selfPID: selfPID,
            selfCompanionWindowID: companionWindowID
        )
        XCTAssertTrue(
            WindowOcclusionEvaluator.isTargetOccluded(
                anchorRectQuartz: anchorRect,
                context: offscreenContext,
                windowsFrontToBack: [hostEntry]
            )
        )
    }
}

private extension WindowOcclusionEvaluatorTests {
    func makeEntry(
        id: Int,
        pid: Int32 = 6000,
        name: String = "Google Chrome",
        layer: Int = 0,
        bounds: CGRect
    ) -> ScreenWindowEntry {
        ScreenWindowEntry(windowID: id, ownerPID: pid, ownerName: name, layer: layer, alpha: 1.0, boundsQuartz: bounds)
    }
}

extension WindowOcclusionEvaluatorTests {
    func testTrackedWindowStateVisibilityMultiMonitorAndFloatMode() {
        let sampleFrame = CGRect(x: 100, y: 100, width: 1200, height: 800)

        let multiMonitorInactiveVisible = TrackedWindowState(
            isAntigravityActive: false,
            hostWindowID: hostWindowID,
            hostFrameCocoa: sampleFrame,
            windowTitle: "AgyPulse",
            isAccessibilityTrusted: false,
            isOverrideAlwaysShow: false,
            isOccludedByFrontWindow: false,
            isSettingsPreviewActive: false
        )
        XCTAssertTrue(multiMonitorInactiveVisible.isHostWindowOnScreen)
        XCTAssertTrue(multiMonitorInactiveVisible.shouldShowOverlay)
        XCTAssertFalse(multiMonitorInactiveVisible.shouldFloatAboveAllWindows)

        let occludedSameMonitorStillAttached = TrackedWindowState(
            isAntigravityActive: false,
            hostWindowID: hostWindowID,
            hostFrameCocoa: sampleFrame,
            windowTitle: "AgyPulse",
            isAccessibilityTrusted: false,
            isOverrideAlwaysShow: false,
            isOccludedByFrontWindow: true,
            isSettingsPreviewActive: false
        )
        XCTAssertTrue(occludedSameMonitorStillAttached.shouldShowOverlay)

        let offscreenOrMinimizedHidden = TrackedWindowState(
            isAntigravityActive: false,
            hostWindowID: nil,
            hostFrameCocoa: sampleFrame,
            windowTitle: "AgyPulse",
            isAccessibilityTrusted: false,
            isOverrideAlwaysShow: false,
            isOccludedByFrontWindow: false,
            isSettingsPreviewActive: true
        )
        XCTAssertFalse(offscreenOrMinimizedHidden.isHostWindowOnScreen)
        XCTAssertFalse(offscreenOrMinimizedHidden.shouldShowOverlay)

        let floatingOverrideState = TrackedWindowState(
            isAntigravityActive: false,
            hostWindowID: hostWindowID,
            hostFrameCocoa: sampleFrame,
            windowTitle: "AgyPulse",
            isAccessibilityTrusted: false,
            isOverrideAlwaysShow: true,
            isOccludedByFrontWindow: false,
            isSettingsPreviewActive: false
        )
        XCTAssertTrue(floatingOverrideState.shouldShowOverlay)
        XCTAssertTrue(floatingOverrideState.shouldFloatAboveAllWindows)
        XCTAssertEqual(floatingOverrideState.companionElevationMode, .floatingGlobal)
    }

    func testCompanionElevationModeTransitions() {
        let sampleFrame = CGRect(x: 100, y: 100, width: 1200, height: 800)

        let activeHostClear = TrackedWindowState(
            isAntigravityActive: true,
            hostWindowID: hostWindowID,
            hostFrameCocoa: sampleFrame,
            windowTitle: "AgyPulse",
            isAccessibilityTrusted: true,
            isOverrideAlwaysShow: false,
            isOccludedByFrontWindow: false
        )
        XCTAssertEqual(activeHostClear.companionElevationMode, .elevatedAboveActiveHost)

        let activeHostOccludedByDialog = TrackedWindowState(
            isAntigravityActive: true,
            hostWindowID: hostWindowID,
            hostFrameCocoa: sampleFrame,
            windowTitle: "AgyPulse",
            isAccessibilityTrusted: true,
            isOverrideAlwaysShow: false,
            isOccludedByFrontWindow: true
        )
        XCTAssertEqual(activeHostOccludedByDialog.companionElevationMode, .attachedNormal)

        let inactiveHost = TrackedWindowState(
            isAntigravityActive: false,
            hostWindowID: hostWindowID,
            hostFrameCocoa: sampleFrame,
            windowTitle: "AgyPulse",
            isAccessibilityTrusted: true,
            isOverrideAlwaysShow: false,
            isOccludedByFrontWindow: false
        )
        XCTAssertEqual(inactiveHost.companionElevationMode, .attachedNormal)

        let alwaysShowOverride = TrackedWindowState(
            isAntigravityActive: true,
            hostWindowID: hostWindowID,
            hostFrameCocoa: sampleFrame,
            windowTitle: "AgyPulse",
            isAccessibilityTrusted: true,
            isOverrideAlwaysShow: true,
            isOccludedByFrontWindow: true
        )
        XCTAssertEqual(alwaysShowOverride.companionElevationMode, .floatingGlobal)
    }
    func testShouldReorderCompanionAboveHost() {
        let companion = makeEntry(
            id: companionWindowID, pid: selfPID, name: "AgyPulse",
            bounds: CGRect(x: 2100, y: 820, width: 440, height: 600)
        )
        let chrome = makeEntry(id: 88010, bounds: CGRect(x: 200, y: 100, width: 1200, height: 900))
        let strip = makeEntry(id: 92475, pid: hostPID, name: "Antigravity", bounds: CGRect(x: 0, y: 0, width: 2560, height: 30))
        let hud = makeEntry(id: 99001, pid: 427, name: "Window Server", layer: 24, bounds: CGRect(x: 0, y: 0, width: 2560, height: 1440))

        XCTAssertFalse(WindowOcclusionEvaluator.shouldReorderCompanionAboveHost(
            context: defaultContext, windowsFrontToBack: [chrome, companion, strip, hud, hostEntry]
        ))
        XCTAssertTrue(WindowOcclusionEvaluator.shouldReorderCompanionAboveHost(
            context: defaultContext, windowsFrontToBack: [hostEntry, companion]
        ))
        XCTAssertTrue(WindowOcclusionEvaluator.shouldReorderCompanionAboveHost(
            context: defaultContext, windowsFrontToBack: [companion, chrome, hostEntry]
        ))
        XCTAssertTrue(WindowOcclusionEvaluator.shouldReorderCompanionAboveHost(
            context: defaultContext, windowsFrontToBack: [chrome, hostEntry]
        ))
        let offscreen = WindowOcclusionContext(
            hostWindowID: 99999, hostPID: hostPID, selfPID: selfPID, selfCompanionWindowID: companionWindowID
        )
        XCTAssertFalse(WindowOcclusionEvaluator.shouldReorderCompanionAboveHost(
            context: offscreen, windowsFrontToBack: [companion, hostEntry]
        ))
    }

    func testIsPointOccludedBeforeHost() {
        let companion = makeEntry(
            id: companionWindowID, pid: selfPID, name: "AgyPulse",
            bounds: CGRect(x: 2100, y: 820, width: 440, height: 600)
        )
        let chrome = makeEntry(id: 88010, bounds: CGRect(x: 2300, y: 1200, width: 300, height: 300))
        let dropletPoint = CGPoint(x: 2519, y: 1399)
        let uncoveredPoint = CGPoint(x: 2150, y: 900)

        XCTAssertTrue(WindowOcclusionEvaluator.isPointOccludedBeforeHost(
            pointQuartz: dropletPoint, context: defaultContext, windowsFrontToBack: [chrome, companion, hostEntry]
        ))
        XCTAssertFalse(WindowOcclusionEvaluator.isPointOccludedBeforeHost(
            pointQuartz: uncoveredPoint, context: defaultContext, windowsFrontToBack: [chrome, companion, hostEntry]
        ))
        XCTAssertFalse(WindowOcclusionEvaluator.isPointOccludedBeforeHost(
            pointQuartz: dropletPoint, context: defaultContext, windowsFrontToBack: [companion, hostEntry, chrome]
        ))
        let missing = WindowOcclusionContext(
            hostWindowID: nil, hostPID: hostPID, selfPID: selfPID, selfCompanionWindowID: companionWindowID
        )
        XCTAssertTrue(WindowOcclusionEvaluator.isPointOccludedBeforeHost(
            pointQuartz: dropletPoint, context: missing, windowsFrontToBack: [companion, hostEntry]
        ))
    }

    func testSelectPrimaryHostWindowPrefersLargestOverFrontDialog() {
        let dialog = makeEntry(
            id: 61438, pid: hostPID, name: "Antigravity",
            bounds: CGRect(x: 2439, y: 181, width: 881, height: 448)
        )
        let primaryMain = makeEntry(
            id: 54485, pid: hostPID, name: "Antigravity",
            bounds: CGRect(x: 1920, y: 30, width: 1920, height: 1050)
        )
        let otherAppHuge = makeEntry(
            id: 49962, pid: 53747, name: "Google Chrome",
            bounds: CGRect(x: 1920, y: 30, width: 2560, height: 1410)
        )
        let overlayLayer = makeEntry(
            id: 61499, pid: hostPID, name: "Antigravity", layer: 3,
            bounds: CGRect(x: 1920, y: 30, width: 2000, height: 1200)
        )
        let tinyHost = makeEntry(
            id: 61500, pid: hostPID, name: "Antigravity",
            bounds: CGRect(x: 0, y: 0, width: 120, height: 80)
        )

        let selected = WindowOcclusionEvaluator.selectPrimaryHostWindow(
            pid: hostPID,
            minWidth: 160,
            minHeight: 120,
            windowsFrontToBack: [overlayLayer, tinyHost, dialog, otherAppHuge, primaryMain]
        )
        XCTAssertEqual(selected?.windowID, 54485)

        let secondEqual = makeEntry(
            id: 54486, pid: hostPID, name: "Antigravity",
            bounds: CGRect(x: 0, y: 30, width: 1920, height: 1050)
        )
        let tieBreak = WindowOcclusionEvaluator.selectPrimaryHostWindow(
            pid: hostPID,
            minWidth: 160,
            minHeight: 120,
            windowsFrontToBack: [primaryMain, secondEqual]
        )
        XCTAssertEqual(tieBreak?.windowID, 54485)
    }
}
