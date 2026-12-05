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
        if lower.contains("claude") || lower.contains("opus") || lower.contains("sonnet") || lower.contains("haiku") {
            return .claude
        }
        return .unknown
    }

    /// 判断模型是否属于稀缺高价自动排除区（第三方 Claude/Opus/Sonnet/Haiku、独立词段 `core` 与 `orchestrator`）
    /// 仅当用户手动明确选中且未下架时才允许作为主模型使用，绝不参与默认推荐或自动顺延候选
    public static func isAutoFallbackExcluded(modelId: String) -> Bool {
        let lower = modelId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        if quotaPool(for: lower) == .claude { return true }
        if lower.contains("orchestrator") { return true }
        return modelTokens(for: lower).contains("core")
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

    /// 评估模型调用成本梯队分数（越小越经济：Gemini Lite < Flash < 轻量 Gemini Low < 旗舰/Pro Low < 独立池 < Medium < High < XHigh < 排除区）
    public static func costTierRank(for modelId: String, heavyFamilies: Set<String> = []) -> Int {
        let lower = modelId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if isAutoFallbackExcluded(modelId: lower) { return excludedTierRank(for: lower) }
        switch quotaPool(for: lower) {
        case .gemini: return geminiCostTierRank(for: lower, heavyFamilies: heavyFamilies)
        case .independent: return 26 + effortOffset(for: lower)
        case .claude: return excludedTierRank(for: lower)
        case .unknown: return 35 + effortOffset(for: lower)
        }
    }

    /// 按经济梯队排序菜单展示列表（最经济 Gemini 置顶，排除类沉底，同分值保持原始相对顺序）
    public static func sortModelsForDisplay(_ models: [RecapModelOption]) -> [RecapModelOption] {
        let unique = SessionRecapModelDiscovery.deduplicateModels(models)
        let heavy = heavyFamilies(in: unique.map(\.id))
        return unique.enumerated().sorted { lhs, rhs in
            let lRank = costTierRank(for: lhs.element.id, heavyFamilies: heavy)
            let rRank = costTierRank(for: rhs.element.id, heavyFamilies: heavy)
            return lRank != rRank ? lRank < rRank : lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// 返回当前可用列表中最经济的非排除推荐模型 ID（供设置页标注推荐标签）
    public static func recommendedLowestCostModelId(in models: [RecapModelOption]) -> String? {
        sortModelsForDisplay(models).first { !isAutoFallbackExcluded(modelId: $0.id) }?.id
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
            primary: primary, isRetired: isRetired, quotas: quotas, cooledDownModelIds: cooledDownModelIds
        )
        let candidateInput = buildAutoFallbackCandidatePool(
            primary: primary, isRetired: isRetired, isPrimaryHealthy: skipReason == nil, availableModels: availableModels
        )
        let ranked = rankCandidateIds(
            candidateInput, primary: primary, isPrimaryHealthy: skipReason == nil,
            quotas: quotas, cooledDownModelIds: cooledDownModelIds
        )
        let selected = diversifyAndCapCandidates(
            ranked, quotas: quotas, cooledDownModelIds: cooledDownModelIds, limit: max(1, maxAttempts)
        )
        return RecapExecutionPlan(
            primaryModelId: primary, candidates: selected, isPrimaryRetired: isRetired,
            primarySkippedReason: skipReason, strictBlockedReason: nil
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

    struct AutoFallbackCandidatePool {
        let poolIds: [String]
        let heavyFamilies: Set<String>
    }

    static let tierSuffixes = ["-xhigh", "-max", "-high", "-medium", "-low"]

    static func familyKey(for lower: String) -> String {
        for suffix in tierSuffixes where lower.hasSuffix(suffix) { return String(lower.dropLast(suffix.count)) }
        return lower
    }

    static func heavyFamilies(in modelIds: [String]) -> Set<String> {
        var result: Set<String> = []
        for id in modelIds {
            let lower = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if lower.hasSuffix("-xhigh") || lower.hasSuffix("-max") { result.insert(familyKey(for: lower)) }
        }
        return result
    }

    static func effortOffset(for lower: String) -> Int {
        if lower.hasSuffix("-low") { return 0 }
        if lower.hasSuffix("-medium") { return 1 }
        if lower.hasSuffix("-high") { return 2 }
        if lower.hasSuffix("-xhigh") || lower.hasSuffix("-max") { return 3 }
        return 1
    }

    static func modelTokens(for lower: String) -> Set<String> {
        Set(lower.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty })
    }

    static func excludedTierRank(for lower: String) -> Int {
        if lower.contains("orchestrator") || modelTokens(for: lower).contains("core") { return 90 + effortOffset(for: lower) }
        if lower.contains("opus") { return 80 + effortOffset(for: lower) }
        return 70 + effortOffset(for: lower)
    }

    static func geminiCostTierRank(for lower: String, heavyFamilies: Set<String>) -> Int {
        let tokens = modelTokens(for: lower)
        if lower.contains("flash-lite") || tokens.contains("lite") || tokens.contains("mini") {
            return effortOffset(for: lower)
        }
        if tokens.contains("flash") {
            return 10 + effortOffset(for: lower)
        }
        let isHeavyOrPro = tokens.contains("pro") || heavyFamilies.contains(familyKey(for: lower))
        let tierWeight = tokens.contains("ultra") ? 4 : (isHeavyOrPro ? 2 : 0)
        if lower.hasSuffix("-low") { return 20 + tierWeight }
        if lower.hasSuffix("-medium") { return 30 + tierWeight }
        if lower.hasSuffix("-high") { return 40 + tierWeight }
        if lower.hasSuffix("-xhigh") || lower.hasSuffix("-max") { return 50 + tierWeight }
        return 31 + tierWeight
    }

    static func costMajorBucket(for rank: Int) -> Int {
        switch rank {
        case ..<10: return 0
        case ..<20: return 1
        case ..<22: return 2
        case ..<26: return 3
        case ..<30: return 4
        case ..<40: return 5
        case ..<50: return 6
        case ..<70: return 7
        default: return 8
        }
    }

    static func buildAutoFallbackCandidatePool(
        primary: String,
        isRetired: Bool,
        isPrimaryHealthy: Bool,
        availableModels: [RecapModelOption]
    ) -> AutoFallbackCandidatePool {
        let baseOptions = availableModels.isEmpty ? SessionRecapModelDiscovery.builtinAgyModels : availableModels
        var allIds = SessionRecapModelDiscovery.deduplicateModels(baseOptions).map(\.id)
        if !isRetired, !allIds.contains(primary) { allIds.append(primary) }
        let heavy = heavyFamilies(in: allIds)
        let eligibleIds = allIds.filter { !isAutoFallbackExcluded(modelId: $0) }
        guard !eligibleIds.isEmpty else {
            return AutoFallbackCandidatePool(poolIds: allIds, heavyFamilies: heavy)
        }
        var pool = eligibleIds
        // 用户手动选中的稀缺/高价模型仅在健康且未下架时保留在首位，后续顺延绝不纳入同类排除模型
        if isAutoFallbackExcluded(modelId: primary), !isRetired, isPrimaryHealthy, !pool.contains(primary) {
            pool.append(primary)
        }
        return AutoFallbackCandidatePool(poolIds: pool, heavyFamilies: heavy)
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
        _ candidateInput: AutoFallbackCandidatePool,
        primary: String,
        isPrimaryHealthy: Bool,
        quotas: [QuotaBucket],
        cooledDownModelIds: Set<String>
    ) -> [String] {
        let scored = candidateInput.poolIds.enumerated().map { index, id in
            let pool = quotaPool(for: id)
            let poolRemaining = minRemainingQuotaPct(for: pool, quotas: quotas)
            let isQuotaHealthy = poolRemaining.map { $0 > lowQuotaThresholdPct } ?? true
            let effectiveRemaining = pool == .independent ? 100.0 : (poolRemaining ?? 50.0)
            let rank = costTierRank(for: id, heavyFamilies: candidateInput.heavyFamilies)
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
                guard pool != pool0,
                      pool != .claude,
                      !isAutoFallbackExcluded(modelId: candidate),
                      !cooledDownModelIds.contains(candidate) else {
                    return false
                }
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
