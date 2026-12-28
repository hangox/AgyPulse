import Foundation
import XCTest
@testable import AgyPulseCore

/// 中英双语本地化引擎、偏好持久化与无 CJK 泄漏回归测试
final class AppLocalizationTests: XCTestCase {
    private let fixedNow = Date(timeIntervalSince1970: 1_795_400_000)

    func testAppLanguagePreferencePersistenceAndLegacyFallback() throws {
        let suiteName = "agypulse.l10n.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = DropletPreferencesStore(userDefaults: defaults)
        XCTAssertEqual(store.load().appLanguage, .system)

        var custom = DropletDisplayPreferences.defaultPreferences
        custom.appLanguage = .english
        store.save(custom)
        XCTAssertEqual(store.load().appLanguage, .english)

        let legacyJSON = #"{"contrastMode":"auto"}"#
        let decodedLegacy = try JSONDecoder().decode(
            DropletDisplayPreferences.self, from: Data(legacyJSON.utf8)
        )
        XCTAssertEqual(decodedLegacy.appLanguage, .system)

        XCTAssertEqual(
            L10n.withLanguage(.zhHans) { AppLanguage.system.displayTitle },
            "跟随系统"
        )
        XCTAssertEqual(
            L10n.withLanguage(.english) { AppLanguage.system.displayTitle },
            "Follow System"
        )
    }

    func testLocalizedAppDisplayName() throws {
        XCTAssertEqual(AgyPulseCoreInfo.appName, "AgyPulse")
        L10n.withLanguage(.zhHans) {
            XCTAssertEqual(AgyPulseCoreInfo.localizedDisplayName, "反反重力条")
            XCTAssertTrue(LaunchAtLoginEvaluator.statusDetail(for: .enabled).contains("反反重力条"))
            XCTAssertTrue(LaunchAtLoginEvaluator.statusDetail(for: .requiresApproval).contains("反反重力条"))
            XCTAssertTrue(
                ComposerStatusBarPreviewFixtures.makeSampleSnapshot().conversationTitle.contains("反反重力条")
            )
        }
        L10n.withLanguage(.english) {
            XCTAssertEqual(AgyPulseCoreInfo.localizedDisplayName, "AgyPulse")
            let enabledDetail = LaunchAtLoginEvaluator.statusDetail(for: .enabled)
            let approvalDetail = LaunchAtLoginEvaluator.statusDetail(for: .requiresApproval)
            let previewTitle = ComposerStatusBarPreviewFixtures.makeSampleSnapshot().conversationTitle
            assertNoCJK(enabledDetail)
            assertNoCJK(approvalDetail)
            assertNoCJK(previewTitle)
        }
    }

    func testStatusBarAndMenuBarLocalizationWithCtxFix() throws {
        let snapshot = makeSampleSnapshot()
        let zhMenu = L10n.withLanguage(.zhHans) {
            MenuBarConsoleSummary.evaluate(snapshot: snapshot, isManuallyHidden: false, hasHostWindow: true)
        }
        XCTAssertTrue(zhMenu.metricsLine.contains("上下文"))
        XCTAssertFalse(zhMenu.metricsLine.contains("Ctx"))

        let enMenu = L10n.withLanguage(.english) {
            MenuBarConsoleSummary.evaluate(snapshot: snapshot, isManuallyHidden: false, hasHostWindow: true)
        }
        XCTAssertTrue(enMenu.metricsLine.contains("Ctx"))
        assertNoCJK(enMenu.statusSubtitle)
        assertNoCJK(enMenu.metricsLine)

        let enBar = L10n.withLanguage(.english) {
            ComposerStatusBarEvaluator.evaluate(
                snapshot: snapshot,
                preferences: DropletDisplayPreferences(contextCapMode: .practical500k),
                availableWidth: 756,
                now: fixedNow
            )
        }
        XCTAssertEqual(enBar.segments.map(\.label), ["Ctx", "Gemini 5h", "Wk", "Cache", "Cmp", "Sess", ""])
        XCTAssertEqual(enBar.segments[1].value, "97.0%")
        XCTAssertEqual(enBar.segments[4].value, "2(40s)")
        assertNoCJK(enBar.tooltipText)

        let config = try ComposerStatusBarConfig.decode(from: Data("""
        {"version":1,"options":{"quotaDisplay":"used"},"rows":[{"items":[{"type":"quota_5h"},{"type":"speed"}]}]}
        """.utf8))
        let enDecl = L10n.withLanguage(.english) {
            ComposerStatusBarDeclarativeRenderer.render(
                config: config, snapshot: snapshot, preferences: .defaultPreferences, availableWidth: 640, now: fixedNow
            )
        }
        XCTAssertEqual(enDecl.rows[0].leading[0].value, "Used 3.0%")
        assertNoCJK(enDecl.tooltipText)
    }

    func testAppearanceAndAccessibilityLabelsInEnglish() {
        L10n.withLanguage(.english) {
            assertNoCJK(AccessibilityGrantEvaluator.staleEntryRecoveryHint)
            assertNoCJK(AccessibilityGrantEvaluator.grantedSubtitle)
            for mode in DropletContrastMode.allCases {
                assertNoCJK(mode.displayTitle)
                assertNoCJK(mode.contextMenuItemTitle)
            }
            for intensity in LiquidGlassIntensity.allCases {
                assertNoCJK(intensity.displayTitle)
            }
        }
    }

    func testCoreFormattersModelsAndPromptContainNoCJKInEnglish() {
        L10n.withLanguage(.english) {
            var step = makeSampleSnapshot().stats.steps[0]
            step.actions = []
            let item = TimelineRenderItem.build(step: step, showModelTag: true, allModelsUsed: ["Gemini 4 Pro"])
            assertNoCJK(item.primaryBadge)
            assertNoCJK(item.primaryText)
            assertNoCJK(item.compactTimeText)
            assertNoCJK(item.fullTimeText)

            let hint = DropletTaskHintEvaluator.evaluate(
                activity: LiveActivity(
                    state: .tool, stepIdx: 1, title: "Running [run_command]: git status",
                    detail: "git status", elapsedSec: 2.3, actionKind: .cmd
                ),
                isEnabled: true, isExpanded: false, isDragging: false
            )
            XCTAssertNotNil(hint)
            assertNoCJK(hint?.badge ?? "")
            assertNoCJK(hint?.text ?? "")
            assertNoCJK(hint?.trailingMetric ?? "")
            assertNoCJK(hint?.metaLine ?? "")

            let cacheDisplay = CacheHitEvaluator.evaluate(stats: ConversationStatsSnapshot.empty())
            assertNoCJK(cacheDisplay.primaryText)
            assertNoCJK(cacheDisplay.footnoteText)

            let badge = ToolActionFormatter.formatToolAction(
                toolName: "run_command", rawArgs: #"{"CommandLine":"git status"}"#
            ).badge
            assertNoCJK(badge)
            assertNoCJK(TelemetryCopyFormatter.formatQuotaResetCountdown(
                resetTimeISO: ISO8601DateFormatter().string(from: fixedNow.addingTimeInterval(3600)),
                now: fixedNow
            ))
            assertNoCJK(AppUpdateStatus.upToDate(checkedAt: fixedNow).bannerTitle ?? "")
            assertNoCJK(LaunchAtLoginEvaluator.menuTitle(for: .enabled))
            assertNoCJK(LaunchAtLoginEvaluator.statusDetail(for: .requiresApproval))
            for section in SettingsNavigationSection.allCases {
                assertNoCJK(section.displayTitle)
            }

            let prompt = SessionRecapContextExtractor.buildPrompt(
                from: SessionRecapContext(
                    conversationId: "conv-1", title: "Session", workspaceName: "Repo",
                    lastModifiedEpochSec: 1_795_400_000, lastStepIdx: 1, totalSteps: 1,
                    activeModelShort: "4 Pro", isPlanExecute: false, contextTokens: 10_000,
                    contextRatio: 0.1, severity: .normal, lastUserPrompt: "Check",
                    lastActionBadge: "Cmd", lastActionSummary: "git status", recentTurns: []
                )
            )
            XCTAssertTrue(prompt.contains("English"))
            assertNoCJK(prompt)
        }
    }

    func testEnglishModeCacheHitEvaluationContainsNoCJK() {
        L10n.withLanguage(.english) {
            let warmup = CacheHitEvaluator.evaluate(stats: makeSampleSnapshot().stats)
            assertNoCJK(warmup.primaryText)
            assertNoCJK(warmup.badgeText ?? "")
            assertNoCJK(warmup.footnoteText)
            assertNoCJK(warmup.tooltipText ?? "")

            let active = CacheHitEvaluator.evaluate(stats: StepRowParser.buildStatsSnapshot(
                conversationId: "en-cache",
                allSteps: [
                    StepMetrics(
                        idx: 1, modelId: 1535, modelLabel: "Gemini 2.5 Pro",
                        ttftSec: 1.0, streamSec: 1.0, totalSec: 2.0,
                        inputTokens: 10_000, cachedTokens: 90_000, contextTokens: 100_000,
                        thinkingTokens: 50, candidateTokens: 100, outputTokens: 150,
                        streamTps: 150, e2eTps: 75, displayTps: 150, isOneShot: false,
                        actions: [], thinkingPreview: ""
                    )
                ],
                liveActivity: .idleWaiting,
                options: SnapshotSliceOptions(clampedLimit: 40, maxStepLimit: 2000, trendBarCount: 24)
            ))
            assertNoCJK(active.primaryText)
            assertNoCJK(active.badgeText ?? "")
            assertNoCJK(active.footnoteText)
            assertNoCJK(active.tooltipText ?? "")

            let timelineStep = StepMetrics(
                idx: 2, modelId: 1535, modelLabel: "Gemini 2.5 Pro",
                ttftSec: 1.2, streamSec: 2.0, totalSec: 3.2,
                inputTokens: 10_000, cachedTokens: 90_000, contextTokens: 100_000,
                thinkingTokens: 50, candidateTokens: 100, outputTokens: 150,
                streamTps: 150, e2eTps: 75, displayTps: 150, isOneShot: false,
                actions: [], thinkingPreview: ""
            )
            let timelineItem = TimelineRenderItem.build(step: timelineStep, showModelTag: true, allModelsUsed: ["Gemini 2.5 Pro"])
            assertNoCJK(timelineItem.shortDurationText)
            assertNoCJK(timelineItem.stepCache?.label ?? "")
            assertNoCJK(timelineItem.stepCache?.tooltip ?? "")
            assertNoCJK(timelineItem.subMetadataTooltip ?? "")
        }
    }

    func testEnglishModeOrchestratorCacheBreakdownContainsNoCJK() {
        L10n.withLanguage(.english) {
            let orchSteps = [
                StepMetrics(
                    idx: 1, modelId: 1535, modelLabel: "Gemini 2.5 Pro",
                    ttftSec: 1.0, streamSec: 1.0, totalSec: 2.0,
                    inputTokens: 10_000, cachedTokens: 0, contextTokens: 10_000,
                    thinkingTokens: 50, candidateTokens: 100, outputTokens: 150,
                    streamTps: 150, e2eTps: 75, displayTps: 150, isOneShot: false,
                    actions: [], thinkingPreview: "", orchestratorPhase: .planning
                ),
                StepMetrics(
                    idx: 2, modelId: 1536, modelLabel: "Gemini 2.5 Flash",
                    ttftSec: 1.0, streamSec: 1.0, totalSec: 2.0,
                    inputTokens: 20_000, cachedTokens: 0, contextTokens: 20_000,
                    thinkingTokens: 50, candidateTokens: 100, outputTokens: 150,
                    streamTps: 150, e2eTps: 75, displayTps: 150, isOneShot: false,
                    actions: [], thinkingPreview: "", orchestratorPhase: .executing
                ),
                StepMetrics(
                    idx: 3, modelId: 1536, modelLabel: "Gemini 2.5 Flash",
                    ttftSec: 1.0, streamSec: 1.0, totalSec: 2.0,
                    inputTokens: 2_000, cachedTokens: 98_000, contextTokens: 100_000,
                    thinkingTokens: 50, candidateTokens: 100, outputTokens: 150,
                    streamTps: 150, e2eTps: 75, displayTps: 150, isOneShot: false,
                    actions: [], thinkingPreview: "", orchestratorPhase: .executing
                )
            ]
            let orchDisplay = CacheHitEvaluator.evaluate(stats: StepRowParser.buildStatsSnapshot(
                conversationId: "en-orch-cache",
                allSteps: orchSteps,
                liveActivity: .idleWaiting,
                options: SnapshotSliceOptions(clampedLimit: 40, maxStepLimit: 2000, trendBarCount: 24),
                orchestrator: OrchestratorSessionInfo(
                    phase: .executing,
                    primaryModelLabel: "Gemini 2.5 Pro",
                    currentStepModelLabel: "Gemini 2.5 Flash"
                )
            ))
            assertNoCJK(orchDisplay.steadyFootnoteText ?? "")
            assertNoCJK(orchDisplay.tooltipText ?? "")
        }
    }
}

private extension AppLocalizationTests {
    func assertNoCJK(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let hasCJK = text.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value)
        }
        XCTAssertFalse(hasCJK, "English mode leaked CJK characters in: \(text)", file: file, line: line)
    }

    func makeSampleSnapshot() -> TelemetrySnapshot {
        let action = ToolAction(kind: .cmd, badge: "终端", text: "swift test", detail: "swift test")
        let step = StepMetrics(
            idx: 1, modelId: 1437, modelLabel: "Gemini 4 Pro", ttftSec: 1.0, streamSec: 2.0, totalSec: 3.0,
            inputTokens: 2000, cachedTokens: 100_000, contextTokens: 102_000, thinkingTokens: 100,
            candidateTokens: 200, outputTokens: 300, streamTps: 120.0, e2eTps: 90.0, displayTps: 120.0,
            isOneShot: false, actions: [action], thinkingPreview: ""
        )
        let summary = ConversationSummaryMetrics(
            stepCount: 1, latestStreamTps: 120.0, latestE2eTps: 90.0, latestTtftSec: 1.0,
            latestContextTokens: 102_000, latestOutputTokens: 300, avgStreamTps: 120.0, avgE2eTps: 90.0,
            peakStreamTps: 120.0, sumInput: 2000, sumCached: 100_000, sumOutput: 300, sumThink: 100,
            sumCandidate: 200, cacheHitRate: 98.0, totalDurationSec: 3.0,
            compactCount: 2, lastCompactDurationSec: 40.0
        )
        let stats = ConversationStatsSnapshot(
            conversationId: "conv-l10n", exists: true, activeModel: "Gemini 4 Pro",
            modelsUsed: ["Gemini 4 Pro"], liveActivity: .idleWaiting, steps: [step], trendSteps: [step],
            totalSteps: 1, hasMoreSteps: false, cappedByMaxLimit: false, appliedLimit: 40,
            maxStepLimit: 2000, stepsFingerprint: "fp-l10n", summary: summary, orchestrator: nil
        )
        let quotas = [
            QuotaBucket(
                id: "gemini-5h", group: "Gemini Models", window: "5h", remainingPct: 97,
                resetTime: ISO8601DateFormatter().string(from: fixedNow.addingTimeInterval(3600))
            ),
            QuotaBucket(
                id: "gemini-weekly", group: "Gemini Models", window: "weekly", remainingPct: 42,
                resetTime: ISO8601DateFormatter().string(from: fixedNow.addingTimeInterval(86400))
            ),
        ]
        return TelemetrySnapshot(
            conversationId: "conv-l10n", conversationTitle: "Test Session",
            recentConversations: [], stats: stats, quotas: quotas, timestampMs: 0
        )
    }
}
