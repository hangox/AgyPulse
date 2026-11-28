import AgyPulseCore
import Foundation
import XCTest

final class AppUpdateModelsTests: XCTestCase {
    private let validPublicKey = "S9pcuKcDqtYKtZdmqJ5SM30CAITqypIC6JIt6KqGVFs="
    private let validFeedURL = AgyPulseCoreInfo.stableUpdateFeedURL

    func testVersionDescriptorFormattingAndComparison() {
        let current = AppVersionDescriptor(shortVersion: "v0.1.0", buildNumber: "1")
        XCTAssertEqual(current.shortVersion, "0.1.0")
        XCTAssertEqual(current.compactDisplayText, "v0.1.0")
        XCTAssertEqual(current.fullDisplayText, "v0.1.0 (1)")

        // 构建号优先（10 > 2，避免字符串字典序误判）
        XCTAssertTrue(
            AppVersionDescriptor.isNewer(
                candidateBuild: "10",
                candidateShortVersion: "0.1.2",
                than: AppVersionDescriptor(shortVersion: "0.1.1", buildNumber: "2")
            )
        )
        XCTAssertFalse(
            AppVersionDescriptor.isNewer(
                candidateBuild: "1",
                candidateShortVersion: "0.2.0",
                than: AppVersionDescriptor(shortVersion: "0.1.0", buildNumber: "2")
            )
        )
        // 构建号一致时回退语义化版本比较
        XCTAssertTrue(
            AppVersionDescriptor.isNewer(
                candidateBuild: "2",
                candidateShortVersion: "0.1.10",
                than: AppVersionDescriptor(shortVersion: "0.1.2", buildNumber: "2")
            )
        )
        XCTAssertFalse(
            AppVersionDescriptor.isNewer(candidateBuild: "1", candidateShortVersion: "0.1.0", than: current)
        )
    }

    func testEvaluateCapabilityEnforcesAppBundleHTTPSAndValidEd25519Key() {
        let appURL = URL(fileURLWithPath: "/Applications/AgyPulse.app")
        let validEnv = AppUpdateEnvironment(
            bundleURL: appURL,
            bundleIdentifier: "com.hangox.AgyPulse",
            feedURLString: validFeedURL,
            publicEDKey: validPublicKey,
            isPreviewProcess: false,
            isOnboardingCompleted: true
        )
        XCTAssertEqual(
            AppUpdatePolicyEvaluator.evaluateCapability(environment: validEnv),
            .enabled(feedURL: URL(string: validFeedURL)!)
        )

        // 本地回环 HTTP 允许用于端到端回归测试
        let loopbackEnv = AppUpdateEnvironment(
            bundleURL: appURL,
            bundleIdentifier: "com.hangox.AgyPulse",
            feedURLString: "http://127.0.0.1:8787/appcast.xml",
            publicEDKey: validPublicKey
        )
        XCTAssertTrue(AppUpdatePolicyEvaluator.evaluateCapability(environment: loopbackEnv).isEnabled)

        // 非本地明文 HTTP 拒绝
        let insecureEnv = AppUpdateEnvironment(
            bundleURL: appURL,
            bundleIdentifier: "com.hangox.AgyPulse",
            feedURLString: "http://example.com/appcast.xml",
            publicEDKey: validPublicKey
        )
        XCTAssertFalse(AppUpdatePolicyEvaluator.evaluateCapability(environment: insecureEnv).isEnabled)

        // swift run 裸可执行目录（非 .app）拒绝
        let devBinaryEnv = AppUpdateEnvironment(
            bundleURL: URL(fileURLWithPath: "/Users/tester/AgyPulse/.build/debug"),
            bundleIdentifier: nil,
            feedURLString: validFeedURL,
            publicEDKey: validPublicKey
        )
        XCTAssertFalse(AppUpdatePolicyEvaluator.evaluateCapability(environment: devBinaryEnv).isEnabled)

        // 非法公钥拒绝
        let badKeyEnv = AppUpdateEnvironment(
            bundleURL: appURL,
            bundleIdentifier: "com.hangox.AgyPulse",
            feedURLString: validFeedURL,
            publicEDKey: "not-a-valid-key"
        )
        XCTAssertFalse(AppUpdatePolicyEvaluator.evaluateCapability(environment: badKeyEnv).isEnabled)

        // Xcode Previews 拒绝
        let previewEnv = AppUpdateEnvironment(
            bundleURL: appURL,
            bundleIdentifier: "com.hangox.AgyPulse",
            feedURLString: validFeedURL,
            publicEDKey: validPublicKey,
            isPreviewProcess: true
        )
        XCTAssertFalse(AppUpdatePolicyEvaluator.evaluateCapability(environment: previewEnv).isEnabled)
    }

    func testAutomaticBackgroundCheckSuppressedDuringOnboardingOrWhenDisabled() {
        let appURL = URL(fileURLWithPath: "/Applications/AgyPulse.app")
        let onboardingEnv = AppUpdateEnvironment(
            bundleURL: appURL,
            bundleIdentifier: "com.hangox.AgyPulse",
            feedURLString: validFeedURL,
            publicEDKey: validPublicKey,
            isOnboardingCompleted: false
        )
        XCTAssertFalse(
            AppUpdatePolicyEvaluator.shouldScheduleAutomaticCheck(
                environment: onboardingEnv,
                automaticallyChecksEnabled: true
            )
        )

        let readyEnv = AppUpdateEnvironment(
            bundleURL: appURL,
            bundleIdentifier: "com.hangox.AgyPulse",
            feedURLString: validFeedURL,
            publicEDKey: validPublicKey,
            isOnboardingCompleted: true
        )
        XCTAssertFalse(
            AppUpdatePolicyEvaluator.shouldScheduleAutomaticCheck(
                environment: readyEnv,
                automaticallyChecksEnabled: false
            )
        )
        XCTAssertTrue(
            AppUpdatePolicyEvaluator.shouldScheduleAutomaticCheck(
                environment: readyEnv,
                automaticallyChecksEnabled: true
            )
        )
    }

    func testStatusBannerCopyAndRelativeTimeFormatting() {
        let info = AvailableUpdateInfo(shortVersion: "0.2.0", buildNumber: "2")
        XCTAssertEqual(AppUpdateStatus.updateAvailable(info).bannerTitle, "发现新版本 v0.2.0")
        XCTAssertEqual(AppUpdateStatus.updateAvailable(info).bannerActionTitle, "立即更新")
        XCTAssertEqual(AppUpdateStatus.readyToInstall(info).bannerActionTitle, "重启更新")
        XCTAssertTrue(AppUpdateStatus.downloading(info).isBusy)
        XCTAssertFalse(AppUpdateStatus.idle.hasPendingUpdate)

        let now = Date(timeIntervalSince1970: 1_760_000_000)
        XCTAssertEqual(AppUpdatePolicyEvaluator.formatLastCheckedDescription(lastCheckedAt: nil, now: now), "尚未检查更新")
        XCTAssertEqual(
            AppUpdatePolicyEvaluator.formatLastCheckedDescription(lastCheckedAt: now.addingTimeInterval(-30), now: now),
            "刚刚已检查"
        )
        XCTAssertEqual(
            AppUpdatePolicyEvaluator.formatLastCheckedDescription(lastCheckedAt: now.addingTimeInterval(-900), now: now),
            "15 分钟前检查"
        )
        XCTAssertEqual(
            AppUpdatePolicyEvaluator.formatLastCheckedDescription(lastCheckedAt: now.addingTimeInterval(-7_200), now: now),
            "2 小时前检查"
        )
        XCTAssertEqual(
            AppUpdatePolicyEvaluator.formatLastCheckedDescription(lastCheckedAt: now.addingTimeInterval(-172_800), now: now),
            "2 天前检查"
        )
    }

    func testCheckFrequencyResolutionAndMetadata() {
        XCTAssertEqual(AppUpdateCheckFrequency.everyLaunch.displayTitle, "每次启动")
        XCTAssertEqual(AppUpdateCheckFrequency.everySixHours.displayTitle, "每 6 小时")
        XCTAssertEqual(AppUpdateCheckFrequency.daily.displayTitle, "每天")
        XCTAssertEqual(AppUpdateCheckFrequency.weekly.displayTitle, "每周")

        XCTAssertEqual(AppUpdateCheckFrequency.everyLaunch.sparkleCheckIntervalSeconds, 86_400)
        XCTAssertEqual(AppUpdateCheckFrequency.everySixHours.sparkleCheckIntervalSeconds, 21_600)
        XCTAssertEqual(AppUpdateCheckFrequency.daily.sparkleCheckIntervalSeconds, 86_400)
        XCTAssertEqual(AppUpdateCheckFrequency.weekly.sparkleCheckIntervalSeconds, 604_800)
        XCTAssertTrue(AppUpdateCheckFrequency.everyLaunch.checksOnEveryLaunch)
        XCTAssertFalse(AppUpdateCheckFrequency.daily.checksOnEveryLaunch)

        XCTAssertEqual(AppUpdateCheckFrequency.resolve(checkOnEveryLaunch: true, intervalSeconds: 604_800), .everyLaunch)
        let intervalCases: [(TimeInterval, AppUpdateCheckFrequency)] = [
            (0, .daily), (-10, .daily), (.nan, .daily),
            (3_600, .everySixHours), (21_600, .everySixHours), (43_200, .everySixHours),
            (86_400, .daily), (259_200, .daily),
            (604_800, .weekly), (1_209_600, .weekly),
        ]
        for (seconds, expected) in intervalCases {
            XCTAssertEqual(AppUpdateCheckFrequency.resolve(checkOnEveryLaunch: false, intervalSeconds: seconds), expected)
        }
    }

    func testPreloadedPreferencesReadsUserDefaultsWithInfoPlistFallback() throws {
        let suiteName = "com.hangox.AgyPulse.tests.update.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let empty = AppUpdatePreferencesReader.readPreloadedSnapshot(userDefaults: defaults, infoDictionary: nil)
        XCTAssertEqual(empty, AppUpdatePreferencesSnapshot(
            automaticallyChecksForUpdates: true, automaticallyDownloadsUpdates: false,
            checkFrequency: .daily, lastCheckedAt: nil
        ))

        let infoDict: [String: Any] = [
            SparkleUserDefaultsKeys.automaticallyChecks: true,
            SparkleUserDefaultsKeys.automaticallyDownloads: false,
            SparkleUserDefaultsKeys.scheduledCheckInterval: 604_800,
            SparkleUserDefaultsKeys.allowsAutomaticUpdates: true,
        ]
        let infoFallback = AppUpdatePreferencesReader.readPreloadedSnapshot(userDefaults: defaults, infoDictionary: infoDict)
        XCTAssertEqual(infoFallback.checkFrequency, .weekly)
        XCTAssertTrue(infoFallback.automaticallyChecksForUpdates)
        XCTAssertFalse(infoFallback.automaticallyDownloadsUpdates)

        let expectedDate = Date(timeIntervalSince1970: 1_760_012_345)
        defaults.set(true, forKey: SparkleUserDefaultsKeys.automaticallyChecks)
        defaults.set(true, forKey: SparkleUserDefaultsKeys.automaticallyDownloads)
        defaults.set(21_600.0, forKey: SparkleUserDefaultsKeys.scheduledCheckInterval)
        defaults.set(expectedDate, forKey: SparkleUserDefaultsKeys.lastCheckTime)
        let override = AppUpdatePreferencesReader.readPreloadedSnapshot(userDefaults: defaults, infoDictionary: infoDict)
        XCTAssertEqual(override, AppUpdatePreferencesSnapshot(
            automaticallyChecksForUpdates: true, automaticallyDownloadsUpdates: true,
            checkFrequency: .everySixHours, lastCheckedAt: expectedDate
        ))

        defaults.set(true, forKey: SparkleUserDefaultsKeys.checkOnEveryLaunch)
        let launchFreq = AppUpdatePreferencesReader.readPreloadedSnapshot(userDefaults: defaults, infoDictionary: infoDict)
        XCTAssertEqual(launchFreq.checkFrequency, .everyLaunch)

        let disallowed = AppUpdatePreferencesReader.readPreloadedSnapshot(
            userDefaults: defaults,
            infoDictionary: [SparkleUserDefaultsKeys.allowsAutomaticUpdates: false]
        )
        XCTAssertFalse(disallowed.automaticallyDownloadsUpdates)

        defaults.set(false, forKey: SparkleUserDefaultsKeys.automaticallyChecks)
        let disabled = AppUpdatePreferencesReader.readPreloadedSnapshot(userDefaults: defaults, infoDictionary: infoDict)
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
