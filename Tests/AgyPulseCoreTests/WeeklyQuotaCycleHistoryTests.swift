import Foundation
import os
import XCTest
@testable import AgyPulseCore

/// 周用量每日掉额归档、14 天滚动清理、多端 max 去重、官方重置日切片与方案 A 纯真实口径单测
final class WeeklyQuotaCycleHistoryTests: XCTestCase {
    private var tempRootURL = URL(fileURLWithPath: "/tmp")
    private var syncDirURL = URL(fileURLWithPath: "/tmp")
    private var cacheFileURL = URL(fileURLWithPath: "/tmp")

    override func setUpWithError() throws {
        try super.setUpWithError()
        let unique = "agypulse-weekly-cycle-tests-\(UUID().uuidString)"
        tempRootURL = FileManager.default.temporaryDirectory.appendingPathComponent(unique)
        syncDirURL = tempRootURL.appendingPathComponent("sync/devices", isDirectory: true)
        cacheFileURL = tempRootURL.appendingPathComponent("daily-usage-cache.json")
        try FileManager.default.createDirectory(
            at: tempRootURL.appendingPathComponent("conversations"),
            withIntermediateDirectories: true
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRootURL)
        try super.tearDownWithError()
    }

    func testRolloverAndColdStartArchiveDailyQuotaAndPruneBeyondFourteenDays() throws {
        let calendar = Self.utcCalendar()
        let baseDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 10)))
        let clock = OSAllocatedUnfairLock(initialState: baseDate)
        let tracker = DailyUsageTracker(
            antigravityDir: tempRootURL, cacheFileURL: cacheFileURL, calendar: calendar,
            nowProvider: { clock.withLock { $0 } }
        )

        // 连续模拟 16 天，每天掉额递增 (day 1 ... day 16)
        for dayOffset in 0..<16 {
            let dayDate = try XCTUnwrap(calendar.date(byAdding: .day, value: dayOffset, to: baseDate))
            clock.withLock { $0 = dayDate }
            let startPct = max(20.0, 95.0 - Double(dayOffset))
            let dropPct = Double(dayOffset + 1) * 0.5
            _ = tracker.recordQuotas([
                QuotaBucket(id: "g-w", group: "Gemini", window: "weekly", remainingPct: startPct, exactRemainingPct: startPct),
            ])
            _ = tracker.recordQuotas([
                QuotaBucket(
                    id: "g-w", group: "Gemini", window: "weekly",
                    remainingPct: startPct - dropPct, exactRemainingPct: startPct - dropPct
                ),
            ])
        }

        // 第 16 天冷启动重启 Tracker，应通过 loadInitialState 保留 14 天窗口并已归档第 15/16 天
        let day17 = try XCTUnwrap(calendar.date(byAdding: .day, value: 16, to: baseDate))
        let restarted = DailyUsageTracker(
            antigravityDir: tempRootURL, cacheFileURL: cacheFileURL, calendar: calendar,
            nowProvider: { day17 }
        )
        let snap = restarted.refreshFullScan(force: true)
        let history = snap.quotaHistory(forGroupPrefix: "Gemini")

        XCTAssertEqual(history.count, DailyQuotaHistoryEntry.maxRetainedDays)
        XCTAssertEqual(history.first?.dateKey, "2026-12-03")
        XCTAssertEqual(history.last?.dateKey, "2026-12-16")
        XCTAssertEqual(history.last?.droppedWeeklyPct ?? 0, 8.0, accuracy: 0.01)
    }

    func testMultiDeviceMergeUsesMaxDeduplicationAndFillsOfflineDays() throws {
        let calendar = Self.utcCalendar()
        let today = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 12)))
        let tracker = DailyUsageTracker(
            antigravityDir: tempRootURL,
            cacheFileURL: cacheFileURL,
            syncPreferences: DailyUsageSyncPreferences(
                isEnabled: true,
                deviceId: "macbook-local",
                deviceDisplayName: "MacBook Pro",
                customSyncDirectoryPath: syncDirURL.path
            ),
            calendar: calendar,
            nowProvider: { today }
        )

        // 本机今日录得 2.0% 掉额
        _ = tracker.recordQuotas([
            QuotaBucket(id: "g-w", group: "Gemini", window: "weekly", remainingPct: 80.0, exactRemainingPct: 80.0),
        ])
        _ = tracker.recordQuotas([
            QuotaBucket(id: "g-w", group: "Gemini", window: "weekly", remainingPct: 78.0, exactRemainingPct: 78.0),
        ])

        // 远端 Mac mini 既录得今日更高采样 6.5%，又补充了昨天本机离线时的 8.2%
        let remoteShard = DailyUsageDeviceShard(
            deviceId: "mac-mini-remote",
            deviceName: "Mac mini",
            dateKey: "2026-12-16",
            updatedAtSec: today.timeIntervalSince1970,
            conversations: [:],
            recentDays: [],
            quotaHistoryByGroup: [
                "gemini": [
                    DailyQuotaHistoryEntry(dateKey: "2026-12-15", groupKey: "gemini", droppedWeeklyPct: 8.2),
                    DailyQuotaHistoryEntry(dateKey: "2026-12-16", groupKey: "gemini", droppedWeeklyPct: 6.5),
                ],
            ]
        )
        DailyUsageSyncEngine.writeShardAtomically(remoteShard, to: syncDirURL)

        let snap = tracker.syncNow()
        let history = snap.quotaHistory(forGroupPrefix: "Gemini")
        let yest = try XCTUnwrap(history.first(where: { $0.dateKey == "2026-12-15" }))
        let cur = try XCTUnwrap(history.first(where: { $0.dateKey == "2026-12-16" }))

        XCTAssertEqual(yest.droppedWeeklyPct, 8.2, accuracy: 0.01)
        // 账号级共享配额按 max 去重（取 6.5%，不翻倍累加为 8.5%）
        XCTAssertEqual(cur.droppedWeeklyPct, 6.5, accuracy: 0.01)
    }

    func testSameDayOfficialResetSlicesAfterResetPctAndExcludesPreviousCycleDays() throws {
        let calendar = Calendar.current
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 12)))
        let iso = ISO8601DateFormatter()
        let oldResetISO = iso.string(from: try XCTUnwrap(
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 6))
        ))
        let currentResetISO = iso.string(from: try XCTUnwrap(
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 6))
        ))

        let daily = DailyUsageSnapshot(
            dateKey: "2026-12-16",
            totalTokens: 0, inputTokens: 0, cachedTokens: 0, outputTokens: 0,
            thinkingTokens: 0, candidateTokens: 0, stepCount: 0, conversationCount: 0,
            quotaHistoryByGroup: [
                "gemini": [
                    DailyQuotaHistoryEntry(
                        dateKey: "2026-12-12", groupKey: "gemini", droppedWeeklyPct: 15.0,
                        didReset: false, cycleResetISO: oldResetISO
                    ),
                    DailyQuotaHistoryEntry(
                        dateKey: "2026-12-13", groupKey: "gemini", droppedWeeklyPct: 14.0,
                        droppedBeforeResetPct: 10.0, droppedAfterResetPct: 4.0,
                        didReset: true, cycleResetISO: currentResetISO
                    ),
                    DailyQuotaHistoryEntry(
                        dateKey: "2026-12-16", groupKey: "gemini", droppedWeeklyPct: 8.0,
                        didReset: false, cycleResetISO: currentResetISO
                    ),
                ],
            ]
        )

        let bucket = QuotaBucket(id: "g-w", group: "Gemini", window: "weekly", remainingPct: 88.0, resetTime: currentResetISO)
        let cycle = try XCTUnwrap(ComposerStatusBarDrawerEvaluator.buildWeeklyCycleBreakdown(
            bucket: bucket,
            groupPrefix: "Gemini",
            dailyUsage: daily,
            resetCountdownText: "3d18h 后重置",
            now: now
        ))

        // 重置前一日 12-12 归属上一周期，不应混入当前周期柱状图
        XCTAssertFalse(cycle.days.contains(where: { $0.dateKey == "2026-12-12" }))
        let resetDay = try XCTUnwrap(cycle.days.first(where: { $0.dateKey == "2026-12-13" }))
        XCTAssertTrue(resetDay.didReset)
        XCTAssertEqual(resetDay.droppedPct ?? -1, 4.0, accuracy: 0.01)
        XCTAssertNil(cycle.untrackedPct)
    }

    func testSchemeAPureTruthUntrackedDeltaAverageAndFutureDays() throws {
        let calendar = Calendar.current
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 1)))
        let resetDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 19)))
        let resetISO = ISO8601DateFormatter().string(from: resetDate)

        // 仅今日 12-16 有 2.4% 实测记录，前面几天为空；官方当前剩余 70.6%（本周期共已用 29.4%）
        let daily = DailyUsageSnapshot(
            dateKey: "2026-12-16",
            totalTokens: 0, inputTokens: 0, cachedTokens: 0, outputTokens: 0,
            thinkingTokens: 0, candidateTokens: 0, stepCount: 0, conversationCount: 0,
            quotaHistoryByGroup: [
                "gemini": [
                    DailyQuotaHistoryEntry(
                        dateKey: "2026-12-16", groupKey: "gemini", droppedWeeklyPct: 2.4,
                        cycleResetISO: resetISO
                    ),
                ],
            ]
        )
        let snap = TelemetrySnapshot(
            conversationId: "c1", conversationTitle: "Test", recentConversations: [],
            stats: .empty(),
            quotas: [
                QuotaBucket(id: "g-5", group: "Gemini", window: "5h", remainingPct: 92.5),
                QuotaBucket(id: "g-w", group: "Gemini", window: "weekly", remainingPct: 70.6, resetTime: resetISO),
            ],
            timestampMs: 0,
            dailyUsage: daily
        )

        let drawer = ComposerStatusBarDrawerEvaluator.evaluate(
            snapshot: snap,
            preferences: .defaultPreferences,
            now: now
        )
        let cycle = try XCTUnwrap(drawer.quotaWeekly.weeklyCycle)

        XCTAssertEqual(cycle.groupDisplayName, "Gemini")
        XCTAssertEqual(cycle.usedPct, 29.4, accuracy: 0.01)
        XCTAssertEqual(cycle.untrackedPct ?? 0, 27.0, accuracy: 0.01)
        XCTAssertGreaterThan(cycle.dailyAverageUsedPct, 0)
        XCTAssertNotNil(cycle.remainingDailyBudgetPct)
        XCTAssertEqual(cycle.days.first(where: { $0.dateKey == "2026-12-16" })?.kind, .today)
        XCTAssertEqual(cycle.days.first(where: { $0.dateKey == "2026-12-16" })?.droppedPct ?? -1, 2.4, accuracy: 0.01)
        XCTAssertNil(cycle.days.first(where: { $0.dateKey == "2026-12-15" })?.droppedPct)
        XCTAssertEqual(cycle.days.first(where: { $0.dateKey == "2026-12-18" })?.kind, .future)
        XCTAssertNil(cycle.days.first(where: { $0.dateKey == "2026-12-18" })?.droppedPct)
    }

    private static func utcCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }
}
