import CoreGraphics
import Foundation

public struct ComposerStatusBarScriptContextPayload: Encodable, Sendable {
    public let tokens: Int
    public let capTokens: Int
    public let usedPct: Double
    private enum CodingKeys: String, CodingKey { case tokens; case capTokens = "cap_tokens"; case usedPct = "used_pct" }
}

public struct ComposerStatusBarScriptCompactPayload: Encodable, Sendable {
    public let count: Int
    public let lastDurationSec: Double?
    private enum CodingKeys: String, CodingKey { case count; case lastDurationSec = "last_duration_sec" }
}

public struct ComposerStatusBarScriptCachePayload: Encodable, Sendable {
    public let hitRatePct: Double
    private enum CodingKeys: String, CodingKey { case hitRatePct = "hit_rate_pct" }
}

public struct ComposerStatusBarScriptSessionPayload: Encodable, Sendable {
    public let totalTokens: Int
    public let inputTokens: Int
    public let cachedTokens: Int
    public let outputTokens: Int
    public let durationSec: Double
    public let stepCount: Int
    private enum CodingKeys: String, CodingKey {
        case totalTokens = "total_tokens"; case inputTokens = "input_tokens"; case cachedTokens = "cached_tokens"
        case outputTokens = "output_tokens"; case durationSec = "duration_sec"; case stepCount = "step_count"
    }
}

public struct ComposerStatusBarScriptSpeedPayload: Encodable, Sendable {
    public let latestTps: Double
    public let avgTps: Double
    public let peakTps: Double
    private enum CodingKeys: String, CodingKey {
        case latestTps = "latest_tps"; case avgTps = "avg_tps"; case peakTps = "peak_tps"
    }
}

public struct ComposerStatusBarScriptQuotaPayload: Encodable, Sendable {
    public let id: String
    public let group: String
    public let window: String
    public let remainingPct: Double
    public let usedPct: Double
    public let resetTime: String
    public let resetInSeconds: Double?
    private enum CodingKeys: String, CodingKey {
        case id, group, window; case remainingPct = "remaining_pct"; case usedPct = "used_pct"
        case resetTime = "reset_time"; case resetInSeconds = "reset_in_seconds"
    }
}

/// 传递给外部自定义状态条脚本的标准 stdin JSON 数据契约
public struct ComposerStatusBarScriptInput: Encodable, Sendable {
    public typealias ContextPayload = ComposerStatusBarScriptContextPayload
    public typealias CompactPayload = ComposerStatusBarScriptCompactPayload
    public typealias CachePayload = ComposerStatusBarScriptCachePayload
    public typealias SessionPayload = ComposerStatusBarScriptSessionPayload
    public typealias SpeedPayload = ComposerStatusBarScriptSpeedPayload
    public typealias QuotaPayload = ComposerStatusBarScriptQuotaPayload

    public let schemaVersion: Int
    public let timestampMs: Int64
    public let availableWidth: CGFloat
    public let isDark: Bool
    public let conversationId: String
    public let conversationTitle: String
    public let activeModel: String
    public let preselectedModel: String?
    public let activityState: String
    public let context: ContextPayload
    public let compact: CompactPayload
    public let cache: CachePayload
    public let session: SessionPayload
    public let speed: SpeedPayload
    public let quotas: [QuotaPayload]

    private enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"; case timestampMs = "timestamp_ms"; case availableWidth = "available_width"
        case isDark = "is_dark"; case conversationId = "conversation_id"; case conversationTitle = "conversation_title"
        case activeModel = "active_model"; case preselectedModel = "preselected_model"
        case activityState = "activity_state"; case context, compact, cache, session, speed, quotas
    }

    public static func make(
        snapshot: TelemetrySnapshot,
        preferences: DropletDisplayPreferences,
        availableWidth: CGFloat,
        isDark: Bool,
        now: Date = Date()
    ) -> ComposerStatusBarScriptInput {
        let stats = snapshot.stats
        let summary = stats.summary
        let miniDisplay = MiniDotRingEvaluator.evaluate(stats: stats, preferences: preferences)
        let activeModel = TelemetryCopyFormatter.resolvedDisplayModel(
            stats: stats,
            fallbackModelLabel: snapshot.preselectedModelLabel,
            emptyPlaceholder: "-"
        )
        let totalTok = summary.sumInput + summary.sumCached + summary.sumOutput
        let quotasPayload = snapshot.quotas.map { bucket in
            let used = max(0, min(100, 100.0 - bucket.remainingPct))
            let resetSec: Double? = bucket.resetTime
                .flatMap { TelemetryCopyFormatter.parseISO8601Date($0) }
                .flatMap { date in
                    let diff = date.timeIntervalSince(now)
                    return diff > 0 ? diff.rounded() : nil
                }
            return QuotaPayload(
                id: bucket.id, group: bucket.group, window: bucket.window,
                remainingPct: bucket.remainingPct, usedPct: used,
                resetTime: bucket.resetTime ?? "", resetInSeconds: resetSec
            )
        }
        return ComposerStatusBarScriptInput(
            schemaVersion: 1,
            timestampMs: Int64(now.timeIntervalSince1970 * 1000),
            availableWidth: availableWidth,
            isDark: isDark,
            conversationId: snapshot.conversationId,
            conversationTitle: snapshot.conversationTitle,
            activeModel: activeModel,
            preselectedModel: snapshot.preselectedModelLabel,
            activityState: stats.liveActivity.state.rawValue,
            context: ContextPayload(
                tokens: summary.latestContextTokens,
                capTokens: miniDisplay.contextCapTokens,
                usedPct: miniDisplay.contextRatio * 100.0
            ),
            compact: CompactPayload(count: summary.compactCount, lastDurationSec: summary.lastCompactDurationSec),
            cache: CachePayload(hitRatePct: summary.cacheHitRate),
            session: SessionPayload(
                totalTokens: totalTok, inputTokens: summary.sumInput, cachedTokens: summary.sumCached,
                outputTokens: summary.sumOutput, durationSec: summary.totalDurationSec, stepCount: stats.totalSteps
            ),
            speed: SpeedPayload(latestTps: summary.latestStreamTps, avgTps: summary.avgStreamTps, peakTps: summary.peakStreamTps),
            quotas: quotasPayload
        )
    }
}

public struct ComposerStatusBarScriptOutputSegment: Decodable, Sendable {
    public let id: String?
    public let label: String?
    public let value: String
    public let detail: String?
    public let tone: ComposerStatusBarToneName?
    public let color: ComposerStatusBarAdaptiveHex?
    public let labelColor: ComposerStatusBarAdaptiveHex?
    public let detailColor: ComposerStatusBarAdaptiveHex?
    public let align: ComposerStatusBarItemAlign?

    private enum CodingKeys: String, CodingKey {
        case id, label, value, detail, tone, color, align
        case labelColor, labelColorSnake = "label_color"
        case detailColor, detailColorSnake = "detail_color"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(String.self, forKey: .id)
        self.label = try c.decodeIfPresent(String.self, forKey: .label)
        self.value = try c.decode(String.self, forKey: .value)
        self.detail = try c.decodeIfPresent(String.self, forKey: .detail)
        self.tone = try c.decodeIfPresent(ComposerStatusBarToneName.self, forKey: .tone)
        self.color = try c.decodeIfPresent(ComposerStatusBarAdaptiveHex.self, forKey: .color)
        self.align = try c.decodeIfPresent(ComposerStatusBarItemAlign.self, forKey: .align)
        self.labelColor = try c.decodeIfPresent(ComposerStatusBarAdaptiveHex.self, forKey: .labelColor)
            ?? c.decodeIfPresent(ComposerStatusBarAdaptiveHex.self, forKey: .labelColorSnake)
        self.detailColor = try c.decodeIfPresent(ComposerStatusBarAdaptiveHex.self, forKey: .detailColor)
            ?? c.decodeIfPresent(ComposerStatusBarAdaptiveHex.self, forKey: .detailColorSnake)
    }
}

public struct ComposerStatusBarScriptOutputRow: Decodable, Sendable {
    public let items: [ComposerStatusBarScriptOutputSegment]?
    public let leading: [ComposerStatusBarScriptOutputSegment]?
    public let trailing: [ComposerStatusBarScriptOutputSegment]?
}

/// 外部状态条脚本 stdout 结构化 JSON 协议及 ANSI 纯文本兜底解析器
public struct ComposerStatusBarScriptOutput: Decodable, Sendable {
    public typealias ScriptSegment = ComposerStatusBarScriptOutputSegment
    public typealias ScriptRow = ComposerStatusBarScriptOutputRow

    public let rows: [ScriptRow]?
    public let segments: [ScriptSegment]?
    public let tooltip: String?
    public let style: ComposerStatusBarStyleConfig?

    /// 将脚本 stdout 解析为状态条展示模型（支持 JSON 多行/单行，非 JSON 时降级解析 ANSI 彩色多行文本）
    public static func parseStdout(
        _ rawStdout: String,
        fallbackActivity: LiveActivityState,
        fallbackTooltip: String,
        baseStyle: ComposerStatusBarStyleSpec
    ) -> ComposerStatusBarDisplayModel? {
        let trimmed = rawStdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("{") {
            guard let data = trimmed.data(using: .utf8),
                  let output = try? JSONDecoder().decode(ComposerStatusBarScriptOutput.self, from: data) else {
                return nil
            }
            return buildDisplayModel(
                from: output,
                fallbackActivity: fallbackActivity,
                fallbackTooltip: fallbackTooltip,
                baseStyle: baseStyle
            )
        }

        let plainRows = parseAnsiPlainTextLines(trimmed)
        guard !plainRows.isEmpty else { return nil }
        return ComposerStatusBarDisplayModel(
            rows: plainRows,
            style: baseStyle.clamped(),
            tooltipText: fallbackTooltip,
            activityState: fallbackActivity,
            source: .externalCommand
        )
    }
}

private extension ComposerStatusBarScriptOutput {
    static func buildDisplayModel(
        from output: ComposerStatusBarScriptOutput,
        fallbackActivity: LiveActivityState,
        fallbackTooltip: String,
        baseStyle: ComposerStatusBarStyleSpec
    ) -> ComposerStatusBarDisplayModel? {
        let resolvedStyle = (output.style?.resolvedStyleSpec(base: baseStyle) ?? baseStyle).clamped()
        var parsedRows: [ComposerStatusBarRow] = []

        if let rawRows = output.rows {
            for (rIdx, row) in rawRows.prefix(3).enumerated() {
                if let resolved = convertRow(row, rowIdx: rIdx) {
                    parsedRows.append(resolved)
                }
            }
        } else if let segs = output.segments {
            let dummyRow = ScriptRow(items: segs, leading: nil, trailing: nil)
            if let resolved = convertRow(dummyRow, rowIdx: 0) {
                parsedRows.append(resolved)
            }
        }

        guard !parsedRows.isEmpty else { return nil }
        let tip = (output.tooltip?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
        return ComposerStatusBarDisplayModel(
            rows: parsedRows,
            style: resolvedStyle,
            tooltipText: tip ?? fallbackTooltip,
            activityState: fallbackActivity,
            source: .externalCommand
        )
    }

    static func convertRow(_ row: ScriptRow, rowIdx: Int) -> ComposerStatusBarRow? {
        var leading: [ComposerStatusBarSegment] = []
        var trailing: [ComposerStatusBarSegment] = []

        if let rowLeading = row.leading {
            leading.append(contentsOf: convertList(rowLeading, prefix: "lead-\(rowIdx)"))
        }
        if let rowTrailing = row.trailing {
            trailing.append(contentsOf: convertList(rowTrailing, prefix: "trail-\(rowIdx)"))
        }
        if let items = row.items {
            for (idx, item) in items.enumerated() {
                let seg = toModelSegment(item, fallbackId: "seg-\(rowIdx)-\(idx)")
                if item.align == .right { trailing.append(seg) } else { leading.append(seg) }
            }
        }
        guard !leading.isEmpty || !trailing.isEmpty else { return nil }
        return ComposerStatusBarRow(id: "script-row-\(rowIdx)", leading: leading, trailing: trailing)
    }

    static func convertList(_ list: [ScriptSegment], prefix: String) -> [ComposerStatusBarSegment] {
        list.enumerated().map { toModelSegment($0.element, fallbackId: "\(prefix)-\($0.offset)") }
    }

    static func toModelSegment(_ raw: ScriptSegment, fallbackId: String) -> ComposerStatusBarSegment {
        ComposerStatusBarSegment(
            id: raw.id ?? fallbackId,
            label: raw.label ?? "",
            value: raw.value,
            detail: raw.detail,
            tone: raw.tone?.tone ?? .neutral,
            labelColorHex: raw.labelColor,
            valueColorHex: raw.color,
            detailColorHex: raw.detailColor
        )
    }

    static func stripOsc8Hyperlinks(_ text: String) -> String {
        let prefix = "\u{1B}]8;;"
        let (stEnd, belEnd) = ("\u{1B}\\", "\u{07}")
        var result = ""
        var cursor = text.startIndex
        while let start = text.range(of: prefix, range: cursor ..< text.endIndex) {
            result.append(contentsOf: text[cursor ..< start.lowerBound])
            let stRange = text.range(of: stEnd, range: start.upperBound ..< text.endIndex)
            let belRange = text.range(of: belEnd, range: start.upperBound ..< text.endIndex)
            guard let endPos = [stRange?.upperBound, belRange?.upperBound].compactMap({ $0 }).min() else {
                result.append(contentsOf: text[start.lowerBound ..< text.endIndex])
                return result
            }
            cursor = endPos
        }
        result.append(contentsOf: text[cursor ..< text.endIndex])
        return result
    }

    static func parseAnsiPlainTextLines(_ text: String) -> [ComposerStatusBarRow] {
        let lines = stripOsc8Hyperlinks(text)
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(3)

        var rows: [ComposerStatusBarRow] = []
        for (rowIdx, line) in lines.enumerated() {
            var segments: [ComposerStatusBarSegment] = []
            for (segIdx, part) in line.components(separatedBy: CharacterSet(charactersIn: "|｜")).enumerated() {
                let (cleanText, hex) = extractCleanTextAndPrimaryAnsiHex(part)
                guard !cleanText.isEmpty else { continue }
                segments.append(
                    ComposerStatusBarSegment(
                        id: "ansi-\(rowIdx)-\(segIdx)",
                        label: "",
                        value: cleanText,
                        tone: .neutral,
                        valueColorHex: hex.map { ComposerStatusBarAdaptiveHex(single: $0) }
                    )
                )
            }
            if !segments.isEmpty { rows.append(ComposerStatusBarRow(id: "ansi-row-\(rowIdx)", leading: segments)) }
        }
        return rows
    }

    static func extractCleanTextAndPrimaryAnsiHex(_ rawSegment: String) -> (String, String?) {
        var currentHex: String?
        var chosenHex: String?
        var result = ""
        var index = rawSegment.startIndex

        while index < rawSegment.endIndex {
            if rawSegment[index] == "\u{1B}" {
                let nextIdx = rawSegment.index(after: index)
                if nextIdx < rawSegment.endIndex, rawSegment[nextIdx] == "[",
                   let mIdx = rawSegment[nextIdx...].firstIndex(of: "m") {
                    let codeContent = String(rawSegment[rawSegment.index(after: nextIdx) ..< mIdx])
                    currentHex = parseSgrForegroundHex(codeContent, currentHex: currentHex)
                    index = rawSegment.index(after: mIdx)
                    continue
                }
            }
            let ch = rawSegment[index]
            if !ch.isWhitespace && chosenHex == nil, let hex = currentHex {
                chosenHex = hex
            }
            result.append(ch)
            index = rawSegment.index(after: index)
        }
        return (result.trimmingCharacters(in: .whitespacesAndNewlines), chosenHex)
    }

    static func parseSgrForegroundHex(_ codes: String, currentHex: String?) -> String? {
        let parts = codes.split(separator: ";").compactMap { Int($0) }
        if parts.isEmpty || parts.contains(0) || parts.contains(39) {
            return nil
        }
        if parts.count >= 5 && parts[0] == 38 && parts[1] == 2 {
            let r = min(255, max(0, parts[2]))
            let g = min(255, max(0, parts[3]))
            let b = min(255, max(0, parts[4]))
            return String(format: "#%02X%02X%02X", r, g, b)
        }
        let table: [Int: String] = [
            30: "#5C6370", 31: "#E06C75", 32: "#98C379", 33: "#E5C07B",
            34: "#61AFEF", 35: "#C678DD", 36: "#56B6C2", 37: "#ABB2BF",
            90: "#7F848E", 91: "#F48771", 92: "#9BE28F", 93: "#E6C775",
            94: "#7CC7FF", 95: "#C2A8E5", 96: "#8ECAE6", 97: "#E1E7EC",
        ]
        for code in parts {
            if let mapped = table[code] { return mapped }
        }
        return currentHex
    }
}
