import Foundation

extension ComposerStatusBarEvaluator {
    static func buildTooltipText(
        snapshot: TelemetrySnapshot,
        activeModel: String,
        miniDisplay: MiniDotRingDisplay,
        showQuotaDecimals: Bool = true,
        now: Date
    ) -> String {
        let stats = snapshot.stats
        let summary = stats.summary
        var lines: [String] = [L10n.tr("当前模型：\(activeModel)", en: "Model: \(activeModel)")]

        if stats.totalSteps > 0 {
            let pct = Int((miniDisplay.contextRatio * 100.0).rounded())
            let curStr = TelemetryCopyFormatter.formatCompactTokens(summary.latestContextTokens)
            let capStr = TelemetryCopyFormatter.formatCompactTokens(miniDisplay.contextCapTokens)
            lines.append(
                L10n.tr(
                    "当前上下文：\(pct)% (\(curStr) / \(capStr))",
                    en: "Context: \(pct)% (\(curStr) / \(capStr))"
                )
            )
        } else {
            lines.append(L10n.tr("当前上下文：暂无步骤数据", en: "Context: No step data yet"))
        }

        appendQuotaTooltipLines(quotas: snapshot.quotas, showDecimals: showQuotaDecimals, now: now, into: &lines)
        appendSessionTooltipLines(stats: stats, into: &lines)
        lines.append(L10n.tr("单击展开/收起 AgyPulse 详情面板", en: "Click to expand/collapse AgyPulse details"))
        return lines.joined(separator: "\n")
    }

    static func appendSessionTooltipLines(
        stats: ConversationStatsSnapshot,
        into lines: inout [String]
    ) {
        guard stats.totalSteps > 0 else { return }
        let summary = stats.summary
        let totalTok = summary.sumInput + summary.sumCached + summary.sumOutput
        let duration = TelemetryCopyFormatter.formatCompactDuration(seconds: summary.totalDurationSec)
        let durationPart = duration.isEmpty
            ? ""
            : L10n.tr(" · 推理耗时 \(duration)", en: " · Elapsed \(duration)")
        let compactPart = formatTooltipCompactPart(summary: summary)

        let cachePct = String(format: "%.1f%%", summary.cacheHitRate)
        let cacheDisplay = CacheHitEvaluator.evaluate(stats: stats)
        let steadyPart = cacheDisplay.steadyRate.map { rate in
            L10n.tr(
                String(format: "（稳态 %.1f%%）", rate),
                en: String(format: " (steady %.1f%%)", rate)
            )
        } ?? ""
        let latestTps = String(format: "%.1f", summary.latestStreamTps)
        let avgTps = String(format: "%.1f", summary.avgStreamTps)
        let peakTps = String(format: "%.1f", summary.peakStreamTps)
        lines.append(
            L10n.tr(
                "缓存命中率：\(cachePct)\(steadyPart) · 速率 \(latestTps) tok/s（均 \(avgTps) / 峰 \(peakTps)）",
                en: "Cache hit: \(cachePct)\(steadyPart) · Speed \(latestTps) tok/s (avg \(avgTps) / peak \(peakTps))"
            )
        )

        let totalStr = TelemetryCopyFormatter.formatCompactTokens(totalTok)
        let inStr = TelemetryCopyFormatter.formatCompactTokens(summary.sumInput)
        let cacheStr = TelemetryCopyFormatter.formatCompactTokens(summary.sumCached)
        let outStr = TelemetryCopyFormatter.formatCompactTokens(summary.sumOutput)
        lines.append(
            L10n.tr(
                "本会话总计：\(totalStr)（输入 \(inStr) / 缓存 \(cacheStr) / 输出 \(outStr)）\(compactPart)\(durationPart)",
                en: "Session total: \(totalStr) (In \(inStr) / Cache \(cacheStr) / Out \(outStr))\(compactPart)\(durationPart)"
            )
        )
    }

    static func formatTooltipCompactPart(summary: ConversationSummaryMetrics) -> String {
        guard summary.compactCount > 0 else { return "" }
        if let dur = summary.lastCompactDurationSec, dur >= 0.5 {
            let durStr = TelemetryCopyFormatter.formatCompactDuration(seconds: dur)
            if !durStr.isEmpty {
                return L10n.tr(
                    " · 压缩 \(summary.compactCount) 次（上次 \(durStr)）",
                    en: " · Compacted \(summary.compactCount)x (last \(durStr))"
                )
            }
        }
        return L10n.tr(" · 压缩 \(summary.compactCount) 次", en: " · Compacted \(summary.compactCount)x")
    }

    static func appendQuotaTooltipLines(
        quotas: [QuotaBucket],
        showDecimals: Bool = true,
        now: Date,
        into lines: inout [String]
    ) {
        guard !quotas.isEmpty else { return }
        lines.append(L10n.tr("配额余量：", en: "Quota remaining:"))
        for bucket in quotas {
            let shortGroup = bucket.group.lowercased().contains("gemini") ? "Gemini" : "Claude/GPT"
            let windowName = bucket.window == "weekly" ? L10n.tr("周额度", en: "Weekly") : bucket.window
            let countdown = TelemetryCopyFormatter.formatCompactQuotaCountdown(
                resetTimeISO: bucket.resetTime,
                now: now
            )
            let resetPart = countdown.isEmpty
                ? ""
                : L10n.tr("（\(countdown)后重置）", en: " (resets in \(countdown))")
            let pctText = TelemetryCopyFormatter.formatQuotaPercent(bucket.remainingPct, showDecimals: showDecimals)
            lines.append(
                L10n.tr(
                    "  • \(shortGroup) \(windowName)：剩 \(pctText)\(resetPart)",
                    en: "  • \(shortGroup) \(windowName): \(pctText) left\(resetPart)"
                )
            )
        }
    }
}
