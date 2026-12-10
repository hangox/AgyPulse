@testable import AgyPulseCore
import Foundation
import XCTest

/// 求 Star 门槛累计、横幅展示判定与切回彩蛋触发单元测试
final class StarPromptPolicyTests: XCTestCase {
    private func makeDate(year: Int, month: Int, day: Int, hour: Int = 10) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600) ?? .current
        let comps = DateComponents(year: year, month: month, day: day, hour: hour, minute: 0)
        return cal.date(from: comps) ?? Date(timeIntervalSince1970: 0)
    }

    private func makeFixedCalendar() -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600) ?? .current
        return cal
    }

    func testActivityAccumulationDeduplicatesSameDayAndSameSession() {
        let cal = makeFixedCalendar()
        var state = StarPromptState.empty
        let day1 = makeDate(year: 2026, month: 12, day: 1)

        // 无效或占位会话 ID 必须被忽略
        XCTAssertFalse(StarPromptPolicy.recordActivity(in: state, conversationId: "", date: day1, calendar: cal).changed)
        XCTAssertFalse(
            StarPromptPolicy.recordActivity(in: state, conversationId: "__blank__", date: day1, calendar: cal).changed
        )

        let first = StarPromptPolicy.recordActivity(in: state, conversationId: "conv-1", date: day1, calendar: cal)
        XCTAssertTrue(first.changed)
        state = first.state
        XCTAssertEqual(state.activeDayKeys, ["2026-12-01"])
        XCTAssertEqual(state.trackedSessionIds, ["conv-1"])

        // 同一天同一会话重复上报不重复写入
        let dup = StarPromptPolicy.recordActivity(in: state, conversationId: "conv-1", date: day1, calendar: cal)
        XCTAssertFalse(dup.changed)

        // 同一天新会话只增加会话列表，不重复增加天数
        let secondConvSameDay = StarPromptPolicy.recordActivity(
            in: state,
            conversationId: "conv-2",
            date: day1,
            calendar: cal
        )
        XCTAssertTrue(secondConvSameDay.changed)
        XCTAssertEqual(secondConvSameDay.state.activeDayKeys.count, 1)
        XCTAssertEqual(secondConvSameDay.state.trackedSessionIds.count, 2)
    }

    private func makeEligibleState(calendar: Calendar) -> StarPromptState {
        var state = StarPromptState.empty
        for idx in 1...10 {
            let dayOffset = (idx - 1) % 3 + 1
            let date = makeDate(year: 2026, month: 12, day: dayOffset)
            state = StarPromptPolicy.recordActivity(
                in: state,
                conversationId: "conv-\(idx)",
                date: date,
                calendar: calendar
            ).state
        }
        return state
    }

    func testBannerEligibilityRequiresThresholdAndRespectsSuppressions() {
        let cal = makeFixedCalendar()
        let state = makeEligibleState(calendar: cal)

        XCTAssertEqual(state.activeDayKeys.count, 3)
        XCTAssertEqual(state.trackedSessionIds.count, 10)
        XCTAssertTrue(
            StarPromptPolicy.shouldShowMenuBarBanner(
                state: state,
                hasPendingUpdate: false,
                isAccessibilityTrusted: true,
                isOnboardingActive: false
            )
        )

        // 有待安装更新、缺少辅助功能权限或仍在引导时禁止弹出求 Star
        XCTAssertFalse(
            StarPromptPolicy.shouldShowMenuBarBanner(
                state: state,
                hasPendingUpdate: true,
                isAccessibilityTrusted: true
            )
        )
        XCTAssertFalse(
            StarPromptPolicy.shouldShowMenuBarBanner(
                state: state,
                hasPendingUpdate: false,
                isAccessibilityTrusted: false
            )
        )
        XCTAssertFalse(
            StarPromptPolicy.shouldShowMenuBarBanner(
                state: state,
                hasPendingUpdate: false,
                isAccessibilityTrusted: true,
                isOnboardingActive: true
            )
        )
    }

    func testBannerStaysSilentAfterDismissedOrStarred() {
        let cal = makeFixedCalendar()
        let state = makeEligibleState(calendar: cal)

        // 永久关闭或已点 Star 后彻底静默，且不再写入活跃日志
        var dismissedState = state
        dismissedState.disposition = .dismissed
        XCTAssertFalse(
            StarPromptPolicy.shouldShowMenuBarBanner(
                state: dismissedState,
                hasPendingUpdate: false,
                isAccessibilityTrusted: true
            )
        )
        XCTAssertFalse(
            StarPromptPolicy.recordActivity(
                in: dismissedState,
                conversationId: "conv-11",
                date: makeDate(year: 2026, month: 12, day: 5),
                calendar: cal
            ).changed
        )

        var starredState = state
        starredState.disposition = .starred
        XCTAssertFalse(
            StarPromptPolicy.shouldShowMenuBarBanner(
                state: starredState,
                hasPendingUpdate: false,
                isAccessibilityTrusted: true
            )
        )
    }

    func testPendingThanksWindowAndStoreRoundTrip() {
        let now = makeDate(year: 2026, month: 12, day: 10, hour: 12)
        let expiresAt = now.addingTimeInterval(StarPromptPolicy.starThanksCelebrationWindowSec)

        XCTAssertTrue(
            StarPromptPolicy.shouldTriggerPendingThanks(
                pendingExpiresAt: expiresAt,
                now: now.addingTimeInterval(30),
                switchedToAntigravityFront: true,
                isManuallyHidden: false
            )
        )
        XCTAssertFalse(
            StarPromptPolicy.shouldTriggerPendingThanks(
                pendingExpiresAt: expiresAt,
                now: now.addingTimeInterval(30),
                switchedToAntigravityFront: false,
                isManuallyHidden: false
            )
        )
        XCTAssertFalse(
            StarPromptPolicy.shouldTriggerPendingThanks(
                pendingExpiresAt: expiresAt,
                now: now.addingTimeInterval(30),
                switchedToAntigravityFront: true,
                isManuallyHidden: true
            )
        )
        XCTAssertFalse(
            StarPromptPolicy.shouldTriggerPendingThanks(
                pendingExpiresAt: expiresAt,
                now: now.addingTimeInterval(StarPromptPolicy.starThanksCelebrationWindowSec + 1),
                switchedToAntigravityFront: true,
                isManuallyHidden: false
            )
        )

        let suiteName = "StarPromptStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let store = StarPromptStore(userDefaults: defaults)
        XCTAssertEqual(store.load(), .empty)
        let sample = StarPromptState(
            activeDayKeys: ["2026-12-08", "2026-12-09"],
            trackedSessionIds: ["s1", "s2"],
            disposition: .starred,
            updatedAtEpochSec: 1234
        )
        store.save(sample)
        XCTAssertEqual(store.load(), sample)
    }

    func testPetCelebrationSupportsCustomStarThanksBubbleText() {
        var petState = ComposerStatusBarPetState()
        petState.x = 120
        petState.startCelebration(
            tier: .heavy,
            style: .tieredCeremony,
            reduceMotion: false,
            customBubbleText: "谢谢支持 ⭐"
        )
        XCTAssertEqual(petState.pose, .celebrate)
        XCTAssertEqual(petState.speechBubble?.text, "谢谢支持 ⭐")

        var defaultPetState = ComposerStatusBarPetState()
        defaultPetState.x = 120
        defaultPetState.startCelebration(
            tier: .light,
            style: .tieredCeremony,
            reduceMotion: false
        )
        XCTAssertNotNil(defaultPetState.speechBubble?.text)
        XCTAssertNotEqual(defaultPetState.speechBubble?.text, "谢谢支持 ⭐")
    }
}
