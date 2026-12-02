import Foundation

/// 缓存命中率视觉语义等级
public enum CacheHitTone: Equatable, Sendable {
    /// 空会话或首轮建立缓存的预热中性态
    case neutral
    /// 高命中（>= 80%）
    case healthy
    /// 偏低（50% ~ 79.9%）
    case warning
    /// 低命中或未命中（< 50%）
    case critical
}

/// 缓存命中率主展示区评估模型
public struct CacheHitDisplayModel: Equatable, Sendable {
    /// 主展示数字（第 2 步起为整场会话平均命中率；空会话或首轮冷启动时为 nil）
    public let primaryRate: Double?
    /// 主展示文案（数值或「预热中」/「-」）
    public let primaryText: String
    /// 是否展示百分号
    public let showsPercentSymbol: Bool
    /// 全会话累计平均命中率（空会话或首轮冷启动时为 nil）
    public let cumulativeRate: Double?
    /// 最新一步单步实时命中率（0.0 ~ 100.0；空会话或首步冷启动时为 nil）
    public let latestStepRate: Double?
    /// 最新一步单步命中率语义等级（空会话或首步冷启动时为 .neutral）
    public let latestStepTone: CacheHitTone
    /// 剔除首步及切换 0 缓存后的稳态加权命中率（仅切换或编排上下文展示，普通会话为 nil）
    public let steadyRate: Double?
    /// 稳态命中率语义等级
    public let steadyTone: CacheHitTone
    /// 稳态副行展示文案（如 `稳态 97.4%`）
    public let steadyFootnoteText: String?
    /// 语义配色等级
    public let tone: CacheHitTone
    /// 右上角短状态胶囊文案
    public let badgeText: String?
    /// 进度条下方说明文字
    public let footnoteText: String
    /// 悬停诊断明细（空会话时为 nil）
    public let tooltipText: String?
    /// 进度条填充比例（0.0 ~ 1.0）
    public let barRatio: Double

    /// 是否处于首步冷启动预热态
    public var isWarmup: Bool {
        primaryRate == nil && !showsPercentSymbol && badgeText != nil && tone == .neutral
    }

    public init(
        primaryRate: Double?,
        primaryText: String,
        showsPercentSymbol: Bool,
        cumulativeRate: Double?,
        latestStepRate: Double? = nil,
        latestStepTone: CacheHitTone = .neutral,
        steadyRate: Double? = nil,
        steadyTone: CacheHitTone = .neutral,
        steadyFootnoteText: String? = nil,
        tone: CacheHitTone,
        badgeText: String?,
        footnoteText: String,
        tooltipText: String? = nil,
        barRatio: Double
    ) {
        self.primaryRate = primaryRate
        self.primaryText = primaryText
        self.showsPercentSymbol = showsPercentSymbol
        self.cumulativeRate = cumulativeRate
        self.latestStepRate = latestStepRate
        self.latestStepTone = latestStepTone
        self.steadyRate = steadyRate
        self.steadyTone = steadyTone
        self.steadyFootnoteText = steadyFootnoteText
        self.tone = tone
        self.badgeText = badgeText
        self.footnoteText = footnoteText
        self.tooltipText = tooltipText
        self.barRatio = barRatio
    }
}

/// 缓存命中率展示策略纯函数评估器：首步冷启动显示「预热中」不误报 0% 警报，第 2 步起主区展示整场平均命中率、副行跟踪本步实时命中率
public enum CacheHitEvaluator {
    /// 根据完整会话快照评估缓存卡片展示状态
    public static func evaluate(stats: ConversationStatsSnapshot) -> CacheHitDisplayModel {
        guard stats.totalSteps > 0 else {
            return buildEmptyModel()
        }

        let latestStep = stats.steps.last
        // 新开会话第 1 步为 Prompt Cache 写入建仓冷启动，尚未产生可复用缓存，展示「预热中」而非 0.0%
        if stats.totalSteps == 1
            && stats.summary.sumCached == 0
            && (latestStep?.cachedTokens ?? 0) == 0 {
            return buildWarmupModel(latestStep: latestStep)
        }

        return buildActiveModel(stats: stats, latestStep: latestStep)
    }

    private static func buildEmptyModel() -> CacheHitDisplayModel {
        CacheHitDisplayModel(
            primaryRate: nil,
            primaryText: "-",
            showsPercentSymbol: false,
            cumulativeRate: nil,
            latestStepRate: nil,
            latestStepTone: .neutral,
            tone: .neutral,
            badgeText: nil,
            footnoteText: L10n.tr("本步 -", en: "Step -"),
            tooltipText: nil,
            barRatio: 0.0
        )
    }

    private static func buildActiveModel(
        stats: ConversationStatsSnapshot,
        latestStep: StepMetrics?
    ) -> CacheHitDisplayModel {
        let averageRate = stats.summary.cacheHitRate
        let latestRate = resolveLatestRate(latestStep: latestStep, summaryRate: averageRate)
        let (tone, badgeText) = resolveToneAndBadge(for: averageRate)
        let (latestTone, _) = resolveToneAndBadge(for: latestRate)
        let steady = resolveSteadyPresentation(stats: stats)
        let ratio = averageRate > 0 ? min(max(averageRate / 100.0, 0.02), 1.0) : 0.0
        return CacheHitDisplayModel(
            primaryRate: averageRate,
            primaryText: String(format: "%.1f", averageRate),
            showsPercentSymbol: true,
            cumulativeRate: averageRate,
            latestStepRate: latestRate,
            latestStepTone: latestTone,
            steadyRate: steady.rate,
            steadyTone: steady.tone,
            steadyFootnoteText: steady.footnoteText,
            tone: tone,
            badgeText: badgeText,
            footnoteText: L10n.tr(
                String(format: "本步 %.1f%%", latestRate),
                en: String(format: "Step %.1f%%", latestRate)
            ),
            tooltipText: buildTooltip(
                stats: stats,
                averageRate: averageRate,
                latestStep: latestStep,
                latestRate: latestRate
            ),
            barRatio: ratio
        )
    }

    private static func buildWarmupModel(latestStep: StepMetrics?) -> CacheHitDisplayModel {
        let warmupTooltip: String
        if let latestStep, latestStep.contextTokens > 0 {
            let ctxText = TelemetryCopyFormatter.formatCompactTokens(latestStep.contextTokens)
            warmupTooltip = L10n.tr(
                "首步正在写入上下文缓存（新增 \(ctxText)）",
                en: "Priming prompt cache on step 1 (new \(ctxText))"
            )
        } else {
            warmupTooltip = L10n.tr(
                "首步正在写入上下文缓存",
                en: "Priming prompt cache on step 1"
            )
        }
        return CacheHitDisplayModel(
            primaryRate: nil,
            primaryText: L10n.tr("预热中", en: "Warming"),
            showsPercentSymbol: false,
            cumulativeRate: nil,
            latestStepRate: nil,
            latestStepTone: .neutral,
            tone: .neutral,
            badgeText: L10n.tr("首轮", en: "Turn 1"),
            footnoteText: L10n.tr("首步写入缓存", en: "Priming cache on step 1"),
            tooltipText: warmupTooltip,
            barRatio: 0.0
        )
    }

    private static func buildTooltip(
        stats: ConversationStatsSnapshot,
        averageRate: Double,
        latestStep: StepMetrics?,
        latestRate: Double
    ) -> String {
        let sumCached = max(0, stats.summary.sumCached)
        let sumTotal = max(0, stats.summary.sumInput + stats.summary.sumCached)
        let avgCachedText = TelemetryCopyFormatter.formatCompactTokens(sumCached)
        let avgTotalText = TelemetryCopyFormatter.formatCompactTokens(sumTotal)
        var lines: [String] = [
            L10n.tr(
                String(format: "平均 %.1f%%（复用 %@ / 总 %@）", averageRate, avgCachedText, avgTotalText),
                en: String(format: "Avg %.1f%% (reused %@ / total %@)", averageRate, avgCachedText, avgTotalText)
            )
        ]
        appendBreakdownTooltipLines(stats: stats, into: &lines)
        lines.append(buildStepTooltipLine(latestStep: latestStep, latestRate: latestRate))
        return lines.joined(separator: "\n")
    }

    private static func buildStepTooltipLine(latestStep: StepMetrics?, latestRate: Double) -> String {
        if let latestStep, latestStep.contextTokens > 0 {
            let stepCachedText = TelemetryCopyFormatter.formatCompactTokens(max(0, latestStep.cachedTokens))
            let stepTotalText = TelemetryCopyFormatter.formatCompactTokens(latestStep.contextTokens)
            return L10n.tr(
                String(format: "本步 %.1f%%（复用 %@ / 总 %@）", latestRate, stepCachedText, stepTotalText),
                en: String(format: "Step %.1f%% (reused %@ / total %@)", latestRate, stepCachedText, stepTotalText)
            )
        }
        return L10n.tr(
            String(format: "本步 %.1f%%", latestRate),
            en: String(format: "Step %.1f%%", latestRate)
        )
    }

    private static func resolveLatestRate(
        latestStep: StepMetrics?,
        summaryRate: Double
    ) -> Double {
        guard let latest = latestStep, latest.contextTokens > 0 else {
            return summaryRate
        }
        return ProtobufWireDecoder.roundTo1(
            (Double(latest.cachedTokens) / Double(latest.contextTokens)) * 100.0
        )
    }

    static func resolveToneAndBadge(for rate: Double) -> (CacheHitTone, String) {
        if rate >= 80.0 {
            return (.healthy, L10n.tr("高命中", en: "High"))
        }
        if rate >= 50.0 {
            return (.warning, L10n.tr("偏低", en: "Fair"))
        }
        if rate > 0.0 {
            return (.critical, L10n.tr("低命中", en: "Low"))
        }
        return (.critical, L10n.tr("未命中", en: "Miss"))
    }
}
