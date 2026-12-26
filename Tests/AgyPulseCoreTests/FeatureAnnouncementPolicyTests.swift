import Foundation
import XCTest
@testable import AgyPulseCore

final class FeatureAnnouncementPolicyTests: XCTestCase {
    func testSkipsDuringOnboardingAndShowsForExistingUsersOnce() {
        let suiteName = "agypulse.test.featureAnnouncement.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = FeatureAnnouncementStore(userDefaults: defaults)
        XCTAssertTrue(store.load().seenFeatureIDs.isEmpty)

        // 首次启动展示引导时不重复弹新功能提示
        let duringOnboarding = FeatureAnnouncementPolicyEvaluator.evaluateLaunch(
            onboardingDecision: .show(initialStep: .welcome, isResumed: false),
            savedState: store.load()
        )
        XCTAssertEqual(duringOnboarding, .skip)

        // 老用户跳过引导且尚未读过新功能时弹出提示
        let existingUserUnseen = FeatureAnnouncementPolicyEvaluator.evaluateLaunch(
            onboardingDecision: .skip(shouldPersistSilentCompletion: false),
            savedState: store.load()
        )
        XCTAssertEqual(existingUserUnseen, .show(features: [.claudeWeeklyCycleAutoActivation]))

        // 标记已读后不再重复弹出
        store.markAllCurrentFeaturesSeen()
        let afterSeen = FeatureAnnouncementPolicyEvaluator.evaluateLaunch(
            onboardingDecision: .skip(shouldPersistSilentCompletion: false),
            savedState: store.load()
        )
        XCTAssertEqual(afterSeen, .skip)

        // 调试预览参数强制弹出
        let previewDecision = FeatureAnnouncementPolicyEvaluator.evaluateLaunch(
            onboardingDecision: .skip(shouldPersistSilentCompletion: false),
            savedState: store.load(),
            arguments: [FeatureAnnouncementPolicyEvaluator.previewFlag]
        )
        XCTAssertEqual(previewDecision, .show(features: [.claudeWeeklyCycleAutoActivation]))
    }
}
