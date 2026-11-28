import CoreGraphics
import Foundation

/// 聚合会话统计与实时配额为输入框状态条渲染模型
public enum ComposerStatusBarEvaluator {
    struct MatchedQuotaPair {
        let groupPrefix: String
        let bucket5h: QuotaBucket?
        let bucketWeekly: QuotaBucket?
    }

    /// 将 TelemetrySnapshot 结合当前可用宽度裁剪为紧凑分段与详尽悬停提示
    public static func evaluate(
        snapshot: TelemetrySnapshot,
        preferences: DropletDisplayPreferences,
        availableWidth: CGFloat,
        now: Date = Date()
    ) -> ComposerStatusBarDisplayModel {
        let stats = snapshot.stats
        let miniDisplay = MiniDotRingEvaluator.evaluate(stats: stats, preferences: preferences)
        let activeModel = TelemetryCopyFormatter.resolvedDisplayModel(
            stats: stats,
            fallbackModelLabel: snapshot.preselectedModelLabel,
            emptyPlaceholder: "-"
        )
        let matchedQuotas = matchQuotaPair(forModelName: activeModel, quotas: snapshot.quotas)
        let segments = assembleSegments(
            stats: stats,
            miniDisplay: miniDisplay,
            matchedQuotas: matchedQuotas,
            availableWidth: availableWidth,
            now: now
        )
        let tooltip = buildTooltipText(
            snapshot: snapshot,
            activeModel: activeModel,
            miniDisplay: miniDisplay,
            now: now
        )
        return ComposerStatusBarDisplayModel(
            segments: segments,
            tooltipText: tooltip,
            activityState: stats.liveActivity.state
        )
    }
}

extension ComposerStatusBarEvaluator {
    static func assembleSegments(
        stats: ConversationStatsSnapshot,
        miniDisplay: MiniDotRingDisplay,
        matchedQuotas: MatchedQuotaPair,
        availableWidth: CGFloat,
        now: Date
    ) -> [ComposerStatusBarSegment] {
        let hasCompact = stats.summary.compactCount > 0
        let includeCompact = hasCompact && availableWidth >= 560
        let includeSession = availableWidth >= (includeCompact ? 730 : 680)
        let includeContextDetail = availableWidth >= 560
        let includeCache = availableWidth >= 450
        let includeQuotaDetail = availableWidth >= 450
        let quota5hLabel = availableWidth >= 450 ? "\(matchedQuotas.groupPrefix) 5h" : "5h"

        var segments: [ComposerStatusBarSegment] = [
            buildContextSegment(stats: stats, miniDisplay: miniDisplay, includeDetail: includeContextDetail),
        ]
        if let bucket5h = matchedQuotas.bucket5h {
            segments.append(
                buildQuotaSegment(
                    id: "quota_5h", label: quota5hLabel,
                    bucket: bucket5h, includeDetail: includeQuotaDetail, now: now
                )
            )
        }
        if let bucketWeekly = matchedQuotas.bucketWeekly {
            segments.append(
                buildQuotaSegment(
                    id: "quota_weekly", label: "周",
                    bucket: bucketWeekly, includeDetail: includeQuotaDetail, now: now
                )
            )
        }
        if includeCache {
            segments.append(buildCacheSegment(stats: stats))
        }
        if includeCompact, let compactSegment = buildCompactSegment(stats: stats) {
            segments.append(compactSegment)
        }
        if includeSession {
            segments.append(buildSessionSegment(stats: stats))
        }
        segments.append(buildSpeedSegment(stats: stats, miniDisplay: miniDisplay))
        return segments
    }

    static func buildContextSegment(
        stats: ConversationStatsSnapshot,
        miniDisplay: MiniDotRingDisplay,
        includeDetail: Bool
    ) -> ComposerStatusBarSegment {
        if stats.liveActivity.state == .compacting {
            let elapsed = max(0, Int(stats.liveActivity.elapsedSec.rounded()))
            return ComposerStatusBarSegment(
                id: "context",
                label: "压缩中",
                value: "\(elapsed)s",
                detail: nil,
                tone: .compacting
            )
        }
        let pct = Int((miniDisplay.contextRatio * 100.0).rounded())
        let hasSteps = stats.totalSteps > 0
        let curStr = hasSteps ? TelemetryCopyFormatter.formatCompactTokens(stats.summary.latestContextTokens) : "-"
        let capStr = TelemetryCopyFormatter.formatCompactTokens(miniDisplay.contextCapTokens)
        let tone: ComposerStatusBarTone
        switch miniDisplay.severity {
        case .normal:
            tone = .healthy
        case .elevated:
            tone = .warning
        case .critical:
            tone = .critical
        }
        return ComposerStatusBarSegment(
            id: "context",
            label: "上下文",
            value: hasSteps ? "\(pct)%" : "-",
            detail: (hasSteps && includeDetail) ? "\(curStr)/\(capStr)" : nil,
            tone: hasSteps ? tone : .neutral
        )
    }

    static func buildQuotaSegment(
        id: String,
        label: String,
        bucket: QuotaBucket,
        includeDetail: Bool,
        now: Date
    ) -> ComposerStatusBarSegment {
        let pct = Int(bucket.remainingPct.rounded())
        let countdown = includeDetail
            ? TelemetryCopyFormatter.formatCompactQuotaCountdown(resetTimeISO: bucket.resetTime, now: now)
            : ""
        return ComposerStatusBarSegment(
            id: id,
            label: label,
            value: "剩\(pct)%",
            detail: countdown.isEmpty ? nil : countdown,
            tone: quotaTone(for: bucket.remainingPct)
        )
    }

    static func buildCacheSegment(stats: ConversationStatsSnapshot) -> ComposerStatusBarSegment {
        let evaluated = CacheHitEvaluator.evaluate(stats: stats)
        let value: String
        if evaluated.showsPercentSymbol, let rate = evaluated.primaryRate {
            value = "\(Int(rate.rounded()))%"
        } else if evaluated.primaryText == "预热中" {
            value = "预热"
        } else {
            value = evaluated.primaryText
        }
        let tone: ComposerStatusBarTone
        switch evaluated.tone {
        case .neutral:
            tone = .neutral
        case .healthy:
            tone = .healthy
        case .warning:
            tone = .warning
        case .critical:
            tone = .critical
        }
        return ComposerStatusBarSegment(
            id: "cache",
            label: "缓存",
            value: value,
            detail: nil,
            tone: tone
        )
    }

    static func buildCompactSegment(stats: ConversationStatsSnapshot) -> ComposerStatusBarSegment? {
        let count = stats.summary.compactCount
        guard count > 0 else { return nil }
        let valueText: String
        if let dur = stats.summary.lastCompactDurationSec, dur >= 0.5 {
            let durText = TelemetryCopyFormatter.formatCompactDuration(seconds: dur)
            valueText = durText.isEmpty ? "\(count)次" : "\(count)(\(durText))"
        } else {
            valueText = "\(count)次"
        }
        return ComposerStatusBarSegment(
            id: "compact",
            label: "压缩",
            value: valueText,
            detail: nil,
            tone: .compacting
        )
    }

    static func buildSessionSegment(stats: ConversationStatsSnapshot) -> ComposerStatusBarSegment {
        guard stats.totalSteps > 0 else {
            return ComposerStatusBarSegment(
                id: "session",
                label: "会话",
                value: "-",
                detail: nil,
                tone: .neutral
            )
        }
        let summary = stats.summary
        let totalTokens = summary.sumInput + summary.sumCached + summary.sumOutput
        let value = TelemetryCopyFormatter.formatCompactTokens(totalTokens)
        return ComposerStatusBarSegment(
            id: "session",
            label: "会话",
            value: value,
            detail: nil,
            tone: .neutral
        )
    }

    static func buildSpeedSegment(
        stats: ConversationStatsSnapshot,
        miniDisplay: MiniDotRingDisplay
    ) -> ComposerStatusBarSegment {
        guard stats.totalSteps > 0, miniDisplay.primaryText != "–" else {
            return ComposerStatusBarSegment(
                id: "speed",
                label: "",
                value: "– t/s",
                detail: nil,
                tone: .neutral
            )
        }
        let valueText = stats.liveActivity.state == .compacting
            ? "\(miniDisplay.primaryText)"
            : "\(miniDisplay.primaryText) t/s"
        return ComposerStatusBarSegment(
            id: "speed",
            label: "",
            value: valueText,
            detail: nil,
            tone: .accent
        )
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
            return MatchedQuotaPair(groupPrefix: "配额", bucket5h: nil, bucketWeekly: nil)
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

    static func buildTooltipText(
        snapshot: TelemetrySnapshot,
        activeModel: String,
        miniDisplay: MiniDotRingDisplay,
        now: Date
    ) -> String {
        let stats = snapshot.stats
        let summary = stats.summary
        var lines: [String] = ["当前模型：\(activeModel)"]

        if stats.totalSteps > 0 {
            let pct = Int((miniDisplay.contextRatio * 100.0).rounded())
            let curStr = TelemetryCopyFormatter.formatCompactTokens(summary.latestContextTokens)
            let capStr = TelemetryCopyFormatter.formatCompactTokens(miniDisplay.contextCapTokens)
            lines.append("当前上下文：\(pct)% (\(curStr) / \(capStr))")
        } else {
            lines.append("当前上下文：暂无步骤数据")
        }

        appendQuotaTooltipLines(quotas: snapshot.quotas, now: now, into: &lines)
        appendSessionTooltipLines(stats: stats, into: &lines)
        lines.append("单击展开/收起 AgyPulse 详情面板")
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
        let durationPart = duration.isEmpty ? "" : " · 推理耗时 \(duration)"
        let compactPart = formatTooltipCompactPart(summary: summary)
        lines.append(
            "缓存命中率：\(String(format: "%.1f%%", summary.cacheHitRate))"
                + " · 速率 \(String(format: "%.1f", summary.latestStreamTps)) tok/s"
                + "（均 \(String(format: "%.1f", summary.avgStreamTps)) / 峰 \(String(format: "%.1f", summary.peakStreamTps))）"
        )
        lines.append(
            "本会话总计：\(TelemetryCopyFormatter.formatCompactTokens(totalTok))"
                + "（输入 \(TelemetryCopyFormatter.formatCompactTokens(summary.sumInput))"
                + " / 缓存 \(TelemetryCopyFormatter.formatCompactTokens(summary.sumCached))"
                + " / 输出 \(TelemetryCopyFormatter.formatCompactTokens(summary.sumOutput))）"
                + "\(compactPart)\(durationPart)"
        )
    }

    static func formatTooltipCompactPart(summary: ConversationSummaryMetrics) -> String {
        guard summary.compactCount > 0 else { return "" }
        if let dur = summary.lastCompactDurationSec, dur >= 0.5 {
            let durStr = TelemetryCopyFormatter.formatCompactDuration(seconds: dur)
            if !durStr.isEmpty {
                return " · 压缩 \(summary.compactCount) 次（上次 \(durStr)）"
            }
        }
        return " · 压缩 \(summary.compactCount) 次"
    }

    static func appendQuotaTooltipLines(
        quotas: [QuotaBucket],
        now: Date,
        into lines: inout [String]
    ) {
        guard !quotas.isEmpty else { return }
        lines.append("配额余量：")
        for bucket in quotas {
            let shortGroup = bucket.group.lowercased().contains("gemini") ? "Gemini" : "Claude/GPT"
            let windowName = bucket.window == "weekly" ? "周额度" : bucket.window
            let countdown = TelemetryCopyFormatter.formatCompactQuotaCountdown(
                resetTimeISO: bucket.resetTime,
                now: now
            )
            let resetPart = countdown.isEmpty ? "" : "（\(countdown)后重置）"
            lines.append("  • \(shortGroup) \(windowName)：剩 \(String(format: "%.1f%%", bucket.remainingPct))\(resetPart)")
        }
    }
}
