import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// 一体式无 Tab 液态玻璃状态条展开抽屉 Core 模型、上下文轨迹、Top 4 增量、固定包络穿透与动效单测
final class ComposerStatusBarDrawerTests: XCTestCase {
    private let hostFrame = CGRect(x: 0, y: 30, width: 1440, height: 870)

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
        XCTAssertEqual(model.context.autoCompactLineTokens, 425_000)
        XCTAssertEqual(model.context.remainingToCompactTokens, 80_000)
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
        XCTAssertEqual(emptyModel.context.cachedTokens, 0)
        XCTAssertEqual(emptyModel.context.inputTokens, 0)
        XCTAssertFalse(emptyModel.quota5h.hasData)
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

    func testFixedEnvelopePreservesBarAndSwitchesPassthroughInteractiveRects() throws {
        let composerFrame = CGRect(x: 320, y: 64, width: 760, height: 82)
        let ballFrame = CGRect(x: composerFrame.midX - 18, y: composerFrame.maxY + 2, width: 36, height: 36)

        let legacyLayout = try XCTUnwrap(
            ComposerStatusBarLayoutCalculator.solveLayout(
                composerFrameCocoa: composerFrame,
                hostFrameCocoa: hostFrame,
                visibleScreenFrame: hostFrame
            )
        )
        XCTAssertEqual(legacyLayout.drawerEnvelopeTopReserve, 0)

        let drawerLayout = try XCTUnwrap(
            ComposerStatusBarLayoutCalculator.solveLayout(
                composerFrameCocoa: composerFrame,
                hostFrameCocoa: hostFrame,
                visibleScreenFrame: hostFrame,
                floatingControlFrameCocoa: ballFrame,
                drawerEnvelope: ComposerStatusBarDrawerEnvelopeConfig(uiScale: 1.0, petRoofHeight: 82)
            )
        )
        XCTAssertEqual(drawerLayout.barFrameCocoa.width, legacyLayout.barFrameCocoa.width)
        XCTAssertGreaterThan(drawerLayout.drawerEnvelopeTopReserve, 250)
        XCTAssertNotNil(drawerLayout.splitGap)
        assertCollapsedAndExpandedInteractiveRects(drawerLayout: drawerLayout)
    }

    func testDrawerHeightClampsSafelyNearTopAndEnablesScrollFallback() {
        let tightHost = CGRect(x: 100, y: 400, width: 900, height: 320)
        let highBar = CGRect(x: 150, y: 500, width: 700, height: 26)
        let resolved = ComposerStatusBarDrawerLayoutPlanner.resolveExpandedHeight(
            hasDiagnostics: true,
            barFrameCocoa: highBar,
            hostFrameCocoa: tightHost,
            visibleScreenFrame: tightHost,
            uiScale: 1.0,
            petRoofHeight: 0
        )
        XCTAssertLessThanOrEqual(resolved.totalHeight, 168)
        XCTAssertGreaterThan(resolved.totalHeight, highBar.height)
        XCTAssertTrue(resolved.needsScrollFallback)
    }

    func testMotionSpecsAndReduceMotionFallbackAndSemanticDualTokens() {
        let expand = ComposerStatusBarDrawerLayoutPlanner.resolvedTransitionSpec(isExpanding: true, reduceMotion: false)
        XCTAssertTrue(expand.usesSpring)
        XCTAssertEqual(expand.duration, 0.36, accuracy: 0.001)
        XCTAssertEqual(expand.bounce, 0.16, accuracy: 0.001)

        let collapse = ComposerStatusBarDrawerLayoutPlanner.resolvedTransitionSpec(isExpanding: false, reduceMotion: false)
        XCTAssertTrue(collapse.usesTimingCurve)
        XCTAssertEqual(collapse.duration, 0.21, accuracy: 0.001)

        let reduced = ComposerStatusBarDrawerLayoutPlanner.resolvedTransitionSpec(isExpanding: true, reduceMotion: true)
        XCTAssertFalse(reduced.usesSpring)
        XCTAssertFalse(reduced.usesTimingCurve)
        XCTAssertEqual(reduced.duration, 0.14, accuracy: 0.001)

        XCTAssertNotEqual(SemanticTokens.textPrimarySpec.light.hexRGB, SemanticTokens.textPrimarySpec.dark.hexRGB)
        XCTAssertNotEqual(SemanticTokens.dangerSpec.light.hexRGB, SemanticTokens.dangerSpec.dark.hexRGB)
        XCTAssertNotEqual(ComposerStatusBarDrawerDismissReason.outsideMouseDown, .escapeKey)
        XCTAssertNotEqual(ComposerStatusBarDrawerDismissReason.hostDeactivated, .hostPopupObscured)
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
}

private extension ComposerStatusBarDrawerTests {
    func assertCollapsedAndExpandedInteractiveRects(drawerLayout: ComposerStatusBarLayout) {
        let petRectInBar = CGRect(x: 120, y: 12, width: 42, height: 42)
        let expanded = ComposerStatusBarDrawerLayoutPlanner.resolveExpandedHeight(
            hasDiagnostics: true,
            barFrameCocoa: drawerLayout.barFrameCocoa,
            hostFrameCocoa: hostFrame,
            visibleScreenFrame: hostFrame,
            uiScale: 1.0,
            petRoofHeight: 82
        )
        XCTAssertFalse(expanded.needsScrollFallback)

        let collapsedRects = ComposerStatusBarDrawerLayoutPlanner.resolveInteractiveRectsInPanel(
            layout: drawerLayout,
            isDrawerExpanded: false,
            expandedTotalHeight: expanded.totalHeight,
            petHitRectInBar: petRectInBar,
            petRoofHeight: 82
        )
        XCTAssertEqual(collapsedRects.count, 3)
        let hoverPoint = CGPoint(x: drawerLayout.barRectInPanel.midX, y: drawerLayout.barRectInPanel.maxY + 120)
        XCTAssertFalse(collapsedRects.contains(where: { $0.contains(hoverPoint) }))

        let expandedRects = ComposerStatusBarDrawerLayoutPlanner.resolveInteractiveRectsInPanel(
            layout: drawerLayout,
            isDrawerExpanded: true,
            expandedTotalHeight: expanded.totalHeight,
            petHitRectInBar: petRectInBar,
            petRoofHeight: 82
        )
        XCTAssertEqual(expandedRects.count, 2)
        XCTAssertEqual(expandedRects[0].height, expanded.totalHeight, accuracy: 0.5)
        XCTAssertTrue(expandedRects[0].contains(hoverPoint))
        XCTAssertGreaterThan(expandedRects[1].minY, collapsedRects[2].minY + 200)
    }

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
