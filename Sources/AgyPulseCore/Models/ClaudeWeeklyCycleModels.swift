import Foundation

/// Claude 周周期自动激活持久化偏好设置（默认开启，优先自动选用最经济的 Claude 模型）
public struct ClaudeWeeklyCyclePreferences: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var preferredModelId: String
    public var lastActivatedAtEpochSec: Double?
    public var lastActivatedModelId: String?

    public static let `default` = ClaudeWeeklyCyclePreferences()

    public init(
        isEnabled: Bool = true,
        preferredModelId: String = "",
        lastActivatedAtEpochSec: Double? = nil,
        lastActivatedModelId: String? = nil
    ) {
        self.isEnabled = isEnabled
        self.preferredModelId = preferredModelId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.lastActivatedAtEpochSec = lastActivatedAtEpochSec
        self.lastActivatedModelId = lastActivatedModelId
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        let rawModel = try container.decodeIfPresent(String.self, forKey: .preferredModelId) ?? ""
        self.preferredModelId = rawModel.trimmingCharacters(in: .whitespacesAndNewlines)
        self.lastActivatedAtEpochSec = try container.decodeIfPresent(Double.self, forKey: .lastActivatedAtEpochSec)
        self.lastActivatedModelId = try container.decodeIfPresent(String.self, forKey: .lastActivatedModelId)
    }
}

/// Claude 周周期自动激活偏好持久化仓（存储于 UserDefaults，支持测试注入独立 suite）
public final class ClaudeWeeklyCyclePreferencesStore: Sendable {
    public static let defaultStorageKey = "agypulse.claudeWeeklyCycle.preferences.v1"

    nonisolated(unsafe) private let userDefaults: UserDefaults
    public let storageKey: String

    public init(
        userDefaults: UserDefaults = .standard,
        storageKey: String = ClaudeWeeklyCyclePreferencesStore.defaultStorageKey
    ) {
        self.userDefaults = userDefaults
        self.storageKey = storageKey
    }

    /// 读取持久化偏好；首次无记录时返回默认开启状态
    public func load() -> ClaudeWeeklyCyclePreferences {
        guard let data = userDefaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(ClaudeWeeklyCyclePreferences.self, from: data) else {
            return .default
        }
        return decoded
    }

    /// 持久化保存偏好设置
    public func save(_ preferences: ClaudeWeeklyCyclePreferences) {
        guard let data = try? JSONEncoder().encode(preferences) else { return }
        userDefaults.set(data, forKey: storageKey)
    }

    /// 清除偏好记录
    public func reset() {
        userDefaults.removeObject(forKey: storageKey)
    }
}

/// UI 展示用的 Claude 周周期当前状态
public enum ClaudeWeeklyCycleStatus: Equatable, Sendable {
    case disabled
    case waitingForQuota
    case noClaudeBucket
    case active(resetTimeISO: String, remainingPct: Double)
    case inactivePending
    case activating(modelId: String)
    case cooldownAfterActivation(activatedAt: Date, modelId: String)
    case failed(message: String, nextRetryAt: Date?)
}

/// 纯值类型运行态防抖、冷却与指数退避跟踪器
public struct ClaudeWeeklyCycleRuntimeTracker: Equatable, Sendable {
    /// 成功发送探测后等待 LS 同步 resetTime 的冷却窗口（10 分钟）
    public static let postActivationCooldownSec: TimeInterval = 600
    /// 刚过旧 resetTime 时留给 LS 刷新的边界宽限（2 分钟）
    public static let expiredResetGraceSec: TimeInterval = 120
    /// 同一未激活窗口内自动尝试上限，防止异常情况重复发起请求
    public static let maxAttemptsPerInactiveWindow: Int = 3

    public var isActivating: Bool = false
    public var activatingModelId: String?
    public var lastSuccessAt: Date?
    public var lastSuccessModelId: String?
    public var consecutiveFailures: Int = 0
    public var attemptsInCurrentInactiveWindow: Int = 0
    public var nextRetryAt: Date?
    public var lastErrorMessage: String?

    public init() {}

    /// 观察到未来 resetTime（周期已进入倒计时）时清空旧失败计数与尝试次数
    public mutating func markObservedActiveCycle() {
        consecutiveFailures = 0
        attemptsInCurrentInactiveWindow = 0
        nextRetryAt = nil
        lastErrorMessage = nil
    }

    /// 标记开始执行一次激活探测
    public mutating func markActivationStarted(modelId: String) {
        isActivating = true
        activatingModelId = modelId
        attemptsInCurrentInactiveWindow += 1
        lastErrorMessage = nil
    }

    /// 标记激活探测成功发送，进入 10 分钟等待 LS 同步冷却
    public mutating func markActivationSucceeded(modelId: String, now: Date) {
        isActivating = false
        activatingModelId = nil
        lastSuccessAt = now
        lastSuccessModelId = modelId
        consecutiveFailures = 0
        nextRetryAt = nil
        lastErrorMessage = nil
    }

    /// 标记激活探测失败并计算下一次退避重试时间
    public mutating func markActivationFailed(message: String, isExecutableMissing: Bool, now: Date) {
        isActivating = false
        activatingModelId = nil
        consecutiveFailures += 1
        lastErrorMessage = message
        let delay = ClaudeWeeklyCycleEvaluator.backoffIntervalSec(
            consecutiveFailures: consecutiveFailures,
            isExecutableMissing: isExecutableMissing
        )
        nextRetryAt = now.addingTimeInterval(delay)
    }

    /// 取消或跳过（如并发槽位正忙）时仅复位执行中标记，不计为失败
    public mutating func markActivationCancelledOrSkipped() {
        isActivating = false
        activatingModelId = nil
    }

    /// 手动点击「立即激活」时复位自动保护计数器与退避窗口
    public mutating func resetAutoGuardForManualTrigger() {
        attemptsInCurrentInactiveWindow = 0
        consecutiveFailures = 0
        nextRetryAt = nil
        lastErrorMessage = nil
    }
}

/// Claude 周周期判定、模型筛选与触发策略纯函数集合
public enum ClaudeWeeklyCycleEvaluator {
    private static let fullRemainingThresholdPct: Double = 99.5

    /// 从配额桶列表中查找 Claude / 3P 的周配额桶
    public static func findClaudeWeeklyBucket(in quotas: [QuotaBucket]) -> QuotaBucket? {
        quotas.first { bucket in
            guard bucket.window.lowercased() == "weekly" else { return false }
            let idLower = bucket.id.lowercased()
            let groupLower = bucket.group.lowercased()
            return idLower.contains("3p") || groupLower.contains("claude") || idLower.contains("claude")
        }
    }

    /// 判断 Claude 周配额桶是否尚未进入 7 天周周期
    public static func isWeeklyBucketInactive(_ bucket: QuotaBucket, now: Date) -> Bool {
        let rawReset = bucket.resetTime?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if rawReset.isEmpty {
            return bucket.remainingPct >= fullRemainingThresholdPct
        }
        guard let resetDate = TelemetryCopyFormatter.parseISO8601Date(rawReset) else {
            return false
        }
        if resetDate > now {
            return false
        }
        let elapsedSinceReset = now.timeIntervalSince(resetDate)
        return elapsedSinceReset >= ClaudeWeeklyCycleRuntimeTracker.expiredResetGraceSec
            && bucket.remainingPct >= fullRemainingThresholdPct
    }

    /// 过滤出 Claude 额度池内的可用模型并按经济成本升序排列（Haiku < Sonnet < 其它 < Opus；Low < 无后缀 < Medium < High < XHigh/Max）
    public static func filterClaudeModels(from availableModels: [RecapModelOption]) -> [RecapModelOption] {
        let unique = SessionRecapModelDiscovery.deduplicateModels(availableModels)
        let filtered = unique.filter { option in
            let lower = option.id.lowercased()
            return SessionRecapModelOrchestrator.quotaPool(for: option.id) == .claude
                && !lower.contains("orchestrator")
        }
        return filtered.enumerated().sorted { lhs, rhs in
            let lFamily = claudeFamilyRank(lhs.element.id)
            let rFamily = claudeFamilyRank(rhs.element.id)
            if lFamily != rFamily { return lFamily < rFamily }
            let lEffort = claudeEffortRank(lhs.element.id)
            let rEffort = claudeEffortRank(rhs.element.id)
            if lEffort != rEffort { return lEffort < rEffort }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// 选择用于激活周周期的候选 Claude 模型列表（最多返回 2 个，用户偏好模型优先）
    public static func selectActivationModelCandidates(
        preferredModelId: String,
        availableModels: [RecapModelOption]
    ) -> [String] {
        var claudeModels = filterClaudeModels(from: availableModels)
        if claudeModels.isEmpty {
            claudeModels = filterClaudeModels(from: SessionRecapModelDiscovery.builtinAgyModels)
        }
        var orderedIds = claudeModels.map(\.id)

        let trimmedPreferred = preferredModelId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedPreferred.isEmpty,
           SessionRecapModelOrchestrator.quotaPool(for: trimmedPreferred) == .claude,
           !trimmedPreferred.lowercased().contains("orchestrator") {
            orderedIds.removeAll { $0 == trimmedPreferred }
            orderedIds.insert(trimmedPreferred, at: 0)
        }
        return Array(orderedIds.prefix(2))
    }

    /// 计算失败退避秒数（缺失 CLI 为 1h；其它错误依次 5m → 15m → 60m）
    public static func backoffIntervalSec(consecutiveFailures: Int, isExecutableMissing: Bool) -> TimeInterval {
        if isExecutableMissing { return 3600 }
        switch consecutiveFailures {
        case ...1: return 300
        case 2: return 900
        default: return 3600
        }
    }

    /// 综合判定当前时刻是否应当在后台自动发起 Claude 周周期激活探测
    public static func shouldTriggerAutoActivation(
        preferences: ClaudeWeeklyCyclePreferences,
        quotas: [QuotaBucket],
        runtime: ClaudeWeeklyCycleRuntimeTracker,
        detectedAgyCLIPath: String?,
        isPromptPending: Bool,
        now: Date = Date()
    ) -> Bool {
        guard preferences.isEnabled,
              !isPromptPending,
              !runtime.isActivating,
              detectedAgyCLIPath != nil,
              runtime.attemptsInCurrentInactiveWindow < ClaudeWeeklyCycleRuntimeTracker.maxAttemptsPerInactiveWindow,
              let bucket = findClaudeWeeklyBucket(in: quotas),
              isWeeklyBucketInactive(bucket, now: now) else {
            return false
        }
        if let lastSuccess = runtime.lastSuccessAt,
           now.timeIntervalSince(lastSuccess) < ClaudeWeeklyCycleRuntimeTracker.postActivationCooldownSec {
            return false
        }
        if let nextRetry = runtime.nextRetryAt, now < nextRetry {
            return false
        }
        return true
    }

    /// 汇总供设置页展示的当前状态
    public static func resolveStatus(
        preferences: ClaudeWeeklyCyclePreferences,
        quotas: [QuotaBucket],
        runtime: ClaudeWeeklyCycleRuntimeTracker,
        now: Date = Date()
    ) -> ClaudeWeeklyCycleStatus {
        if runtime.isActivating {
            return .activating(modelId: runtime.activatingModelId ?? "")
        }
        guard preferences.isEnabled else {
            return .disabled
        }
        guard !quotas.isEmpty else {
            return .waitingForQuota
        }
        guard let bucket = findClaudeWeeklyBucket(in: quotas) else {
            return .noClaudeBucket
        }
        if !isWeeklyBucketInactive(bucket, now: now) {
            let resetISO = bucket.resetTime?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return .active(resetTimeISO: resetISO, remainingPct: bucket.remainingPct)
        }
        if let lastSuccess = runtime.lastSuccessAt,
           now.timeIntervalSince(lastSuccess) < ClaudeWeeklyCycleRuntimeTracker.postActivationCooldownSec {
            return .cooldownAfterActivation(activatedAt: lastSuccess, modelId: runtime.lastSuccessModelId ?? "")
        }
        if let message = runtime.lastErrorMessage, !message.isEmpty {
            return .failed(message: message, nextRetryAt: runtime.nextRetryAt)
        }
        return .inactivePending
    }
}

private extension ClaudeWeeklyCycleEvaluator {
    static func claudeFamilyRank(_ modelId: String) -> Int {
        let lower = modelId.lowercased()
        if lower.contains("haiku") { return 0 }
        if lower.contains("sonnet") { return 1 }
        if lower.contains("opus") { return 3 }
        return 2
    }

    static func claudeEffortRank(_ modelId: String) -> Int {
        let lower = modelId.lowercased()
        if lower.hasSuffix("-low") { return 0 }
        if lower.hasSuffix("-medium") { return 2 }
        if lower.hasSuffix("-high") { return 3 }
        if lower.hasSuffix("-xhigh") || lower.hasSuffix("-max") { return 4 }
        return 1
    }
}
