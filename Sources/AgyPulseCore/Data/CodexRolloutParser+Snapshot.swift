import Foundation

/// CodexRolloutParser 快照组装与实时活动状态推导扩展
extension CodexRolloutParser {
    func buildSnapshot(
        from acc: ParsedSessionAccumulator,
        liveHints: CodexComposerLiveHints?,
        nowSec: Double
    ) -> CodexRolloutSnapshot {
        let summary = buildSummaryMetrics(from: acc)
        let resolvedModel = resolveDisplayModel(acc: acc, liveHints: liveHints)
        let activity = resolveLiveActivity(from: acc, liveHints: liveHints, nowSec: nowSec)
        let trendSteps = Array(acc.recentSteps.suffix(Self.maxTrendSteps))
        let lastStepIdx = acc.recentSteps.last?.idx ?? -1
        let fp = "\(acc.threadId):\(acc.stepCount):\(lastStepIdx):\(acc.latestContextTokens):\(acc.compactCount)"

        let stats = ConversationStatsSnapshot(
            conversationId: acc.threadId,
            exists: true,
            activeModel: resolvedModel,
            modelsUsed: acc.modelsUsed.isEmpty && resolvedModel != "-" ? [resolvedModel] : acc.modelsUsed,
            liveActivity: activity,
            steps: acc.recentSteps,
            trendSteps: trendSteps,
            totalSteps: acc.stepCount,
            hasMoreSteps: acc.stepCount > acc.recentSteps.count,
            cappedByMaxLimit: false,
            appliedLimit: Self.maxRetainedSteps,
            maxStepLimit: Self.maxRetainedSteps,
            stepsFingerprint: fp,
            summary: summary,
            orchestrator: nil,
            userInputs: [],
            contextComposition: nil,
            contextWindowTokens: acc.modelContextWindow
        )
        return CodexRolloutSnapshot(
            stats: stats,
            quotas: acc.latestQuotas,
            latestQuotaTimestampSec: acc.latestQuotaTimestampSec,
            rawModelSlug: acc.rawModelSlug,
            reasoningEffort: acc.reasoningEffort
        )
    }

    private func buildSummaryMetrics(from acc: ParsedSessionAccumulator) -> ConversationSummaryMetrics {
        let promptTotal = acc.sumInput + acc.sumCached
        let cacheHitRate = promptTotal > 0
            ? ProtobufWireDecoder.roundTo1(Double(acc.sumCached) * 100.0 / Double(promptTotal))
            : 0.0
        let avgStream = acc.countStreamTps > 0
            ? ProtobufWireDecoder.roundTo1(acc.sumStreamTps / Double(acc.countStreamTps))
            : 0.0
        let avgE2e = acc.countE2eTps > 0
            ? ProtobufWireDecoder.roundTo1(acc.sumE2eTps / Double(acc.countE2eTps))
            : 0.0
        return ConversationSummaryMetrics(
            stepCount: acc.stepCount,
            latestStreamTps: acc.latestStreamTps,
            latestE2eTps: acc.latestE2eTps,
            latestTtftSec: acc.latestTtftSec,
            latestContextTokens: acc.latestContextTokens,
            latestOutputTokens: acc.latestOutputTokens,
            avgStreamTps: avgStream,
            avgE2eTps: avgE2e,
            peakStreamTps: acc.peakStreamTps,
            sumInput: acc.sumInput,
            sumCached: acc.sumCached,
            sumOutput: acc.sumOutput,
            sumThink: acc.sumThink,
            sumCandidate: acc.sumCandidate,
            cacheHitRate: cacheHitRate,
            totalDurationSec: ProtobufWireDecoder.roundTo1(acc.totalDurationSec),
            compactCount: acc.compactCount,
            lastCompactDurationSec: acc.lastCompactDurationSec,
            cacheBreakdown: .empty,
            latestStepEndedAtSec: acc.latestStepEndedAtSec,
            latestStepModelId: acc.activeModelSlugId > 0 ? acc.activeModelSlugId : nil
        )
    }

    private func resolveDisplayModel(
        acc: ParsedSessionAccumulator,
        liveHints: CodexComposerLiveHints?
    ) -> String {
        if let hintModel = liveHints?.selectedModelLabel, !hintModel.isEmpty {
            return hintModel
        }
        if !acc.activeModelLabel.isEmpty, acc.activeModelLabel != "-" {
            return acc.activeModelLabel
        }
        if let slug = acc.rawModelSlug, !slug.isEmpty {
            return resolveModelLabel(slug)
        }
        return "-"
    }

    private func resolveLiveActivity(
        from acc: ParsedSessionAccumulator,
        liveHints: CodexComposerLiveHints?,
        nowSec: Double
    ) -> LiveActivity {
        let axGenerating = liveHints?.isGenerating == true
        let idleAge = acc.lastEventTimestampSec > 0 ? max(0, nowSec - acc.lastEventTimestampSec) : .infinity
        let stillRunning = axGenerating || (acc.isTaskRunning && idleAge <= Self.staleRunningTimeoutSec)
        guard stillRunning else {
            return acc.stepCount > 0 ? .idleWaiting : .waitingForData
        }

        let startAnchor = acc.currentInferStartSec ?? acc.currentTurnStartSec ?? acc.lastEventTimestampSec
        let elapsed = startAnchor > 0 ? max(0, nowSec - startAnchor) : 0
        let state: LiveActivityState = acc.isTaskRunning
            ? (acc.currentPhase == .idle ? .thinking : acc.currentPhase)
            : .thinking

        switch state {
        case .tool:
            return LiveActivity(
                state: .tool,
                stepIdx: acc.stepCount + 1,
                title: acc.currentToolName ?? L10n.tr("执行工具", en: "Running tool"),
                detail: acc.currentToolTarget ?? "",
                elapsedSec: elapsed,
                actionKind: acc.currentActionKind ?? .tool,
                actionTarget: acc.currentToolTarget
            )
        case .streaming:
            return LiveActivity(
                state: .streaming,
                stepIdx: acc.stepCount + 1,
                title: L10n.tr("正在输出回答", en: "Streaming response"),
                elapsedSec: elapsed
            )
        case .compacting:
            return LiveActivity(
                state: .compacting,
                stepIdx: acc.stepCount + 1,
                title: L10n.tr("正在压缩上下文", en: "Compacting context"),
                elapsedSec: elapsed
            )
        case .thinking, .idle:
            return LiveActivity(
                state: .thinking,
                stepIdx: acc.stepCount + 1,
                title: L10n.tr("正在深度思考", en: "Thinking"),
                elapsedSec: elapsed
            )
        }
    }

    static func makeQuotaBucket(from raw: [String: Any], idPrefix: String, group: String) -> QuotaBucket? {
        guard let usedPct = (raw["used_percent"] as? NSNumber)?.doubleValue else { return nil }
        let remaining = ProtobufWireDecoder.roundTo2(max(0.0, min(100.0, 100.0 - usedPct)))
        let windowMinutes = (raw["window_minutes"] as? NSNumber)?.intValue ?? 0
        let window: String
        if windowMinutes > 0 && windowMinutes <= 360 {
            window = "5h"
        } else if windowMinutes >= 7200 {
            window = "weekly"
        } else if windowMinutes > 0 {
            window = "\(max(1, windowMinutes / 60))h"
        } else {
            window = "weekly"
        }
        let resetTimeISO: String? = (raw["resets_at"] as? NSNumber).map { num in
            let date = Date(timeIntervalSince1970: num.doubleValue)
            return formatISO8601UTC(date)
        }
        return QuotaBucket(
            id: "\(idPrefix)-\(window)",
            group: group,
            window: window,
            remainingPct: remaining,
            exactRemainingPct: remaining,
            resetTime: resetTimeISO
        )
    }

    static func formatISO8601UTC(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }

    static func classifyCodexTool(name: String) -> (kind: ToolActionKind, badge: String) {
        let lower = name.lowercased()
        if lower.contains("exec") || lower.contains("shell") || lower.contains("bash") || lower.contains("terminal") {
            return (.cmd, L10n.tr("终端", en: "Shell"))
        }
        if lower.contains("patch") || lower.contains("edit") || lower.contains("write") {
            return (.edit, L10n.tr("编辑", en: "Edit"))
        }
        if lower.contains("read") || lower.contains("view") || lower.contains("find") || lower.contains("grep") {
            return (.read, L10n.tr("读取", en: "Read"))
        }
        if lower.contains("web") || lower.contains("search") || lower.contains("browser") {
            return (.web, L10n.tr("检索", en: "Web"))
        }
        if lower.contains("mcp") {
            return (.mcp, "MCP")
        }
        if lower.contains("agent") || lower.contains("spawn") {
            return (.agent, L10n.tr("子代理", en: "Agent"))
        }
        return (.tool, L10n.tr("工具", en: "Tool"))
    }
}
