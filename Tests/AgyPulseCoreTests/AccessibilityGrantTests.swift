import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

final class AccessibilityGrantTests: XCTestCase {
    func testResolveDragTargetReturnsDraggableForValidExistingAppBundle() {
        let bundleURL = URL(fileURLWithPath: "/Applications/AgyPulse.app")
        let target = AccessibilityGrantEvaluator.resolveDragTarget(
            bundleURL: bundleURL,
            bundleIdentifier: "com.hangox.AgyPulse",
            fileExists: { path in path == "/Applications/AgyPulse.app" }
        )

        XCTAssertEqual(
            target,
            .draggable(bundleURL: bundleURL, displayName: "AgyPulse.app")
        )
        XCTAssertEqual(target.bundleURL, bundleURL)
        XCTAssertEqual(target.displayName, "AgyPulse.app")
    }

    func testResolveDragTargetFallsBackForBareBinaryEmptyBundleIdOrMissingFile() {
        let binaryURL = URL(fileURLWithPath: "/tmp/repo/.build/debug/AgyPulse")
        let devBinaryResult = AccessibilityGrantEvaluator.resolveDragTarget(
            bundleURL: binaryURL,
            bundleIdentifier: "com.hangox.AgyPulse",
            fileExists: { _ in true }
        )
        guard case .unavailableInDevMode = devBinaryResult else {
            return XCTFail("裸二进制运行不应暴露为可拖拽 .app 包")
        }

        let validAppURL = URL(fileURLWithPath: "/Applications/AgyPulse.app")
        let emptyIdResult = AccessibilityGrantEvaluator.resolveDragTarget(
            bundleURL: validAppURL,
            bundleIdentifier: "   ",
            fileExists: { _ in true }
        )
        guard case .unavailableInDevMode = emptyIdResult else {
            return XCTFail("缺少 Bundle ID 不应暴露为可拖拽 .app 包")
        }

        let missingFileResult = AccessibilityGrantEvaluator.resolveDragTarget(
            bundleURL: validAppURL,
            bundleIdentifier: "com.hangox.AgyPulse",
            fileExists: { _ in false }
        )
        guard case .unavailableInDevMode = missingFileResult else {
            return XCTFail("磁盘不存在的 .app 路径不应暴露为可拖拽目标")
        }
    }

    func testPreferredGuideWindowOriginOffsetsLeftWithinWideScreenAndStaysSafeOnNarrowScreen() {
        let windowSize = CGSize(width: 416, height: 392)
        let wideFrame = CGRect(x: 0, y: 25, width: 1728, height: 1080)
        let wideOrigin = AccessibilityGrantEvaluator.preferredGuideWindowOrigin(
            windowSize: windowSize,
            visibleScreenFrame: wideFrame
        )

        let expectedWideX = wideFrame.midX - (windowSize.width / 2) - 260
        XCTAssertEqual(wideOrigin.x, expectedWideX, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(wideOrigin.x, wideFrame.minX + 24)
        XCTAssertLessThan(wideOrigin.x + windowSize.width, wideFrame.midX + 100)

        let narrowFrame = CGRect(x: 100, y: 50, width: 420, height: 400)
        let narrowOrigin = AccessibilityGrantEvaluator.preferredGuideWindowOrigin(
            windowSize: windowSize,
            visibleScreenFrame: narrowFrame
        )

        XCTAssertGreaterThanOrEqual(narrowOrigin.x, narrowFrame.minX)
        XCTAssertLessThanOrEqual(narrowOrigin.x + windowSize.width, narrowFrame.maxX)
        XCTAssertGreaterThanOrEqual(narrowOrigin.y, narrowFrame.minY)
        XCTAssertLessThanOrEqual(narrowOrigin.y + windowSize.height, narrowFrame.maxY)
    }

    func testResolveDockedPlacementPrefersRightFlipsLeftAndFallsBackSafely() {
        let companionSize = CGSize(width: 204, height: 244)
        let screenFrame = CGRect(x: 0, y: 25, width: 1728, height: 1080)

        let centeredSettings = CGRect(x: 500, y: 260, width: 715, height: 640)
        let rightDocked = AccessibilityGrantEvaluator.resolveDockedPlacement(
            windowSize: companionSize,
            settingsFrameCocoa: centeredSettings,
            visibleScreenFrame: screenFrame
        )
        XCTAssertEqual(rightDocked.side, .right)
        XCTAssertEqual(rightDocked.origin.x, centeredSettings.maxX + 12, accuracy: 0.5)
        XCTAssertEqual(
            rightDocked.origin.y,
            centeredSettings.maxY - companionSize.height - 96,
            accuracy: 0.5
        )

        let rightEdgeSettings = CGRect(x: 980, y: 260, width: 715, height: 640)
        let leftDocked = AccessibilityGrantEvaluator.resolveDockedPlacement(
            windowSize: companionSize,
            settingsFrameCocoa: rightEdgeSettings,
            visibleScreenFrame: screenFrame
        )
        XCTAssertEqual(leftDocked.side, .left)
        XCTAssertEqual(
            leftDocked.origin.x,
            rightEdgeSettings.minX - 12 - companionSize.width,
            accuracy: 0.5
        )

        let fallbackDocked = AccessibilityGrantEvaluator.resolveDockedPlacement(
            windowSize: companionSize,
            settingsFrameCocoa: nil,
            visibleScreenFrame: screenFrame
        )
        XCTAssertEqual(fallbackDocked.side, .floatingFallback)
        XCTAssertGreaterThanOrEqual(fallbackDocked.origin.x, screenFrame.minX + 24)
        XCTAssertLessThanOrEqual(fallbackDocked.origin.x + companionSize.width, screenFrame.maxX - 24)
    }

    func testSystemPrivacyPaneTitleAdaptsAcrossMacOSVersions() {
        XCTAssertEqual(AccessibilityGrantEvaluator.systemPrivacyPaneTitle(macOSMajorVersion: 14), "辅助功能")
        XCTAssertEqual(AccessibilityGrantEvaluator.systemPrivacyPaneTitle(macOSMajorVersion: 26), "辅助功能")
        XCTAssertEqual(AccessibilityGrantEvaluator.systemPrivacyPaneTitle(macOSMajorVersion: 27), "设备控制和数据访问")
        XCTAssertEqual(AccessibilityGrantEvaluator.systemPrivacyPaneTitle(macOSMajorVersion: 28), "设备控制和数据访问")

        XCTAssertEqual(
            AccessibilityGrantEvaluator.systemPrivacyPaneTitle(for: .screenCapture, macOSMajorVersion: 13),
            "屏幕录制"
        )
        XCTAssertEqual(
            AccessibilityGrantEvaluator.systemPrivacyPaneTitle(for: .screenCapture, macOSMajorVersion: 14),
            "录屏与系统录音"
        )
        XCTAssertEqual(
            AccessibilityGrantEvaluator.systemPrivacyPaneTitle(for: .screenCapture, macOSMajorVersion: 27),
            "录屏与系统录音"
        )
    }

    func testDockHintsAndRecoveryHintMatchExpectedCopy() {
        XCTAssertEqual(AccessibilityGrantEvaluator.dockPrimaryHint(for: .right), "在左侧列表开启")
        XCTAssertEqual(AccessibilityGrantEvaluator.dockPrimaryHint(for: .left), "在右侧列表开启")
        XCTAssertEqual(AccessibilityGrantEvaluator.dockPrimaryHint(for: .floatingFallback), "在系统设置中开启")

        let draggableTarget = AppBundleDragTarget.draggable(
            bundleURL: URL(fileURLWithPath: "/Applications/AgyPulse.app"),
            displayName: "AgyPulse.app"
        )
        XCTAssertEqual(AccessibilityGrantEvaluator.dockSecondaryHint(for: draggableTarget), "未显示时可拖入图标")
        XCTAssertEqual(
            AccessibilityGrantEvaluator.dockSecondaryHint(for: .unavailableInDevMode(reason: "dev")),
            "请通过 AgyPulse.app 运行"
        )

        let axRecovery = AccessibilityGrantEvaluator.recoveryHint(for: .accessibility)
        XCTAssertTrue(axRecovery.contains("−"))
        XCTAssertTrue(axRecovery.contains("移除"))

        let screenRecovery = AccessibilityGrantEvaluator.recoveryHint(for: .screenCapture)
        XCTAssertTrue(screenRecovery.contains("−"))
        XCTAssertTrue(screenRecovery.contains("重启"))

        XCTAssertEqual(
            AccessibilityGrantEvaluator.grantedSubtitle(for: .accessibility),
            "窗口跟随与会话同步已就绪"
        )
        XCTAssertEqual(
            AccessibilityGrantEvaluator.grantedSubtitle(for: .screenCapture),
            "水滴背景自动反色已就绪"
        )
    }
}
