import Foundation
import XCTest
@testable import AgyPulseCore

/// 冷启动显式加载态、已有缓存零等待直出与衍生子树后台懒加载单测
final class TelemetryLazyLoadingTests: XCTestCase {
    func testTelemetryLoadingStateDecodesLegacyJSONAndReflectsStatusBarAndDrawer() throws {
        let legacySnapshot = TelemetrySnapshot(
            conversationId: "conv-legacy", conversationTitle: "历史快照",
            recentConversations: [], stats: .empty(), quotas: [], timestampMs: 0
        )
        let encoded = try JSONEncoder().encode(legacySnapshot)
        let jsonStr = try XCTUnwrap(String(data: encoded, encoding: .utf8))
        let stripped = jsonStr.replacingOccurrences(
            of: #","loadingState":\{[^}]+\}"#, with: "", options: .regularExpression
        )
        let decoded = try JSONDecoder().decode(TelemetrySnapshot.self, from: Data(stripped.utf8))
        XCTAssertEqual(decoded.loadingState, .idle)

        let now = Date(timeIntervalSince1970: 1_795_400_000)
        let loadingSnap = makeLoadingSnapshot(now: now)
        assertLoadingStatusBarAndDrawer(loadingSnap, now: now)

        let readyBlankSnap = TelemetrySnapshot(
            conversationId: "", conversationTitle: "新会话", recentConversations: [],
            stats: .empty(), quotas: [], timestampMs: 0, loadingState: .idle
        )
        let readyBar = ComposerStatusBarEvaluator.evaluate(
            snapshot: readyBlankSnap, preferences: .defaultPreferences, availableWidth: 680, now: now
        )
        XCTAssertEqual(readyBar.segments.first(where: { $0.id == "context" })?.value, "0%")
        let readyDrawer = ComposerStatusBarDrawerEvaluator.evaluate(
            snapshot: readyBlankSnap, preferences: .defaultPreferences, now: now
        )
        XCTAssertFalse(readyDrawer.context.isLoading)
        XCTAssertFalse(readyDrawer.quota5h.isLoading)
        XCTAssertEqual(readyDrawer.quota5h.percentText, "-")
    }

    private func makeLoadingSnapshot(now: Date) -> TelemetrySnapshot {
        let cachedDaily = DailyUsageSnapshot(
            dateKey: DailyUsageSnapshot.dayKey(for: now), totalTokens: 462_000,
            inputTokens: 50_000, cachedTokens: 400_000, outputTokens: 12_000,
            thinkingTokens: 2_000, candidateTokens: 10_000, stepCount: 18, conversationCount: 3
        )
        return TelemetrySnapshot(
            conversationId: "", conversationTitle: "自动跟随活跃会话", recentConversations: [],
            stats: .empty(), quotas: [], timestampMs: 0, dailyUsage: cachedDaily,
            loadingState: TelemetryLoadingState(isSessionLoading: true, isQuotaLoading: true, isDailyUsageLoading: false)
        )
    }

    private func assertLoadingStatusBarAndDrawer(_ loadingSnap: TelemetrySnapshot, now: Date) {
        let bar = ComposerStatusBarEvaluator.evaluate(
            snapshot: loadingSnap, preferences: .defaultPreferences, availableWidth: 680, now: now
        )
        let ctxSeg = bar.segments.first { $0.id == "context" }
        XCTAssertEqual(ctxSeg?.value, "…")
        XCTAssertEqual(ctxSeg?.tone, .muted)
        XCTAssertTrue(bar.tooltipText.contains("正在加载活跃会话"))
        XCTAssertFalse(bar.tooltipText.contains("新会话"))

        let drawer = ComposerStatusBarDrawerEvaluator.evaluate(
            snapshot: loadingSnap, preferences: .defaultPreferences, now: now
        )
        XCTAssertEqual(drawer.header.liveActivityTitle, L10n.tr("正在加载会话…", en: "Loading session…"))
        XCTAssertTrue(drawer.context.isLoading)
        XCTAssertTrue(drawer.quota5h.isLoading)
        XCTAssertEqual(drawer.quota5h.percentText, "…")
        XCTAssertEqual(drawer.quota5h.resetCountdownText, L10n.tr("加载中…", en: "Loading…"))
        XCTAssertEqual(drawer.session.subtitleText, L10n.tr("正在读取会话…", en: "Loading session…"))
        XCTAssertTrue(drawer.today.hasData)
    }

    func testSessionTreeLazyLoadingDoesNotBlockFirstSnapshotAndCachesResult() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("agypulse-lazy-\(UUID().uuidString)")
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let tracker = SessionTreeUsageTracker(antigravityDir: tempDir)
        let rootId = "11111111-1111-1111-1111-111111111111"
        let childId = "22222222-2222-2222-2222-222222222222"
        let statuses: [String: ConversationSummaryRunStatus] = [
            childId: ConversationSummaryRunStatus(
                status: "CASCADE_RUN_STATUS_IDLE",
                notFullyIdle: false,
                killed: false,
                stepCount: 2,
                lastModifiedSec: 1_795_400_000,
                parentConversationId: rootId,
                agentName: "qa",
                nestingDepth: 1
            ),
        ]

        XCTAssertNil(tracker.cachedTreeUsage(rootConversationId: rootId))
        XCTAssertTrue(
            tracker.hasPotentialDescendants(
                rootConversationId: rootId,
                summaryStatuses: statuses,
                swarmSession: nil
            )
        )

        _ = tracker.resolveTreeUsage(
            rootConversationId: rootId,
            summaryStatuses: statuses,
            swarmSession: nil
        )
        XCTAssertNotNil(tracker.cachedTreeUsage(rootConversationId: rootId))
    }
}
