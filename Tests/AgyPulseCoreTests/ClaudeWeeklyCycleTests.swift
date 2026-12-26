import Foundation
import os
import XCTest
@testable import AgyPulseCore

final class ClaudeWeeklyCycleTests: XCTestCase {
    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suiteName = "agypulse.test.claudeWeeklyCycle.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return (defaults, suiteName)
    }

    func testPreferencesDefaultsAndBackwardCompatibleDecode() throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = ClaudeWeeklyCyclePreferencesStore(userDefaults: defaults)
        let loadedDefault = store.load()
        XCTAssertTrue(loadedDefault.isEnabled)
        XCTAssertEqual(loadedDefault.preferredModelId, "")

        let custom = ClaudeWeeklyCyclePreferences(
            isEnabled: false,
            preferredModelId: "  claude-sonnet-4-low  ",
            lastActivatedAtEpochSec: 12345,
            lastActivatedModelId: "claude-sonnet-4-low"
        )
        store.save(custom)
        let loadedCustom = store.load()
        XCTAssertFalse(loadedCustom.isEnabled)
        XCTAssertEqual(loadedCustom.preferredModelId, "claude-sonnet-4-low")
        XCTAssertEqual(loadedCustom.lastActivatedAtEpochSec, 12345)

        let emptyJSON = Data("{}".utf8)
        let decodedEmpty = try JSONDecoder().decode(ClaudeWeeklyCyclePreferences.self, from: emptyJSON)
        XCTAssertTrue(decodedEmpty.isEnabled)
        XCTAssertEqual(decodedEmpty.preferredModelId, "")
    }

    func testFindClaudeWeeklyBucketIgnoresGeminiAnd5h() {
        let buckets = [
            QuotaBucket(id: "gemini-weekly", group: "Gemini Models", window: "weekly", remainingPct: 100, resetTime: nil),
            QuotaBucket(id: "3p-5h", group: "Claude and GPT models", window: "5h", remainingPct: 100, resetTime: nil),
            QuotaBucket(id: "3p-weekly", group: "Claude and GPT models", window: "weekly", remainingPct: 100, resetTime: nil),
        ]
        let matched = ClaudeWeeklyCycleEvaluator.findClaudeWeeklyBucket(in: buckets)
        XCTAssertEqual(matched?.id, "3p-weekly")
    }

    func testIsWeeklyBucketInactiveStates() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let formatter = ISO8601DateFormatter()

        let missingResetFull = QuotaBucket(id: "3p-weekly", group: "Claude", window: "weekly", remainingPct: 100, resetTime: nil)
        XCTAssertTrue(ClaudeWeeklyCycleEvaluator.isWeeklyBucketInactive(missingResetFull, now: now))

        let missingResetUsed = QuotaBucket(id: "3p-weekly", group: "Claude", window: "weekly", remainingPct: 85, resetTime: nil)
        XCTAssertFalse(ClaudeWeeklyCycleEvaluator.isWeeklyBucketInactive(missingResetUsed, now: now))

        let futureISO = formatter.string(from: now.addingTimeInterval(86400))
        let activeBucket = QuotaBucket(id: "3p-weekly", group: "Claude", window: "weekly", remainingPct: 100, resetTime: futureISO)
        XCTAssertFalse(ClaudeWeeklyCycleEvaluator.isWeeklyBucketInactive(activeBucket, now: now))

        let withinGraceISO = formatter.string(from: now.addingTimeInterval(-60))
        let graceBucket = QuotaBucket(id: "3p-weekly", group: "Claude", window: "weekly", remainingPct: 100, resetTime: withinGraceISO)
        XCTAssertFalse(ClaudeWeeklyCycleEvaluator.isWeeklyBucketInactive(graceBucket, now: now))

        let expiredPastGraceISO = formatter.string(from: now.addingTimeInterval(-180))
        let readyBucket = QuotaBucket(id: "3p-weekly", group: "Claude", window: "weekly", remainingPct: 100, resetTime: expiredPastGraceISO)
        XCTAssertTrue(ClaudeWeeklyCycleEvaluator.isWeeklyBucketInactive(readyBucket, now: now))
    }

    func testFilterAndSelectClaudeModelsOrder() {
        let available = [
            RecapModelOption(id: "gemini-2.5-flash-low", displayName: "Gemini 2.5 Flash (Low)"),
            RecapModelOption(id: "claude-opus-4-high", displayName: "Claude Opus 4 (High)"),
            RecapModelOption(id: "claude-sonnet-4-medium", displayName: "Claude Sonnet 4 (Medium)"),
            RecapModelOption(id: "claude-sonnet-4-low", displayName: "Claude Sonnet 4 (Low)"),
            RecapModelOption(id: "claude-haiku-4-low", displayName: "Claude Haiku 4 (Low)"),
            RecapModelOption(id: "claude-orchestrator", displayName: "Orchestrator"),
        ]

        let sorted = ClaudeWeeklyCycleEvaluator.filterClaudeModels(from: available)
        XCTAssertEqual(
            sorted.map(\.id),
            ["claude-haiku-4-low", "claude-sonnet-4-low", "claude-sonnet-4-medium", "claude-opus-4-high"]
        )

        let autoCandidates = ClaudeWeeklyCycleEvaluator.selectActivationModelCandidates(
            preferredModelId: "",
            availableModels: available
        )
        XCTAssertEqual(autoCandidates, ["claude-haiku-4-low", "claude-sonnet-4-low"])

        let customCandidates = ClaudeWeeklyCycleEvaluator.selectActivationModelCandidates(
            preferredModelId: "claude-opus-4-high",
            availableModels: available
        )
        XCTAssertEqual(customCandidates, ["claude-opus-4-high", "claude-haiku-4-low"])
    }

    func testAutoActivationGuardsAndCooldown() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let inactiveQuotas = [
            QuotaBucket(id: "3p-weekly", group: "Claude and GPT models", window: "weekly", remainingPct: 100, resetTime: nil)
        ]
        var runtime = ClaudeWeeklyCycleRuntimeTracker()

        XCTAssertTrue(
            ClaudeWeeklyCycleEvaluator.shouldTriggerAutoActivation(
                preferences: .default, quotas: inactiveQuotas, runtime: runtime,
                detectedAgyCLIPath: "/usr/local/bin/agy", isPromptPending: false, now: now
            )
        )
        XCTAssertFalse(
            ClaudeWeeklyCycleEvaluator.shouldTriggerAutoActivation(
                preferences: ClaudeWeeklyCyclePreferences(isEnabled: false), quotas: inactiveQuotas, runtime: runtime,
                detectedAgyCLIPath: "/usr/local/bin/agy", isPromptPending: false, now: now
            )
        )
        XCTAssertFalse(
            ClaudeWeeklyCycleEvaluator.shouldTriggerAutoActivation(
                preferences: .default, quotas: inactiveQuotas, runtime: runtime,
                detectedAgyCLIPath: "/usr/local/bin/agy", isPromptPending: true, now: now
            )
        )
        XCTAssertFalse(
            ClaudeWeeklyCycleEvaluator.shouldTriggerAutoActivation(
                preferences: .default, quotas: inactiveQuotas, runtime: runtime,
                detectedAgyCLIPath: nil, isPromptPending: false, now: now
            )
        )

        runtime.markActivationStarted(modelId: "claude-sonnet-4-low")
        runtime.markActivationSucceeded(modelId: "claude-sonnet-4-low", now: now)
        XCTAssertFalse(
            ClaudeWeeklyCycleEvaluator.shouldTriggerAutoActivation(
                preferences: .default, quotas: inactiveQuotas, runtime: runtime,
                detectedAgyCLIPath: "/usr/local/bin/agy", isPromptPending: false, now: now.addingTimeInterval(300)
            )
        )
        XCTAssertTrue(
            ClaudeWeeklyCycleEvaluator.shouldTriggerAutoActivation(
                preferences: .default, quotas: inactiveQuotas, runtime: runtime,
                detectedAgyCLIPath: "/usr/local/bin/agy", isPromptPending: false, now: now.addingTimeInterval(601)
            )
        )
    }

    func testAutoActivationBackoffCircuitBreakerAndReset() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let inactiveQuotas = [
            QuotaBucket(id: "3p-weekly", group: "Claude and GPT models", window: "weekly", remainingPct: 100, resetTime: nil)
        ]
        var failRuntime = ClaudeWeeklyCycleRuntimeTracker()
        XCTAssertEqual(ClaudeWeeklyCycleEvaluator.backoffIntervalSec(consecutiveFailures: 1, isExecutableMissing: false), 300)
        XCTAssertEqual(ClaudeWeeklyCycleEvaluator.backoffIntervalSec(consecutiveFailures: 2, isExecutableMissing: false), 900)
        XCTAssertEqual(ClaudeWeeklyCycleEvaluator.backoffIntervalSec(consecutiveFailures: 3, isExecutableMissing: false), 3600)
        XCTAssertEqual(ClaudeWeeklyCycleEvaluator.backoffIntervalSec(consecutiveFailures: 1, isExecutableMissing: true), 3600)

        for attempt in 1...3 {
            failRuntime.markActivationStarted(modelId: "claude-sonnet-4-low")
            failRuntime.markActivationFailed(message: "err \(attempt)", isExecutableMissing: false, now: now)
        }
        XCTAssertFalse(
            ClaudeWeeklyCycleEvaluator.shouldTriggerAutoActivation(
                preferences: .default, quotas: inactiveQuotas, runtime: failRuntime,
                detectedAgyCLIPath: "/usr/local/bin/agy", isPromptPending: false, now: now.addingTimeInterval(7200)
            )
        )

        failRuntime.markObservedActiveCycle()
        XCTAssertEqual(failRuntime.consecutiveFailures, 0)
        XCTAssertEqual(failRuntime.attemptsInCurrentInactiveWindow, 0)
        XCTAssertNil(failRuntime.nextRetryAt)
    }

    func testActivatorFallbackAndAbortBehavior() async throws {
        let models = [
            RecapModelOption(id: "claude-haiku-4-low", displayName: "Claude Haiku 4 (Low)"),
            RecapModelOption(id: "claude-sonnet-4-low", displayName: "Claude Sonnet 4 (Low)"),
        ]

        // 首选模型成功
        let okResult = try await ClaudeWeeklyCycleActivator.activate(
            configuredAgyPath: "",
            preferredModelId: "",
            availableModels: models
        ) { model in
            XCTAssertEqual(model, "claude-haiku-4-low")
            return #"{"response":"Hi","conversation_id":"conv-123"}"#
        }
        XCTAssertEqual(okResult.usedModelId, "claude-haiku-4-low")
        XCTAssertEqual(okResult.cleanedConversationId, "conv-123")

        // 首选下架自动顺延第二候选
        let attempted = OSAllocatedUnfairLock<[String]>(initialState: [])
        let fallbackResult = try await ClaudeWeeklyCycleActivator.activate(
            configuredAgyPath: "",
            preferredModelId: "",
            availableModels: models
        ) { model in
            attempted.withLock { $0.append(model) }
            if model == "claude-haiku-4-low" {
                throw SessionRecapError.agyExecutionFailed("unknown model: claude-haiku-4-low")
            }
            return #"{"response":"OK","conversation_id":"conv-456"}"#
        }
        XCTAssertEqual(attempted.withLock { $0 }, ["claude-haiku-4-low", "claude-sonnet-4-low"])
        XCTAssertEqual(fallbackResult.usedModelId, "claude-sonnet-4-low")

        // 超时立即中止，不尝试第二模型
        let timeoutAttempts = OSAllocatedUnfairLock<[String]>(initialState: [])
        do {
            _ = try await ClaudeWeeklyCycleActivator.activate(
                configuredAgyPath: "",
                preferredModelId: "",
                availableModels: models
            ) { model in
                timeoutAttempts.withLock { $0.append(model) }
                throw SessionRecapError.agyTimedOut
            }
            XCTFail("预期抛出超时错误")
        } catch let error as SessionRecapError {
            XCTAssertEqual(error, .agyTimedOut)
        }
        XCTAssertEqual(timeoutAttempts.withLock { $0 }, ["claude-haiku-4-low"])
    }
}
