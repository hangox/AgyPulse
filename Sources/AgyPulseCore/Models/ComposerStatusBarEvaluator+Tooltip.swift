import Foundation

extension ComposerStatusBarEvaluator {
    static func buildTooltipText(
        snapshot: TelemetrySnapshot,
        activeModel: String,
        miniDisplay: MiniDotRingDisplay,
        showQuotaDecimals: Bool = true,
        cacheFreshness: CacheFreshnessStatus? = nil,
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
        appendSessionTooltipLines(stats: stats, cacheFreshness: cacheFreshness, into: &lines)
        appendDailyUsageTooltipLine(dailyUsage: snapshot.dailyUsage, into: &lines)
        lines.append(L10n.tr("单击展开/收起 AgyPulse 详情面板", en: "Click to expand/collapse AgyPulse details"))
        return lines.joined(separator: "\n")
    }

    static func appendSessionTooltipLines(
        stats: ConversationStatsSnapshot,
        cacheFreshness: CacheFreshnessStatus? = nil,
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
        if let cacheFreshness, let freshnessLine = formatCacheFreshnessTooltipLine(cacheFreshness) {
            lines.append(freshnessLine)
        }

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

    static func appendDailyUsageTooltipLine(
        dailyUsage: DailyUsageSnapshot,
        into lines: inout [String]
    ) {
        guard dailyUsage.hasData else { return }
        let totalStr = TelemetryCopyFormatter.formatCompactTokens(dailyUsage.totalTokens)
        let inStr = TelemetryCopyFormatter.formatCompactTokens(dailyUsage.inputTokens)
        let outStr = TelemetryCopyFormatter.formatCompactTokens(dailyUsage.outputTokens)
        let zhLine = "今日累计消耗：\(totalStr)（\(dailyUsage.conversationCount) 会话 / \(dailyUsage.stepCount) 步，净入 \(inStr) / 输出 \(outStr)）"
        let enLine = "Today total: \(totalStr) (\(dailyUsage.conversationCount) sess / "
            + "\(dailyUsage.stepCount) steps, In \(inStr) / Out \(outStr))"
        lines.append(L10n.tr(zhLine, en: enLine))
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

    static func formatCacheFreshnessTooltipLine(_ freshness: CacheFreshnessStatus) -> String? {
        let idleMin = max(1, Int((freshness.idleSec / 60.0).rounded()))
        let ttlMin = max(1, Int((freshness.estimate.thresholdSec / 60.0).rounded()))
        if freshness.isLikelyExpired {
            let samples = freshness.estimate.sampleCount
            switch freshness.estimate.source {
            case .modelDynamic:
                return L10n.tr(
                    "缓存状态：已静默 \(idleMin) 分钟（当前模型动态估算约 \(ttlMin) 分钟过期，基于 \(samples) 次样本），追问可能重算 Prefill",
                    en: "Cache status: idle \(idleMin)m "
                        + "(model est. ~\(ttlMin)m TTL from \(samples) samples); next turn may recompute prefill"
                )
            case .globalDynamic:
                return L10n.tr(
                    "缓存状态：已静默 \(idleMin) 分钟（按历史动态估算约 \(ttlMin) 分钟过期，基于 \(samples) 次样本），追问可能重算 Prefill",
                    en: "Cache status: idle \(idleMin)m "
                        + "(global est. ~\(ttlMin)m TTL from \(samples) samples); next turn may recompute prefill"
                )
            case .defaultFallback:
                return L10n.tr(
                    "缓存状态：已静默 \(idleMin) 分钟（超过默认 \(ttlMin) 分钟参考窗口），追问可能重算 Prefill",
                    en: "Cache status: idle \(idleMin)m (past default \(ttlMin)m TTL); next turn may recompute prefill"
                )
            }
        }
        guard freshness.idleSec >= 60 else { return nil }
        return L10n.tr(
            "缓存状态：预计有效（已静默 \(idleMin) 分钟，参考窗口约 \(ttlMin) 分钟）",
            en: "Cache status: likely warm (idle \(idleMin)m, est. ~\(ttlMin)m TTL)"
        )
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

    static func quotaTone(for remainingPct: Double) -> ComposerStatusBarTone {
        if remainingPct > 50 { return .healthy }
        if remainingPct >= 20 { return .warning }
        return .critical
    }

    static func matchQuotaPair(
        forModelName modelName: String,
        quotas: [QuotaBucket]
    ) -> MatchedQuotaPair {
        guard !quotas.isEmpty else {
            return MatchedQuotaPair(groupPrefix: L10n.tr("配额", en: "Quota"), bucket5h: nil, bucketWeekly: nil)
        }
        let lowerModel = modelName.lowercased()
        let prefersThirdParty = lowerModel.contains("claude")
            || lowerModel.contains("gpt")
            || lowerModel.contains("opus")
            || lowerModel.contains("sonnet")

        let preferredBuckets = quotas.filter { bucket in
            let groupLower = bucket.group.lowercased()
            let idLower = bucket.id.lowercased()
            if prefersThirdParty {
                return groupLower.contains("claude") || groupLower.contains("gpt") || idLower.contains("3p")
            }
            return groupLower.contains("gemini") || idLower.contains("gemini")
        }
        let chosenBuckets = preferredBuckets.isEmpty
            ? quotas.filter { $0.group == quotas.first?.group }
            : preferredBuckets

        let prefix = resolveGroupPrefix(buckets: chosenBuckets, prefersThirdParty: prefersThirdParty)
        let b5h = chosenBuckets.first { $0.window.lowercased() == "5h" }
        let bWeekly = chosenBuckets.first {
            let w = $0.window.lowercased()
            return w == "weekly" || w == "week"
        }
        return MatchedQuotaPair(groupPrefix: prefix, bucket5h: b5h, bucketWeekly: bWeekly)
    }

    static func resolveGroupPrefix(buckets: [QuotaBucket], prefersThirdParty: Bool) -> String {
        if let firstGroup = buckets.first?.group.lowercased() {
            if firstGroup.contains("gemini") { return "Gemini" }
            if firstGroup.contains("claude") { return "Claude" }
            if firstGroup.contains("gpt") { return "GPT" }
        }
        if let firstId = buckets.first?.id.lowercased() {
            if firstId.contains("gemini") { return "Gemini" }
            if firstId.contains("3p") { return "Claude" }
        }
        return prefersThirdParty ? "Claude" : "Gemini"
    }
}
