import Foundation

/// Recap 模型所属 Antigravity 额度池分类
public enum RecapQuotaPool: String, Equatable, Sendable {
    case independent
    case gemini
    case claude
    case unknown

    /// 配额池显示名称（供状态提示与错误信息展示）
    public var displayName: String {
        switch self {
        case .independent: return L10n.tr("独立额度", en: "Independent")
        case .gemini: return "Gemini"
        case .claude: return "Claude"
        case .unknown: return L10n.tr("当前", en: "Current")
        }
    }
}

/// 一次 `agy` 推理前编排出的有序执行计划
public struct RecapExecutionPlan: Equatable, Sendable {
    public var primaryModelId: String
    public var candidates: [String]
    public var isPrimaryRetired: Bool
    public var primarySkippedReason: String?
    public var strictBlockedReason: String?

    public init(
        primaryModelId: String,
        candidates: [String],
        isPrimaryRetired: Bool,
        primarySkippedReason: String? = nil,
        strictBlockedReason: String? = nil
    ) {
        self.primaryModelId = primaryModelId
        self.candidates = candidates
        self.isPrimaryRetired = isPrimaryRetired
        self.primarySkippedReason = primarySkippedReason
        self.strictBlockedReason = strictBlockedReason
    }
}

/// 基于实时配额桶与模型成本梯队的 `agy` 模型顺序编排与自动退备引擎
public enum SessionRecapModelOrchestrator {
    public static let lowQuotaThresholdPct: Double = 5.0
    public static let exhaustedQuotaThresholdPct: Double = 0.1
    public static let defaultMaxAttempts = 3

    /// 按模型 ID 归类所属额度池（确保 `gpt-oss-*` 归入独立额度池而非 Claude/3p 池）
    public static func quotaPool(for modelId: String) -> RecapQuotaPool {
        let lower = modelId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.contains("gpt-oss") {
            return .independent
        }
        if lower.contains("gemini") {
            return .gemini
        }
        if lower.contains("claude") || lower.contains("opus") || lower.contains("sonnet") {
            return .claude
        }
        return .unknown
    }

    /// 计算指定额度池在 5h 与周配额桶中的最小剩余百分比；独立池或无数据时返回 `nil`
    public static func minRemainingQuotaPct(for pool: RecapQuotaPool, quotas: [QuotaBucket]) -> Double? {
        guard !quotas.isEmpty else { return nil }
        let matched: [QuotaBucket]
        switch pool {
        case .independent, .unknown:
            return nil
        case .gemini:
            matched = quotas.filter { bucket in
                bucket.group.lowercased().contains("gemini") || bucket.id.lowercased().contains("gemini")
            }
        case .claude:
            matched = quotas.filter { bucket in
                bucket.group.lowercased().contains("claude") || bucket.id.lowercased().contains("3p")
            }
        }
        return matched.map(\.remainingPct).min()
    }

    /// 评估模型调用成本梯队分数（越小越经济：独立 120B < Flash < 低档常规 < 中档 < 高档 < 编排器）
    public static func costTierRank(for modelId: String) -> Int {
        let lower = modelId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower == SessionRecapPreferences.defaultAgyModel { return 0 }
        if lower.contains("gpt-oss") { return 2 }
        if lower.contains("orchestrator") { return 90 }
        if lower.contains("flash") { return flashRank(for: lower) }
        return effortBaseRank(for: lower) + familyWeight(for: lower)
    }

    /// 按经济梯队排序菜单展示列表（保持相同分值内的原始相对顺序）
    public static func sortModelsForDisplay(_ models: [RecapModelOption]) -> [RecapModelOption] {
        let unique = SessionRecapModelDiscovery.deduplicateModels(models)
        return unique.enumerated().sorted { lhs, rhs in
            let lRank = costTierRank(for: lhs.element.id)
            let rRank = costTierRank(for: rhs.element.id)
            if lRank != rRank { return lRank < rRank }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// 规划本次推理候选模型列表与预判提示
    public static func planExecution(
        preferredModelId: String,
        availableModels: [RecapModelOption],
        quotas: [QuotaBucket],
        autoFallbackEnabled: Bool,
        cooledDownModelIds: Set<String> = [],
        maxAttempts: Int = defaultMaxAttempts
    ) -> RecapExecutionPlan {
        let trimmed = preferredModelId.trimmingCharacters(in: .whitespacesAndNewlines)
        let primary = trimmed.isEmpty ? SessionRecapPreferences.defaultAgyModel : trimmed
        let knownIds = Set(availableModels.map(\.id))
        let isRetired = !availableModels.isEmpty && !knownIds.contains(primary)

        if !autoFallbackEnabled {
            return makeStrictPlan(primary: primary, isRetired: isRetired, quotas: quotas)
        }

        let skipReason = resolvePrimarySkipReason(
            primary: primary,
            isRetired: isRetired,
            quotas: quotas,
            cooledDownModelIds: cooledDownModelIds
        )
        let baseOptions = availableModels.isEmpty ? SessionRecapModelDiscovery.builtinAgyModels : availableModels
        var rawIds = SessionRecapModelDiscovery.deduplicateModels(baseOptions).map(\.id)
        if !isRetired, !rawIds.contains(primary) {
            rawIds.append(primary)
        }

        let ranked = rankCandidateIds(
            rawIds,
            primary: primary,
            isPrimaryHealthy: skipReason == nil,
            quotas: quotas,
            cooledDownModelIds: cooledDownModelIds
        )
        let selected = diversifyAndCapCandidates(
            ranked,
            quotas: quotas,
            cooledDownModelIds: cooledDownModelIds,
            limit: max(1, maxAttempts)
        )
        return RecapExecutionPlan(
            primaryModelId: primary,
            candidates: selected,
            isPrimaryRetired: isRetired,
            primarySkippedReason: skipReason,
            strictBlockedReason: nil
        )
    }
}

private extension SessionRecapModelOrchestrator {
    struct CandidateScore {
        let modelId: String
        let isHealthyPrimary: Bool
        let isNotCooledDown: Bool
        let isQuotaHealthy: Bool
        let majorBucket: Int
        let poolRemainingPct: Double
        let costRank: Int
        let originalIndex: Int
    }

    static func flashRank(for lower: String) -> Int {
        if lower.hasSuffix("-low") { return 10 }
        if lower.hasSuffix("-medium") { return 11 }
        if lower.hasSuffix("-high") { return 12 }
        return 13
    }

    static func effortBaseRank(for lower: String) -> Int {
        if lower.hasSuffix("-low") { return 20 }
        if lower.hasSuffix("-medium") { return 30 }
        if lower.hasSuffix("-high") { return 40 }
        if lower.hasSuffix("-xhigh") || lower.hasSuffix("-max") { return 50 }
        return 35
    }

    static func familyWeight(for lower: String) -> Int {
        if lower.contains("lite") || lower.contains("mini") { return 0 }
        if lower.contains("flash") { return 1 }
        if lower.contains("pro") { return 2 }
        if lower.contains("sonnet") { return 3 }
        if lower.contains("ultra") { return 5 }
        if lower.contains("opus") { return 6 }
        return 4
    }

    static func costMajorBucket(for rank: Int) -> Int {
        if rank < 10 { return 0 }
        if rank < 20 { return 1 }
        if rank < 30 { return 2 }
        if rank < 40 { return 3 }
        if rank < 50 { return 4 }
        if rank < 90 { return 5 }
        return 6
    }

    static func makeStrictPlan(
        primary: String,
        isRetired: Bool,
        quotas: [QuotaBucket]
    ) -> RecapExecutionPlan {
        if isRetired {
            return RecapExecutionPlan(
                primaryModelId: primary,
                candidates: [],
                isPrimaryRetired: true,
                primarySkippedReason: L10n.tr("原模型已下架", en: "Model retired"),
                strictBlockedReason: L10n.tr(
                    "所选模型 \(primary) 已不在当前可用列表中，请切换模型或开启自动顺延",
                    en: "Selected model \(primary) is not in the available list. Switch models or enable auto-fallback."
                )
            )
        }
        let pool = quotaPool(for: primary)
        if let rem = minRemainingQuotaPct(for: pool, quotas: quotas), rem <= exhaustedQuotaThresholdPct {
            let pctText = Int(rem.rounded())
            return RecapExecutionPlan(
                primaryModelId: primary,
                candidates: [],
                isPrimaryRetired: false,
                primarySkippedReason: L10n.tr("\(pool.displayName) 额度已耗尽", en: "\(pool.displayName) quota exhausted"),
                strictBlockedReason: L10n.tr(
                    "\(pool.displayName) 额度已耗尽（剩余 \(pctText)%），请切换模型或开启自动顺延",
                    en: "\(pool.displayName) quota exhausted (\(pctText)% left). Switch models or enable auto-fallback."
                )
            )
        }
        return RecapExecutionPlan(primaryModelId: primary, candidates: [primary], isPrimaryRetired: false)
    }

    static func resolvePrimarySkipReason(
        primary: String,
        isRetired: Bool,
        quotas: [QuotaBucket],
        cooledDownModelIds: Set<String>
    ) -> String? {
        if isRetired { return L10n.tr("原模型已下架", en: "Model retired") }
        if cooledDownModelIds.contains(primary) {
            return L10n.tr("原模型短时冷却中", en: "Primary model cooling down")
        }
        let pool = quotaPool(for: primary)
        if let rem = minRemainingQuotaPct(for: pool, quotas: quotas), rem <= lowQuotaThresholdPct {
            let pctText = Int(rem.rounded())
            return L10n.tr(
                "\(pool.displayName) 额度告急（剩余 \(pctText)%）",
                en: "\(pool.displayName) quota low (\(pctText)% left)"
            )
        }
        return nil
    }

    static func rankCandidateIds(
        _ rawIds: [String],
        primary: String,
        isPrimaryHealthy: Bool,
        quotas: [QuotaBucket],
        cooledDownModelIds: Set<String>
    ) -> [String] {
        let scored = rawIds.enumerated().map { index, id in
            let pool = quotaPool(for: id)
            let poolRemaining = minRemainingQuotaPct(for: pool, quotas: quotas)
            let isQuotaHealthy = poolRemaining.map { $0 > lowQuotaThresholdPct } ?? true
            let effectiveRemaining = pool == .independent ? 100.0 : (poolRemaining ?? 50.0)
            let rank = costTierRank(for: id)
            return CandidateScore(
                modelId: id,
                isHealthyPrimary: id == primary && isPrimaryHealthy,
                isNotCooledDown: !cooledDownModelIds.contains(id),
                isQuotaHealthy: isQuotaHealthy,
                majorBucket: costMajorBucket(for: rank),
                poolRemainingPct: effectiveRemaining,
                costRank: rank,
                originalIndex: index
            )
        }
        return scored.sorted(by: isHigherPriorityCandidate).map(\.modelId)
    }

    static func isHigherPriorityCandidate(_ lhs: CandidateScore, _ rhs: CandidateScore) -> Bool {
        if lhs.isHealthyPrimary != rhs.isHealthyPrimary { return lhs.isHealthyPrimary }
        if lhs.isNotCooledDown != rhs.isNotCooledDown { return lhs.isNotCooledDown }
        if lhs.isQuotaHealthy != rhs.isQuotaHealthy { return lhs.isQuotaHealthy }
        if lhs.majorBucket != rhs.majorBucket { return lhs.majorBucket < rhs.majorBucket }
        if abs(lhs.poolRemainingPct - rhs.poolRemainingPct) > 0.5 {
            return lhs.poolRemainingPct > rhs.poolRemainingPct
        }
        if lhs.costRank != rhs.costRank { return lhs.costRank < rhs.costRank }
        return lhs.originalIndex < rhs.originalIndex
    }

    static func diversifyAndCapCandidates(
        _ ordered: [String],
        quotas: [QuotaBucket],
        cooledDownModelIds: Set<String>,
        limit: Int
    ) -> [String] {
        guard limit >= 3, ordered.count >= 3 else {
            return Array(ordered.prefix(limit))
        }
        var result = ordered
        let pool0 = quotaPool(for: result[0])
        let pool1 = quotaPool(for: result[1])
        let pool2 = quotaPool(for: result[2])
        if pool0 != .independent, pool0 != .unknown, pool0 == pool1, pool1 == pool2 {
            if let crossIdx = result.dropFirst(2).firstIndex(where: { candidate in
                let pool = quotaPool(for: candidate)
                guard pool != pool0, !cooledDownModelIds.contains(candidate) else { return false }
                let rem = minRemainingQuotaPct(for: pool, quotas: quotas)
                return rem.map { $0 > lowQuotaThresholdPct } ?? true
            }) {
                let promoted = result.remove(at: crossIdx)
                result.insert(promoted, at: 2)
            }
        }
        return Array(result.prefix(limit))
    }
}
