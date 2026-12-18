import AgyPulseCore
import Foundation
import XCTest

/// 菜单栏静默角标与主界面内嵌更新提示纯逻辑单元测试
final class AppUpdateInlinePromptPolicyTests: XCTestCase {
    private let sampleUpdate = AvailableUpdateInfo(shortVersion: "1.2.2", buildNumber: "28")

    func testAutoDownloadDefersBadgeAndPromptUntilReady() {
        L10n.withLanguage(.zhHans) {
            XCTAssertFalse(AppUpdateInlinePromptPolicy.shouldShowMenuBarBadge(
                status: .updateAvailable(sampleUpdate),
                automaticallyDownloadsUpdates: true
            ))
            XCTAssertNil(AppUpdateInlinePromptPolicy.menuBarToolTip(
                status: .updateAvailable(sampleUpdate),
                automaticallyDownloadsUpdates: true
            ))
            XCTAssertNil(AppUpdateInlinePromptPolicy.resolveInlinePrompt(
                status: .downloading(sampleUpdate),
                automaticallyDownloadsUpdates: true,
                dismissedVersionKey: nil
            ))

            XCTAssertTrue(AppUpdateInlinePromptPolicy.shouldShowMenuBarBadge(
                status: .readyToInstall(sampleUpdate),
                automaticallyDownloadsUpdates: true
            ))
            let readyTip = AppUpdateInlinePromptPolicy.menuBarToolTip(
                status: .readyToInstall(sampleUpdate),
                automaticallyDownloadsUpdates: true
            )
            XCTAssertTrue(readyTip?.contains("已就绪") == true)

            let readyPrompt = AppUpdateInlinePromptPolicy.resolveInlinePrompt(
                status: .readyToInstall(sampleUpdate),
                automaticallyDownloadsUpdates: true,
                dismissedVersionKey: nil
            )
            XCTAssertEqual(readyPrompt?.isReadyToInstall, true)
            XCTAssertEqual(readyPrompt?.actionTitle, "重启更新")
            XCTAssertEqual(readyPrompt?.compactBadgeText, "新")
            XCTAssertEqual(readyPrompt?.versionKey, "1.2.2#28")
        }
    }

    func testManualDownloadPromptsImmediatelyAndDismissalIsPerVersion() {
        L10n.withLanguage(.zhHans) {
            XCTAssertTrue(AppUpdateInlinePromptPolicy.shouldShowMenuBarBadge(
                status: .updateAvailable(sampleUpdate),
                automaticallyDownloadsUpdates: false
            ))
            let manualPrompt = AppUpdateInlinePromptPolicy.resolveInlinePrompt(
                status: .updateAvailable(sampleUpdate),
                automaticallyDownloadsUpdates: false,
                dismissedVersionKey: nil
            )
            XCTAssertEqual(manualPrompt?.isReadyToInstall, false)
            XCTAssertEqual(manualPrompt?.actionTitle, "立即更新")

            XCTAssertNil(AppUpdateInlinePromptPolicy.resolveInlinePrompt(
                status: .readyToInstall(sampleUpdate),
                automaticallyDownloadsUpdates: true,
                dismissedVersionKey: "1.2.2#28"
            ))
            XCTAssertTrue(AppUpdateInlinePromptPolicy.shouldShowMenuBarBadge(
                status: .readyToInstall(sampleUpdate),
                automaticallyDownloadsUpdates: true
            ))

            let nextInfo = AvailableUpdateInfo(shortVersion: "1.2.3", buildNumber: "29")
            XCTAssertNotNil(AppUpdateInlinePromptPolicy.resolveInlinePrompt(
                status: .readyToInstall(nextInfo),
                automaticallyDownloadsUpdates: true,
                dismissedVersionKey: "1.2.2#28"
            ))
        }
    }

    func testEnglishLocalizationUsesNewBadgeCopy() {
        L10n.withLanguage(.english) {
            let enPrompt = AppUpdateInlinePromptPolicy.resolveInlinePrompt(
                status: .readyToInstall(sampleUpdate),
                automaticallyDownloadsUpdates: true,
                dismissedVersionKey: nil
            )
            XCTAssertEqual(enPrompt?.compactBadgeText, "New")
            XCTAssertEqual(enPrompt?.actionTitle, "Restart & Update")
        }
    }

    func testPreloadedPreferencesRespectsDisabledChecksAndDisallowedAutoDownload() throws {
        let suiteName = "com.hangox.AgyPulse.tests.update.disabled.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let disallowed = AppUpdatePreferencesReader.readPreloadedSnapshot(
            userDefaults: defaults,
            infoDictionary: [SparkleUserDefaultsKeys.allowsAutomaticUpdates: false]
        )
        XCTAssertFalse(disallowed.automaticallyDownloadsUpdates)

        defaults.set(false, forKey: SparkleUserDefaultsKeys.automaticallyChecks)
        let disabled = AppUpdatePreferencesReader.readPreloadedSnapshot(userDefaults: defaults, infoDictionary: nil)
        XCTAssertFalse(disabled.automaticallyChecksForUpdates)
        XCTAssertFalse(disabled.automaticallyDownloadsUpdates)
    }

    func testLaunchBackgroundCheckPolicyGuard() {
        func guardPasses(
            supported: Bool = true,
            onboarded: Bool = true,
            autoCheck: Bool = true,
            freq: AppUpdateCheckFrequency = .everyLaunch,
            trigger: Bool = true
        ) -> Bool {
            AppUpdatePreferencesReader.shouldTriggerLaunchBackgroundCheck(
                isUpdateSupported: supported,
                isOnboardingCompleted: onboarded,
                automaticallyChecksForUpdates: autoCheck,
                checkFrequency: freq,
                triggerLaunchCheckIfNeeded: trigger
            )
        }
        XCTAssertTrue(guardPasses())
        XCTAssertFalse(guardPasses(supported: false))
        XCTAssertFalse(guardPasses(onboarded: false))
        XCTAssertFalse(guardPasses(autoCheck: false))
        XCTAssertFalse(guardPasses(freq: .daily))
        XCTAssertFalse(guardPasses(trigger: false))
    }
}
