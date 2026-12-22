import Foundation

/// 时间轴单步第二行右侧缓存命中率预计算展示模型
public struct TimelineStepCacheDisplay: Equatable, Sendable {
    /// 保留一位小数的单步缓存命中率（0.0 ~ 100.0）
    public let hitRate: Double
    /// 复用全产品统一缓存语义等级
    public let tone: CacheHitTone
    /// 紧凑展示文案（如 `缓 98.6%` / `缓 0%` / `C 98.6%`）
    public let label: String
    /// 悬停诊断详情（包含复用 / 新增 / 总上下文 token 明细）
    public let tooltip: String

    public init(
        hitRate: Double,
        tone: CacheHitTone,
        label: String,
        tooltip: String
    ) {
        self.hitRate = hitRate
        self.tone = tone
        self.label = label
        self.tooltip = tooltip
    }

    /// 按单步统计快照构建紧凑缓存列；当上下文为 0 时返回 nil
    public static func build(from step: StepMetrics) -> TimelineStepCacheDisplay? {
        build(inputTokens: step.inputTokens, cachedTokens: step.cachedTokens)
    }

    /// 按输入与缓存 Token 数构建紧凑缓存列；当总上下文为 0 时返回 nil
    public static func build(inputTokens: Int, cachedTokens: Int) -> TimelineStepCacheDisplay? {
        let safeCached = max(0, cachedTokens)
        let safeInput = max(0, inputTokens)
        let total = safeInput + safeCached
        guard total > 0 else { return nil }

        let rawRate = (Double(safeCached) / Double(total)) * 100.0
        let hitRate = ProtobufWireDecoder.roundTo1(min(max(rawRate, 0.0), 100.0))

        let tone: CacheHitTone
        if hitRate >= 80.0 {
            tone = .healthy
        } else if hitRate >= 50.0 {
            tone = .warning
        } else {
            tone = .critical
        }

        let label = safeCached == 0
            ? L10n.tr("缓 0%", en: "C 0%")
            : L10n.tr(
                String(format: "缓 %.1f%%", hitRate),
                en: String(format: "C %.1f%%", hitRate)
            )
        let cachedText = TelemetryCopyFormatter.formatCompactTokens(safeCached)
        let inputText = TelemetryCopyFormatter.formatCompactTokens(safeInput)
        let totalText = TelemetryCopyFormatter.formatCompactTokens(total)
        let tooltip = L10n.tr(
            String(format: "本步缓存 %.1f%%（复用 %@ / 新增 %@ / 总 %@）", hitRate, cachedText, inputText, totalText),
            en: String(format: "Step cache %.1f%% (reused %@ / new %@ / total %@)", hitRate, cachedText, inputText, totalText)
        )

        return TimelineStepCacheDisplay(
            hitRate: hitRate,
            tone: tone,
            label: label,
            tooltip: tooltip
        )
    }
}

/// 时间轴单步副行完整悬停 Tooltip 格式化器
public enum TimelineStepMetadataFormatter {
    /// 生成包含输出、上下文、总耗时、首字延迟与缓存明细的完整悬停文本
    public static func buildSubRowTooltip(
        step: StepMetrics,
        cache: TimelineStepCacheDisplay?
    ) -> String {
        let ctxText = TelemetryCopyFormatter.formatCompactTokens(step.contextTokens)
        let baseLine = L10n.tr(
            String(
                format: "输出 %d · 上下文 %@ · 总耗时 %.1fs（首字 %.1fs）",
                step.outputTokens, ctxText, step.totalSec, step.ttftSec
            ),
            en: String(
                format: "Out %d · Ctx %@ · Total %.1fs (TTFT %.1fs)",
                step.outputTokens, ctxText, step.totalSec, step.ttftSec
            )
        )
        guard let cache else { return baseLine }
        return "\(baseLine)\n\(cache.tooltip)"
    }
}
