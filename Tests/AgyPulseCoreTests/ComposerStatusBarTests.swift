import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// 输入框顶部状态条几何跟随、偏好向后兼容、多伴随窗遮挡豁免与紧凑格式化单测
final class ComposerStatusBarTests: XCTestCase {
    private let hostFrame = CGRect(x: 0, y: 30, width: 2560, height: 1410)

    func testLayoutTracksComposerHeightGrowthAndShrink() throws {
        let compactComposer = CGRect(x: 1084, y: 54, width: 768, height: 82)
        let layout1 = try XCTUnwrap(
            ComposerStatusBarLayoutCalculator.solveLayout(
                composerFrameCocoa: compactComposer,
                hostFrameCocoa: hostFrame,
                visibleScreenFrame: hostFrame
            )
        )
        XCTAssertEqual(
            layout1.barFrameCocoa.minY,
            compactComposer.maxY + ComposerStatusBarLayoutCalculator.verticalGap,
            accuracy: 0.5
        )
        XCTAssertEqual(layout1.barFrameCocoa.height, 26, accuracy: 0.5)
        XCTAssertEqual(layout1.barFrameCocoa.width, 756, accuracy: 0.5)
        XCTAssertEqual(layout1.barFrameCocoa.midX, compactComposer.midX, accuracy: 0.5)

        let tallComposer = CGRect(x: 1084, y: 54, width: 768, height: 220)
        let layout2 = try XCTUnwrap(
            ComposerStatusBarLayoutCalculator.solveLayout(
                composerFrameCocoa: tallComposer,
                hostFrameCocoa: hostFrame,
                visibleScreenFrame: hostFrame
            )
        )
        XCTAssertEqual(layout2.barFrameCocoa.minY - layout1.barFrameCocoa.minY, 138, accuracy: 0.5)
        XCTAssertEqual(
            layout2.barFrameCocoa.minY,
            tallComposer.maxY + ComposerStatusBarLayoutCalculator.verticalGap,
            accuracy: 0.5
        )

        let layout3 = try XCTUnwrap(
            ComposerStatusBarLayoutCalculator.solveLayout(
                composerFrameCocoa: compactComposer,
                hostFrameCocoa: hostFrame,
                visibleScreenFrame: hostFrame
            )
        )
        XCTAssertEqual(layout3.barFrameCocoa, layout1.barFrameCocoa)
    }

    func testLayoutHandlesSidebarResizeNarrowHideAndTopChromeGuard() throws {
        let narrowComposer = CGRect(x: 1320, y: 54, width: 460, height: 82)
        let narrowLayout = try XCTUnwrap(
            ComposerStatusBarLayoutCalculator.solveLayout(
                composerFrameCocoa: narrowComposer,
                hostFrameCocoa: hostFrame,
                visibleScreenFrame: hostFrame
            )
        )
        XCTAssertEqual(narrowLayout.availableWidth, 448, accuracy: 0.5)
        XCTAssertEqual(narrowLayout.barFrameCocoa.midX, narrowComposer.midX, accuracy: 0.5)

        let tooNarrowComposer = CGRect(x: 1320, y: 54, width: 200, height: 82)
        XCTAssertNil(
            ComposerStatusBarLayoutCalculator.solveLayout(
                composerFrameCocoa: tooNarrowComposer,
                hostFrameCocoa: hostFrame,
                visibleScreenFrame: hostFrame
            )
        )

        let extremeTallComposer = CGRect(x: 1084, y: 54, width: 768, height: 1320)
        XCTAssertNil(
            ComposerStatusBarLayoutCalculator.solveLayout(
                composerFrameCocoa: extremeTallComposer,
                hostFrameCocoa: hostFrame,
                visibleScreenFrame: hostFrame
            )
        )
    }

    func testDropletPreferencesShowComposerStatusBarBackwardCompatibility() throws {
        let suiteName = "com.agypulse.composerbar.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = DropletPreferencesStore(userDefaults: defaults)
        XCTAssertTrue(store.load().showComposerStatusBar)

        var custom = DropletDisplayPreferences.defaultPreferences
        custom.showComposerStatusBar = false
        store.save(custom)
        XCTAssertFalse(store.load().showComposerStatusBar)

        let legacyJSON = """
        {"contrastMode":"auto","contextCapMode":"practical500k","showSpeedUnit":true}
        """
        defaults.set(Data(legacyJSON.utf8), forKey: DropletPreferencesStore.defaultStorageKey)
        XCTAssertTrue(store.load().showComposerStatusBar)
    }

    func testOcclusionEvaluatorIgnoresAdditionalCompanionWindowIDs() {
        let statusBarID = 94001
        let selfPID: Int32 = 9001
        let hostPID: Int32 = 7878
        let hostWindowID = 78903
        let companionID = 93157

        let context = WindowOcclusionContext(
            hostWindowID: hostWindowID,
            hostPID: hostPID,
            selfPID: selfPID,
            selfCompanionWindowID: companionID,
            additionalCompanionWindowIDs: [statusBarID]
        )
        let windows = [
            makeScreenWindow(id: companionID, pid: selfPID, layer: 1, bounds: CGRect(x: 2000, y: 800, width: 440, height: 600)),
            makeScreenWindow(id: statusBarID, pid: selfPID, layer: 0, bounds: CGRect(x: 1080, y: 1290, width: 780, height: 54)),
            makeScreenWindow(id: hostWindowID, pid: hostPID, layer: 0, bounds: CGRect(x: 0, y: 30, width: 2560, height: 1410)),
        ]

        XCTAssertFalse(
            WindowOcclusionEvaluator.isTargetOccluded(
                anchorRectQuartz: CGRect(x: 1100, y: 1295, width: 42, height: 42),
                context: context,
                windowsFrontToBack: windows
            )
        )
        XCTAssertFalse(
            WindowOcclusionEvaluator.shouldReorderCompanionAboveHost(
                context: context,
                windowsFrontToBack: windows
            )
        )
    }

    func testCompactDurationAndCountdownFormatters() {
        let now = Date(timeIntervalSince1970: 1_795_400_000)
        let iso1 = ISO8601DateFormatter().string(from: now.addingTimeInterval(2 * 86400 + 5 * 3600))
        let iso2 = ISO8601DateFormatter().string(from: now.addingTimeInterval(45 * 60))
        let iso3 = ISO8601DateFormatter().string(from: now.addingTimeInterval(20))
        let isoExact = ISO8601DateFormatter().string(from: now)
        let isoExpired = ISO8601DateFormatter().string(from: now.addingTimeInterval(-120))

        XCTAssertEqual(TelemetryCopyFormatter.formatCompactQuotaCountdown(resetTimeISO: iso1, now: now), "2d5h")
        XCTAssertEqual(TelemetryCopyFormatter.formatCompactQuotaCountdown(resetTimeISO: iso2, now: now), "45m")
        XCTAssertEqual(TelemetryCopyFormatter.formatCompactQuotaCountdown(resetTimeISO: iso3, now: now), "<1m")
        XCTAssertEqual(TelemetryCopyFormatter.formatCompactQuotaCountdown(resetTimeISO: isoExact, now: now), "0m")
        XCTAssertEqual(TelemetryCopyFormatter.formatCompactQuotaCountdown(resetTimeISO: isoExpired, now: now), "0m")
        XCTAssertEqual(TelemetryCopyFormatter.formatCompactQuotaCountdown(resetTimeISO: nil, now: now), "")

        XCTAssertEqual(TelemetryCopyFormatter.formatCompactDuration(seconds: 0), "")
        XCTAssertEqual(TelemetryCopyFormatter.formatCompactDuration(seconds: 58), "58s")
        XCTAssertEqual(TelemetryCopyFormatter.formatCompactDuration(seconds: 720), "12m")
        XCTAssertEqual(TelemetryCopyFormatter.formatCompactDuration(seconds: 5760), "1h36m")
    }

    func testComposerStatusBarMotionPolicyDecisions() {
        let hostStartedMove = ComposerStatusBarMotionPolicy.decide(
            isHostFrameChanged: true,
            isInHostTransition: false,
            isHostSettledReveal: false
        )
        let hostMovedDuringReveal = ComposerStatusBarMotionPolicy.decide(
            isHostFrameChanged: true,
            isInHostTransition: true,
            isHostSettledReveal: true
        )
        let waitingSettleInTransition = ComposerStatusBarMotionPolicy.decide(
            isHostFrameChanged: false,
            isInHostTransition: true,
            isHostSettledReveal: false
        )
        let hostSettledReveal = ComposerStatusBarMotionPolicy.decide(
            isHostFrameChanged: false,
            isInHostTransition: true,
            isHostSettledReveal: true
        )
        let idleSettledReveal = ComposerStatusBarMotionPolicy.decide(
            isHostFrameChanged: false,
            isInHostTransition: false,
            isHostSettledReveal: true
        )
        let realtimeInternalResizeOrInput = ComposerStatusBarMotionPolicy.decide(
            isHostFrameChanged: false,
            isInHostTransition: false,
            isHostSettledReveal: false
        )

        XCTAssertEqual(hostStartedMove, .hideDuringHostTransition)
        XCTAssertEqual(hostMovedDuringReveal, .hideDuringHostTransition)
        XCTAssertEqual(waitingSettleInTransition, .hideDuringHostTransition)
        XCTAssertEqual(hostSettledReveal, .revealAfterHostSettled)
        XCTAssertEqual(idleSettledReveal, .revealAfterHostSettled)
        XCTAssertEqual(realtimeInternalResizeOrInput, .trackRealtimeImmediately)
    }

    private func makeScreenWindow(id: Int, pid: Int32, layer: Int, bounds: CGRect) -> ScreenWindowEntry {
        ScreenWindowEntry(
            windowID: id,
            ownerPID: pid,
            ownerName: pid == 9001 ? "AgyPulse" : "Antigravity",
            layer: layer,
            alpha: 1.0,
            boundsQuartz: bounds
        )
    }
}
