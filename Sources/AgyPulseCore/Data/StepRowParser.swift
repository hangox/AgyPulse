import Foundation

/// SQLite 原始 PLANNER_RESPONSE 行结构（仅在增量读取作用域内短暂存在）
struct RawPlannerRow {
    let idx: Int
    let status: Int
    let metadata: Data?
    let stepPayload: Data?
}

/// SQLite 尾部实时状态检测行结构（不含大体积 step_payload，仅提取是否为手动 /compact 指令标记）
struct RawRecentStatusRow {
    let idx: Int
    let stepType: Int
    let status: Int
    let metadata: Data?
    let isManualCompactCommand: Bool

    init(
        idx: Int,
        stepType: Int,
        status: Int,
        metadata: Data?,
        isManualCompactCommand: Bool = false
    ) {
        self.idx = idx
        self.stepType = stepType
        self.status = status
        self.metadata = metadata
        self.isManualCompactCommand = isManualCompactCommand
    }
}

/// 分页与趋势切片配置参数
struct SnapshotSliceOptions {
    let clampedLimit: Int
    let maxStepLimit: Int
    let trendBarCount: Int
}

/// 步骤解码、实时状态推断与会话汇总指标纯函数计算器
enum StepRowParser {
    /// 判断步骤状态是否为不再变更的终态（DONE / ERROR / CANCELED / INTERRUPTED）
    static func isTerminalStatus(_ status: Int) -> Bool {
        status == 3 || status == 4 || status == 5 || status == 7
    }

    /// 解析单条 PLANNER_RESPONSE 行，剥离原始二进制仅保留轻量级 StepMetrics
    static func parsePlannerRow(
        _ row: RawPlannerRow,
        modelCatalog: ModelCatalog
    ) -> StepMetrics? {
        guard let metadata = row.metadata, !metadata.isEmpty else { return nil }
        let meta = ProtobufWireDecoder.decode(metadata)
        guard let usage = meta.getSubmessage(9) else { return nil }

        let usageModel = usage.getVarint(1)
        let modelId = usageModel != 0 ? usageModel : meta.getVarint(11)
        let modelLabel = modelCatalog.label(for: modelId)

        let startTime = ProtobufWireDecoder.parseTimestamp(from: meta.getData(1))
        let firstOutTime = ProtobufWireDecoder.parseTimestamp(from: meta.getData(6))
        let endTime = ProtobufWireDecoder.parseTimestamp(from: meta.getData(7))

        let inputTokens = usage.getVarint(2)
        let outputTokens = usage.getVarint(3)
        let cachedTokens = usage.getVarint(5)
        let thinkingTokens = usage.getVarint(9)
        let candidateTokens = usage.getVarint(10)

        let rawTtft = firstOutTime > startTime ? firstOutTime - startTime : 0
        let rawStream = endTime > firstOutTime ? endTime - firstOutTime : 0
        let rawTotal = endTime > startTime ? endTime - startTime : 0

        let isStreaming = rawStream >= 0.5
        let rawStreamTps: Double? = isStreaming ? Double(outputTokens) / rawStream : nil
        let rawE2eTps = rawTotal > 0 ? Double(outputTokens) / rawTotal : 0
        let rawDisplayTps = rawStreamTps ?? rawE2eTps

        let extracted = ToolActionFormatter.extractStepActions(from: row.stepPayload)

        return StepMetrics(
            idx: row.idx,
            modelId: modelId,
            modelLabel: modelLabel,
            ttftSec: ProtobufWireDecoder.roundTo2(rawTtft),
            streamSec: ProtobufWireDecoder.roundTo2(rawStream),
            totalSec: ProtobufWireDecoder.roundTo2(rawTotal),
            inputTokens: inputTokens,
            cachedTokens: cachedTokens,
            contextTokens: inputTokens + cachedTokens,
            thinkingTokens: thinkingTokens,
            candidateTokens: candidateTokens,
            outputTokens: outputTokens,
            streamTps: rawStreamTps.map(ProtobufWireDecoder.roundTo1),
            e2eTps: ProtobufWireDecoder.roundTo1(rawE2eTps),
            displayTps: ProtobufWireDecoder.roundTo1(rawDisplayTps),
            isOneShot: !isStreaming,
            actions: extracted.actions,
            thinkingPreview: extracted.thinkingPreview,
            startedAtSec: startTime > 0 ? startTime : nil,
            endedAtSec: endTime > 0 ? endTime : nil
        )
    }

    /// 聚合全量步骤构造汇总统计与分页切片快照（数值公式与 main.mjs 严格零误差对齐）
    static func buildStatsSnapshot(
        conversationId: String,
        allSteps: [StepMetrics],
        allUserInputs: [UserInputEntry] = [],
        allCompactSteps: [CompactStepEntry] = [],
        liveActivity: LiveActivity,
        options: SnapshotSliceOptions,
        orchestrator: OrchestratorSessionInfo? = nil,
        compactCount: Int = 0,
        lastCompactDurationSec: Double? = nil,
        contextComposition: ContextCompositionSnapshot? = nil
    ) -> ConversationStatsSnapshot {
        let (modelsOrdered, summary) = computeSummaryAndModels(
            from: allSteps,
            compactCount: compactCount,
            lastCompactDurationSec: lastCompactDurationSec
        )
        let latest = allSteps.last
        let slicedSteps = Array(allSteps.suffix(options.clampedLimit))
        let trendSteps = Array(allSteps.suffix(options.trendBarCount))
        let cappedByMaxLimit = allSteps.count > slicedSteps.count
            && slicedSteps.count >= options.maxStepLimit
        let hasMoreSteps = allSteps.count > slicedSteps.count
            && slicedSteps.count < options.maxStepLimit
        let windowContext = AuxiliaryWindowContext(
            allSteps: allSteps,
            slicedSteps: slicedSteps,
            clampedLimit: options.clampedLimit,
            isFullyLoaded: !hasMoreSteps && !cappedByMaxLimit
        )
        let slicedUserInputs = sliceAuxiliaryEntriesForWindow(allUserInputs, idxOf: \.idx, context: windowContext)
        let enrichedCompacts = enrichCompactSteps(allCompactSteps, allSteps: allSteps, allUserInputs: allUserInputs)
        let slicedCompactSteps = sliceAuxiliaryEntriesForWindow(enrichedCompacts, idxOf: \.idx, context: windowContext)
        let orchPhase = orchestrator?.phase.rawValue ?? "none"
        let orchPrimary = orchestrator?.primaryModelLabel ?? ""
        let lastIdx = latest?.idx ?? -1
        let baseFp = "\(conversationId):\(allSteps.count):\(lastIdx):\(latest?.outputTokens ?? 0):\(slicedSteps.count)"
        let userInputFp = "\(slicedUserInputs.count):\(slicedUserInputs.last?.idx ?? -1)"
        let lastCompactAfter = slicedCompactSteps.last?.afterContextTokens ?? -1
        let compactFp = "cp\(slicedCompactSteps.count):\(slicedCompactSteps.last?.idx ?? -1):\(lastCompactAfter)"
        let fingerprint = "\(baseFp):\(orchPhase):\(orchPrimary):\(userInputFp):\(compactFp):cc\(contextComposition?.genMetadataIdx ?? -1)"

        return ConversationStatsSnapshot(
            conversationId: conversationId, exists: true,
            activeModel: latest?.modelLabel ?? "Unknown", modelsUsed: modelsOrdered,
            liveActivity: liveActivity, steps: slicedSteps, trendSteps: trendSteps,
            totalSteps: allSteps.count, hasMoreSteps: hasMoreSteps, cappedByMaxLimit: cappedByMaxLimit,
            appliedLimit: options.clampedLimit, maxStepLimit: options.maxStepLimit,
            stepsFingerprint: fingerprint, summary: summary, orchestrator: orchestrator,
            userInputs: slicedUserInputs, compactSteps: slicedCompactSteps,
            contextComposition: contextComposition
        )
    }
}

// MARK: - 汇总与实时活动内部推导扩展

private extension StepRowParser {
    struct AuxiliaryWindowContext {
        let allSteps: [StepMetrics]
        let slicedSteps: [StepMetrics]
        let clampedLimit: Int
        let isFullyLoaded: Bool
    }

    static func sliceAuxiliaryEntriesForWindow<T>(
        _ entries: [T],
        idxOf: KeyPath<T, Int>,
        context: AuxiliaryWindowContext
    ) -> [T] {
        guard !entries.isEmpty else { return [] }
        if context.slicedSteps.isEmpty {
            return Array(entries.suffix(context.clampedLimit))
        }
        if context.isFullyLoaded {
            return entries
        }
        let firstExcludedIndex = context.allSteps.count - context.slicedSteps.count - 1
        guard firstExcludedIndex >= 0, firstExcludedIndex < context.allSteps.count else {
            return entries
        }
        let boundaryIdx = context.allSteps[firstExcludedIndex].idx
        return entries.filter { $0[keyPath: idxOf] > boundaryIdx }
    }

    struct StepAccumulation {
        var modelsOrdered: [String] = []
        var modelsSeen = Set<String>()
        var sumInput = 0
        var sumCached = 0
        var sumOutput = 0
        var sumThink = 0
        var sumCandidate = 0
        var sumStreamTokens = 0
        var sumStreamSec = 0.0
        var sumTotalSec = 0.0
        var peakStreamTps = 0.0
    }

    private static func accumulateStepTotals(_ allSteps: [StepMetrics]) -> StepAccumulation {
        var acc = StepAccumulation()
        for step in allSteps {
            if acc.modelsSeen.insert(step.modelLabel).inserted {
                acc.modelsOrdered.append(step.modelLabel)
            }
            acc.sumInput += step.inputTokens
            acc.sumCached += step.cachedTokens
            acc.sumOutput += step.outputTokens
            acc.sumThink += step.thinkingTokens
            acc.sumCandidate += step.candidateTokens
            if let streamTps = step.streamTps {
                acc.sumStreamTokens += step.outputTokens
                acc.sumStreamSec += step.streamSec
                if streamTps > acc.peakStreamTps {
                    acc.peakStreamTps = streamTps
                }
            }
            acc.sumTotalSec += step.totalSec
        }
        return acc
    }

    private static func computeSummaryAndModels(
        from allSteps: [StepMetrics],
        compactCount: Int,
        lastCompactDurationSec: Double?
    ) -> (models: [String], summary: ConversationSummaryMetrics) {
        let acc = accumulateStepTotals(allSteps)
        let latest = allSteps.last
        let avgStreamTps = acc.sumStreamSec > 0
            ? ProtobufWireDecoder.roundTo1(Double(acc.sumStreamTokens) / acc.sumStreamSec)
            : 0
        let avgE2eTps = acc.sumTotalSec > 0
            ? ProtobufWireDecoder.roundTo1(Double(acc.sumOutput) / acc.sumTotalSec)
            : 0
        let totalPrompt = acc.sumInput + acc.sumCached
        let cacheHitRate = totalPrompt > 0
            ? ProtobufWireDecoder.roundTo1((Double(acc.sumCached) / Double(totalPrompt)) * 100.0)
            : 0
        let cacheBreakdown = computeCacheBreakdown(from: allSteps)
        let latestStepEndedAtSec: Double? = {
            if let ended = latest?.endedAtSec, ended > 0 { return ended }
            if let start = latest?.startedAtSec, start > 0 {
                return start + max(0, latest?.totalSec ?? 0)
            }
            return nil
        }()
        let latestStepModelId: Int? = {
            if let mid = latest?.modelId, mid > 0 { return mid }
            return nil
        }()

        let summary = ConversationSummaryMetrics(
            stepCount: allSteps.count,
            latestStreamTps: latest?.streamTps ?? latest?.e2eTps ?? 0,
            latestE2eTps: latest?.e2eTps ?? 0,
            latestTtftSec: latest?.ttftSec ?? 0,
            latestContextTokens: latest?.contextTokens ?? 0,
            latestOutputTokens: latest?.outputTokens ?? 0,
            avgStreamTps: avgStreamTps,
            avgE2eTps: avgE2eTps,
            peakStreamTps: ProtobufWireDecoder.roundTo1(acc.peakStreamTps),
            sumInput: acc.sumInput,
            sumCached: acc.sumCached,
            sumOutput: acc.sumOutput,
            sumThink: acc.sumThink,
            sumCandidate: acc.sumCandidate,
            cacheHitRate: cacheHitRate,
            totalDurationSec: ProtobufWireDecoder.roundTo1(acc.sumTotalSec),
            compactCount: max(0, compactCount),
            lastCompactDurationSec: lastCompactDurationSec,
            cacheBreakdown: cacheBreakdown,
            latestStepEndedAtSec: latestStepEndedAtSec,
            latestStepModelId: latestStepModelId
        )
        return (acc.modelsOrdered, summary)
    }
}
