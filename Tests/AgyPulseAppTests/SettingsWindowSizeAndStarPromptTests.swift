@testable import AgyPulse
@testable import AgyPulseCore
import AppKit
import SwiftUI
import XCTest

@MainActor
final class SettingsWindowSizeAndStarPromptTests: XCTestCase {
    func testSettingsWindowControllerPersistsAndRestoresResizedContentSize() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agypulse-settings-size-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sizeSuite = "SettingsSizeControllerTests.\(UUID().uuidString)"
        let sizeDefaults = UserDefaults(suiteName: sizeSuite) ?? .standard
        defer { UserDefaults.standard.removePersistentDomain(forName: sizeSuite) }
        let sizeStore = SettingsWindowSizeStore(userDefaults: sizeDefaults)

        let viewModel = makeIsolatedViewModel(antigravityDir: tempDir)
        let firstController = SettingsWindowController(
            viewModel: viewModel,
            launchAtLoginManager: .shared,
            windowSizeStore: sizeStore
        )
        firstController.onDidCloseWindow = {}

        firstController.showWindow()
        let firstWindow = try XCTUnwrap(firstController.managedWindow)
        defer { firstWindow.close() }

        let hosting = try XCTUnwrap(firstWindow.contentViewController as? NSHostingController<SettingsView>)
        XCTAssertEqual(hosting.sizingOptions, [])

        // 模拟用户拖拽调整设置窗口为宽屏内容尺寸并触发非 liveResize 的 resize/close 保存
        let targetSize = NSSize(width: 1080, height: 760)
        firstWindow.setContentSize(targetSize)
        firstWindow.close()

        let persisted = try XCTUnwrap(sizeStore.load())
        XCTAssertEqual(persisted.width, 1080, accuracy: 1.0)
        XCTAssertEqual(persisted.height, 760, accuracy: 1.0)

        // 重建新的 SettingsWindowController，验证恢复上次调整后的宽屏窗口大小且内容视图 1:1 铺满无白边
        let secondController = SettingsWindowController(
            viewModel: viewModel,
            launchAtLoginManager: .shared,
            windowSizeStore: sizeStore
        )
        secondController.onDidCloseWindow = {}
        secondController.showWindow()
        let restoredWindow = try XCTUnwrap(secondController.managedWindow)
        defer { restoredWindow.close() }

        let restoredHosting = try XCTUnwrap(restoredWindow.contentViewController as? NSHostingController<SettingsView>)
        restoredHosting.view.layoutSubtreeIfNeeded()

        let restoredContentSize = restoredWindow.contentRect(forFrameRect: restoredWindow.frame).size
        XCTAssertEqual(restoredContentSize.width, 1080, accuracy: 2.0)
        XCTAssertEqual(restoredContentSize.height, 760, accuracy: 2.0)
        XCTAssertEqual(restoredHosting.view.bounds.width, restoredContentSize.width, accuracy: 1.0)
        XCTAssertEqual(restoredHosting.view.bounds.height, restoredContentSize.height, accuracy: 1.0)
    }

    func testStarPromptManagerOpenAndDismissPersistDispositionAndOneShotThanks() {
        let suiteName = "StarPromptManagerTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let store = StarPromptStore(userDefaults: defaults)
        let manager = StarPromptManager(store: store)
        let baseDate = Date(timeIntervalSince1970: 1_800_000_000)

        var openedURL: URL?
        manager.openGitHubForStar(now: baseDate) { url in
            openedURL = url
        }

        XCTAssertEqual(openedURL?.absoluteString, AgyPulseCoreInfo.repositoryURL)
        XCTAssertEqual(manager.state.disposition, .starred)
        XCTAssertEqual(store.load().disposition, .starred)
        XCTAssertFalse(manager.shouldShowMenuBarBanner(hasPendingUpdate: false, isAccessibilityTrusted: true))

        // 第一次切回 Antigravity 命中一次性感谢彩蛋，第二次不得重复触发
        XCTAssertTrue(
            manager.consumePendingThanksIfEligible(
                switchedToAntigravityFront: true,
                isManuallyHidden: false,
                now: baseDate.addingTimeInterval(20)
            )
        )
        XCTAssertFalse(
            manager.consumePendingThanksIfEligible(
                switchedToAntigravityFront: true,
                isManuallyHidden: false,
                now: baseDate.addingTimeInterval(25)
            )
        )

        // 验证手动关闭横幅也会永久静默
        let dismissSuite = "StarPromptDismissTests.\(UUID().uuidString)"
        let dismissDefaults = UserDefaults(suiteName: dismissSuite) ?? .standard
        defer { UserDefaults.standard.removePersistentDomain(forName: dismissSuite) }

        let dismissManager = StarPromptManager(store: StarPromptStore(userDefaults: dismissDefaults))
        dismissManager.dismissMenuBarBanner(now: baseDate)
        XCTAssertEqual(dismissManager.state.disposition, .dismissed)
        XCTAssertFalse(
            dismissManager.shouldShowMenuBarBanner(hasPendingUpdate: false, isAccessibilityTrusted: true)
        )
    }

    private func makeIsolatedViewModel(antigravityDir: URL) -> OverlayViewModel {
        let starSuite = "OverlayStarIsolation.\(UUID().uuidString)"
        let starDefaults = UserDefaults(suiteName: starSuite) ?? .standard
        return OverlayViewModel(
            telemetryService: TelemetryService(
                sqliteReader: ConversationSQLiteReader(antigravityDir: antigravityDir)
            ),
            anchorStore: DockAnchorStore(userDefaults: UserDefaults(suiteName: UUID().uuidString) ?? .standard),
            preferencesStore: DropletPreferencesStore(
                userDefaults: UserDefaults(suiteName: UUID().uuidString) ?? .standard
            ),
            starPromptManager: StarPromptManager(store: StarPromptStore(userDefaults: starDefaults))
        )
    }
}
