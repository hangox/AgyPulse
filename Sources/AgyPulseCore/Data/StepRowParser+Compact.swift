import Foundation

/// StepRowParser 上下文压缩步骤（step_type = 23）解码与上下文前后联动补全扩展
extension StepRowParser {
    /// 解析单条已完成的 `step_type = 23` 压缩步骤记录（调用方需置于 `autoreleasepool` 中以即时释放原始 BLOB）
    static func parseCompactStepRow(
        idx: Int,
        metadata: Data?,
        payload: Data?,
        modelCatalog: ModelCatalog
    ) -> CompactStepEntry {
        let meta = parseCompactMetadata(metadata, modelCatalog: modelCatalog)
        let checkpoint = parseCompactPayload(payload)

        return CompactStepEntry(
            idx: idx,
            modelId: meta.modelId,
            modelLabel: meta.modelLabel,
            isManual: false,
            durationSec: meta.durationSec,
            startedAtSec: meta.startedAtSec,
            inputTokens: meta.inputTokens,
            cachedTokens: meta.cachedTokens,
            outputTokens: meta.outputTokens,
            thinkingTokens: meta.thinkingTokens,
            candidateTokens: meta.candidateTokens,
            compactSequence: checkpoint.compactSequence,
            previousCompactIdx: checkpoint.previousCompactIdx,
            summaryCharCount: checkpoint.summaryCharCount,
            summaryPreview: checkpoint.summaryPreview,
            summaryCopyText: checkpoint.summaryCopyText,
            retainedUserMessageCount: checkpoint.retainedUserMessageCount,
            retainedArtifactCount: checkpoint.retainedArtifactCount,
            retainedSubagentCount: checkpoint.retainedSubagentCount
        )
    }

    /// 结合全量模型步骤与用户输入，补全每条压缩步骤的序号、触发方式（手动/自动）与压缩前后上下文 Token
    static func enrichCompactSteps(
        _ compactSteps: [CompactStepEntry],
        allSteps: [StepMetrics],
        allUserInputs: [UserInputEntry]
    ) -> [CompactStepEntry] {
        guard !compactSteps.isEmpty else { return [] }
        let sorted = compactSteps.sorted { $0.idx < $1.idx }
        var enriched: [CompactStepEntry] = []
        enriched.reserveCapacity(sorted.count)
        var lastSequence = 0

        for var entry in sorted {
            if entry.compactSequence > 0 {
                entry.compactSequence = max(lastSequence + 1, entry.compactSequence)
            } else {
                entry.compactSequence = lastSequence + 1
            }
            lastSequence = entry.compactSequence

            entry.isManual = isManualTriggeredCompact(
                compactIdx: entry.idx,
                allSteps: allSteps,
                allUserInputs: allUserInputs
            )
            entry.beforeContextTokens = allSteps.last {
                $0.idx < entry.idx && $0.contextTokens > 0
            }?.contextTokens
            entry.afterContextTokens = allSteps.first {
                $0.idx > entry.idx && $0.contextTokens > 0
            }?.contextTokens
            enriched.append(entry)
        }
        return enriched
    }
}

// MARK: - 压缩步骤字段解码与摘要清洗辅助

private extension StepRowParser {
    struct ParsedCompactMetadata {
        var modelId: Int = 0
        var modelLabel: String = ""
        var durationSec: Double?
        var startedAtSec: Double = 0
        var inputTokens: Int = 0
        var cachedTokens: Int = 0
        var outputTokens: Int = 0
        var thinkingTokens: Int = 0
        var candidateTokens: Int = 0
    }

    struct ParsedCompactCheckpoint {
        var compactSequence: Int = 0
        var previousCompactIdx: Int?
        var summaryCharCount: Int = 0
        var summaryPreview: String = ""
        var summaryCopyText: String = ""
        var retainedUserMessageCount: Int = 0
        var retainedArtifactCount: Int = 0
        var retainedSubagentCount: Int = 0
    }

    static func parseCompactMetadata(
        _ metadata: Data?,
        modelCatalog: ModelCatalog
    ) -> ParsedCompactMetadata {
        guard let metadata, !metadata.isEmpty else { return ParsedCompactMetadata() }
        let meta = ProtobufWireDecoder.decode(metadata)
        let created = ProtobufWireDecoder.parseTimestamp(from: meta.getData(1))
        let completed = ProtobufWireDecoder.parseTimestamp(from: meta.getData(7))
        let finished = ProtobufWireDecoder.parseTimestamp(from: meta.getData(8))
        let endSec = finished > 0 ? finished : completed
        let durationSec: Double? = (created > 0 && endSec > created && (endSec - created) <= 600.0)
            ? ProtobufWireDecoder.roundTo1(endSec - created)
            : nil

        let usage = meta.getSubmessage(9)
        let usageModel = usage?.getVarint(1) ?? 0
        let modelId = usageModel != 0 ? usageModel : meta.getVarint(11)
        let modelLabel = modelId > 0 ? modelCatalog.label(for: modelId) : ""

        return ParsedCompactMetadata(
            modelId: modelId,
            modelLabel: modelLabel,
            durationSec: durationSec,
            startedAtSec: created > 0 ? created : 0,
            inputTokens: usage?.getVarint(2) ?? 0,
            cachedTokens: usage?.getVarint(5) ?? 0,
            outputTokens: usage?.getVarint(3) ?? 0,
            thinkingTokens: usage?.getVarint(9) ?? 0,
            candidateTokens: usage?.getVarint(10) ?? 0
        )
    }

    static func parseCompactPayload(_ payload: Data?) -> ParsedCompactCheckpoint {
        guard let payload, !payload.isEmpty else { return ParsedCompactCheckpoint() }
        guard let checkpoint = ProtobufWireDecoder.decode(payload).getSubmessage(30) else {
            return ParsedCompactCheckpoint()
        }

        let rawSequence = checkpoint.getVarint(1)
        let compactSequence = rawSequence > 0 ? rawSequence + 1 : 0
        let rawPrevIdx = checkpoint.getVarint(11)
        let previousCompactIdx = rawPrevIdx > 0 ? rawPrevIdx : nil

        let cleanedSummary = stripOuterSummaryTags(checkpoint.getString(5))
        let summaryCharCount = cleanedSummary.count
        let summaryCopyText = cleanedSummary.count > CompactStepEntry.maxSummaryCopyLength
            ? String(cleanedSummary.prefix(CompactStepEntry.maxSummaryCopyLength))
            : cleanedSummary
        let summaryPreview = buildSummaryPreview(cleanedSummary)

        return ParsedCompactCheckpoint(
            compactSequence: compactSequence,
            previousCompactIdx: previousCompactIdx,
            summaryCharCount: summaryCharCount,
            summaryPreview: summaryPreview,
            summaryCopyText: summaryCopyText,
            retainedUserMessageCount: checkpoint.getDataList(30).count,
            retainedArtifactCount: checkpoint.getDataList(14).count,
            retainedSubagentCount: checkpoint.getDataList(20).count
        )
    }

    static func isManualTriggeredCompact(
        compactIdx: Int,
        allSteps: [StepMetrics],
        allUserInputs: [UserInputEntry]
    ) -> Bool {
        guard let precedingInput = allUserInputs.last(where: { $0.idx < compactIdx }),
              precedingInput.isManualCompact else {
            return false
        }
        return !allSteps.contains { step in
            step.idx > precedingInput.idx && step.idx < compactIdx
        }
    }

    static func stripOuterSummaryTags(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }

        let openTag = "<summary>"
        if text.lowercased().hasPrefix(openTag) {
            text = String(text.dropFirst(openTag.count))
        }
        let closeTag = "</summary>"
        if text.lowercased().hasSuffix(closeTag) {
            text = String(text.dropLast(closeTag.count))
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func buildSummaryPreview(_ cleaned: String) -> String {
        guard !cleaned.isEmpty else { return "" }
        let normalizedNewlines = cleaned
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var collapsedLines: [String] = []
        var emptyRun = 0
        for line in normalizedNewlines.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                emptyRun += 1
                if emptyRun <= 1 && !collapsedLines.isEmpty {
                    collapsedLines.append("")
                }
            } else {
                emptyRun = 0
                collapsedLines.append(String(line))
            }
        }
        let collapsed = collapsedLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let limit = CompactStepEntry.maxSummaryPreviewLength
        guard collapsed.count > limit else { return collapsed }
        return String(collapsed.prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }
}
