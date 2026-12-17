@testable import AgyPulseCore
import CoreGraphics
import Foundation
import XCTest

/// 双宿主 Provider 隔离与计算口径差异回归测试
final class HostProviderIsolationTests: XCTestCase {
    private let hostQuartz = CGRect(x: 0, y: 30, width: 2560, height: 1410)

    func testModalPolicyIsolationForPointerPassthroughAndNestedDialog() {
        let antigravityPolicy = AntigravityModalPolicy.shared
        let codexPolicy = CodexModalPolicy.shared

        let passthroughShell = HostInternalModalNodeDescriptor(
            role: "AXGroup", subrole: "", domId: "",
            classList: ["pointer-events-none", "fixed", "inset-0", "[contain:paint]"],
            frameQuartz: hostQuartz, hasVisibleContentChild: true
        )
        // Codex 策略放行分屏浏览器全屏透明穿透壳，且不将其加入 ignore（保留子树模态扫描）
        XCTAssertFalse(codexPolicy.isPortalBackdropOverlay(passthroughShell, hostQuartz: hostQuartz))
        XCTAssertFalse(codexPolicy.isFocusedFullscreenModalAncestor(passthroughShell, hostQuartz: hostQuartz))
        XCTAssertFalse(codexPolicy.shouldCountRootStackFullscreenSibling(passthroughShell))
        XCTAssertFalse(codexPolicy.shouldIgnorePortalNode(passthroughShell))
        XCTAssertTrue(codexPolicy.shouldTreatHitElementAsPassthrough(
            role: "AXGroup", domId: "", classList: passthroughShell.classList
        ))

        // Antigravity 策略维持严格既有语义，不受 Codex 特例影响
        XCTAssertTrue(antigravityPolicy.isPortalBackdropOverlay(passthroughShell, hostQuartz: hostQuartz))
        XCTAssertTrue(antigravityPolicy.isFocusedFullscreenModalAncestor(passthroughShell, hostQuartz: hostQuartz))
        XCTAssertTrue(antigravityPolicy.shouldCountRootStackFullscreenSibling(passthroughShell))
        XCTAssertFalse(antigravityPolicy.shouldTreatHitElementAsPassthrough(
            role: "AXGroup", domId: "", classList: passthroughShell.classList
        ))

        // 显式模态框与 pointer-events-auto 覆写即使在 Codex 下也正常拦截
        let realDialog = HostInternalModalNodeDescriptor(
            role: "AXDialog", subrole: "", domId: "", classList: ["pointer-events-none"],
            frameQuartz: CGRect(x: 900, y: 400, width: 420, height: 260), hasVisibleContentChild: true
        )
        XCTAssertTrue(codexPolicy.isPortalBackdropOverlay(realDialog, hostQuartz: hostQuartz))
        XCTAssertFalse(codexPolicy.shouldTreatHitElementAsPassthrough(
            role: "AXDialog", domId: "", classList: ["pointer-events-none", "fixed"]
        ))
    }

    func testMetricsPolicyContextAndAutoCompactDifference() {
        let agyPolicy = AntigravityMetricsPolicy.shared
        let codexPolicy = CodexMetricsPolicy.shared

        var codexStats = ConversationStatsSnapshot.empty()
        codexStats.activeModel = "GPT-5"
        codexStats.contextWindowTokens = 475_000

        // Codex 上报的 model_context_window 已经是有效上限，不再二次打 95 折，也不被 Antigravity 512k 覆写篡改
        let codexCap = codexPolicy.contextCapTokens(
            for: codexStats, modelName: "GPT-5", mode: .practical500k, overrideMode: .practical512k
        )
        XCTAssertEqual(codexCap, 475_000)
        XCTAssertEqual(
            codexPolicy.autoCompactTokens(for: codexStats, modelName: "GPT-5", capTokens: codexCap),
            475_000
        )

        var fallbackCodexStats = ConversationStatsSnapshot.empty()
        fallbackCodexStats.activeModel = "GPT-5"
        XCTAssertEqual(
            codexPolicy.contextCapTokens(
                for: fallbackCodexStats, modelName: "GPT-5", mode: .practical500k, overrideMode: nil
            ),
            258_400
        )

        // Antigravity 无上报窗口时遵循用户配置（practical500k / practical512k）
        var agyStats = ConversationStatsSnapshot.empty()
        agyStats.activeModel = "Gemini Pro"
        XCTAssertEqual(
            agyPolicy.contextCapTokens(
                for: agyStats, modelName: "Gemini Pro", mode: .practical500k, overrideMode: nil
            ),
            500_000
        )
        XCTAssertEqual(
            agyPolicy.contextCapTokens(
                for: agyStats, modelName: "Gemini Pro", mode: .practical500k, overrideMode: .practical512k
            ),
            524_288
        )
    }

    func testMetricsPolicyQuotaGroupAndCacheFreshnessIsolation() {
        let agyPolicy = AntigravityMetricsPolicy.shared
        let codexPolicy = CodexMetricsPolicy.shared

        XCTAssertEqual(codexPolicy.normalizedQuotaGroupKey(from: "ChatGPT"), "codex")
        XCTAssertEqual(agyPolicy.normalizedQuotaGroupKey(from: "GPT-5"), "claude")
        XCTAssertEqual(agyPolicy.normalizedQuotaGroupKey(from: "Gemini Pro"), "gemini")

        let weeklyBucket = QuotaBucket(
            id: "codex-primary-weekly", group: "ChatGPT", window: "weekly",
            remainingPct: 88.0, exactRemainingPct: 88.0, resetTime: nil
        )
        let pair = codexPolicy.matchQuotaPair(forModelName: "GPT-5", quotas: [weeklyBucket])
        XCTAssertEqual(pair.groupPrefix, "GPT")
        XCTAssertNil(pair.bucket5h)
        XCTAssertEqual(pair.bucketWeekly?.remainingPct, 88.0)
        XCTAssertEqual(codexPolicy.quotaGroupDisplayName(forGroupPrefix: pair.groupPrefix, bucket: weeklyBucket), "GPT")
        XCTAssertEqual(codexPolicy.shortQuotaTooltipGroupName(for: weeklyBucket), "ChatGPT")

        // 默认缓存保鲜阈值隔离：静默 360s 时 Antigravity 判定过期（>300s），Codex 仍未过期（<600s）
        let endedAt: Double = 1_700_000_000
        var stats = ConversationStatsSnapshot.empty()
        stats.totalSteps = 2
        stats.liveActivity = .idleWaiting
        stats.summary = ConversationSummaryMetrics(
            stepCount: 2, latestStreamTps: 60, latestE2eTps: 50, latestTtftSec: 1.0,
            latestContextTokens: 80_000, latestOutputTokens: 200, avgStreamTps: 60, avgE2eTps: 50,
            peakStreamTps: 60, sumInput: 20_000, sumCached: 60_000, sumOutput: 200,
            sumThink: 20, sumCandidate: 180, cacheHitRate: 75.0, totalDurationSec: 4.0,
            compactCount: 0, lastCompactDurationSec: nil, cacheBreakdown: .empty,
            latestStepEndedAtSec: endedAt, latestStepModelId: nil
        )
        let probeAt360s = Date(timeIntervalSince1970: endedAt + 360)
        XCTAssertEqual(
            agyPolicy.evaluateCacheFreshness(stats: stats, profile: .empty, now: probeAt360s)?.isLikelyExpired,
            true
        )
        XCTAssertEqual(
            codexPolicy.evaluateCacheFreshness(stats: stats, profile: .empty, now: probeAt360s)?.isLikelyExpired,
            false
        )
        let probeAt650s = Date(timeIntervalSince1970: endedAt + 650)
        XCTAssertEqual(
            codexPolicy.evaluateCacheFreshness(stats: stats, profile: .empty, now: probeAt650s)?.isLikelyExpired,
            true
        )
    }

    func testDescriptorContractsBetweenHosts() {
        let agy = HostCoreProviderRegistry.provider(for: .antigravity).descriptor
        let codex = HostCoreProviderRegistry.provider(for: .codex).descriptor

        XCTAssertTrue(agy.supportsWindowURLRouteSignal)
        XCTAssertTrue(agy.supportsAntigravityPanelActions)
        XCTAssertTrue(agy.isPrimaryHostWebAreaURL("http://127.0.0.1:42000/index.html"))
        XCTAssertFalse(agy.isEmbeddedPreviewWebAreaURL("file:///tmp/demo.html"))

        XCTAssertFalse(codex.supportsWindowURLRouteSignal)
        XCTAssertFalse(codex.supportsAntigravityPanelActions)
        XCTAssertTrue(codex.isPrimaryHostWebAreaURL("app://-/index.html"))
        XCTAssertTrue(codex.isEmbeddedPreviewWebAreaURL("file:///tmp/demo.html"))
        XCTAssertTrue(codex.isEmbeddedPreviewWebAreaURL("https://openai.com"))
    }
}
