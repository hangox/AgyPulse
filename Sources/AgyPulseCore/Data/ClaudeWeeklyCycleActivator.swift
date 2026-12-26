import Foundation

/// 单次 Claude 周周期自动激活结果
public struct ClaudeWeeklyCycleActivationResult: Equatable, Sendable {
    public var usedModelId: String
    public var cleanedConversationId: String?
    public var elapsedSec: TimeInterval

    public init(
        usedModelId: String,
        cleanedConversationId: String? = nil,
        elapsedSec: TimeInterval = 0
    ) {
        self.usedModelId = usedModelId
        self.cleanedConversationId = cleanedConversationId
        self.elapsedSec = elapsedSec
    }
}

/// 复用本机 `agy` CLI 唤醒 Claude 7 天周周期的极简探测执行器（用后即删临时会话）
public enum ClaudeWeeklyCycleActivator {
    /// 极短探测文本，最大化节省额度消耗
    public static let activationPrompt = "hi"

    /// 发送一次极简 Claude 探测消息开启周周期；遇首选模型下架时自动顺延至下一候选 Claude 模型
    public static func activate(
        configuredAgyPath: String,
        preferredModelId: String,
        availableModels: [RecapModelOption],
        acquirePolicy: AgySubprocessAcquirePolicy = .dropIfBusy,
        runner: (@Sendable (String) async throws -> String)? = nil
    ) async throws -> ClaudeWeeklyCycleActivationResult {
        let candidates = ClaudeWeeklyCycleEvaluator.selectActivationModelCandidates(
            preferredModelId: preferredModelId,
            availableModels: availableModels
        )
        guard !candidates.isEmpty else {
            throw SessionRecapError.agyExecutionFailed(
                L10n.tr("未找到可用的 Claude 模型", en: "No available Claude model found")
            )
        }

        let startNs = DispatchTime.now().uptimeNanoseconds
        var lastError: Error?

        for candidate in candidates {
            do {
                let rawOutput = try await invokeCandidate(
                    candidate: candidate,
                    configuredAgyPath: configuredAgyPath,
                    acquirePolicy: acquirePolicy,
                    runner: runner
                )
                let parsed = SessionRecapGenerator.parseAgyPrintJSONOutput(rawOutput)
                scheduleTempConversationCleanupIfNeeded(
                    runnerIsNil: runner == nil,
                    configuredAgyPath: configuredAgyPath,
                    conversationId: parsed.conversationId
                )
                let elapsedSec = Double(DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000_000.0
                return ClaudeWeeklyCycleActivationResult(
                    usedModelId: candidate,
                    cleanedConversationId: parsed.conversationId,
                    elapsedSec: elapsedSec
                )
            } catch {
                if SessionRecapModelOrchestrator.classifyAgyFailure(error) == .modelNotRecognized {
                    lastError = error
                    continue
                }
                throw error
            }
        }

        throw lastError ?? SessionRecapError.emptyResponse
    }

    private static func invokeCandidate(
        candidate: String,
        configuredAgyPath: String,
        acquirePolicy: AgySubprocessAcquirePolicy,
        runner: (@Sendable (String) async throws -> String)?
    ) async throws -> String {
        if let runner {
            return try await runner(candidate)
        }
        let args = SessionRecapGenerator.buildAgyArguments(prompt: Self.activationPrompt, model: candidate)
        return try await SessionRecapGenerator.runAgySubprocess(
            configuredPath: configuredAgyPath,
            arguments: args,
            acquirePolicy: acquirePolicy
        )
    }

    private static func scheduleTempConversationCleanupIfNeeded(
        runnerIsNil: Bool,
        configuredAgyPath: String,
        conversationId: String?
    ) {
        guard runnerIsNil, let conversationId else { return }
        Task.detached(priority: .utility) {
            await SessionRecapGenerator.cleanupAgyConversationIfNeeded(
                configuredPath: configuredAgyPath,
                conversationId: conversationId
            )
        }
    }
}
