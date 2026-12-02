import Foundation

extension CacheHitEvaluator {
    struct SteadyPresentation {
        let rate: Double?
        let tone: CacheHitTone
        let footnoteText: String?
    }

    static func isSwitchingContext(stats: ConversationStatsSnapshot) -> Bool {
        let breakdown = stats.summary.cacheBreakdown
        return breakdown.transitionColdStartCount > 0
            || (stats.orchestrator != nil && breakdown.transitionCount > 0)
    }

    static func resolveSteadyPresentation(stats: ConversationStatsSnapshot) -> SteadyPresentation {
        guard isSwitchingContext(stats: stats),
              let steadyRate = stats.summary.cacheBreakdown.steadyCacheHitRate else {
            return SteadyPresentation(rate: nil, tone: .neutral, footnoteText: nil)
        }
        let (steadyTone, _) = resolveToneAndBadge(for: steadyRate)
        let footnoteText = L10n.tr(
            String(format: "稳态 %.1f%%", steadyRate),
            en: String(format: "Steady %.1f%%", steadyRate)
        )
        return SteadyPresentation(rate: steadyRate, tone: steadyTone, footnoteText: footnoteText)
    }

    static func appendBreakdownTooltipLines(
        stats: ConversationStatsSnapshot,
        into lines: inout [String]
    ) {
        let breakdown = stats.summary.cacheBreakdown
        let switching = isSwitchingContext(stats: stats)
        let showDetails = switching || (stats.orchestrator != nil && breakdown.perModel.count > 1)
        guard showDetails else { return }

        if let steadyLine = buildSteadyTooltipLine(breakdown: breakdown) {
            lines.append(steadyLine)
        }
        if breakdown.perModel.count > 1 || (stats.orchestrator != nil && !breakdown.perModel.isEmpty) {
            lines.append(L10n.tr("分模型缓存：", en: "Per-model cache:"))
            for item in breakdown.perModel {
                lines.append(formatPerModelTooltipLine(item: item, modelsUsed: stats.modelsUsed))
            }
        }
    }

    private static func buildSteadyTooltipLine(breakdown: SessionCacheBreakdown) -> String? {
        if let steadyRate = breakdown.steadyCacheHitRate {
            let switches = breakdown.transitionColdStartCount
            let initMiss = breakdown.excludedInitialColdStart
            if switches > 0 && initMiss {
                return L10n.tr(
                    String(format: "稳态 %.1f%%（剔除首步及 %d 次切换 0 缓存）", steadyRate, switches),
                    en: String(format: "Steady %.1f%% (excl. step 1 & %d switch misses)", steadyRate, switches)
                )
            }
            if switches > 0 {
                return L10n.tr(
                    String(format: "稳态 %.1f%%（剔除 %d 次切换 0 缓存）", steadyRate, switches),
                    en: String(format: "Steady %.1f%% (excl. %d switch misses)", steadyRate, switches)
                )
            }
            if initMiss {
                return L10n.tr(
                    String(format: "稳态 %.1f%%（剔除首步 0 缓存）", steadyRate),
                    en: String(format: "Steady %.1f%% (excl. step 1 miss)", steadyRate)
                )
            }
            return L10n.tr(
                String(format: "稳态 %.1f%%", steadyRate),
                en: String(format: "Steady %.1f%%", steadyRate)
            )
        }
        if breakdown.transitionColdStartCount > 0 {
            let switches = breakdown.transitionColdStartCount
            return L10n.tr(
                String(format: "稳态 待连跑（当前仅含 %d 次切换 0 缓存）", switches),
                en: String(format: "Steady pending (%d switch misses only)", switches)
            )
        }
        return nil
    }

    private static func formatPerModelTooltipLine(
        item: ModelCacheMetrics,
        modelsUsed: [String]
    ) -> String {
        let baseTag = TelemetryCopyFormatter.stepModelTag(item.modelLabel, in: modelsUsed)
        let prefix: String
        switch item.dominantPhase {
        case .planning:
            prefix = L10n.tr("规 ", en: "Plan ")
        case .executing:
            prefix = L10n.tr("执 ", en: "Exec ")
        case nil:
            prefix = ""
        }
        let label = "\(prefix)\(baseTag)"

        if let modelSteady = item.steadyCacheHitRate, item.excludedColdStartCount > 0 {
            return L10n.tr(
                String(format: "  • %@：稳态 %.1f%% / 平均 %.1f%%（%d步）", label, modelSteady, item.cacheHitRate, item.stepCount),
                en: String(format: "  • %@: steady %.1f%% / avg %.1f%% (%d steps)", label, modelSteady, item.cacheHitRate, item.stepCount)
            )
        }
        if item.steadyCacheHitRate == nil, item.excludedColdStartCount > 0 {
            return L10n.tr(
                String(format: "  • %@：平均 %.1f%%（%d步 · 仅冷启动）", label, item.cacheHitRate, item.stepCount),
                en: String(format: "  • %@: avg %.1f%% (%d steps, cold only)", label, item.cacheHitRate, item.stepCount)
            )
        }
        return L10n.tr(
            String(format: "  • %@：%.1f%%（%d步）", label, item.cacheHitRate, item.stepCount),
            en: String(format: "  • %@: %.1f%% (%d steps)", label, item.cacheHitRate, item.stepCount)
        )
    }
}
