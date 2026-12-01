import AgyPulseCore
import Foundation

/// 后台安检配额实测影响与等效重跑轮次共用文案格式化工具
enum BackgroundAuditQuotaCopyFormatter {
    static func formatDropToken(_ value: Double) -> String {
        if value >= 0.01 && value < 0.1 {
            return "<0.1%"
        }
        return String(format: "-%.1f%%", value)
    }

    static func formatEquivalentTurns(_ turns: Double?) -> String? {
        guard let turns, turns >= 0.1 else { return nil }
        return String(format: "%.1f", turns)
    }

    static func hudPrimaryLine(for impact: BackgroundAuditQuotaImpact) -> String {
        if impact.state == .historicalUnobserved {
            if let turnsText = formatEquivalentTurns(impact.equivalentContextTurns) {
                return L10n.tr(
                    "等效完整重跑 ≈\(turnsText) 轮（历史回溯，无当时配额快照）",
                    en: "Equivalent full re-runs ≈\(turnsText)x (historical; no live quota snapshot)"
                )
            }
            return L10n.tr(
                "历史回溯记录，无当时配额快照",
                en: "Historical audit records without live quota snapshot"
            )
        }

        if impact.hasNegligibleMeasuredDrop {
            let base = L10n.tr(
                "额度实测：期间 \(impact.quotaGroupName) 5h/周 未见明显扣减（<0.1%）",
                en: "Measured quota: negligible (<0.1%) \(impact.quotaGroupName) 5h/wk drop"
            )
            if let turnsText = formatEquivalentTurns(impact.equivalentContextTurns) {
                return base + L10n.tr(" · 等效重跑 ≈\(turnsText) 轮", en: " · ≈\(turnsText)x ctx")
            }
            return base
        }

        var segments: [String] = []
        if let est5h = impact.estimatedAudit5hPct, let obs5h = impact.observedDrop5hPct, obs5h >= 0.01 {
            segments.append(
                L10n.tr(
                    "5h ≈ \(formatDropToken(est5h))（期间共 \(formatDropToken(obs5h))）",
                    en: "5h ≈ \(formatDropToken(est5h)) (total \(formatDropToken(obs5h)))"
                )
            )
        }
        if let estWk = impact.estimatedAuditWeeklyPct, let obsWk = impact.observedDropWeeklyPct, obsWk >= 0.01 {
            segments.append(
                L10n.tr(
                    "周 ≈ \(formatDropToken(estWk))（共 \(formatDropToken(obsWk))）",
                    en: "Wk ≈ \(formatDropToken(estWk)) (total \(formatDropToken(obsWk)))"
                )
            )
        }

        let prefix = L10n.tr("额度占用参考：", en: "Est. quota impact: ")
        let body = segments.joined(separator: " · ")
        if impact.state == .partial {
            return prefix + body + L10n.tr(
                " · 观测 \(impact.measuredEventCount)/\(impact.totalEventCount) 次",
                en: " · \(impact.measuredEventCount)/\(impact.totalEventCount) measured"
            )
        }
        return prefix + body
    }

    static func hudTooltip(for impact: BackgroundAuditQuotaImpact) -> String {
        if impact.state == .historicalUnobserved {
            return L10n.tr(
                "以上事件发生于 AgyPulse 开始采样之前，因此仅基于当前上下文大小计算等效完整重跑轮次。",
                en: "Events occurred before AgyPulse started sampling quotas; showing equivalent context re-runs only."
            )
        }
        return L10n.tr(
            "基于 \(impact.quotaGroupName) 本地实时配额采样按本会话安检占比折算；"
                + "若同时运行其他会话，期间总掉额会包含并发请求消耗。",
            en: "Estimated from live \(impact.quotaGroupName) quota samples weighted by audit share; "
                + "concurrent sessions share the total drop."
        )
    }

    static func dropletLine(for impact: BackgroundAuditQuotaImpact, totalDurationSec: Double) -> String {
        if impact.state == .historicalUnobserved {
            if let turnsText = formatEquivalentTurns(impact.equivalentContextTurns) {
                return L10n.tr(
                    "等效重跑当前上下文 ≈\(turnsText) 轮（无当时配额快照）",
                    en: "Equivalent context re-runs ≈\(turnsText)x (no live snapshot)"
                )
            }
            return L10n.tr("历史回溯记录（无当时配额快照）", en: "Historical records (no live snapshot)")
        }

        if impact.hasNegligibleMeasuredDrop {
            let durText = totalDurationSec >= 0.1
                ? String(format: " · 阻塞 %.1fs", totalDurationSec)
                : ""
            let durTextEn = totalDurationSec >= 0.1
                ? String(format: " · %.1fs blocked", totalDurationSec)
                : ""
            return L10n.tr(
                "实测期间配额 <0.1%\(durText)",
                en: "Measured quota <0.1%\(durTextEn)"
            )
        }

        var parts: [String] = []
        if let est5h = impact.estimatedAudit5hPct, (impact.observedDrop5hPct ?? 0) >= 0.01 {
            parts.append("5h ≈ \(formatDropToken(est5h))")
        }
        if let estWk = impact.estimatedAuditWeeklyPct, (impact.observedDropWeeklyPct ?? 0) >= 0.01 {
            parts.append(L10n.tr("周 ≈ \(formatDropToken(estWk))", en: "Wk ≈ \(formatDropToken(estWk))"))
        }
        return L10n.tr("配额折算：", en: "Est. quota: ") + parts.joined(separator: " · ")
    }
}
