import Foundation

/// CodexRolloutParser 单行事件解码、配额桶映射与工具语义归一化扩展
extension CodexRolloutParser {
    /// 解析单行 JSONL 事件并增量推进会话累加器
    func processJSONLLine(_ data: Data, into acc: inout ParsedSessionAccumulator) {
        // 极速前缀过滤：跳过不包含关心事件类型的超大响应行，减少无谓 JSON 反序列化开销
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String else {
            return
        }
        let ts = Self.parseTimestampSec(obj["timestamp"] as? String) ?? acc.lastEventTimestampSec
        if ts > acc.lastEventTimestampSec {
            acc.lastEventTimestampSec = ts
        }

        switch type {
        case "turn_context":
            handleTurnContext(obj["payload"] as? [String: Any], ts: ts, into: &acc)
        case "token_usage_record":
            handleTokenUsageRecord(obj["payload"] as? [String: Any], ts: ts, into: &acc)
        case "event_msg":
            handleEventMsg(obj["payload"] as? [String: Any], ts: ts, into: &acc)
        case "response_item":
            handleResponseItem(obj["payload"] as? [String: Any], ts: ts, into: &acc)
        case "compacted":
            acc.compactCount += 1
            acc.currentPhase = .thinking
        default:
            break
        }
    }

    /// 仅从超大截断行的行首摘要更新实时运行态（避免数 MB `response_item` / `compacted` 全量反序列化）
    func processTruncatedJSONLHead(_ headData: Data, into acc: inout ParsedSessionAccumulator) {
        let head = CodexJSONLLineScanner.extractHeadSummary(from: headData)
        let ts = Self.parseTimestampSec(head.timestamp) ?? acc.lastEventTimestampSec
        if ts > acc.lastEventTimestampSec {
            acc.lastEventTimestampSec = ts
        }
        switch head.type {
        case .compacted:
            acc.compactCount += 1
            acc.currentPhase = .thinking
        case .responseItem:
            guard let subType = head.payloadType else { return }
            handleResponseItemHeader(
                subType: subType,
                role: head.payloadRole,
                name: head.payloadName,
                ts: ts,
                into: &acc
            )
        default:
            break
        }
    }

    /// 将 Codex `rate_limits` 字典映射为 AgyPulse 通用 `[QuotaBucket]`
    public static func parseRateLimitBuckets(from dict: [String: Any]) -> [QuotaBucket] {
        var buckets: [QuotaBucket] = []
        let limitName = (dict["limit_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let groupLabel = (limitName?.isEmpty == false) ? "ChatGPT (\(limitName!))" : "ChatGPT"

        if let primary = dict["primary"] as? [String: Any],
           let bucket = makeQuotaBucket(from: primary, idPrefix: "codex-primary", group: groupLabel) {
            buckets.append(bucket)
        }
        if let secondary = dict["secondary"] as? [String: Any],
           let bucket = makeQuotaBucket(from: secondary, idPrefix: "codex-secondary", group: groupLabel) {
            buckets.append(bucket)
        }
        return buckets
    }

    /// 解析 ISO-8601 UTC 时间戳字符串为 Unix 秒
    static func parseTimestampSec(_ raw: String?) -> Double? {
        guard let raw, !raw.isEmpty else { return nil }
        return TelemetryCopyFormatter.parseISO8601Date(raw)?.timeIntervalSince1970
    }
}

private extension CodexRolloutParser {
    func handleTurnContext(_ payload: [String: Any]?, ts: Double, into acc: inout ParsedSessionAccumulator) {
        guard let payload else { return }
        if let model = payload["model"] as? String {
            updateModelMetadata(slug: model, into: &acc)
        }
        if let effort = payload["effort"] as? String, !effort.isEmpty {
            acc.reasoningEffort = effort
        }
        if acc.currentInferStartSec == nil || !acc.isTaskRunning {
            acc.currentInferStartSec = ts
        }
    }

    func handleTokenUsageRecord(_ payload: [String: Any]?, ts: Double, into acc: inout ParsedSessionAccumulator) {
        guard let payload, let usage = payload["usage"] as? [String: Any] else { return }
        acc.hasSeenTokenUsageRecord = true
        if let model = payload["model"] as? String {
            updateModelMetadata(slug: model, into: &acc)
        }
        recordStepUsage(usage: usage, ts: ts, into: &acc)
    }

    func handleEventMsg(_ payload: [String: Any]?, ts: Double, into acc: inout ParsedSessionAccumulator) {
        guard let payload, let subType = payload["type"] as? String else { return }
        switch subType {
        case "task_started":
            acc.isTaskRunning = true
            acc.currentTurnStartSec = ts
            acc.currentInferStartSec = ts
            acc.currentFirstStreamSec = nil
            acc.currentStepTtftSec = nil
            acc.currentPhase = .thinking
            acc.currentToolName = nil
            acc.currentToolTarget = nil
            if let win = (payload["model_context_window"] as? NSNumber)?.intValue, win > 0 {
                acc.modelContextWindow = win
            }
        case "item_completed":
            handleItemCompleted(payload, ts: ts, into: &acc)
        case "task_complete":
            acc.isTaskRunning = false
            acc.currentPhase = .idle
            acc.currentToolName = nil
            acc.currentToolTarget = nil
            if let ttftMs = (payload["time_to_first_token_ms"] as? NSNumber)?.doubleValue, ttftMs > 0 {
                acc.latestTtftSec = ProtobufWireDecoder.roundTo2(ttftMs / 1000.0)
            }
        case "turn_aborted":
            acc.isTaskRunning = false
            acc.currentPhase = .idle
            acc.currentToolName = nil
            acc.currentToolTarget = nil
        case "context_compacted":
            acc.compactCount += 1
        case "token_count":
            handleTokenCountEvent(payload, ts: ts, into: &acc)
        default:
            break
        }
    }

    func handleItemCompleted(_ payload: [String: Any], ts: Double, into acc: inout ParsedSessionAccumulator) {
        guard let item = payload["item"] as? [String: Any],
              let itemType = item["type"] as? String else {
            return
        }
        if itemType == "CommandExecution" {
            let completedSec = readTimestampSeconds(from: payload, msKey: "completed_at_ms") ?? ts
            if completedSec > 0 {
                acc.currentInferStartSec = completedSec
            }
            acc.currentFirstStreamSec = nil
            acc.currentStepTtftSec = nil
            return
        }
        guard itemType == "Reasoning" || itemType == "AgentMessage",
              let startedSec = readTimestampSeconds(from: payload, msKey: "started_at_ms"),
              startedSec > 0 else {
            return
        }
        if let existing = acc.currentFirstStreamSec {
            if startedSec < existing {
                acc.currentFirstStreamSec = startedSec
            }
        } else {
            acc.currentFirstStreamSec = startedSec
        }
        if let inferStart = acc.currentInferStartSec, inferStart > 0, startedSec >= inferStart {
            let delta = startedSec - inferStart
            if delta >= 0.05 && delta <= 120.0 {
                acc.currentStepTtftSec = ProtobufWireDecoder.roundTo2(delta)
            }
        }
    }

    func readTimestampSeconds(from dict: [String: Any], msKey: String) -> Double? {
        guard let ms = (dict[msKey] as? NSNumber)?.doubleValue, ms > 0 else { return nil }
        return ms / 1000.0
    }

    func handleTokenCountEvent(_ payload: [String: Any], ts: Double, into acc: inout ParsedSessionAccumulator) {
        if let rateLimits = payload["rate_limits"] as? [String: Any] {
            let parsed = Self.parseRateLimitBuckets(from: rateLimits)
            if !parsed.isEmpty {
                acc.latestQuotas = parsed
                acc.latestQuotaTimestampSec = ts
            }
        }
        guard let info = payload["info"] as? [String: Any] else { return }
        if let win = (info["model_context_window"] as? NSNumber)?.intValue, win > 0 {
            acc.modelContextWindow = win
        }

        // 若当前文件尚未出现 token_usage_record（老版本 rollout），用 token_count 增量作为步统计兜底
        guard !acc.hasSeenTokenUsageRecord,
              let totalUsage = info["total_token_usage"] as? [String: Any],
              let lastUsage = info["last_token_usage"] as? [String: Any] else {
            return
        }
        let cumulativeTotal = (totalUsage["total_tokens"] as? NSNumber)?.intValue ?? 0
        guard cumulativeTotal > acc.lastTokenCountCumulativeTotal else { return }
        acc.lastTokenCountCumulativeTotal = cumulativeTotal
        recordStepUsage(usage: lastUsage, ts: ts, into: &acc)
    }

    func handleResponseItem(_ payload: [String: Any]?, ts: Double, into acc: inout ParsedSessionAccumulator) {
        guard let payload, let subType = payload["type"] as? String else { return }
        handleResponseItemHeader(
            subType: subType,
            role: payload["role"] as? String,
            name: payload["name"] as? String,
            ts: ts,
            into: &acc
        )
    }

    func handleResponseItemHeader(
        subType: String,
        role: String?,
        name: String?,
        ts: Double,
        into acc: inout ParsedSessionAccumulator
    ) {
        switch subType {
        case "reasoning":
            markStreamStartAndPhase(.thinking, ts: ts, into: &acc)
        case "message":
            handleMessageItem(role: role?.lowercased() ?? "", ts: ts, into: &acc)
        case "custom_tool_call", "function_call":
            handleToolCallItem(name: name ?? "tool", into: &acc)
        case "custom_tool_call_output", "function_call_output":
            resetInferenceAfterToolOutput(ts: ts, into: &acc)
        default:
            break
        }
    }

    func markStreamStartAndPhase(_ phase: LiveActivityState, ts: Double, into acc: inout ParsedSessionAccumulator) {
        if acc.currentFirstStreamSec == nil { acc.currentFirstStreamSec = ts }
        if acc.isTaskRunning { acc.currentPhase = phase }
    }

    func handleMessageItem(role: String, ts: Double, into acc: inout ParsedSessionAccumulator) {
        if role == "user" {
            acc.currentInferStartSec = ts
            acc.currentFirstStreamSec = nil
        } else if role == "assistant" {
            markStreamStartAndPhase(.streaming, ts: ts, into: &acc)
        }
    }

    func handleToolCallItem(name: String, into acc: inout ParsedSessionAccumulator) {
        let classified = Self.classifyCodexTool(name: name)
        acc.currentPhase = .tool
        acc.currentToolName = classified.badge
        acc.currentActionKind = classified.kind
        acc.currentToolTarget = name
        acc.pendingActionsForNextStep.append(
            ToolAction(kind: classified.kind, badge: classified.badge, text: name, detail: name)
        )
        if acc.pendingActionsForNextStep.count > 6 {
            acc.pendingActionsForNextStep.removeFirst()
        }
    }

    func resetInferenceAfterToolOutput(ts: Double, into acc: inout ParsedSessionAccumulator) {
        acc.currentInferStartSec = ts
        acc.currentFirstStreamSec = nil
        acc.currentStepTtftSec = nil
        if acc.isTaskRunning { acc.currentPhase = .thinking }
        acc.currentToolName = nil
        acc.currentToolTarget = nil
    }

    struct NormalizedStepTokens {
        let nonCachedInput: Int
        let cachedTokens: Int
        let contextTokens: Int
        let thinkingTokens: Int
        let candidateTokens: Int
        let outputTokens: Int
    }

    func extractNormalizedTokens(from usage: [String: Any]) -> NormalizedStepTokens? {
        let rawInput = max(0, (usage["input_tokens"] as? NSNumber)?.intValue ?? 0)
        let rawCached = max(0, (usage["cached_input_tokens"] as? NSNumber)?.intValue ?? 0)
        let rawOutput = max(0, (usage["output_tokens"] as? NSNumber)?.intValue ?? 0)
        let rawReasoning = max(0, (usage["reasoning_output_tokens"] as? NSNumber)?.intValue ?? 0)
        guard rawInput > 0 || rawOutput > 0 else { return nil }
        // OpenAI / Codex 的 input_tokens 已包含 cached_input_tokens，拆分为净新增与命中缓存对齐 AgyPulse 统一口径
        let cached = min(rawInput, rawCached)
        let nonCached = max(0, rawInput - cached)
        let thinking = min(rawOutput, rawReasoning)
        return NormalizedStepTokens(
            nonCachedInput: nonCached,
            cachedTokens: cached,
            contextTokens: max(rawInput, nonCached + cached),
            thinkingTokens: thinking,
            candidateTokens: max(0, rawOutput - thinking),
            outputTokens: rawOutput
        )
    }

    func recordStepUsage(usage: [String: Any], ts: Double, into acc: inout ParsedSessionAccumulator) {
        guard let tokens = extractNormalizedTokens(from: usage) else { return }
        let totalSec = resolveElapsedSeconds(startSec: acc.currentInferStartSec, endSec: ts)
        let streamSec = resolveElapsedSeconds(startSec: acc.currentFirstStreamSec, endSec: ts)
        let resolvedTtft = acc.currentStepTtftSec ?? acc.latestTtftSec
        if let stepTtft = acc.currentStepTtftSec, stepTtft > 0 {
            acc.latestTtftSec = stepTtft
        }
        let e2eTps = (totalSec >= 0.25 && tokens.outputTokens > 0)
            ? ProtobufWireDecoder.roundTo1(Double(tokens.outputTokens) / totalSec)
            : 0.0
        let streamTps: Double? = (streamSec >= 0.5 && tokens.outputTokens > 0)
            ? ProtobufWireDecoder.roundTo1(Double(tokens.outputTokens) / streamSec)
            : (e2eTps > 0 ? e2eTps : nil)
        let displayTps = streamTps ?? e2eTps

        accumulateStepTotals(
            tokens: tokens,
            timing: StepAccumulationTiming(
                displayTps: displayTps, e2eTps: e2eTps, stepDurationSec: totalSec, ts: ts
            ),
            into: &acc
        )
        let actions = acc.pendingActionsForNextStep.isEmpty
            ? [ToolAction(kind: .reply, badge: L10n.tr("回复", en: "Reply"), text: acc.activeModelLabel, detail: "")]
            : acc.pendingActionsForNextStep
        acc.pendingActionsForNextStep.removeAll(keepingCapacity: true)

        let step = StepMetrics(
            idx: acc.stepCount, modelId: acc.activeModelSlugId, modelLabel: acc.activeModelLabel,
            ttftSec: resolvedTtft, streamSec: ProtobufWireDecoder.roundTo2(streamSec),
            totalSec: ProtobufWireDecoder.roundTo2(totalSec),
            inputTokens: tokens.nonCachedInput, cachedTokens: tokens.cachedTokens,
            contextTokens: tokens.contextTokens, thinkingTokens: tokens.thinkingTokens,
            candidateTokens: tokens.candidateTokens, outputTokens: tokens.outputTokens,
            streamTps: streamTps, e2eTps: e2eTps, displayTps: displayTps, isOneShot: streamSec < 0.5,
            actions: actions, thinkingPreview: "", orchestratorPhase: nil,
            startedAtSec: acc.currentInferStartSec, endedAtSec: ts > 0 ? ts : nil
        )
        acc.recentSteps.append(step)
        if acc.recentSteps.count > Self.maxRetainedSteps {
            acc.recentSteps.removeFirst(acc.recentSteps.count - Self.maxRetainedSteps)
        }
        acc.currentInferStartSec = ts
        acc.currentFirstStreamSec = nil
        acc.currentStepTtftSec = nil
    }

    struct StepAccumulationTiming {
        let displayTps: Double
        let e2eTps: Double
        let stepDurationSec: Double
        let ts: Double
    }

    func accumulateStepTotals(
        tokens: NormalizedStepTokens,
        timing: StepAccumulationTiming,
        into acc: inout ParsedSessionAccumulator
    ) {
        acc.stepCount += 1
        acc.sumInput += tokens.nonCachedInput
        acc.sumCached += tokens.cachedTokens
        acc.sumOutput += tokens.outputTokens
        acc.sumThink += tokens.thinkingTokens
        acc.sumCandidate += tokens.candidateTokens
        acc.latestContextTokens = tokens.contextTokens
        acc.latestOutputTokens = tokens.outputTokens
        acc.latestStepEndedAtSec = timing.ts > 0 ? timing.ts : acc.latestStepEndedAtSec
        if timing.stepDurationSec > 0 && timing.stepDurationSec <= 300.0 {
            acc.totalDurationSec += timing.stepDurationSec
        }
        if timing.displayTps > 0 {
            acc.latestStreamTps = timing.displayTps
            acc.sumStreamTps += timing.displayTps
            acc.countStreamTps += 1
            if timing.displayTps > acc.peakStreamTps { acc.peakStreamTps = timing.displayTps }
        }
        if timing.e2eTps > 0 {
            acc.latestE2eTps = timing.e2eTps
            acc.sumE2eTps += timing.e2eTps
            acc.countE2eTps += 1
        }
    }

    func resolveElapsedSeconds(startSec: Double?, endSec: Double) -> Double {
        guard let startSec, startSec > 0, endSec > startSec else { return 0 }
        let delta = endSec - startSec
        guard delta <= 300.0 else { return 0 }
        return delta
    }
}
