import Foundation
import os

/// `agy` CLI 调用失败归因分类，用于决定冷却时长、超时熔断与是否触发下架自愈
public enum RecapAgyFailureKind: Equatable, Sendable {
    case modelNotRecognized
    case quotaOrRateLimited
    case timeoutOrHung
    case transient
    case fatalEnvironment
}

/// 包含实际生效模型与退备元数据的 Recap 推理结果
public struct SessionRecapGenerationResult: Equatable, Sendable {
    public var summary: String
    public var engineLabel: String
    public var usedModelId: String
    public var fallbackFromModelId: String?
    public var fallbackReason: String?
    public var retiredPrimaryModelId: String?

    public init(
        summary: String,
        engineLabel: String,
        usedModelId: String,
        fallbackFromModelId: String? = nil,
        fallbackReason: String? = nil,
        retiredPrimaryModelId: String? = nil
    ) {
        self.summary = summary
        self.engineLabel = engineLabel
        self.usedModelId = usedModelId
        self.fallbackFromModelId = fallbackFromModelId
        self.fallbackReason = fallbackReason
        self.retiredPrimaryModelId = retiredPrimaryModelId
    }
}

/// 线程安全的模型短时内存冷却与全局超时熔断仓，防止已下架、限流模型或卡死环境短时间内重复撞墙
public final class SessionRecapModelCooldownStore: Sendable {
    public static let shared = SessionRecapModelCooldownStore()

    private struct StoreState {
        var modelCooldowns: [String: Date] = [:]
        var consecutiveGlobalTimeouts: Int = 0
        var globalBackoffUntil: Date?
    }

    private let lock = OSAllocatedUnfairLock<StoreState>(initialState: StoreState())

    public init() {}

    /// 标记指定模型进入冷却窗口
    public func markCooldown(modelId: String, durationSec: TimeInterval, now: Date = Date()) {
        let trimmed = modelId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, durationSec > 0 else { return }
        let expiresAt = now.addingTimeInterval(durationSec)
        lock.withLock { state in
            if let existing = state.modelCooldowns[trimmed], existing > expiresAt {
                return
            }
            state.modelCooldowns[trimmed] = expiresAt
        }
    }

    /// 返回当前仍在冷却期内的模型 ID 集合（顺带清理已过期记录）
    public func activeCooledDownModelIds(now: Date = Date()) -> Set<String> {
        lock.withLock { state in
            state.modelCooldowns = state.modelCooldowns.filter { $0.value > now }
            return Set(state.modelCooldowns.keys)
        }
    }

    /// 主动清除指定模型的冷却状态（例如用户手动切换回该模型）
    public func clear(modelId: String) {
        let trimmed = modelId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        lock.withLock { state in
            _ = state.modelCooldowns.removeValue(forKey: trimmed)
        }
    }

    /// 记录一次全局环境级超时并按连续次数开启指数退避熔断（180s → 600s → 1200s）
    @discardableResult
    public func recordGlobalAgyTimeout(now: Date = Date()) -> TimeInterval {
        lock.withLock { state in
            state.consecutiveGlobalTimeouts += 1
            let durationSec: TimeInterval
            switch state.consecutiveGlobalTimeouts {
            case ...1: durationSec = 180
            case 2: durationSec = 600
            default: durationSec = 1200
            }
            let nextUntil = now.addingTimeInterval(durationSec)
            if let existing = state.globalBackoffUntil, existing > nextUntil {
                return existing.timeIntervalSince(now)
            }
            state.globalBackoffUntil = nextUntil
            return durationSec
        }
    }

    /// 成功完成一次 `agy` 推理后清零全局超时熔断计数
    public func recordGlobalAgySuccess() {
        lock.withLock { state in
            state.consecutiveGlobalTimeouts = 0
            state.globalBackoffUntil = nil
        }
    }

    /// 若当前处于全局超时退避期则返回剩余秒数，已过期则清理并返回 nil
    public func activeGlobalAgyBackoffRemainingSec(now: Date = Date()) -> TimeInterval? {
        lock.withLock { state in
            guard let until = state.globalBackoffUntil else { return nil }
            let remaining = until.timeIntervalSince(now)
            guard remaining > 0 else {
                state.globalBackoffUntil = nil
                return nil
            }
            return remaining
        }
    }

    /// 手动重置全局 `agy` 超时退避（如用户主动测试连通或切换路径时调用）
    public func clearGlobalAgyBackoff() {
        lock.withLock { state in
            state.consecutiveGlobalTimeouts = 0
            state.globalBackoffUntil = nil
        }
    }

    /// 清空全部内存冷却与全局退避记录
    public func clearAll() {
        lock.withLock { state in
            state.modelCooldowns.removeAll()
            state.consecutiveGlobalTimeouts = 0
            state.globalBackoffUntil = nil
        }
    }
}

public extension SessionRecapModelOrchestrator {
    /// 将 `agy` 子进程或环境错误归类，区分下架、限流、超时阻塞、瞬时失败与环境故障
    static func classifyAgyFailure(_ error: Error) -> RecapAgyFailureKind {
        if error is CancellationError { return .fatalEnvironment }
        if let recapError = error as? SessionRecapError {
            switch recapError {
            case .agyExecutableNotFound, .codexExecutableNotFound, .localOnlyModeEnabled, .agyBusySkipped:
                return .fatalEnvironment
            case .agyTimedOut:
                return .timeoutOrHung
            case .agyExecutionFailed(let detail):
                return classifyDetailMessage(detail)
            default:
                return classifyDetailMessage(recapError.localizedDescription)
            }
        }
        return classifyDetailMessage(error.localizedDescription)
    }

    /// 按编排顺序执行 `agy` 推理并在下架或限流时自动顺延退备（环境超时立即短路熔断）
    static func executeAgyWithFallback(
        preferredModelId: String,
        availableModels: [RecapModelOption],
        quotas: [QuotaBucket],
        autoFallbackEnabled: Bool,
        cooldownStore: SessionRecapModelCooldownStore = .shared,
        respectGlobalBackoff: Bool = true,
        maxAttempts: Int = defaultMaxAttempts,
        runner: (String) async throws -> String
    ) async throws -> SessionRecapGenerationResult {
        if respectGlobalBackoff, cooldownStore.activeGlobalAgyBackoffRemainingSec() != nil {
            throw SessionRecapError.agyTimedOut
        }

        let plan = planExecution(
            preferredModelId: preferredModelId,
            availableModels: availableModels,
            quotas: quotas,
            autoFallbackEnabled: autoFallbackEnabled,
            cooledDownModelIds: cooldownStore.activeCooledDownModelIds(),
            maxAttempts: maxAttempts
        )
        if let blocked = plan.strictBlockedReason {
            throw SessionRecapError.agyExecutionFailed(blocked)
        }

        var runtimeFailureReason: String?
        var primaryRetiredAtRuntime = false
        var lastError: Error?

        for candidate in plan.candidates {
            do {
                let cleaned = try await executeSingleCandidate(candidate, cooldownStore: cooldownStore, runner: runner)
                let didFallback = candidate != plan.primaryModelId
                let fallbackDefault = L10n.tr("原模型不可用", en: "Primary model unavailable")
                let reason = didFallback ? (plan.primarySkippedReason ?? runtimeFailureReason ?? fallbackDefault) : nil
                let retiredId = (plan.isPrimaryRetired || primaryRetiredAtRuntime) ? plan.primaryModelId : nil
                return SessionRecapGenerationResult(
                    summary: cleaned, engineLabel: "agy:\(candidate)", usedModelId: candidate,
                    fallbackFromModelId: didFallback ? plan.primaryModelId : nil,
                    fallbackReason: reason, retiredPrimaryModelId: retiredId
                )
            } catch {
                let kind = classifyAgyFailure(error)
                if kind == .fatalEnvironment { throw error }
                if kind == .timeoutOrHung {
                    _ = cooldownStore.recordGlobalAgyTimeout()
                    throw SessionRecapError.agyTimedOut
                }

                applyFailureCooldown(modelId: candidate, kind: kind, store: cooldownStore)
                if candidate == plan.primaryModelId {
                    if kind == .modelNotRecognized { primaryRetiredAtRuntime = true }
                    runtimeFailureReason = reasonLabel(for: kind)
                }
                if !autoFallbackEnabled {
                    throw strictFailureError(modelId: candidate, kind: kind, originalError: error)
                }
                lastError = error
            }
        }
        throw lastError ?? SessionRecapError.emptyResponse
    }

    private static func executeSingleCandidate(
        _ candidate: String,
        cooldownStore: SessionRecapModelCooldownStore,
        runner: (String) async throws -> String
    ) async throws -> String {
        let raw = try await runner(candidate)
        let cleaned = SessionRecapGenerator.sanitizeRecapOutput(raw)
        guard !cleaned.isEmpty else { throw SessionRecapError.emptyResponse }
        cooldownStore.recordGlobalAgySuccess()
        return cleaned
    }

    /// 格式化设置页副标题展示的顺延链路预览文案
    static func formatFallbackChainPreview(
        plan: RecapExecutionPlan,
        availableModels: [RecapModelOption]
    ) -> String {
        if let blocked = plan.strictBlockedReason { return blocked }
        let namePool = availableModels.isEmpty ? SessionRecapModelDiscovery.builtinAgyModels : availableModels
        let labels = Dictionary(namePool.map { ($0.id, $0.displayName) }, uniquingKeysWith: { first, _ in first })
        let names = plan.candidates.map { labels[$0] ?? $0 }
        guard !names.isEmpty else { return L10n.tr("暂无可用模型", en: "No available models") }
        if names.count == 1 { return L10n.tr("严格锁定：\(names[0])", en: "Locked to: \(names[0])") }
        let chain = names.joined(separator: " → ")
        return L10n.tr("顺延链路：\(chain)", en: "Fallback chain: \(chain)")
    }
}

private extension SessionRecapModelOrchestrator {
    static func classifyDetailMessage(_ detail: String) -> RecapAgyFailureKind {
        let lower = detail.lowercased()
        let retiredKeywords = [
            "invalid model selection", "not recognized", "unknown model",
            "model not found", "deprecated", "does not exist",
        ]
        if retiredKeywords.contains(where: { lower.contains($0) }) {
            return .modelNotRecognized
        }
        let quotaKeywords = [
            "quota", "rate limit", "429", "resource_exhausted",
            "too many requests", "exhausted", "overloaded", "capacity", "insufficient",
        ]
        if quotaKeywords.contains(where: { lower.contains($0) }) {
            return .quotaOrRateLimited
        }
        let timeoutKeywords = [
            "print timeout", "timed out", "timeout", "context deadline exceeded", "context canceled",
        ]
        if timeoutKeywords.contains(where: { lower.contains($0) }) {
            return .timeoutOrHung
        }
        return .transient
    }

    static func applyFailureCooldown(
        modelId: String,
        kind: RecapAgyFailureKind,
        store: SessionRecapModelCooldownStore
    ) {
        switch kind {
        case .modelNotRecognized:
            store.markCooldown(modelId: modelId, durationSec: 1800)
        case .quotaOrRateLimited:
            store.markCooldown(modelId: modelId, durationSec: 600)
        case .transient:
            store.markCooldown(modelId: modelId, durationSec: 120)
        case .timeoutOrHung, .fatalEnvironment:
            break
        }
    }

    static func reasonLabel(for kind: RecapAgyFailureKind) -> String {
        switch kind {
        case .modelNotRecognized: return L10n.tr("原模型已下架", en: "Model retired")
        case .quotaOrRateLimited: return L10n.tr("原模型额度受限", en: "Quota limited")
        case .timeoutOrHung: return L10n.tr("CLI 响应超时", en: "CLI timed out")
        case .transient: return L10n.tr("原模型调用失败", en: "Model call failed")
        case .fatalEnvironment: return L10n.tr("环境不可用", en: "Environment unavailable")
        }
    }

    static func strictFailureError(modelId: String, kind: RecapAgyFailureKind, originalError: Error) -> Error {
        switch kind {
        case .modelNotRecognized:
            return SessionRecapError.agyExecutionFailed(
                L10n.tr(
                    "所选模型 \(modelId) 已下架或不可用，请切换模型或开启自动顺延",
                    en: "Selected model \(modelId) is retired or unavailable. Switch models or enable auto-fallback."
                )
            )
        case .quotaOrRateLimited:
            return SessionRecapError.agyExecutionFailed(
                L10n.tr(
                    "所选模型 \(modelId) 当前额度受限，请切换模型或开启自动顺延",
                    en: "Selected model \(modelId) is currently quota-limited. Switch models or enable auto-fallback."
                )
            )
        case .timeoutOrHung:
            return SessionRecapError.agyTimedOut
        case .transient, .fatalEnvironment:
            return originalError
        }
    }
}
