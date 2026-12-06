import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// 状态条窄聊天区宽度预算防溢出与逐级折叠降级回归单测
final class ComposerStatusBarWidthBudgetTests: XCTestCase {
    private let fixedNow = Date(timeIntervalSince1970: 1_795_400_000)

    func testNarrowChatWidthsWithCompactAndFiveDigitTokensNeverExceedBudget() {
        let snapshot = makeHeavySnapshot()
        let prefs = DropletDisplayPreferences(contextCapMode: .practical500k, showQuotaDecimals: true)

        for width in [480 as CGFloat, 540, 580, 600, 620] {
            let model = ComposerStatusBarEvaluator.evaluate(
                snapshot: snapshot,
                preferences: prefs,
                availableWidth: width,
                now: fixedNow
            )
            let required = ComposerStatusBarEvaluator.estimateSingleRowRequiredWidth(
                segments: model.segments,
                style: model.style
            )
            XCTAssertLessThanOrEqual(
                required,
                width,
                "availableWidth=\(width) 下估算总宽 \(required) 超出预算，存在切平圆角风险"
            )
            XCTAssertEqual(model.segments.first?.id, "context")
            XCTAssertEqual(model.segments.last?.id, "speed")
        }

        // 580pt（608pt NSPanel 扣除 28pt 阴影）含多压缩与长上下文时必须折叠低优分段防溢出
        let at580 = ComposerStatusBarEvaluator.evaluate(
            snapshot: snapshot, preferences: prefs, availableWidth: 580, now: fixedNow
        )
        let ids580 = at580.segments.map(\.id)
        XCTAssertFalse(ids580.contains("session"))
        XCTAssertFalse(ids580.contains("compact"))

        // 540pt 继续逐级折叠上下文明细，保留百分比与核心配额/速度
        let at540 = ComposerStatusBarEvaluator.evaluate(
            snapshot: snapshot, preferences: prefs, availableWidth: 540, now: fixedNow
        )
        XCTAssertNil(at540.segments.first(where: { $0.id == "context" })?.detail)
        XCTAssertTrue(at540.segments.contains(where: { $0.id == "cache" }))

        // 480pt 折叠配额倒计时以保住核心百分比、缓存与速度
        let at480 = ComposerStatusBarEvaluator.evaluate(
            snapshot: snapshot, preferences: prefs, availableWidth: 480, now: fixedNow
        )
        XCTAssertNil(at480.segments.first(where: { $0.id == "quota_5h" })?.detail)
        XCTAssertNil(at480.segments.first(where: { $0.id == "quota_weekly" })?.detail)
    }

    func testWideWindowRetainsAllSevenSegmentsWithoutDegradation() {
        let snapshot = makeHeavySnapshot()
        let prefs = DropletDisplayPreferences(contextCapMode: .practical500k, showQuotaDecimals: true)

        let at760 = ComposerStatusBarEvaluator.evaluate(
            snapshot: snapshot, preferences: prefs, availableWidth: 760, now: fixedNow
        )
        XCTAssertEqual(
            at760.segments.map(\.id),
            ["context", "quota_5h", "quota_weekly", "cache", "compact", "session", "speed"]
        )
        XCTAssertEqual(at760.segments[0].detail, "272.6k/500.0k")
        XCTAssertEqual(at760.segments[1].label, "Claude 5h")
        XCTAssertNotNil(at760.segments[1].detail)
        XCTAssertNotNil(at760.segments[2].detail)
        XCTAssertEqual(at760.segments[4].value, "4(54s)")
        XCTAssertEqual(at760.segments[6].value, "238 t/s")
    }

    private func makeHeavySnapshot() -> TelemetrySnapshot {
        let model = "Claude Opus 4 (High)"
        let summary = ConversationSummaryMetrics(
            stepCount: 24,
            latestStreamTps: 238.4,
            latestE2eTps: 145.0,
            latestTtftSec: 1.1,
            latestContextTokens: 272_600,
            latestOutputTokens: 1200,
            avgStreamTps: 180.0,
            avgE2eTps: 120.0,
            peakStreamTps: 260.0,
            sumInput: 1_200_000,
            sumCached: 9_800_000,
            sumOutput: 85_000,
            sumThink: 24_000,
            sumCandidate: 61_000,
            cacheHitRate: 87.2,
            totalDurationSec: 420.0,
            compactCount: 4,
            lastCompactDurationSec: 54.0
        )
        let step = StepMetrics(
            idx: 24, modelId: 1437, modelLabel: model, ttftSec: 1.1, streamSec: 4.0, totalSec: 5.1,
            inputTokens: 12_000, cachedTokens: 260_600, contextTokens: 272_600, thinkingTokens: 400,
            candidateTokens: 800, outputTokens: 1200, streamTps: 238.4, e2eTps: 145.0,
            displayTps: 238.4, isOneShot: false, actions: [], thinkingPreview: ""
        )
        let stats = ConversationStatsSnapshot(
            conversationId: "conv-narrow-heavy", exists: true, activeModel: model, modelsUsed: [model],
            liveActivity: .idleWaiting, steps: [step], trendSteps: [], totalSteps: 24,
            hasMoreSteps: false, cappedByMaxLimit: false, appliedLimit: 40, maxStepLimit: 2000,
            stepsFingerprint: "fp-heavy", summary: summary, orchestrator: nil
        )
        let quotas = [
            QuotaBucket(id: "3p-5h", group: "Claude and GPT models", window: "5h",
                        remainingPct: 89.2, resetTime: isoAfter(2 * 3600 + 16 * 60)),
            QuotaBucket(id: "3p-weekly", group: "Claude and GPT models", window: "weekly",
                        remainingPct: 97.3, resetTime: isoAfter(6 * 86400 + 21 * 3600)),
        ]
        return TelemetrySnapshot(
            conversationId: "conv-narrow-heavy", conversationTitle: "窄窗测试",
            recentConversations: [], stats: stats, quotas: quotas, timestampMs: 0
        )
    }

    private func isoAfter(_ seconds: TimeInterval) -> String {
        ISO8601DateFormatter().string(from: fixedNow.addingTimeInterval(seconds))
    }
}
