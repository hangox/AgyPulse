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
    /// 主展示数字（第 2 步起为最新一步实时命中率；空会话或首轮冷启动时为 nil）
    public let primaryRate: Double?
    /// 主展示文案（数值或「预热中」/「-」）
    public let primaryText: String
    /// 是否展示百分号
    public let showsPercentSymbol: Bool
    /// 全会话累计命中率（空会话或首轮冷启动时为 nil）
    public let cumulativeRate: Double?
    /// 语义配色等级
    public let tone: CacheHitTone
    /// 右上角短状态胶囊文案
    public let badgeText: String?
    /// 进度条下方说明文字
    public let footnoteText: String
    /// 进度条填充比例（0.0 ~ 1.0）
    public let barRatio: Double

    public init(
        primaryRate: Double?,
        primaryText: String,
        showsPercentSymbol: Bool,
        cumulativeRate: Double?,
        tone: CacheHitTone,
        badgeText: String?,
        footnoteText: String,
        barRatio: Double
    ) {
        self.primaryRate = primaryRate
        self.primaryText = primaryText
        self.showsPercentSymbol = showsPercentSymbol
        self.cumulativeRate = cumulativeRate
        self.tone = tone
        self.badgeText = badgeText
        self.footnoteText = footnoteText
        self.barRatio = barRatio
    }
}

/// 缓存命中率展示策略纯函数评估器：首步冷启动显示「预热中」不误报 0% 警报，第 2 步起跟踪单步实时命中率并附带累计汇总
public enum CacheHitEvaluator {
    /// 根据完整会话快照评估缓存卡片展示状态
    public static func evaluate(stats: ConversationStatsSnapshot) -> CacheHitDisplayModel {
        guard stats.totalSteps > 0 else {
            return CacheHitDisplayModel(
                primaryRate: nil,
                primaryText: "-",
                showsPercentSymbol: false,
                cumulativeRate: nil,
                tone: .neutral,
                badgeText: nil,
                footnoteText: "累计 -",
                barRatio: 0.0
            )
        }

        let latestStep = stats.steps.last
        // 新开会话第 1 步为 Prompt Cache 写入建仓冷启动，尚未产生可复用缓存，展示「预热中」而非 0.0%
        if stats.totalSteps == 1
            && stats.summary.sumCached == 0
            && (latestStep?.cachedTokens ?? 0) == 0 {
            return CacheHitDisplayModel(
                primaryRate: nil,
                primaryText: "预热中",
                showsPercentSymbol: false,
                cumulativeRate: nil,
                tone: .neutral,
                badgeText: "首轮",
                footnoteText: "首步写入缓存",
                barRatio: 0.0
            )
        }

        let latestRate = resolveLatestRate(latestStep: latestStep, summaryRate: stats.summary.cacheHitRate)
        let (tone, badgeText) = resolveToneAndBadge(for: latestRate)
        let ratio = latestRate > 0 ? min(max(latestRate / 100.0, 0.02), 1.0) : 0.0
        return CacheHitDisplayModel(
            primaryRate: latestRate,
            primaryText: String(format: "%.1f", latestRate),
            showsPercentSymbol: true,
            cumulativeRate: stats.summary.cacheHitRate,
            tone: tone,
            badgeText: badgeText,
            footnoteText: String(format: "累计 %.1f%%", stats.summary.cacheHitRate),
            barRatio: ratio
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

    private static func resolveToneAndBadge(for rate: Double) -> (CacheHitTone, String) {
        if rate >= 80.0 {
            return (.healthy, "高命中")
        }
        if rate >= 50.0 {
            return (.warning, "偏低")
        }
        if rate > 0.0 {
            return (.critical, "低命中")
        }
        return (.critical, "未命中")
    }
}
