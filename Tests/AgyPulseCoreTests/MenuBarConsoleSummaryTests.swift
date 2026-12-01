import Foundation
import XCTest
@testable import AgyPulseCore

/// 菜单栏快捷控台摘要评估单元测试
final class MenuBarConsoleSummaryTests: XCTestCase {
    func testHiddenNoWindowAndIdleStates() {
        let emptyStats = ConversationStatsSnapshot.empty(conversationId: "empty")
        let emptySnapshot = TelemetrySnapshot(
            conversationId: "",
            conversationTitle: "测试会话",
            preselectedModelLabel: "Gemini 4",
            recentConversations: [],
            stats: emptyStats,
            quotas: [],
            timestampMs: 0
        )

        let hiddenSummary = MenuBarConsoleSummary.evaluate(
            snapshot: emptySnapshot,
            isManuallyHidden: true,
            hasHostWindow: true
        )
        XCTAssertEqual(hiddenSummary.statusTone, .inactive)
        XCTAssertEqual(hiddenSummary.statusSubtitle, "伴随浮窗已隐藏")

        let noWindowSummary = MenuBarConsoleSummary.evaluate(
            snapshot: emptySnapshot,
            isManuallyHidden: false,
            hasHostWindow: false
        )
        XCTAssertEqual(noWindowSummary.statusTone, .inactive)
        XCTAssertEqual(noWindowSummary.statusSubtitle, "等待 Antigravity 活跃窗口")
        XCTAssertEqual(noWindowSummary.sessionTitle, "未检测到活跃窗口")
        XCTAssertEqual(noWindowSummary.metricsLine, "打开或切回 Antigravity 后自动跟随显示")
        XCTAssertFalse(noWindowSummary.canCopySummary)

        let idleSummary = MenuBarConsoleSummary.evaluate(
            snapshot: emptySnapshot,
            isManuallyHidden: false,
            hasHostWindow: true
        )
        XCTAssertEqual(idleSummary.statusTone, .idle)
        XCTAssertEqual(idleSummary.statusSubtitle, "待机中 · Gemini 4")
        XCTAssertFalse(idleSummary.canCopySummary)
    }

    func testActiveStreamingState() {
        let liveStats = makeLiveStats()
        let liveSnapshot = TelemetrySnapshot(
            conversationId: "live",
            conversationTitle: "苹果设计规范",
            recentConversations: [],
            stats: liveStats,
            quotas: [],
            timestampMs: 1_000
        )
        let activeSummary = MenuBarConsoleSummary.evaluate(
            snapshot: liveSnapshot,
            isManuallyHidden: false,
            hasHostWindow: true
        )
        XCTAssertEqual(activeSummary.statusTone, .active)
        XCTAssertTrue(activeSummary.statusSubtitle.contains("运行中 · "))
        XCTAssertEqual(activeSummary.sessionTitle, "苹果设计规范")
        XCTAssertTrue(activeSummary.metricsLine.contains("tok/s"))
        XCTAssertTrue(activeSummary.metricsLine.contains("上下文"))
        XCTAssertTrue(activeSummary.metricsLine.contains("输出"))
        XCTAssertTrue(activeSummary.canCopySummary)
    }

    func testOrchestratorSummarySubtitleDisplaysPrimaryModel() {
        var orchStats = makeLiveStats()
        orchStats.activeModel = "Gemini 2.5 Flash (XHigh)"
        orchStats.modelsUsed = ["Gemini 2.5 Pro (XHigh)", "Gemini 2.5 Flash (XHigh)"]
        orchStats.orchestrator = OrchestratorSessionInfo(
            phase: .executing,
            primaryModelLabel: "Gemini 2.5 Pro (XHigh)",
            currentStepModelLabel: "Gemini 2.5 Flash (XHigh)"
        )
        let snapshot = TelemetrySnapshot(
            conversationId: "orch-live",
            conversationTitle: "双相编排测试",
            recentConversations: [],
            stats: orchStats,
            quotas: [],
            timestampMs: 2_000
        )
        let summary = MenuBarConsoleSummary.evaluate(
            snapshot: snapshot,
            isManuallyHidden: false,
            hasHostWindow: true
        )
        XCTAssertEqual(summary.statusTone, .active)
        XCTAssertEqual(summary.statusSubtitle, "运行中 · Orchestrator · 2.5 Pro (XHigh)")
    }

    func testDropletAndStatusBarCombinationStates() {
        let liveStats = makeLiveStats()
        let liveSnapshot = TelemetrySnapshot(
            conversationId: "live",
            conversationTitle: "纯状态条测试",
            recentConversations: [],
            stats: liveStats,
            quotas: [],
            timestampMs: 3_000
        )

        let statusBarOnly = MenuBarConsoleSummary.evaluate(
            snapshot: liveSnapshot,
            isManuallyHidden: false,
            hasHostWindow: true,
            isDropletEnabled: false,
            isStatusBarEnabled: true
        )
        XCTAssertEqual(statusBarOnly.statusTone, .active)
        XCTAssertTrue(statusBarOnly.statusSubtitle.contains("运行中 · "))

        let bothDisabled = MenuBarConsoleSummary.evaluate(
            snapshot: liveSnapshot,
            isManuallyHidden: false,
            hasHostWindow: true,
            isDropletEnabled: false,
            isStatusBarEnabled: false
        )
        XCTAssertEqual(bothDisabled.statusTone, .inactive)
        XCTAssertEqual(bothDisabled.statusSubtitle, "水滴与状态条均已关闭")
    }

    private func makeLiveStats() -> ConversationStatsSnapshot {
        let liveActivity = LiveActivity(state: .streaming, stepIdx: 3, title: "生成中")
        let summaryMetrics = ConversationSummaryMetrics(
            stepCount: 3,
            latestStreamTps: 265.1,
            latestE2eTps: 185.0,
            latestTtftSec: 1.4,
            latestContextTokens: 267_900,
            latestOutputTokens: 320,
            avgStreamTps: 265.1,
            avgE2eTps: 185.0,
            peakStreamTps: 265.1,
            sumInput: 10_000,
            sumCached: 257_900,
            sumOutput: 4_000,
            sumThink: 1_200,
            sumCandidate: 2_800,
            cacheHitRate: 90.0
        )
        return ConversationStatsSnapshot(
            conversationId: "test-conv",
            exists: true,
            activeModel: "Gemini 2.5 Flash",
            modelsUsed: ["Gemini 2.5 Flash"],
            liveActivity: liveActivity,
            steps: [],
            trendSteps: [],
            totalSteps: 3,
            hasMoreSteps: false,
            cappedByMaxLimit: false,
            appliedLimit: 40,
            maxStepLimit: 2000,
            stepsFingerprint: "test-conv:3",
            summary: summaryMetrics
        )
    }
}
