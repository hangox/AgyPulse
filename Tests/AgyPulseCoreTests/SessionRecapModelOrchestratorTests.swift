import Foundation
import os
import XCTest
@testable import AgyPulseCore

/// Recap 额度感知模型编排、实时配额避让、严格锁定、冷却与运行时退备单元测试
final class SessionRecapModelOrchestratorTests: XCTestCase {
    func testQuotaPoolClassificationAndDisplaySorting() {
        XCTAssertEqual(SessionRecapModelOrchestrator.quotaPool(for: "gpt-oss-120b-medium"), .independent)
        XCTAssertEqual(SessionRecapModelOrchestrator.quotaPool(for: "gpt-oss-20b-low"), .independent)
        XCTAssertEqual(SessionRecapModelOrchestrator.quotaPool(for: "gemini-2.5-flash-low"), .gemini)
        XCTAssertEqual(SessionRecapModelOrchestrator.quotaPool(for: "gemini-2.5-pro-high"), .gemini)
        XCTAssertEqual(SessionRecapModelOrchestrator.quotaPool(for: "claude-sonnet-4-low"), .claude)
        XCTAssertEqual(SessionRecapModelOrchestrator.quotaPool(for: "claude-opus-4-high"), .claude)
        XCTAssertEqual(SessionRecapModelOrchestrator.quotaPool(for: "custom-model"), .unknown)

        let unsorted = [
            RecapModelOption(id: "gemini-pro-orchestrator", displayName: "Orchestrator (Pro)"),
            RecapModelOption(id: "claude-opus-4-high", displayName: "Claude Opus 4 (High)"),
            RecapModelOption(id: "gemini-2.5-pro-low", displayName: "Gemini 2.5 Pro (Low)"),
            RecapModelOption(id: "gemini-2.5-flash-low", displayName: "Gemini 2.5 Flash (Low)"),
            RecapModelOption(id: "gpt-oss-120b-medium", displayName: "GPT-OSS 120B (Medium)"),
        ]
        let sorted = SessionRecapModelOrchestrator.sortModelsForDisplay(unsorted)
        XCTAssertEqual(
            sorted.map(\.id),
            [
                "gpt-oss-120b-medium",
                "gemini-2.5-flash-low",
                "gemini-2.5-pro-low",
                "claude-opus-4-high",
                "gemini-pro-orchestrator",
            ]
        )
    }

    func testPlanExecutionPrefersHigherQuotaPoolAndSkipsNearEmptyPool() {
        let models = [
            RecapModelOption(id: "gpt-oss-120b-medium", displayName: "GPT-OSS 120B (Medium)"),
            RecapModelOption(id: "gemini-2.5-flash-low", displayName: "Gemini 2.5 Flash (Low)"),
            RecapModelOption(id: "gemini-2.5-lite-low", displayName: "Gemini 2.5 Lite (Low)"),
            RecapModelOption(id: "gemini-2.5-pro-low", displayName: "Gemini 2.5 Pro (Low)"),
            RecapModelOption(id: "claude-sonnet-4-low", displayName: "Claude Sonnet 4 (Low)"),
        ]

        // 场景 A：Gemini 剩 85%，Claude 剩 15%，且 120B 在冷却中 -> Flash 优先且后继选择健康 Gemini Low
        let geminiRichQuotas = [
            QuotaBucket(id: "gemini-5h", group: "Gemini Models", window: "5h", remainingPct: 85.0),
            QuotaBucket(id: "3p-5h", group: "Claude Models", window: "5h", remainingPct: 15.0),
        ]
        let planA = SessionRecapModelOrchestrator.planExecution(
            preferredModelId: "gpt-oss-120b-medium",
            availableModels: models,
            quotas: geminiRichQuotas,
            autoFallbackEnabled: true,
            cooledDownModelIds: ["gpt-oss-120b-medium"],
            maxAttempts: 3
        )
        XCTAssertEqual(planA.primarySkippedReason, "原模型短时冷却中")
        XCTAssertEqual(planA.candidates.first, "gemini-2.5-flash-low")
        XCTAssertTrue(planA.candidates.contains("claude-sonnet-4-low")) // 跨池多样性保底

        // 场景 B：Gemini 剩 3%（<= 5% 保护阈值），Claude 剩 80% -> 自动跳过 Gemini Flash，优先 Claude
        let geminiCriticalQuotas = [
            QuotaBucket(id: "gemini-5h", group: "Gemini Models", window: "5h", remainingPct: 3.0),
            QuotaBucket(id: "3p-5h", group: "Claude Models", window: "5h", remainingPct: 80.0),
        ]
        let planB = SessionRecapModelOrchestrator.planExecution(
            preferredModelId: "gemini-2.5-flash-low",
            availableModels: models,
            quotas: geminiCriticalQuotas,
            autoFallbackEnabled: true,
            cooledDownModelIds: [],
            maxAttempts: 3
        )
        XCTAssertEqual(planB.primarySkippedReason, "Gemini 额度告急（剩余 3%）")
        XCTAssertEqual(planB.candidates[0], "gpt-oss-120b-medium")
        XCTAssertEqual(planB.candidates[1], "claude-sonnet-4-low")
    }

    func testStrictModeBlocksRetiredOrExhaustedModelWithoutSwitching() {
        let models = [
            RecapModelOption(id: "gpt-oss-120b-medium", displayName: "GPT-OSS 120B (Medium)"),
            RecapModelOption(id: "gemini-2.5-pro-low", displayName: "Gemini 2.5 Pro (Low)"),
        ]

        // 严格模式且模型下架
        let retiredPlan = SessionRecapModelOrchestrator.planExecution(
            preferredModelId: "gemini-2.0-flash-low",
            availableModels: models,
            quotas: [],
            autoFallbackEnabled: false
        )
        XCTAssertTrue(retiredPlan.isPrimaryRetired)
        XCTAssertTrue(retiredPlan.candidates.isEmpty)
        XCTAssertTrue(retiredPlan.strictBlockedReason?.contains("已不在当前可用列表中") == true)

        // 严格模式且所属池剩余 0%
        let exhaustedQuotas = [
            QuotaBucket(id: "gemini-5h", group: "Gemini Models", window: "5h", remainingPct: 0.0),
        ]
        let exhaustedPlan = SessionRecapModelOrchestrator.planExecution(
            preferredModelId: "gemini-2.5-pro-low",
            availableModels: models,
            quotas: exhaustedQuotas,
            autoFallbackEnabled: false
        )
        XCTAssertTrue(exhaustedPlan.candidates.isEmpty)
        XCTAssertTrue(exhaustedPlan.strictBlockedReason?.contains("Gemini 额度已耗尽") == true)

        // 严格模式且独立池不阻断
        let healthyPlan = SessionRecapModelOrchestrator.planExecution(
            preferredModelId: "gpt-oss-120b-medium",
            availableModels: models,
            quotas: exhaustedQuotas,
            autoFallbackEnabled: false
        )
        XCTAssertEqual(healthyPlan.candidates, ["gpt-oss-120b-medium"])
        XCTAssertNil(healthyPlan.strictBlockedReason)
    }

    func testExecuteAgyWithFallbackHandlesRetiredAndRateLimitedModels() async throws {
        let models = [
            RecapModelOption(id: "gemini-2.5-flash-low", displayName: "Gemini 2.5 Flash (Low)"),
            RecapModelOption(id: "gpt-oss-120b-medium", displayName: "GPT-OSS 120B (Medium)"),
            RecapModelOption(id: "gemini-2.5-pro-low", displayName: "Gemini 2.5 Pro (Low)"),
        ]
        let cooldown = SessionRecapModelCooldownStore()
        let attemptsBox = OSAllocatedUnfairLock<[String]>(initialState: [])

        // 下架报错 -> 顺延到 120B 并标出 retiredPrimaryModelId + 写冷却
        let retiredResult = try await SessionRecapModelOrchestrator.executeAgyWithFallback(
            preferredModelId: "gemini-2.5-flash-low",
            availableModels: models,
            quotas: [],
            autoFallbackEnabled: true,
            cooldownStore: cooldown
        ) { model in
            attemptsBox.withLock { $0.append(model) }
            if model == "gemini-2.5-flash-low" {
                throw SessionRecapError.agyExecutionFailed("invalid model selection: not recognized")
            }
            return "已完成模型自动退备。"
        }
        XCTAssertEqual(attemptsBox.withLock { $0 }, ["gemini-2.5-flash-low", "gpt-oss-120b-medium"])
        XCTAssertEqual(retiredResult.usedModelId, "gpt-oss-120b-medium")
        XCTAssertEqual(retiredResult.fallbackFromModelId, "gemini-2.5-flash-low")
        XCTAssertEqual(retiredResult.retiredPrimaryModelId, "gemini-2.5-flash-low")
        XCTAssertTrue(cooldown.activeCooledDownModelIds().contains("gemini-2.5-flash-low"))

        // 限流报错 -> 顺延到下一候选但不标下架
        cooldown.clearAll()
        let rateLimitResult = try await SessionRecapModelOrchestrator.executeAgyWithFallback(
            preferredModelId: "gpt-oss-120b-medium",
            availableModels: models,
            quotas: [],
            autoFallbackEnabled: true,
            cooldownStore: cooldown
        ) { model in
            if model == "gpt-oss-120b-medium" {
                throw SessionRecapError.agyExecutionFailed("HTTP 429 rate limit exceeded")
            }
            return "限流退备成功。"
        }
        XCTAssertEqual(rateLimitResult.usedModelId, "gemini-2.5-flash-low")
        XCTAssertNil(rateLimitResult.retiredPrimaryModelId)
        XCTAssertEqual(rateLimitResult.fallbackReason, "原模型额度受限")
        XCTAssertTrue(cooldown.activeCooledDownModelIds().contains("gpt-oss-120b-medium"))
    }

    func testExecuteAgyStrictModeFailsImmediatelyWithoutRetrying() async throws {
        let models = [
            RecapModelOption(id: "gpt-oss-120b-medium", displayName: "GPT-OSS 120B (Medium)"),
            RecapModelOption(id: "gemini-2.5-pro-low", displayName: "Gemini 2.5 Pro (Low)"),
        ]
        let cooldown = SessionRecapModelCooldownStore()
        let countBox = OSAllocatedUnfairLock(initialState: 0)

        do {
            _ = try await SessionRecapModelOrchestrator.executeAgyWithFallback(
                preferredModelId: "gpt-oss-120b-medium",
                availableModels: models,
                quotas: [],
                autoFallbackEnabled: false,
                cooldownStore: cooldown
            ) { _ in
                countBox.withLock { $0 += 1 }
                throw SessionRecapError.agyExecutionFailed("rate limit")
            }
            XCTFail("严格模式下应立即失败")
        } catch let error as SessionRecapError {
            XCTAssertEqual(countBox.withLock { $0 }, 1)
            XCTAssertTrue(error.localizedDescription.contains("当前额度受限"))
        }
    }

    func testCooldownStoreExpirationAndPreviewFormatting() {
        let store = SessionRecapModelCooldownStore()
        let t0 = Date(timeIntervalSince1970: 1_000)
        store.markCooldown(modelId: "model-a", durationSec: 60, now: t0)
        XCTAssertTrue(store.activeCooledDownModelIds(now: t0.addingTimeInterval(30)).contains("model-a"))
        XCTAssertFalse(store.activeCooledDownModelIds(now: t0.addingTimeInterval(61)).contains("model-a"))

        store.markCooldown(modelId: "model-b", durationSec: 300, now: t0)
        store.clear(modelId: "model-b")
        XCTAssertFalse(store.activeCooledDownModelIds(now: t0).contains("model-b"))

        let plan = RecapExecutionPlan(
            primaryModelId: "gpt-oss-120b-medium",
            candidates: ["gpt-oss-120b-medium", "gemini-2.5-pro-low"],
            isPrimaryRetired: false
        )
        let preview = SessionRecapModelOrchestrator.formatFallbackChainPreview(
            plan: plan,
            availableModels: [
                RecapModelOption(id: "gpt-oss-120b-medium", displayName: "GPT-OSS 120B (Medium)"),
                RecapModelOption(id: "gemini-2.5-pro-low", displayName: "Gemini 2.5 Pro (Low)"),
            ]
        )
        XCTAssertEqual(preview, "顺延链路：GPT-OSS 120B (Medium) → Gemini 2.5 Pro (Low)")
    }
}
