import Foundation
import XCTest
@testable import AgyPulseCore

/// 首次启动引导判定策略、老用户防误弹检测、重启续接与持久化仓库单元测试
final class OnboardingPolicyTests: XCTestCase {
    func testFreshInstallShowsWelcome() {
        let decision = OnboardingPolicyEvaluator.evaluateLaunch(
            savedState: nil,
            legacyPresence: OnboardingLegacyPresence()
        )
        XCTAssertEqual(decision, .show(initialStep: .welcome, isResumed: false))
    }

    func testCompletedAndSkippedStatesSkipWithoutRewrite() {
        let completed = OnboardingPolicyEvaluator.makeCompletedState(isSkipped: false, lastStep: .ready)
        let completedDecision = OnboardingPolicyEvaluator.evaluateLaunch(
            savedState: completed,
            legacyPresence: OnboardingLegacyPresence()
        )
        XCTAssertEqual(completedDecision, .skip(shouldPersistSilentCompletion: false))

        let skipped = OnboardingPolicyEvaluator.makeCompletedState(isSkipped: true, lastStep: .permissions)
        let skippedDecision = OnboardingPolicyEvaluator.evaluateLaunch(
            savedState: skipped,
            legacyPresence: OnboardingLegacyPresence()
        )
        XCTAssertEqual(skippedDecision, .skip(shouldPersistSilentCompletion: false))
    }

    func testInProgressResumesFromLastStep() {
        let state = OnboardingPolicyEvaluator.makeInProgressState(step: .permissions)
        let decision = OnboardingPolicyEvaluator.evaluateLaunch(
            savedState: state,
            legacyPresence: OnboardingLegacyPresence()
        )
        XCTAssertEqual(decision, .show(initialStep: .permissions, isResumed: true))
    }

    func testLegacyUpgradeWithTrustSkipsSilently() {
        let legacyWithTrust = OnboardingLegacyPresence(
            hasDockAnchor: true,
            isAccessibilityTrusted: true
        )
        let decision = OnboardingPolicyEvaluator.evaluateLaunch(
            savedState: nil,
            legacyPresence: legacyWithTrust
        )
        XCTAssertEqual(decision, .skip(shouldPersistSilentCompletion: true))

        // 若有历史配置但辅助功能未授权，仍需进入引导提醒权限
        let legacyWithoutTrust = OnboardingLegacyPresence(
            hasDropletPreferences: true,
            isAccessibilityTrusted: false
        )
        let untrustedDecision = OnboardingPolicyEvaluator.evaluateLaunch(
            savedState: nil,
            legacyPresence: legacyWithoutTrust
        )
        XCTAssertEqual(untrustedDecision, .show(initialStep: .welcome, isResumed: false))
    }

    func testLaunchArgumentsOverrideCompletedState() {
        let completed = OnboardingPolicyEvaluator.makeCompletedState(isSkipped: false, lastStep: .ready)
        let showDecision = OnboardingPolicyEvaluator.evaluateLaunch(
            savedState: completed,
            legacyPresence: OnboardingLegacyPresence(hasDropletPreferences: true, isAccessibilityTrusted: true),
            arguments: [OnboardingPolicyEvaluator.forceShowFlag]
        )
        XCTAssertEqual(showDecision, .show(initialStep: .welcome, isResumed: false))

        let resetDecision = OnboardingPolicyEvaluator.evaluateLaunch(
            savedState: completed,
            legacyPresence: OnboardingLegacyPresence(hasDropletPreferences: true, isAccessibilityTrusted: true),
            arguments: [OnboardingPolicyEvaluator.resetAndShowFlag]
        )
        XCTAssertEqual(resetDecision, .show(initialStep: .welcome, isResumed: false))
    }

    func testStorePersistenceAndLegacyKeyDetection() throws {
        let suiteName = "com.agypulse.onboarding.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = OnboardingStore(userDefaults: defaults)
        XCTAssertNil(store.load())
        XCTAssertFalse(store.detectLegacyPresence(isAccessibilityTrusted: true).hasAnyLegacyPreference)

        let inProgress = OnboardingPolicyEvaluator.makeInProgressState(step: .customize)
        store.save(inProgress)
        XCTAssertEqual(store.load(), inProgress)

        defaults.set(Data("{}".utf8), forKey: SessionRecapPreferencesStore.defaultStorageKey)
        let legacy = store.detectLegacyPresence(isAccessibilityTrusted: true)
        XCTAssertTrue(legacy.hasRecapPreferences)
        XCTAssertTrue(legacy.hasAnyLegacyPreference)
        XCTAssertTrue(legacy.isAccessibilityTrusted)

        store.reset()
        XCTAssertNil(store.load())
    }

    func testOnboardingStepOrderAndTitles() {
        XCTAssertNil(OnboardingStep.welcome.previous)
        XCTAssertEqual(OnboardingStep.welcome.next, .permissions)
        XCTAssertEqual(OnboardingStep.permissions.next, .customize)
        XCTAssertEqual(OnboardingStep.customize.next, .ready)
        XCTAssertNil(OnboardingStep.ready.next)
        XCTAssertEqual(OnboardingStep.ready.previous, .customize)
        XCTAssertEqual(OnboardingStep.welcome.primaryButtonTitle, "开始配置")
        XCTAssertEqual(OnboardingStep.permissions.primaryButtonTitle, "继续")
        XCTAssertEqual(OnboardingStep.ready.primaryButtonTitle, "完成并启动")
    }

    func testSkipWarningEvaluatorWhenBothPermissionsMissing() {
        let plan = OnboardingSkipWarningEvaluator.evaluate(
            trigger: .skipWizard,
            isAccessibilityTrusted: false,
            isScreenCaptureTrusted: false
        )
        XCTAssertTrue(plan.shouldPresent)
        XCTAssertTrue(plan.isAccessibilityMissing)
        XCTAssertTrue(plan.isScreenCaptureMissing)
        XCTAssertEqual(plan.primaryActionTitle, "去开启权限")
        XCTAssertEqual(plan.secondaryActionTitle, "仍要跳过")
        XCTAssertEqual(
            plan.items.map(\.id),
            ["composer-status-bar", "window-follow", "backdrop-contrast", "droplet-and-hud"]
        )
        XCTAssertEqual(plan.items.first?.impactLevel, .blocked)
        XCTAssertEqual(plan.items.last?.impactLevel, .available)
    }

    func testSkipWarningEvaluatorWhenOnlyScreenCaptureMissing() {
        let plan = OnboardingSkipWarningEvaluator.evaluate(
            trigger: .skipWizard,
            isAccessibilityTrusted: true,
            isScreenCaptureTrusted: false
        )
        XCTAssertTrue(plan.shouldPresent)
        XCTAssertFalse(plan.isAccessibilityMissing)
        XCTAssertTrue(plan.isScreenCaptureMissing)
        XCTAssertEqual(plan.items.map(\.id), ["backdrop-contrast", "droplet-and-hud"])
        XCTAssertFalse(plan.items.contains { $0.id == "composer-status-bar" })
    }

    func testSkipWarningEvaluatorWhenAllPermissionsTrusted() {
        let skipPlan = OnboardingSkipWarningEvaluator.evaluate(
            trigger: .skipWizard,
            isAccessibilityTrusted: true,
            isScreenCaptureTrusted: true
        )
        XCTAssertFalse(skipPlan.shouldPresent)

        let continuePlan = OnboardingSkipWarningEvaluator.evaluate(
            trigger: .continueWithoutPermission,
            isAccessibilityTrusted: true,
            isScreenCaptureTrusted: false
        )
        XCTAssertFalse(continuePlan.shouldPresent)
    }

    func testContinueWithoutPermissionWarningAndAcknowledgement() {
        let plan = OnboardingSkipWarningEvaluator.evaluate(
            trigger: .continueWithoutPermission,
            isAccessibilityTrusted: false,
            isScreenCaptureTrusted: true,
            hasAcknowledgedMissingAccessibility: false
        )
        XCTAssertTrue(plan.shouldPresent)
        XCTAssertEqual(plan.primaryActionTitle, "立即去授权…")
        XCTAssertEqual(plan.secondaryActionTitle, "暂不开启，继续")
        XCTAssertEqual(plan.items.map(\.id), ["composer-status-bar", "window-follow", "droplet-and-hud"])

        let acknowledgedPlan = OnboardingSkipWarningEvaluator.evaluate(
            trigger: .continueWithoutPermission,
            isAccessibilityTrusted: false,
            isScreenCaptureTrusted: true,
            hasAcknowledgedMissingAccessibility: true
        )
        XCTAssertFalse(acknowledgedPlan.shouldPresent)
    }
}
