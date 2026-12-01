import Foundation
import XCTest
@testable import AgyPulseCore

/// 后台安检配额高精度采样、跨重置掉额实测、零掉额降噪与历史等效轮次单元测试
final class BackgroundAuditQuotaImpactTests: XCTestCase {
    func testParseQuotaBucketsPreservesExactTwoDecimalRemainingPct() throws {
        let json = """
        {
          "response": {
            "groups": [
              {
                "displayName": "Gemini",
                "buckets": [
                  { "bucketId": "gemini-5h", "window": "5h", "remainingFraction": 0.8814, "resetTime": "1h 5m" },
                  { "bucketId": "gemini-weekly", "window": "weekly", "remainingFraction": 0.5812, "resetTime": "2d 21h" }
                ]
              }
            ]
          }
        }
        """
        let buckets = try LanguageServerQuotaClient.parseQuotaBuckets(from: Data(json.utf8))
        XCTAssertEqual(buckets.count, 2)
        XCTAssertEqual(buckets[0].remainingPct, 88.1, accuracy: 0.001)
        XCTAssertEqual(buckets[0].exactRemainingPct, 88.14, accuracy: 0.001)
        XCTAssertEqual(buckets[1].remainingPct, 58.1, accuracy: 0.001)
        XCTAssertEqual(buckets[1].exactRemainingPct, 58.12, accuracy: 0.001)
    }

    func testTrackerMeasuresFullWindowDropAndHandlesResetJump() {
        let base = Date(timeIntervalSince1970: 1_796_032_000)
        var tracker = BackgroundAuditQuotaImpactTracker()

        // 采样序列：82.00% -> 80.00%（掉 2.00%），随后 5h 重置跳回 100.00% -> 97.00%（再掉 3.00%），总掉额应为 5.00%
        XCTAssertTrue(tracker.record(quotas: makeGeminiQuotas(pct5h: 82.00, pctWeekly: 60.00), at: base))
        XCTAssertFalse(tracker.record(quotas: makeGeminiQuotas(pct5h: 82.00, pctWeekly: 60.00), at: base.addingTimeInterval(15)))
        XCTAssertTrue(tracker.record(quotas: makeGeminiQuotas(pct5h: 80.00, pctWeekly: 59.50), at: base.addingTimeInterval(60)))
        XCTAssertTrue(tracker.record(
            quotas: makeGeminiQuotas(pct5h: 100.00, pctWeekly: 59.50, reset5h: "4h 59m"),
            at: base.addingTimeInterval(90)
        ))
        XCTAssertTrue(tracker.record(
            quotas: makeGeminiQuotas(pct5h: 97.00, pctWeekly: 59.00, reset5h: "4h 58m"),
            at: base.addingTimeInterval(140)
        ))
        XCTAssertEqual(tracker.samples.count, 4)

        let events = [
            makeEvent(at: base.addingTimeInterval(20), dur: 5.0),
            makeEvent(at: base.addingTimeInterval(110), dur: 6.0),
        ]
        let impact = tracker.evaluate(
            events: events,
            shareRatio: 0.50,
            totalAuditTokens: 320_000,
            latestContextTokens: 160_000
        )

        XCTAssertEqual(impact?.state, .measured)
        XCTAssertEqual(impact?.quotaGroupName, "Gemini")
        XCTAssertEqual(impact?.observedDrop5hPct ?? -1, 5.0, accuracy: 0.001)
        XCTAssertEqual(impact?.observedDropWeeklyPct ?? -1, 1.0, accuracy: 0.001)
        XCTAssertEqual(impact?.estimatedAudit5hPct ?? -1, 2.5, accuracy: 0.001)
        XCTAssertEqual(impact?.estimatedAuditWeeklyPct ?? -1, 0.5, accuracy: 0.001)
        XCTAssertEqual(impact?.equivalentContextTurns ?? -1, 2.0, accuracy: 0.01)
        XCTAssertEqual(impact?.hasNegligibleMeasuredDrop, false)
    }

    func testTrackerDetectsNegligibleDropPartialAndHistoricalUnobserved() {
        let base = Date(timeIntervalSince1970: 1_796_032_500)
        var emptyTracker = BackgroundAuditQuotaImpactTracker()
        let pastEvent = makeEvent(at: base.addingTimeInterval(-600), dur: 4.5)

        let historical = emptyTracker.evaluate(
            events: [pastEvent],
            shareRatio: 0.30,
            totalAuditTokens: 240_000,
            latestContextTokens: 120_000
        )
        XCTAssertEqual(historical?.state, .historicalUnobserved)
        XCTAssertEqual(historical?.equivalentContextTurns ?? -1, 2.0, accuracy: 0.01)
        XCTAssertEqual(historical?.hasNegligibleMeasuredDrop, false)

        // 记录无掉额采样（期间 5h/weekly 完全未掉额）
        XCTAssertTrue(emptyTracker.record(quotas: makeGeminiQuotas(pct5h: 90.00, pctWeekly: 70.00), at: base))
        _ = emptyTracker.record(quotas: makeGeminiQuotas(pct5h: 90.00, pctWeekly: 70.00), at: base.addingTimeInterval(60))

        let liveEvent = makeEvent(at: base.addingTimeInterval(10), dur: 5.0)
        let zeroDrop = emptyTracker.evaluate(
            events: [liveEvent],
            shareRatio: 0.80,
            totalAuditTokens: 93_000,
            latestContextTokens: 160_000
        )
        XCTAssertEqual(zeroDrop?.state, .measured)
        XCTAssertTrue(zeroDrop?.hasNegligibleMeasuredDrop == true)

        // 同时含历史事件与实时事件 → .partial
        let partial = emptyTracker.evaluate(
            events: [pastEvent, liveEvent],
            shareRatio: 0.80,
            totalAuditTokens: 186_000,
            latestContextTokens: 160_000
        )
        XCTAssertEqual(partial?.state, .partial)
        XCTAssertEqual(partial?.measuredEventCount, 1)
        XCTAssertEqual(partial?.totalEventCount, 2)
    }

    private func makeGeminiQuotas(
        pct5h: Double,
        pctWeekly: Double,
        reset5h: String = "2h 10m"
    ) -> [QuotaBucket] {
        [
            QuotaBucket(
                id: "gemini-5h", group: "Gemini", window: "5h",
                remainingPct: ProtobufWireDecoder.roundTo1(pct5h),
                exactRemainingPct: pct5h,
                resetTime: reset5h
            ),
            QuotaBucket(
                id: "gemini-weekly", group: "Gemini", window: "weekly",
                remainingPct: ProtobufWireDecoder.roundTo1(pctWeekly),
                exactRemainingPct: pctWeekly,
                resetTime: "3d 5h"
            ),
        ]
    }

    private func makeEvent(at time: Date, dur: Double) -> BackgroundAuditEvent {
        BackgroundAuditEvent(
            timestamp: time,
            monitorName: "deep_policy_review",
            trajectoryChars: 288_000,
            estimatedTokens: 90_000,
            precheckStartTime: time.addingTimeInterval(-1.0),
            completedAt: time.addingTimeInterval(dur),
            durationSec: dur
        )
    }
}
