import Foundation

/// 遥测数值紧凑展示、配额倒计时与剪贴板一键复制摘要公共格式化器
public enum TelemetryCopyFormatter {
    /// 将 Token 整数格式化为紧凑可读单位（如 622、40.5k、1.24M），用于上下文容量与单步净增
    public static func formatCompactTokens(_ count: Int) -> String {
        guard count > 0 else { return "0" }
        if count >= 1_000_000 {
            return String(format: "%.2fM", Double(count) / 1_000_000.0)
        }
        if count >= 1_000 {
            return String(format: "%.1fk", Double(count) / 1_000.0)
        }
        return "\(count)"
    }

    /// 精简综合编排模型中的基础模型名（去除厂商前缀并保留思考档位，如 `Gemini 2.5 Pro (High)` -> `2.5 Pro (High)`）
    public static func compactOrchestratorBaseModel(_ rawLabel: String) -> String {
        let trimmed = rawLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return rawLabel }
        for prefix in ["Gemini ", "Claude "] where trimmed.hasPrefix(prefix) {
            let shortened = String(trimmed.dropFirst(prefix.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return shortened.isEmpty ? trimmed : shortened
        }
        return trimmed
    }

    /// 统一解析前端顶栏、菜单栏与剪贴板展示模型名称（新版 Plan-Execute 编排态优先显示 `Orchestrator · <规划模型>`）
    public static func resolvedDisplayModel(
        stats: ConversationStatsSnapshot,
        fallbackModelLabel: String? = nil,
        emptyPlaceholder: String = "-"
    ) -> String {
        if let orchestrator = stats.orchestrator {
            let baseCandidate = firstValidModelLabel([
                orchestrator.primaryModelLabel,
                stats.activeModel,
                fallbackModelLabel,
            ])
            guard let baseCandidate else {
                return "Orchestrator"
            }
            if baseCandidate.localizedCaseInsensitiveContains("orchestrator") {
                return baseCandidate
            }
            return "Orchestrator · \(compactOrchestratorBaseModel(baseCandidate))"
        }
        return firstValidModelLabel([stats.activeModel, fallbackModelLabel]) ?? emptyPlaceholder
    }

    /// 生成模型胶囊悬停提示文案（编排态包含当前规划/执行阶段与实际底层模型）
    public static func modelBadgeTooltip(
        stats: ConversationStatsSnapshot,
        fallbackModelLabel: String? = nil
    ) -> String {
        let display = resolvedDisplayModel(stats: stats, fallbackModelLabel: fallbackModelLabel)
        guard let orchestrator = stats.orchestrator else {
            return L10n.tr("当前活跃模型：\(display)", en: "Active model: \(display)")
        }
        let phaseText = orchestrator.phase == .executing
            ? L10n.tr("执行阶段", en: "Execution")
            : L10n.tr("规划阶段", en: "Planning")
        guard let currentStep = validModelLabel(orchestrator.currentStepModelLabel) else {
            return L10n.tr(
                "综合编排模型：\(display)\n当前阶段：\(phaseText)（等待响应）",
                en: "Orchestrator: \(display)\nPhase: \(phaseText) (awaiting response)"
            )
        }
        if let primary = validModelLabel(orchestrator.primaryModelLabel), primary != currentStep {
            return L10n.tr(
                "综合编排模型：\(display)\n当前阶段：\(phaseText)（\(currentStep)）\n规划主模型：\(primary)",
                en: "Orchestrator: \(display)\nPhase: \(phaseText) (\(currentStep))\nPrimary planner: \(primary)"
            )
        }
        return L10n.tr(
            "综合编排模型：\(display)\n当前阶段：\(phaseText)（\(currentStep)）",
            en: "Orchestrator: \(display)\nPhase: \(phaseText) (\(currentStep))"
        )
    }

    /// 格式化一键复制统计摘要：如 `Orchestrator (Pro) | 115.2 tok/s | Out 40.5k | Ctx 163.7k (90.8% cache)`
    public static func formatClipboardSummary(
        stats: ConversationStatsSnapshot,
        fallbackModelLabel: String? = nil
    ) -> String {
        let modelText = resolvedDisplayModel(
            stats: stats,
            fallbackModelLabel: fallbackModelLabel,
            emptyPlaceholder: "Unknown Model"
        )

        let summary = stats.summary
        let speedStr = String(format: "%.1f tok/s", summary.latestStreamTps)
        let outStr = "Out \(formatCompactTokens(summary.sumOutput))"
        let ctxStr = formatCompactTokens(summary.latestContextTokens)
        let cacheStr = String(format: "%.1f%% cache", summary.cacheHitRate)
        return "\(modelText) | \(speedStr) | \(outStr) | Ctx \(ctxStr) (\(cacheStr))"
    }

    /// 格式化整份 TelemetrySnapshot 的剪贴板单行摘要
    public static func formatClipboardSummary(from snapshot: TelemetrySnapshot) -> String {
        formatClipboardSummary(
            stats: snapshot.stats,
            fallbackModelLabel: snapshot.preselectedModelLabel
        )
    }

    /// 统一格式化配额百分比文本（开启小数时保留 1 位小数且极值 `0%` / `100%` 省略 `.0`，关闭时返回整数百分比）
    public static func formatQuotaPercent(_ rawPct: Double, showDecimals: Bool = true) -> String {
        let clamped = max(0.0, min(100.0, rawPct))
        if !showDecimals {
            return "\(Int(clamped.rounded()))%"
        }
        let rounded = (clamped * 10.0).rounded() / 10.0
        if rounded <= 0.0 {
            return "0%"
        }
        if rounded >= 100.0 {
            return "100%"
        }
        return String(format: "%.1f%%", rounded)
    }

    /// 格式化配额重置倒计时（如 `39m 后重置` / `5h 12m 后重置` / `6d 14h 后重置` / `即将重置`）
    public static func formatQuotaResetCountdown(
        resetTimeISO: String?,
        now: Date = Date()
    ) -> String {
        guard let resetTimeISO,
              !resetTimeISO.isEmpty,
              let resetDate = parseISO8601Date(resetTimeISO) else {
            return ""
        }
        let diffSec = resetDate.timeIntervalSince(now)
        guard diffSec > 0 else { return L10n.tr("即将重置", en: "Resetting soon") }

        let totalMinutes = Int(diffSec / 60.0)
        let totalHours = totalMinutes / 60
        let days = totalHours / 24

        if days > 0 {
            return L10n.tr("\(days)d \(totalHours % 24)h 后重置", en: "Resets in \(days)d \(totalHours % 24)h")
        }
        if totalHours > 0 {
            return L10n.tr("\(totalHours)h \(totalMinutes % 60)m 后重置", en: "Resets in \(totalHours)h \(totalMinutes % 60)m")
        }
        return L10n.tr("\(totalMinutes)m 后重置", en: "Resets in \(totalMinutes)m")
    }

    /// 格式化紧凑配额重置倒计时（如 `4d18h` / `3h39m` / `45m` / `<1m` / `0m`，无效返回空串）
    public static func formatCompactQuotaCountdown(
        resetTimeISO: String?,
        now: Date = Date()
    ) -> String {
        guard let resetTimeISO,
              !resetTimeISO.isEmpty,
              let resetDate = parseISO8601Date(resetTimeISO) else {
            return ""
        }
        let diffSec = resetDate.timeIntervalSince(now)
        guard diffSec > 0 else { return "0m" }

        let totalMinutes = Int(diffSec / 60.0)
        if totalMinutes < 1 {
            return "<1m"
        }
        let totalHours = totalMinutes / 60
        let days = totalHours / 24
        if days > 0 {
            return "\(days)d\(totalHours % 24)h"
        }
        if totalHours > 0 {
            return "\(totalHours)h\(totalMinutes % 60)m"
        }
        return "\(totalMinutes)m"
    }

    /// 按终端习惯格式化配额重置时刻：`5h` 优先显示 `HH:mm`（`<10m` 显 `MM:SS`），`周` 超过 24h 显示小数天数 `4.8d`
    public static func formatClockQuotaReset(
        is5hWindow: Bool,
        resetTimeISO: String?,
        now: Date = Date()
    ) -> String {
        guard let resetTimeISO, !resetTimeISO.isEmpty,
              let resetDate = parseISO8601Date(resetTimeISO) else {
            return ""
        }
        let diffSec = resetDate.timeIntervalSince(now)
        if diffSec > 0 && diffSec < 600 {
            let mins = Int(diffSec) / 60
            let secs = Int(diffSec) % 60
            return String(format: "%02d:%02d", mins, secs)
        }
        let cal = Calendar.current
        let comps = cal.dateComponents([.hour, .minute], from: resetDate)
        let clockText = String(format: "%02d:%02d", comps.hour ?? 0, comps.minute ?? 0)
        if is5hWindow {
            return clockText
        }
        if diffSec > 24 * 3600 {
            let daysText = String(format: "%.1f", diffSec / 86_400.0)
            let compact = daysText.hasSuffix(".0") ? String(daysText.dropLast(2)) : daysText
            return "\(compact)d"
        }
        if let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)),
           cal.isDate(resetDate, inSameDayAs: tomorrow) {
            return (comps.hour ?? 0) < 6
                ? L10n.tr("凌晨\(clockText)", en: "Tmrw \(clockText)")
                : L10n.tr("明天\(clockText)", en: "Tmrw \(clockText)")
        }
        return clockText
    }

    /// 格式化紧凑累计耗时（如 `58s` / `12m` / `1h36m`，<= 0 返回空串）
    public static func formatCompactDuration(seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "" }
        let roundedSec = Int(seconds.rounded())
        if roundedSec < 60 {
            return "\(max(1, roundedSec))s"
        }
        let totalMinutes = roundedSec / 60
        if totalMinutes < 60 {
            return "\(totalMinutes)m"
        }
        let hours = totalMinutes / 60
        let remMinutes = totalMinutes % 60
        return remMinutes > 0 ? "\(hours)h\(remMinutes)m" : "\(hours)h"
    }

    /// 格式化步骤发送时刻为 `HH:mm`（无效或非正时间戳返回 nil）
    public static func formatStepClockTime(
        timestampSec: Double,
        calendar: Calendar = .current
    ) -> String? {
        guard timestampSec.isFinite, timestampSec > 0 else { return nil }
        let date = Date(timeIntervalSince1970: timestampSec)
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        guard let hour = comps.hour, let minute = comps.minute else { return nil }
        return String(format: "%02d:%02d", hour, minute)
    }

    /// 简化时间轴步骤行内联模型短标签（如 `Gemini 2.5 Pro (Med)` -> `2.5 Pro`）
    public static func shortModelTag(_ rawLabel: String) -> String {
        var text = rawLabel
        let prefixes = ["Gemini ", "Claude "]
        for prefix in prefixes where text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
            break
        }
        if let parenIdx = text.firstIndex(of: "(") {
            text = String(text[..<parenIdx])
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 根据步骤行首个动作推断悬停复制按钮文案（终端 -> `复制命令`，文件读写 -> `复制路径`）
    public static func copyButtonLabel(for action: ToolAction) -> String {
        switch action.kind {
        case .cmd:
            return L10n.tr("复制命令", en: "Copy command")
        case .read, .edit, .write:
            return L10n.tr("复制路径", en: "Copy path")
        default:
            return L10n.tr("复制内容", en: "Copy content")
        }
    }

    static func validModelLabel(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "-", trimmed != "Unknown" else {
            return nil
        }
        return trimmed
    }

    static func firstValidModelLabel(_ candidates: [String?]) -> String? {
        for candidate in candidates {
            if let valid = validModelLabel(candidate) {
                return valid
            }
        }
        return nil
    }
}

public extension TelemetryCopyFormatter {
    /// 将累计消耗 Token 整数格式化为本地化紧凑单位（中文用 万/亿，英文用 k/M/B）
    static func formatCompactVolumeTokens(_ count: Int) -> String {
        guard count > 0 else { return "0" }
        if L10n.isEnglish {
            if count >= 1_000_000_000 {
                return String(format: "%.2fB", Double(count) / 1_000_000_000.0)
            }
            if count >= 1_000_000 {
                return String(format: "%.2fM", Double(count) / 1_000_000.0)
            }
            if count >= 1_000 {
                return String(format: "%.1fk", Double(count) / 1_000.0)
            }
            return "\(count)"
        }
        return formatChineseVolumeTokens(count)
    }

    private static func formatChineseVolumeTokens(_ count: Int) -> String {
        if count < 10_000 {
            return "\(count)"
        }
        if count < 1_000_000 {
            let tenths = Int((Double(count) / 1_000.0).rounded())
            if tenths < 1_000 {
                if tenths % 10 == 0 {
                    return "\(tenths / 10)万"
                }
                return String(format: "%.1f万", Double(tenths) / 10.0)
            }
        }
        if count < 100_000_000 {
            let wan = Int((Double(count) / 10_000.0).rounded())
            if wan < 10_000 {
                return "\(wan)万"
            }
        }
        let yi = Double(count) / 100_000_000.0
        let hundredths = Int((yi * 100.0).rounded())
        if hundredths < 10_000 {
            return String(format: "%.2f亿", Double(hundredths) / 100.0)
        }
        let tenths = Int((yi * 10.0).rounded())
        return String(format: "%.1f亿", Double(tenths) / 10.0)
    }

    /// 将整千/整百万阈值格式化为极简刻度标签（如 500_000 -> "500k"、200_000 -> "200k"、1_000_000 -> "1M"）
    static func formatCompactThresholdTokens(_ count: Int) -> String {
        guard count > 0 else { return "0" }
        if count >= 1_000_000, count % 1_000_000 == 0 {
            return "\(count / 1_000_000)M"
        }
        if count >= 1_000, count % 1_000 == 0 {
            return "\(count / 1_000)k"
        }
        return formatCompactTokens(count)
    }
}
