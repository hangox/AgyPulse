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
    public let likelyExpired: Bool
    public let idleSec: Double?
    public let estimatedTtlSec: Double
    public let ttlSource: String
    private enum CodingKeys: String, CodingKey {
        case hitRatePct = "hit_rate_pct"
        case likelyExpired = "likely_expired"
        case idleSec = "idle_sec"
        case estimatedTtlSec = "estimated_ttl_sec"
        case ttlSource = "ttl_source"
    }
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

public struct ComposerStatusBarScriptTodayPayload: Encodable, Sendable {
    public let dateKey: String
    public let totalTokens: Int
    public let inputTokens: Int
    public let cachedTokens: Int
    public let outputTokens: Int
    public let netTokens: Int
    public let stepCount: Int
    public let conversationCount: Int
    private enum CodingKeys: String, CodingKey {
        case dateKey = "date_key"; case totalTokens = "total_tokens"
        case inputTokens = "input_tokens"; case cachedTokens = "cached_tokens"
        case outputTokens = "output_tokens"; case netTokens = "net_tokens"
        case stepCount = "step_count"; case conversationCount = "conversation_count"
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
    public typealias TodayPayload = ComposerStatusBarScriptTodayPayload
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
    public let today: TodayPayload
    public let speed: SpeedPayload
    public let quotas: [QuotaPayload]

    private enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"; case timestampMs = "timestamp_ms"; case availableWidth = "available_width"
        case isDark = "is_dark"; case conversationId = "conversation_id"; case conversationTitle = "conversation_title"
        case activeModel = "active_model"; case preselectedModel = "preselected_model"
        case activityState = "activity_state"; case context, compact, cache, session, today, speed, quotas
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
        let effectiveUsage = snapshot.effectiveSessionUsage
        let quotasPayload = makeQuotaPayloads(quotas: snapshot.quotas, now: now)
        let cachePayload = makeCachePayload(snapshot: snapshot, now: now)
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
            cache: cachePayload,
            session: SessionPayload(
                totalTokens: effectiveUsage.totalTokens,
                inputTokens: effectiveUsage.totalInputTokens,
                cachedTokens: effectiveUsage.totalCachedTokens,
                outputTokens: effectiveUsage.totalOutputTokens,
                durationSec: effectiveUsage.totalDurationSec,
                stepCount: effectiveUsage.totalStepCount
            ),
            today: TodayPayload(
                dateKey: snapshot.dailyUsage.dateKey,
                totalTokens: snapshot.dailyUsage.totalTokens,
                inputTokens: snapshot.dailyUsage.inputTokens,
                cachedTokens: snapshot.dailyUsage.cachedTokens,
                outputTokens: snapshot.dailyUsage.outputTokens,
                netTokens: snapshot.dailyUsage.netTokens,
                stepCount: snapshot.dailyUsage.stepCount,
                conversationCount: snapshot.dailyUsage.conversationCount
            ),
            speed: SpeedPayload(latestTps: summary.latestStreamTps, avgTps: summary.avgStreamTps, peakTps: summary.peakStreamTps),
            quotas: quotasPayload
        )
    }

    private static func makeQuotaPayloads(quotas: [QuotaBucket], now: Date) -> [QuotaPayload] {
        quotas.map { bucket in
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
    }

    private static func makeCachePayload(snapshot: TelemetrySnapshot, now: Date) -> CachePayload {
        let stats = snapshot.stats
        let summary = stats.summary
        let cacheFreshness = CacheFreshnessEvaluator.evaluate(
            stats: stats,
            profile: snapshot.cacheTTLProfile,
            now: now
        )
        let resolvedEstimate = cacheFreshness?.estimate
            ?? snapshot.cacheTTLProfile.resolveEstimate(forModelId: summary.latestStepModelId)
        return CachePayload(
            hitRatePct: summary.cacheHitRate,
            likelyExpired: cacheFreshness?.isLikelyExpired ?? false,
            idleSec: cacheFreshness.map { ($0.idleSec * 10.0).rounded() / 10.0 },
            estimatedTtlSec: resolvedEstimate.thresholdSec,
            ttlSource: resolvedEstimate.source.rawValue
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
        return ComposerStatusBarSegment(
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
}
