import CoreGraphics
import XCTest
@testable import AgyPulseCore

final class SystemDesktopOverviewEvaluatorTests: XCTestCase {
    private let wmPID: Int32 = 775
    private let dockPID: Int32 = 60_494

    func testNormalDesktopWithWallpaperAndPeriodicDockLayer20ReturnsFalse() {
        let windows = [
            makeEntry(id: 25_946, pid: dockPID, owner: "程序坞", layer: 20, rect: CGRect(x: 0, y: 0, width: 2560, height: 1440)),
            makeEntry(
                id: 56_736,
                pid: wmPID,
                owner: "WindowManager",
                layer: -2_147_483_624,
                rect: CGRect(x: 0, y: 0, width: 2560, height: 1440)
            ),
            makeEntry(id: 93_297, pid: 83_710, owner: "Antigravity", layer: 0, rect: CGRect(x: 0, y: 30, width: 2560, height: 1410)),
        ]

        XCTAssertFalse(
            SystemDesktopOverviewEvaluator.isSystemDesktopOverviewActive(
                windowsFrontToBack: windows,
                windowManagerPIDs: [wmPID],
                dockPIDs: [dockPID]
            )
        )
    }

    func testMissionControlAndAppExposeLayersReturnTrue() {
        let missionControlWindows = [
            makeEntry(id: 110_965, pid: wmPID, owner: "WindowManager", layer: 19, rect: CGRect(x: 0, y: 0, width: 2560, height: 1440)),
        ]
        XCTAssertTrue(
            SystemDesktopOverviewEvaluator.isSystemDesktopOverviewActive(
                windowsFrontToBack: missionControlWindows,
                windowManagerPIDs: [wmPID],
                dockPIDs: [dockPID]
            )
        )

        let trailingSpacesBarOnly = [
            makeEntry(id: 110_970, pid: wmPID, owner: "WindowManager", layer: 14, rect: CGRect(x: 0, y: 0, width: 2560, height: 96)),
        ]
        XCTAssertTrue(
            SystemDesktopOverviewEvaluator.isSystemDesktopOverviewActive(
                windowsFrontToBack: trailingSpacesBarOnly,
                windowManagerPIDs: [wmPID],
                dockPIDs: [dockPID]
            )
        )
    }

    func testShowDesktopWindowManagerAndLegacyDockLayer18ReturnTrue() {
        let wmShowDesktop = [
            makeEntry(id: 110_977, pid: wmPID, owner: "WindowManager", layer: 18, rect: CGRect(x: 0, y: 0, width: 2560, height: 1440)),
        ]
        XCTAssertTrue(
            SystemDesktopOverviewEvaluator.isSystemDesktopOverviewActive(
                windowsFrontToBack: wmShowDesktop,
                windowManagerPIDs: [wmPID],
                dockPIDs: [dockPID]
            )
        )

        let legacyDockShowDesktop = [
            makeEntry(id: 3001, pid: dockPID, owner: "Dock", layer: 18, rect: CGRect(x: 0, y: 0, width: 1728, height: 1117)),
        ]
        XCTAssertTrue(
            SystemDesktopOverviewEvaluator.isSystemDesktopOverviewActive(
                windowsFrontToBack: legacyDockShowDesktop,
                windowManagerPIDs: [wmPID],
                dockPIDs: [dockPID]
            )
        )
    }

    func testTrackedWindowStateHidesOverlayDuringSystemOverviewEvenWhenAlwaysShowEnabled() {
        let hiddenState = TrackedWindowState(
            isAntigravityActive: true,
            hostWindowID: 93_297,
            hostFrameCocoa: CGRect(x: 0, y: 0, width: 2560, height: 1410),
            windowTitle: "Antigravity",
            isAccessibilityTrusted: true,
            isOverrideAlwaysShow: true,
            isSystemDesktopOverviewActive: true
        )
        XCTAssertFalse(hiddenState.shouldShowOverlay)

        let normalState = TrackedWindowState(
            isAntigravityActive: true,
            hostWindowID: 93_297,
            hostFrameCocoa: CGRect(x: 0, y: 0, width: 2560, height: 1410),
            windowTitle: "Antigravity",
            isAccessibilityTrusted: true,
            isOverrideAlwaysShow: true,
            isSystemDesktopOverviewActive: false
        )
        XCTAssertTrue(normalState.shouldShowOverlay)
    }

    private func makeEntry(
        id: Int,
        pid: Int32,
        owner: String,
        layer: Int,
        rect: CGRect,
        alpha: Double = 1.0
    ) -> ScreenWindowEntry {
        ScreenWindowEntry(
            windowID: id,
            ownerPID: pid,
            ownerName: owner,
            layer: layer,
            alpha: alpha,
            boundsQuartz: rect
        )
    }
}
