import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// 一体式无 Tab 液态玻璃状态条展开抽屉 Core 模型、上下文轨迹、Top 4 增量、固定包络穿透与动效单测
final class ComposerStatusBarDrawerTests: XCTestCase {
    func testDrawerEvaluatesRealCachedAndInputTokensWithoutHardcodedNoise() {
        let now = Date(timeIntervalSince1970: 1_795_400_000)
        let steps = [
            makeStep(idx: 1, input: 12_000, cached: 48_000, displayTps: 52.0, kind: .read, badge: "读取", text: "FileA.swift"),
            makeStep(idx: 2, input: 33_000, cached: 312_000, displayTps: 68.4, kind: .cmd, badge: "终端", text: "swift test"),
        ]
        let snapshot = makeSnapshot(title: "重构状态条展开抽屉", model: "Gemini 2.5 Pro", steps: steps, compactCount: 2, now: now)
        var prefs = DropletDisplayPreferences.defaultPreferences
        prefs.contextCapMode = .practical500k

        let model = ComposerStatusBarDrawerEvaluator.evaluate(snapshot: snapshot, preferences: prefs, now: now)

        XCTAssertEqual(model.header.conversationTitle, "重构状态条展开抽屉")
        XCTAssertEqual(model.header.modelLabel, "Gemini 2.5 Pro")
        XCTAssertTrue(model.context.hasSteps)
        XCTAssertEqual(model.context.capTokens, 500_000)
        XCTAssertEqual(model.context.cachedTokens, 312_000)
        XCTAssertEqual(model.context.inputTokens, 33_000)
        XCTAssertEqual(model.context.usedTokens, 345_000)
        XCTAssertEqual(model.context.autoCompactLineTokens, 500_000)
        XCTAssertEqual(model.context.autoCompactLineRatio, 1.0, accuracy: 0.0001)
        XCTAssertEqual(model.context.autoCompactLineShortLabel, "500k")
        XCTAssertEqual(model.context.remainingToCompactTokens, 155_000)
        XCTAssertEqual(model.context.exceededCompactTokens, 0)
        XCTAssertEqual(model.context.remainingTokens, 155_000)
        XCTAssertEqual(model.context.cachedRatio, 312_000.0 / 500_000.0, accuracy: 0.0001)
        XCTAssertEqual(model.context.inputRatio, 33_000.0 / 500_000.0, accuracy: 0.0001)
        XCTAssertEqual(model.context.compactCount, 2)
        XCTAssertEqual(model.context.usagePercent, 69)
        XCTAssertEqual(model.context.severity, .normal)
        XCTAssertTrue(model.quota5h.hasData)
        XCTAssertEqual(model.quota5h.percentText, "91.3%")
        XCTAssertTrue(model.quotaWeekly.hasData)
        XCTAssertEqual(model.quotaWeekly.percentText, "74.6%")
        XCTAssertEqual(model.speed.primaryTpsText, "68.4")
        XCTAssertEqual(model.speed.recentSparkValues, [52.0, 68.4])
        XCTAssertEqual(model.speed.ttftText, "0.9s")
    }

    func testDrawerGracefullyHandlesEmptyAndSingleStepWithoutDiagnosticsSkeleton() {
        let now = Date(timeIntervalSince1970: 1_795_400_000)
        let emptySnapshot = TelemetrySnapshot(
            conversationId: "empty",
            conversationTitle: "",
            recentConversations: [],
            stats: .empty(),
            quotas: [],
            timestampMs: 0
        )
        let emptyModel = ComposerStatusBarDrawerEvaluator.evaluate(
            snapshot: emptySnapshot,
            preferences: .defaultPreferences,
            now: now
        )
        XCTAssertFalse(emptyModel.context.hasSteps)
        XCTAssertEqual(emptyModel.context.usagePercent, 0)
        XCTAssertEqual(emptyModel.context.cachedTokens, 0)
        XCTAssertEqual(emptyModel.context.inputTokens, 0)
        XCTAssertFalse(emptyModel.quota5h.hasData)
        XCTAssertFalse(emptyModel.omits5hQuotaColumn)
        XCTAssertNil(emptyModel.quotaWeekly.trailingNoteText)
        XCTAssertEqual(emptyModel.quota5h.percentText, "-")
        XCTAssertEqual(emptyModel.quotaWeekly.percentText, "-")
        XCTAssertEqual(emptyModel.speed.primaryTpsText, "-")
        XCTAssertEqual(emptyModel.speed.ttftText, "-")
        XCTAssertNil(emptyModel.contextDiagnostics)

        let oneStepSnapshot = makeSnapshot(
            title: "单步会话",
            model: "Gemini 2.5 Pro",
            steps: [makeStep(idx: 1, input: 10_000, cached: 20_000, displayTps: 60.0)],
            compactCount: 0,
            now: now
        )
        let oneStepModel = ComposerStatusBarDrawerEvaluator.evaluate(
            snapshot: oneStepSnapshot,
            preferences: .defaultPreferences,
            now: now
        )
        XCTAssertNil(oneStepModel.contextDiagnostics)
    }

    func testContextDiagnosticsDetectsCompactionDropThresholdAndTop4StepDeltas() throws {
        let now = Date(timeIntervalSince1970: 1_795_400_000)
        let steps = makeDiagnosticSampleSteps()
        let snapshot = makeSnapshot(title: "长上下文诊断", model: "Gemini 2.5 Pro", steps: steps, compactCount: 2, now: now)
        let model = ComposerStatusBarDrawerEvaluator.evaluate(snapshot: snapshot, preferences: .defaultPreferences, now: now)

        let diag = try XCTUnwrap(model.contextDiagnostics)
        XCTAssertEqual(diag.startStepIdx, 1)
        XCTAssertEqual(diag.endStepIdx, 28)
        XCTAssertEqual(diag.startTokens, 40_000)
        XCTAssertEqual(diag.endTokens, 155_000)
        XCTAssertEqual(model.speed.recentSparkValues, [62.0, 64.0, 66.0, 68.0, 70.0, 72.0])

        XCTAssertTrue(diag.points.first(where: { $0.stepIdx == 8 })?.isCompactionDrop == true)
        XCTAssertFalse(diag.points.first(where: { $0.stepIdx == 12 })?.isCompactionDrop == true)
        let latestDrop = try XCTUnwrap(diag.latestCompactionDrop)
        XCTAssertEqual(latestDrop.stepIdx, 19)
        XCTAssertEqual(latestDrop.dropTokens, 118_000)

        XCTAssertEqual(diag.topDeltas.map(\.stepIdx), [5, 15, 25, 3])
        XCTAssertEqual(diag.topDeltas.map(\.deltaTokens), [80_000, 60_000, 48_000, 30_000])
        XCTAssertEqual(diag.topDeltas.first?.actionBadge, "终端")
        XCTAssertEqual(diag.topDeltas.first?.actionText, "swift test")
        XCTAssertEqual(diag.topDeltas.first?.ratioToMaxDelta ?? 0, 1.0, accuracy: 0.001)
    }

    func testQuotaResetCountdownFormatsImminentAndNormalResetsCleanly() {
        let now = Date(timeIntervalSince1970: 1_795_400_000)
        let iso = ISO8601DateFormatter()
        let quotas = [
            QuotaBucket(
                id: "gemini-5h",
                group: "Gemini",
                window: "5h",
                remainingPct: 80.0,
                resetTime: iso.string(from: now.addingTimeInterval(-10))
            ),
            QuotaBucket(
                id: "gemini-wk",
                group: "Gemini",
                window: "weekly",
                remainingPct: 50.0,
                resetTime: iso.string(from: now.addingTimeInterval(35))
            ),
        ]
        let snapshot = TelemetrySnapshot(
            conversationId: "quota-reset-edge",
            conversationTitle: "配额边界",
            recentConversations: [],
            stats: .empty(),
            quotas: quotas,
            timestampMs: Int64(now.timeIntervalSince1970 * 1000)
        )
        let model = ComposerStatusBarDrawerEvaluator.evaluate(
            snapshot: snapshot,
            preferences: .defaultPreferences,
            now: now
        )
        XCTAssertEqual(model.quota5h.resetCountdownText, L10n.tr("即将重置", en: "Resets soon"))
        XCTAssertFalse(model.quota5h.resetCountdownText.contains("即将 后重置"))
        XCTAssertEqual(model.quotaWeekly.resetCountdownText, L10n.tr("<1m 后重置", en: "Resets in <1m"))
    }

    func testAutoCompactLinePractical500kAndOverThreshold() throws {
        let now = Date(timeIntervalSince1970: 1_795_400_000)
        var practicalPrefs = DropletDisplayPreferences.defaultPreferences
        practicalPrefs.contextCapMode = .practical500k

        let geminiSteps = [
            makeStep(idx: 1, input: 100_000, cached: 310_000, displayTps: 20.0),
            makeStep(idx: 2, input: 2_400, cached: 450_000, displayTps: 17.1),
        ]
        let practicalModel = ComposerStatusBarDrawerEvaluator.evaluate(
            snapshot: makeSnapshot(title: "长会话接近压缩", model: "Gemini 2.5 Pro", steps: geminiSteps, compactCount: 0, now: now),
            preferences: practicalPrefs,
            now: now
        )
        XCTAssertEqual(practicalModel.context.capTokens, 500_000)
        XCTAssertEqual(practicalModel.context.usagePercent, 90)
        XCTAssertEqual(practicalModel.context.severity, .critical)
        XCTAssertEqual(practicalModel.context.autoCompactLineTokens, 500_000)
        XCTAssertEqual(practicalModel.context.autoCompactLineRatio, 1.0, accuracy: 0.0001)
        XCTAssertEqual(practicalModel.context.autoCompactLineShortLabel, "500k")
        XCTAssertEqual(practicalModel.context.remainingToCompactTokens, 47_600)
        XCTAssertEqual(practicalModel.context.exceededCompactTokens, 0)

        let practicalDiag = try XCTUnwrap(practicalModel.contextDiagnostics)
        XCTAssertEqual(practicalDiag.scaleMaxTokens, 600_000)
        XCTAssertEqual(practicalDiag.autoCompactLineTokens, 500_000)
        XCTAssertEqual(practicalDiag.autoCompactLineShortLabel, "500k")
        XCTAssertEqual(practicalDiag.autoCompactLineYRatio, 500_000.0 / 600_000.0, accuracy: 0.0001)

        let overSteps = [
            makeStep(idx: 1, input: 100_000, cached: 350_000, displayTps: 20.0),
            makeStep(idx: 2, input: 12_000, cached: 500_000, displayTps: 18.0),
        ]
        let overModel = ComposerStatusBarDrawerEvaluator.evaluate(
            snapshot: makeSnapshot(title: "冲破自动压缩线", model: "Gemini 2.5 Pro", steps: overSteps, compactCount: 0, now: now),
            preferences: practicalPrefs,
            now: now
        )
        XCTAssertEqual(overModel.context.remainingToCompactTokens, 0)
        XCTAssertEqual(overModel.context.exceededCompactTokens, 12_000)
    }

    func testAutoCompactLineModelWindowAndClaude200k() throws {
        let now = Date(timeIntervalSince1970: 1_795_400_000)
        var practicalPrefs = DropletDisplayPreferences.defaultPreferences
        practicalPrefs.contextCapMode = .practical500k
        var nativePrefs = DropletDisplayPreferences.defaultPreferences
        nativePrefs.contextCapMode = .modelWindow

        let geminiSteps = [
            makeStep(idx: 1, input: 100_000, cached: 310_000, displayTps: 20.0),
            makeStep(idx: 2, input: 2_400, cached: 450_000, displayTps: 17.1),
        ]
        let nativeModel = ComposerStatusBarDrawerEvaluator.evaluate(
            snapshot: makeSnapshot(title: "原生窗口", model: "Gemini 2.5 Pro", steps: geminiSteps, compactCount: 0, now: now),
            preferences: nativePrefs,
            now: now
        )
        XCTAssertEqual(nativeModel.context.capTokens, 1_000_000)
        XCTAssertEqual(nativeModel.context.autoCompactLineTokens, 500_000)
        XCTAssertEqual(nativeModel.context.autoCompactLineRatio, 0.5, accuracy: 0.0001)
        XCTAssertEqual(nativeModel.context.remainingToCompactTokens, 47_600)
        XCTAssertEqual(nativeModel.context.remainingTokens, 547_600)
        let nativeDiag = try XCTUnwrap(nativeModel.contextDiagnostics)
        XCTAssertEqual(nativeDiag.scaleMaxTokens, 1_000_000)
        XCTAssertEqual(nativeDiag.autoCompactLineYRatio, 0.5, accuracy: 0.0001)

        let claudeSteps = [makeStep(idx: 1, input: 20_000, cached: 120_000, displayTps: 45.0)]
        let claudeSnapshot = makeSnapshot(
            title: "Claude 200k 窗口",
            model: "Claude Opus 4 (High)",
            steps: claudeSteps,
            compactCount: 0,
            now: now
        )
        let claudePractical = ComposerStatusBarDrawerEvaluator.evaluate(
            snapshot: claudeSnapshot,
            preferences: practicalPrefs,
            now: now
        )
        XCTAssertEqual(claudePractical.context.capTokens, 500_000)
        XCTAssertEqual(claudePractical.context.autoCompactLineTokens, 200_000)
        XCTAssertEqual(claudePractical.context.autoCompactLineRatio, 0.4, accuracy: 0.0001)
        XCTAssertEqual(claudePractical.context.autoCompactLineShortLabel, "200k")

        let claudeNative = ComposerStatusBarDrawerEvaluator.evaluate(snapshot: claudeSnapshot, preferences: nativePrefs, now: now)
        XCTAssertEqual(claudeNative.context.capTokens, 200_000)
        XCTAssertEqual(claudeNative.context.autoCompactLineTokens, 200_000)
        XCTAssertEqual(claudeNative.context.autoCompactLineRatio, 1.0, accuracy: 0.0001)
        XCTAssertEqual(claudeNative.context.autoCompactLineShortLabel, "200k")
    }
}

private extension ComposerStatusBarDrawerTests {
    func makeDiagnosticSampleSteps() -> [StepMetrics] {
        [
            makeStep(idx: 1, input: 20_000, cached: 20_000, displayTps: 42.0),
            makeStep(idx: 3, input: 20_000, cached: 50_000, displayTps: 50.0, kind: .read, badge: "读取", text: "A.swift"),
            makeStep(idx: 5, input: 25_000, cached: 125_000, displayTps: 55.0, kind: .cmd, badge: "终端", text: "swift test"),
            makeStep(idx: 8, input: 15_000, cached: 120_000, displayTps: 60.0),
            makeStep(idx: 10, input: 18_000, cached: 127_000, displayTps: 61.0, kind: .edit, badge: "编辑", text: "B.swift"),
            makeStep(idx: 12, input: 10_000, cached: 125_000, displayTps: 62.0),
            makeStep(idx: 15, input: 45_000, cached: 150_000, displayTps: 64.0, kind: .mcp, badge: "MCP", text: "Figma"),
            makeStep(idx: 19, input: 12_000, cached: 65_000, displayTps: 66.0),
            makeStep(idx: 21, input: 22_000, cached: 80_000, displayTps: 68.0, kind: .web, badge: "检索", text: "Docs"),
            makeStep(idx: 25, input: 35_000, cached: 115_000, displayTps: 70.0, kind: .write, badge: "写入", text: "C.swift"),
            makeStep(idx: 28, input: 15_000, cached: 140_000, displayTps: 72.0, kind: .agent, badge: "代理", text: "Sub"),
        ]
    }

    func makeStep(
        idx: Int,
        input: Int,
        cached: Int,
        displayTps: Double,
        kind: ToolActionKind = .reply,
        badge: String = "回复",
        text: String = "Response"
    ) -> StepMetrics {
        StepMetrics(
            idx: idx,
            modelId: 1,
            modelLabel: "Gemini 2.5 Pro",
            ttftSec: 0.9,
            streamSec: 1.5,
            totalSec: 2.4,
            inputTokens: input,
            cachedTokens: cached,
            contextTokens: input + cached,
            thinkingTokens: 100,
            candidateTokens: 400,
            outputTokens: 500,
            streamTps: displayTps,
            e2eTps: displayTps * 0.85,
            displayTps: displayTps,
            isOneShot: false,
            actions: [ToolAction(kind: kind, badge: badge, text: text, detail: text)],
            thinkingPreview: ""
        )
    }

    func makeSnapshot(
        title: String,
        model: String,
        steps: [StepMetrics],
        compactCount: Int,
        now: Date
    ) -> TelemetrySnapshot {
        let stats = ConversationStatsSnapshot(
            conversationId: "conv-drawer-test",
            exists: !steps.isEmpty,
            activeModel: model,
            modelsUsed: [model],
            liveActivity: LiveActivity(state: .idle, title: "空闲 · 等待指令"),
            steps: steps,
            trendSteps: steps,
            totalSteps: steps.count,
            hasMoreSteps: false,
            cappedByMaxLimit: false,
            appliedLimit: 40,
            maxStepLimit: 2000,
            stepsFingerprint: "fp-\(steps.count)",
            summary: makeSummaryMetrics(steps: steps, compactCount: compactCount)
        )
        let iso = ISO8601DateFormatter()
        let quotas = [
            QuotaBucket(
                id: "gemini-5h", group: "Gemini", window: "5h",
                remainingPct: 91.3, resetTime: iso.string(from: now.addingTimeInterval(37 * 60))
            ),
            QuotaBucket(
                id: "gemini-wk", group: "Gemini", window: "weekly",
                remainingPct: 74.6, resetTime: iso.string(from: now.addingTimeInterval(5 * 86400 + 7 * 3600))
            ),
        ]
        return TelemetrySnapshot(
            conversationId: "conv-drawer-test",
            conversationTitle: title,
            recentConversations: [],
            stats: stats,
            quotas: quotas,
            timestampMs: Int64(now.timeIntervalSince1970 * 1000)
        )
    }

    func makeSummaryMetrics(steps: [StepMetrics], compactCount: Int) -> ConversationSummaryMetrics {
        let latest = steps.last
        let sumInput = steps.reduce(0) { $0 + $1.inputTokens }
        let sumCached = steps.reduce(0) { $0 + $1.cachedTokens }
        return ConversationSummaryMetrics(
            stepCount: steps.count,
            latestStreamTps: latest?.displayTps ?? 0,
            latestE2eTps: latest?.e2eTps ?? 0,
            latestTtftSec: latest?.ttftSec ?? 0,
            latestContextTokens: latest?.contextTokens ?? 0,
            latestOutputTokens: latest?.outputTokens ?? 0,
            avgStreamTps: steps.isEmpty ? 0 : steps.map(\.displayTps).reduce(0, +) / Double(steps.count),
            avgE2eTps: 50,
            peakStreamTps: steps.map(\.displayTps).max() ?? 0,
            sumInput: sumInput,
            sumCached: sumCached,
            sumOutput: steps.count * 500,
            sumThink: steps.count * 100,
            sumCandidate: steps.count * 400,
            cacheHitRate: (sumInput + sumCached) > 0
                ? Double(sumCached) / Double(sumInput + sumCached) * 100.0
                : 0,
            compactCount: compactCount
        )
    }
}
