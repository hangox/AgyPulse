import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// 一体式抽屉阈值标签智能避让、固定包络穿透、安全钳制与动效降级单测
final class ComposerStatusBarDrawerLayoutTests: XCTestCase {
    private let hostFrame = CGRect(x: 0, y: 30, width: 1440, height: 870)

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

    func testThresholdLabelLayoutAvoidsCurveCollisionsAcrossOccupancyStates() {
        let canvasH = ComposerStatusBarDrawerLayoutPlanner.trajectoryCanvasHeight
        let maxTop = canvasH - ComposerStatusBarDrawerLayoutPlanner.thresholdLabelHeight

        // 1. 低占比轨迹（20% -> 42%）：右上角安全净空，维持经典 topTrailing
        let lowPoints = makeTrajectoryPoints([0.20, 0.30, 0.38, 0.42])
        let lowLayout = ComposerStatusBarDrawerLayoutPlanner.resolveThresholdLabelLayout(
            points: lowPoints,
            autoCompactLineYRatio: 0.85
        )
        XCTAssertEqual(lowLayout.placement, .topTrailing)
        XCTAssertFalse(lowLayout.needsBackdropShield)
        XCTAssertGreaterThanOrEqual(lowLayout.topOffsetPt, 0)
        XCTAssertLessThanOrEqual(lowLayout.topOffsetPt, maxTop)

        // 2. 高占比爬坡轨迹（35% -> 89%）：右端穿过 85% 线，智能切到左上角 topLeading 避让折线与末端圆点
        let climbPoints = makeTrajectoryPoints([0.35, 0.52, 0.71, 0.89])
        let climbLayout = ComposerStatusBarDrawerLayoutPlanner.resolveThresholdLabelLayout(
            points: climbPoints,
            autoCompactLineYRatio: 0.85
        )
        XCTAssertEqual(climbLayout.placement, .topLeading)
        XCTAssertTrue(climbLayout.isLeading)
        XCTAssertFalse(climbLayout.needsBackdropShield)
        XCTAssertGreaterThanOrEqual(climbLayout.topOffsetPt, 0)
        XCTAssertLessThanOrEqual(climbLayout.topOffsetPt, maxTop)

        // 3. 全程持续高位（88% -> 94%）：左右上方均被占据，落至右下方虚线下面 (+2pt) 且不溢出 54pt
        let highPoints = makeTrajectoryPoints([0.88, 0.90, 0.92, 0.94])
        let highLayout = ComposerStatusBarDrawerLayoutPlanner.resolveThresholdLabelLayout(
            points: highPoints,
            autoCompactLineYRatio: 0.85
        )
        XCTAssertEqual(highLayout.placement, .bottomTrailing)
        XCTAssertFalse(highLayout.isLeading)
        XCTAssertGreaterThan(highLayout.topOffsetPt, 12)
        XCTAssertLessThanOrEqual(highLayout.topOffsetPt, maxTop)
    }

    func testIdealTotalHeightPreservesBodyHeightAcrossUIScalesAndAccountsForWeeklyDailyDrop() {
        let barHeight = ComposerStatusBarLayoutCalculator.barHeight
        XCTAssertEqual(
            ComposerStatusBarDrawerLayoutPlanner.idealTotalHeight(hasDiagnostics: false, barHeight: barHeight, uiScale: 1.0),
            246
        )
        XCTAssertEqual(
            ComposerStatusBarDrawerLayoutPlanner.idealTotalHeight(hasDiagnostics: true, barHeight: barHeight, uiScale: 1.0),
            362
        )

        let compactBodyBase = 246.0 - ComposerStatusBarDrawerLayoutPlanner.expandedFooterBarHeight
        let fullBodyBase = 362.0 - ComposerStatusBarDrawerLayoutPlanner.expandedFooterBarHeight
        for scale in [0.90, 1.0, 1.20, 1.30] as [CGFloat] {
            let footer = ComposerStatusBarDrawerLayoutPlanner.footerBarHeight(forUIScale: scale)
            let compactTotal = ComposerStatusBarDrawerLayoutPlanner.idealTotalHeight(
                hasDiagnostics: false, barHeight: barHeight, uiScale: scale
            )
            let fullTotal = ComposerStatusBarDrawerLayoutPlanner.idealTotalHeight(
                hasDiagnostics: true, barHeight: barHeight, uiScale: scale
            )
            XCTAssertEqual(compactTotal - footer, compactBodyBase, accuracy: 0.5)
            XCTAssertEqual(fullTotal - footer, fullBodyBase, accuracy: 0.5)
        }
        XCTAssertEqual(ComposerStatusBarDrawerLayoutPlanner.footerBarHeight(forUIScale: 1.20), 26.5, accuracy: 0.01)
        XCTAssertEqual(ComposerStatusBarDrawerLayoutPlanner.footerBarHeight(forUIScale: 1.30), 26.5, accuracy: 0.01)
    }

    func testResolveExpandedHeightMatchesIdealHeightsInStandardHost() {
        let barHeight = ComposerStatusBarLayoutCalculator.barHeight
        let standardBar = CGRect(x: 320, y: 152, width: 748, height: barHeight)
        let compactResolved = ComposerStatusBarDrawerLayoutPlanner.resolveExpandedHeight(
            hasDiagnostics: false, barFrameCocoa: standardBar, hostFrameCocoa: hostFrame,
            visibleScreenFrame: hostFrame, uiScale: 1.0, petRoofHeight: 82
        )
        XCTAssertFalse(compactResolved.needsScrollFallback)
        XCTAssertEqual(compactResolved.totalHeight, 246, accuracy: 0.5)

        let fullResolved = ComposerStatusBarDrawerLayoutPlanner.resolveExpandedHeight(
            hasDiagnostics: true, barFrameCocoa: standardBar, hostFrameCocoa: hostFrame,
            visibleScreenFrame: hostFrame, uiScale: 1.0, petRoofHeight: 82
        )
        XCTAssertFalse(fullResolved.needsScrollFallback)
        XCTAssertEqual(fullResolved.totalHeight, 362, accuracy: 0.5)

        let bannerHeight = ComposerStatusBarDrawerLayoutPlanner.updateBannerHeight
        XCTAssertEqual(bannerHeight, 32, accuracy: 0.1)
        let withBanner = ComposerStatusBarDrawerLayoutPlanner.resolveExpandedHeight(
            hasDiagnostics: true, hasUpdateBanner: true, barFrameCocoa: standardBar, hostFrameCocoa: hostFrame,
            visibleScreenFrame: hostFrame, uiScale: 1.0, petRoofHeight: 82
        )
        XCTAssertFalse(withBanner.needsScrollFallback)
        XCTAssertEqual(withBanner.totalHeight, 362 + bannerHeight, accuracy: 0.5)

        let reserve = ComposerStatusBarDrawerLayoutPlanner.stableDrawerTopReserve(
            barMinY: standardBar.minY, barHeight: barHeight,
            hostFrameCocoa: hostFrame, visibleScreenFrame: hostFrame,
            uiScale: 1.0, petRoofHeight: 82
        )
        XCTAssertGreaterThanOrEqual(reserve, withBanner.totalHeight - barHeight - 0.5)
    }

    func testResolveSummaryColumnsPromotesSessionAndTodayWhen5hQuotaOmitted() {
        let with5hNarrow = ComposerStatusBarDrawerLayoutPlanner.resolveSummaryColumns(
            drawerWidth: 550, omits5hQuotaColumn: false
        )
        XCTAssertEqual(with5hNarrow, SummaryColumnVisibility(shows5hColumn: true, showsSessionColumn: false, showsTodayColumn: false))
        XCTAssertEqual(with5hNarrow.visibleColumnCount, 3)

        let with5hMid = ComposerStatusBarDrawerLayoutPlanner.resolveSummaryColumns(
            drawerWidth: 650, omits5hQuotaColumn: false
        )
        XCTAssertEqual(with5hMid, SummaryColumnVisibility(shows5hColumn: true, showsSessionColumn: true, showsTodayColumn: false))
        XCTAssertEqual(with5hMid.visibleColumnCount, 4)

        let with5hWide = ComposerStatusBarDrawerLayoutPlanner.resolveSummaryColumns(
            drawerWidth: 780, omits5hQuotaColumn: false
        )
        XCTAssertEqual(with5hWide, SummaryColumnVisibility(shows5hColumn: true, showsSessionColumn: true, showsTodayColumn: true))
        XCTAssertEqual(with5hWide.visibleColumnCount, 5)

        let no5hNarrow = ComposerStatusBarDrawerLayoutPlanner.resolveSummaryColumns(
            drawerWidth: 550, omits5hQuotaColumn: true
        )
        XCTAssertEqual(no5hNarrow, SummaryColumnVisibility(shows5hColumn: false, showsSessionColumn: true, showsTodayColumn: false))
        XCTAssertEqual(no5hNarrow.visibleColumnCount, 3)

        let no5hMid = ComposerStatusBarDrawerLayoutPlanner.resolveSummaryColumns(
            drawerWidth: 650, omits5hQuotaColumn: true
        )
        XCTAssertEqual(no5hMid, SummaryColumnVisibility(shows5hColumn: false, showsSessionColumn: true, showsTodayColumn: true))
        XCTAssertEqual(no5hMid.visibleColumnCount, 4)
    }

    func testEmptySessionShowsMutedZeroPercentContextAndClearTooltip() {
        let now = Date(timeIntervalSince1970: 1_795_400_000)
        let iso = ISO8601DateFormatter()
        let quotas = [
            QuotaBucket(
                id: "gemini-5h", group: "Gemini Models", window: "5h",
                remainingPct: 90, resetTime: iso.string(from: now.addingTimeInterval(3600))
            ),
        ]
        let emptySnapshot = TelemetrySnapshot(
            conversationId: "empty-chat",
            conversationTitle: "新对话",
            recentConversations: [],
            stats: .empty(),
            quotas: quotas,
            timestampMs: 0
        )
        let evaluated = ComposerStatusBarEvaluator.evaluate(
            snapshot: emptySnapshot,
            preferences: DropletDisplayPreferences(contextCapMode: .practical500k),
            availableWidth: 680,
            now: now
        )

        let ctxSeg = evaluated.segments.first { $0.id == "context" }
        XCTAssertEqual(ctxSeg?.value, "0%")
        XCTAssertEqual(ctxSeg?.tone, .muted)
        XCTAssertNil(ctxSeg?.detail)
        XCTAssertTrue(evaluated.tooltipText.contains("当前上下文：0%"))
        XCTAssertFalse(evaluated.tooltipText.contains("暂无步骤数据"))
    }

    func testWeeklyOnlyQuotaOmits5hColumnAndAttachesWeeklyTrailingNote() {
        let now = Date(timeIntervalSince1970: 1_795_400_000)
        let iso = ISO8601DateFormatter()
        let step = StepMetrics(
            idx: 1, modelId: 1, modelLabel: "GPT-5", ttftSec: 0.9, streamSec: 1.5, totalSec: 2.4,
            inputTokens: 10_000, cachedTokens: 40_000, contextTokens: 50_000,
            thinkingTokens: 100, candidateTokens: 400, outputTokens: 500,
            streamTps: 45.0, e2eTps: 40.0, displayTps: 45.0, isOneShot: false, actions: [], thinkingPreview: ""
        )
        let summary = ConversationSummaryMetrics(
            stepCount: 1, latestStreamTps: 45.0, latestE2eTps: 40.0, latestTtftSec: 0.9,
            latestContextTokens: 50_000, latestOutputTokens: 500, avgStreamTps: 45.0, avgE2eTps: 40.0,
            peakStreamTps: 45.0, sumInput: 10_000, sumCached: 40_000, sumOutput: 500,
            sumThink: 100, sumCandidate: 400, cacheHitRate: 80.0
        )
        let stats = ConversationStatsSnapshot(
            conversationId: "codex-weekly", exists: true, activeModel: "GPT-5", modelsUsed: ["GPT-5"],
            liveActivity: .idleWaiting, steps: [step], trendSteps: [step], totalSteps: 1,
            hasMoreSteps: false, cappedByMaxLimit: false, appliedLimit: 40, maxStepLimit: 2000,
            stepsFingerprint: "fp-1", summary: summary
        )
        let quotas = [
            QuotaBucket(
                id: "codex-primary-weekly", group: "ChatGPT", window: "weekly",
                remainingPct: 80.0, resetTime: iso.string(from: now.addingTimeInterval(4 * 86400 + 5 * 3600))
            ),
        ]
        let snapshot = TelemetrySnapshot(
            conversationId: "codex-weekly", conversationTitle: "Codex 周限额",
            recentConversations: [], stats: stats, quotas: quotas,
            timestampMs: Int64(now.timeIntervalSince1970 * 1000)
        )
        let model = ComposerStatusBarDrawerEvaluator.evaluate(
            snapshot: snapshot, preferences: .defaultPreferences, metricsPolicy: CodexMetricsPolicy.shared, now: now
        )
        XCTAssertFalse(model.quota5h.hasData)
        XCTAssertTrue(model.quotaWeekly.hasData)
        XCTAssertTrue(model.omits5hQuotaColumn)
        XCTAssertEqual(model.quotaWeekly.trailingNoteText, L10n.tr("无 5h 限制", en: "No 5h limit"))
        XCTAssertNotNil(model.quotaWeekly.weeklyCycle)
    }
}

private extension ComposerStatusBarDrawerLayoutTests {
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

    func makeTrajectoryPoints(_ ratios: [Double]) -> [ComposerStatusBarDrawerTrajectoryPoint] {
        ratios.enumerated().map { idx, ratio in
            ComposerStatusBarDrawerTrajectoryPoint(
                stepIdx: idx + 1,
                contextTokens: Int(ratio * 500_000),
                ratioToScaleMax: ratio,
                isCompactionDrop: false,
                dropTokens: 0
            )
        }
    }
}
