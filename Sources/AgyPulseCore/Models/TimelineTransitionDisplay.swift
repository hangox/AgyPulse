import Foundation

/// 模型或编排阶段切换后第一步的 Prompt Cache 命中分类
public enum TimelineTransitionCacheStatus: Equatable, Sendable {
    /// 完全未命中（cachedTokens == 0），整段上下文从零重算 Prefill
    case coldStart
    /// 低命中（0% < rate < 50%）
    case lowHit
    /// 部分命中（50% <= rate < 80%）
    case partialHit
    /// 高命中（rate >= 80%）
    case hit
}

/// 切换分割条右侧的缓存命中状态微胶囊展示模型
public struct TimelineTransitionCacheBadge: Equatable, Sendable {
    /// 命中状态分类
    public let status: TimelineTransitionCacheStatus
    /// 复用的全产品统一缓存语义色等级
    public let tone: CacheHitTone
    /// 保留一位小数的单步缓存命中率（0.0 ~ 100.0）
    public let hitRate: Double
    /// 紧凑胶囊文案（如 `命中 96%` / `部分命中 62%` / `低命中 24%` / `从零重算 196.9k`）
    public let label: String
    /// SF Symbol 图标名
    public let symbolName: String
    /// 悬停提示中的缓存诊断详情
    public let tooltipDetail: String

    public init(
        status: TimelineTransitionCacheStatus,
        tone: CacheHitTone,
        hitRate: Double,
        label: String,
        symbolName: String,
        tooltipDetail: String
    ) {
        self.status = status
        self.tone = tone
        self.hitRate = hitRate
        self.label = label
        self.symbolName = symbolName
        self.tooltipDetail = tooltipDetail
    }
}

/// 时间轴步骤间切换分割条的完整展示模型（覆盖编排阶段交接与手动模型/档位切换）
public struct TimelineTransitionDisplay: Equatable, Sendable {
    /// 目标编排阶段（编排规划/执行交接时非 nil；普通会话或同阶段手动切模型/档位时为 nil）
    public let toPhase: OrchestratorPhase?
    /// 左侧主切换胶囊文案（如 `交接执行 · 2.5 Flash` / `返回规划 · 2.5 Pro` / `切换模型 · 2.5 Pro·M`）
    public let primaryLabel: String
    /// 右侧缓存命中状态微胶囊（当目标步无有效上下文统计时为 nil）
    public let cacheBadge: TimelineTransitionCacheBadge?
    /// 整条分割线的完整悬停诊断说明
    public let tooltip: String

    public init(
        toPhase: OrchestratorPhase?,
        primaryLabel: String,
        cacheBadge: TimelineTransitionCacheBadge?,
        tooltip: String
    ) {
        self.toPhase = toPhase
        self.primaryLabel = primaryLabel
        self.cacheBadge = cacheBadge
        self.tooltip = tooltip
    }
}

/// 时间轴切换检测与首步缓存命中纯函数评估器
public enum TimelineTransitionEvaluator {
    private enum TransitionKind {
        case phase(OrchestratorPhase)
        case modelSwitch(String)
    }

    private static func detectTransitionKind(
        from previousStep: StepMetrics,
        to currentStep: StepMetrics
    ) -> TransitionKind? {
        if let currentPhase = currentStep.orchestratorPhase,
           let previousPhase = previousStep.orchestratorPhase,
           currentPhase != previousPhase {
            return .phase(currentPhase)
        }
        guard let prevModel = TelemetryCopyFormatter.validModelLabel(previousStep.modelLabel),
              let currModel = TelemetryCopyFormatter.validModelLabel(currentStep.modelLabel),
              prevModel != currModel else {
            return nil
        }
        return .modelSwitch(currModel)
    }

    /// 判断相邻两步（较旧步 `previousStep` -> 较新步 `currentStep`）是否发生编排阶段交接或模型/档位切换
    public static func isTransition(
        from previousStep: StepMetrics,
        to currentStep: StepMetrics
    ) -> Bool {
        detectTransitionKind(from: previousStep, to: currentStep) != nil
    }

    /// 检测相邻两步（较旧步 `previousStep` -> 较新步 `currentStep`）是否发生编排阶段交接或模型/档位切换，并评估目标步缓存命中状态
    public static func transition(
        from previousStep: StepMetrics,
        to currentStep: StepMetrics,
        allModelsUsed: [String]
    ) -> TimelineTransitionDisplay? {
        guard let kind = detectTransitionKind(from: previousStep, to: currentStep) else {
            return nil
        }
        switch kind {
        case let .phase(currentPhase):
            let primaryLabel = TelemetryCopyFormatter.phaseTransitionLabel(
                to: currentPhase,
                modelLabel: currentStep.modelLabel,
                in: allModelsUsed
            )
            let cacheBadge = evaluateCacheBadge(for: currentStep)
            let tooltip = buildTooltip(
                actionTitle: currentPhase == .executing
                    ? L10n.tr("交接执行", en: "Exec Handoff")
                    : L10n.tr("返回规划", en: "Back to Plan"),
                step: currentStep,
                cacheBadge: cacheBadge
            )
            return TimelineTransitionDisplay(
                toPhase: currentPhase,
                primaryLabel: primaryLabel,
                cacheBadge: cacheBadge,
                tooltip: tooltip
            )
        case let .modelSwitch(currModel):
            let tag = TelemetryCopyFormatter.stepModelTag(currModel, in: allModelsUsed)
            let switchTitle = L10n.tr("切换模型", en: "Model Switch")
            let primaryLabel = tag.isEmpty ? switchTitle : "\(switchTitle) · \(tag)"
            let cacheBadge = evaluateCacheBadge(for: currentStep)
            let tooltip = buildTooltip(
                actionTitle: switchTitle,
                step: currentStep,
                cacheBadge: cacheBadge
            )
            return TimelineTransitionDisplay(
                toPhase: nil,
                primaryLabel: primaryLabel,
                cacheBadge: cacheBadge,
                tooltip: tooltip
            )
        }
    }

    /// 评估单步的 Prompt Cache 命中状态与紧凑徽章文案
    public static func evaluateCacheBadge(for step: StepMetrics) -> TimelineTransitionCacheBadge? {
        guard step.contextTokens > 0 else { return nil }

        let cached = max(0, step.cachedTokens)
        let total = step.contextTokens
        let rawRate = (Double(cached) / Double(total)) * 100.0
        let hitRate = ProtobufWireDecoder.roundTo1(min(max(rawRate, 0.0), 100.0))
        let ctxText = TelemetryCopyFormatter.formatCompactTokens(total)
        let ttftText = String(format: "%.1fs", step.ttftSec)

        if cached == 0 {
            return TimelineTransitionCacheBadge(
                status: .coldStart,
                tone: .critical,
                hitRate: 0.0,
                label: L10n.tr("从零重算 \(ctxText)", en: "Cold Prefill \(ctxText)"),
                symbolName: "arrow.counterclockwise",
                tooltipDetail: L10n.tr(
                    "缓存未命中 (0.0%) · 从零重算 \(ctxText) tokens · 首字 \(ttftText)",
                    en: "Cache miss (0.0%) · Cold prefill \(ctxText) tokens · TTFT \(ttftText)"
                )
            )
        }

        return buildHitBadge(
            hitRate: hitRate,
            displayPercent: formatCompactPercent(hitRate: rawRate, cached: cached, total: total),
            cachedText: TelemetryCopyFormatter.formatCompactTokens(cached),
            inputText: TelemetryCopyFormatter.formatCompactTokens(max(0, step.inputTokens)),
            ttftText: ttftText
        )
    }

    private static func buildHitBadge(
        hitRate: Double,
        displayPercent: String,
        cachedText: String,
        inputText: String,
        ttftText: String
    ) -> TimelineTransitionCacheBadge {
        let rateText = String(format: "%.1f%%", hitRate)
        let status: TimelineTransitionCacheStatus
        let tone: CacheHitTone
        let label: String
        let symbolName: String
        let zhPrefix: String
        let enPrefix: String
        if hitRate >= 80.0 {
            (status, tone, symbolName) = (.hit, .healthy, "bolt.fill")
            label = L10n.tr("命中 \(displayPercent)", en: "Hit \(displayPercent)")
            (zhPrefix, enPrefix) = ("缓存命中", "Cache hit")
        } else if hitRate >= 50.0 {
            (status, tone, symbolName) = (.partialHit, .warning, "exclamationmark.triangle.fill")
            label = L10n.tr("部分命中 \(displayPercent)", en: "Partial \(displayPercent)")
            (zhPrefix, enPrefix) = ("缓存部分命中", "Partial cache hit")
        } else {
            (status, tone, symbolName) = (.lowHit, .critical, "exclamationmark.triangle.fill")
            label = L10n.tr("低命中 \(displayPercent)", en: "Low Hit \(displayPercent)")
            (zhPrefix, enPrefix) = ("缓存低命中", "Low cache hit")
        }
        return TimelineTransitionCacheBadge(
            status: status, tone: tone, hitRate: hitRate, label: label, symbolName: symbolName,
            tooltipDetail: L10n.tr(
                "\(zhPrefix) \(rateText)（复用 \(cachedText) / 新增 \(inputText)）· 首字 \(ttftText)",
                en: "\(enPrefix) \(rateText) (reused \(cachedText) / new \(inputText)) · TTFT \(ttftText)"
            )
        )
    }

    /// 紧凑百分比格式化：非全量命中时封顶 `99%`，非零微弱命中时显示 `<1%`，避免四舍五入误报 `0%` 或 `100%`
    private static func formatCompactPercent(hitRate: Double, cached: Int, total: Int) -> String {
        if cached >= total {
            return "100%"
        }
        if hitRate < 1.0 {
            return "<1%"
        }
        let rounded = min(99, max(1, Int(hitRate.rounded())))
        return "\(rounded)%"
    }

    private static func buildTooltip(
        actionTitle: String,
        step: StepMetrics,
        cacheBadge: TimelineTransitionCacheBadge?
    ) -> String {
        let model = TelemetryCopyFormatter.validModelLabel(step.modelLabel) ?? step.modelLabel
        let header = "\(actionTitle) · #\(step.idx) · \(model)"
        guard let cacheBadge else { return header }
        return "\(header)\n\(cacheBadge.tooltipDetail)"
    }
}
