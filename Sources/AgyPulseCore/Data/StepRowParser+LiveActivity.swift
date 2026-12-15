import Foundation

/// StepRowParser 实时活动状态推断与压缩全链路识别扩展
extension StepRowParser {
    private static let nonRunningStatuses: Set<Int> = [3, 4, 5, 6, 7]
    private static let autoCompactContextThresholdTokens = MiniDotRingEvaluator.practicalCapTokens
    private static let autoCompactMinDelaySec = 3.0
    private static let compactWindowLimitSec = 150.0
    private static let postAutoCompactThinkingSec = 25.0

    /// 提取 step_type = 14 的用户输入纯文本（解析 step_payload f19.f2）
    static func extractUserInputText(payload: Data?) -> String {
        guard let payload, !payload.isEmpty else { return "" }
        guard let userInputMsg = ProtobufWireDecoder.decode(payload).getSubmessage(19) else {
            return ""
        }
        return userInputMsg.getString(2).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 判断已清洗的首尾空白字符串是否为手动 `/compact` 指令
    static func isManualCompactText(_ trimmedText: String) -> Bool {
        let lowercased = trimmedText.lowercased()
        guard !lowercased.isEmpty else { return false }
        if lowercased == "/compact" {
            return true
        }
        return lowercased.hasPrefix("/compact ")
            || lowercased.hasPrefix("/compact\n")
            || lowercased.hasPrefix("/compact\t")
            || lowercased.hasPrefix("/compact\r")
    }

    /// 解析 step_type = 14 的 step_payload（f19.f2），判断是否为手动 `/compact` 指令
    static func isManualCompactUserInput(payload: Data?) -> Bool {
        isManualCompactText(extractUserInputText(payload: payload))
    }

    /// 根据最近 6 条原始步骤、上下文 Token 用量与全局摘要运行态推断当前实时运行状态（遇到本轮起点 15/14 即截断，避免跨轮次误捞历史步骤）
    static func detectLiveActivity(
        recentRows: [RawRecentStatusRow],
        nowSec: Double,
        latestContextTokens: Int = 0,
        summaryRunStatus: ConversationSummaryRunStatus? = nil
    ) -> LiveActivity {
        guard let lastRow = recentRows.first else {
            return .idleWaiting
        }
        if isSummaryConfirmedIdle(summary: summaryRunStatus, lastRow: lastRow) {
            return idleActivity(stepIdx: lastRow.idx)
        }
        // 通道 3：循环扫描当前轮次尚未落盘终态的活跃步骤（含运行中的 step_type = 23）
        for row in recentRows {
            if !nonRunningStatuses.contains(row.status),
               let running = buildRunningActivity(row: row, nowSec: nowSec) {
                return running
            }
            if row.stepType == 15 || row.stepType == 14 {
                break
            }
        }
        return buildPostStepActivity(
            recentRows: recentRows,
            nowSec: nowSec,
            latestContextTokens: latestContextTokens
        )
    }
}

// MARK: - 实时步骤构造与三通道压缩推导内部扩展

private extension StepRowParser {
    struct NextTurnTransitionSpec {
        let referenceSec: Double
        let normalThinkingWindowSec: Double
        let thinkingTitle: String
    }

    static func buildRunningActivity(
        row: RawRecentStatusRow,
        nowSec: Double
    ) -> LiveActivity? {
        let meta = row.metadata.map(ProtobufWireDecoder.decode) ?? ProtobufMessage()
        let startSec = ProtobufWireDecoder.parseTimestamp(from: meta.getData(1))
        let elapsedSec = startSec > 0
            ? max(0, ProtobufWireDecoder.roundTo1(nowSec - startSec))
            : 0

        if row.stepType == 132 {
            return buildRunningToolActivity(rowIdx: row.idx, meta: meta, elapsedSec: elapsedSec)
        }
        if row.stepType == 23 {
            return LiveActivity(
                state: .compacting,
                stepIdx: row.idx,
                title: L10n.tr("正在压缩上下文摘要 (Step #\(row.idx))", en: "Compacting context summary (Step #\(row.idx))"),
                detail: "",
                elapsedSec: elapsedSec
            )
        }
        if row.stepType == 15 {
            let firstOut = ProtobufWireDecoder.parseTimestamp(from: meta.getData(6))
            let isStreaming = firstOut > 0
            return LiveActivity(
                state: isStreaming ? .streaming : .thinking,
                stepIdx: row.idx,
                title: isStreaming
                    ? L10n.tr("正在流式输出内容 (Step #\(row.idx))", en: "Streaming response (Step #\(row.idx))")
                    : L10n.tr("正在深度思考 / Prefill (Step #\(row.idx))", en: "Thinking / Prefill (Step #\(row.idx))"),
                detail: "",
                elapsedSec: elapsedSec
            )
        }
        return nil
    }

    static func buildRunningToolActivity(
        rowIdx: Int,
        meta: ProtobufMessage,
        elapsedSec: Double
    ) -> LiveActivity {
        if let toolData = meta.getData(4), !toolData.isEmpty {
            let toolMap = ProtobufWireDecoder.decode(toolData)
            let action = ToolActionFormatter.formatToolAction(
                toolName: toolMap.getString(2),
                rawArgs: toolMap.getString(3)
            )
            let isDefaultCmd = action.text == "执行终端命令" || action.text == "Run command"
            let targetText = (action.kind == .cmd && isDefaultCmd && !action.detail.isEmpty)
                ? action.detail
                : action.text
            return LiveActivity(
                state: .tool,
                stepIdx: rowIdx,
                title: L10n.tr("正在执行 [\(action.badge)]: \(action.text)", en: "Running [\(action.badge)]: \(action.text)"),
                detail: action.detail,
                elapsedSec: elapsedSec,
                actionKind: action.kind,
                actionTarget: targetText
            )
        }
        return LiveActivity(
            state: .tool,
            stepIdx: rowIdx,
            title: L10n.tr("正在执行工具调用 (Step #\(rowIdx))", en: "Running tool call (Step #\(rowIdx))"),
            detail: "",
            elapsedSec: elapsedSec
        )
    }

    static func buildPostStepActivity(
        recentRows: [RawRecentStatusRow],
        nowSec: Double,
        latestContextTokens: Int
    ) -> LiveActivity {
        guard let lastRow = recentRows.first else {
            return .idleWaiting
        }
        let previousRow = recentRows.dropFirst().first
        let lastMeta = lastRow.metadata.map(ProtobufWireDecoder.decode) ?? ProtobufMessage()

        // 通道 1A：手动 /compact 指令零延迟直接进入压缩态（允许前方夹有已完成的 step_type = 101 隐藏注入）
        if let manualActivity = buildPendingManualCompactActivity(
            recentRows: recentRows,
            lastRow: lastRow,
            lastMeta: lastMeta,
            nowSec: nowSec
        ) {
            return manualActivity
        }

        // 通道 1B：step_type = 23 完成落盘后区分「手动指令直接回闲」与「自动压缩后模型继续推理」
        if lastRow.stepType == 23 && lastRow.status == 3 {
            return buildPostCompactActivity(
                lastRow: lastRow,
                previousRow: previousRow,
                lastMeta: lastMeta,
                nowSec: nowSec
            )
        }

        // 通道 2：高上下文自动压缩推导与正常下一轮过渡
        if let transition = resolveNextTurnTransition(lastRow: lastRow, lastMeta: lastMeta) {
            let age = transition.referenceSec > 0 ? nowSec - transition.referenceSec : 999
            if latestContextTokens >= autoCompactContextThresholdTokens,
               age >= autoCompactMinDelaySec,
               age < compactWindowLimitSec {
                return LiveActivity(
                    state: .compacting,
                    stepIdx: lastRow.idx,
                    title: L10n.tr("上下文已达上限，正在自动压缩摘要...", en: "Context limit reached, auto-compacting..."),
                    detail: "",
                    elapsedSec: ProtobufWireDecoder.roundTo1(max(0, age))
                )
            }
            if age < transition.normalThinkingWindowSec {
                return LiveActivity(
                    state: .thinking,
                    stepIdx: lastRow.idx,
                    title: transition.thinkingTitle,
                    detail: "",
                    elapsedSec: ProtobufWireDecoder.roundTo1(max(0, age))
                )
            }
        }

        return idleActivity(stepIdx: lastRow.idx)
    }

    /// 通道 1A：若最新步为手动 `/compact` 或其后仅夹有已完成的 `step_type = 101`，返回压缩中状态或超时空闲态
    static func buildPendingManualCompactActivity(
        recentRows: [RawRecentStatusRow],
        lastRow: RawRecentStatusRow,
        lastMeta: ProtobufMessage,
        nowSec: Double
    ) -> LiveActivity? {
        guard let manualCompactRow = resolvePendingManualCompactRow(in: recentRows) else {
            return nil
        }
        let startSec = compactReferenceSec(
            lastRow: lastRow,
            lastMeta: lastMeta,
            manualRow: manualCompactRow
        )
        let age = startSec > 0 ? nowSec - startSec : 999
        guard age < compactWindowLimitSec else {
            return idleActivity(stepIdx: lastRow.idx)
        }
        return LiveActivity(
            state: .compacting,
            stepIdx: manualCompactRow.idx,
            title: L10n.tr("正在压缩上下文摘要 (/compact)", en: "Compacting context summary (/compact)"),
            detail: "",
            elapsedSec: ProtobufWireDecoder.roundTo1(max(0, age))
        )
    }

    /// 扫描最新步骤队列：若最新为手动 `/compact` 或其后仅紧跟已完成的 `step_type = 101`（如 plan_mode_review），返回对应 `/compact` 步骤
    static func resolvePendingManualCompactRow(in recentRows: [RawRecentStatusRow]) -> RawRecentStatusRow? {
        for row in recentRows {
            if row.stepType == 14 && row.isManualCompactCommand {
                return row
            }
            if row.stepType == 101 && row.status == 3 {
                continue
            }
            return nil
        }
        return nil
    }

    /// 提取手动 `/compact` 压缩计时基准（优先取最新步骤完成时间 f8 -> f7 -> f1，避免将提前排队等待计入压缩耗时）
    static func compactReferenceSec(
        lastRow: RawRecentStatusRow,
        lastMeta: ProtobufMessage,
        manualRow: RawRecentStatusRow
    ) -> Double {
        let lastRef = extractCompletionOrCreationSec(from: lastMeta)
        if lastRef > 0 {
            return lastRef
        }
        guard manualRow.idx != lastRow.idx,
              let manualMetadata = manualRow.metadata,
              !manualMetadata.isEmpty else {
            return 0
        }
        return extractCompletionOrCreationSec(from: ProtobufWireDecoder.decode(manualMetadata))
    }

    static func extractCompletionOrCreationSec(from meta: ProtobufMessage) -> Double {
        let finished = ProtobufWireDecoder.parseTimestamp(from: meta.getData(8))
        if finished > 0 { return finished }
        let completed = ProtobufWireDecoder.parseTimestamp(from: meta.getData(7))
        if completed > 0 { return completed }
        return ProtobufWireDecoder.parseTimestamp(from: meta.getData(1))
    }

    static func buildPostCompactActivity(
        lastRow: RawRecentStatusRow,
        previousRow: RawRecentStatusRow?,
        lastMeta: ProtobufMessage,
        nowSec: Double
    ) -> LiveActivity {
        if let previousRow,
           previousRow.stepType == 14,
           previousRow.isManualCompactCommand,
           previousRow.idx == lastRow.idx - 1 {
            return LiveActivity(
                state: .idle,
                stepIdx: lastRow.idx,
                title: L10n.tr("空闲 · 上下文压缩已完成", en: "Idle · Context compacted"),
                detail: "",
                elapsedSec: 0
            )
        }
        let endFrom8 = ProtobufWireDecoder.parseTimestamp(from: lastMeta.getData(8))
        let endSec = endFrom8 > 0
            ? endFrom8
            : ProtobufWireDecoder.parseTimestamp(from: lastMeta.getData(7))
        let age = endSec > 0 ? nowSec - endSec : 999
        if age < postAutoCompactThinkingSec {
            return LiveActivity(
                state: .thinking,
                stepIdx: lastRow.idx,
                title: L10n.tr("上下文压缩完成，模型正在继续处理...", en: "Context compacted, model continuing..."),
                detail: "",
                elapsedSec: ProtobufWireDecoder.roundTo1(max(0, age))
            )
        }
        return idleActivity(stepIdx: lastRow.idx)
    }

    static func resolveNextTurnTransition(
        lastRow: RawRecentStatusRow,
        lastMeta: ProtobufMessage
    ) -> NextTurnTransitionSpec? {
        if lastRow.stepType == 14,
           !lastRow.isManualCompactCommand,
           lastRow.status == 3 || !nonRunningStatuses.contains(lastRow.status) {
            return NextTurnTransitionSpec(
                referenceSec: ProtobufWireDecoder.parseTimestamp(from: lastMeta.getData(1)),
                normalThinkingWindowSec: 90.0,
                thinkingTitle: L10n.tr("已收到你的消息，正在思考与规划...", en: "Message received, thinking & planning...")
            )
        }
        if lastRow.stepType == 132 && (lastRow.status == 3 || lastRow.status == 7) {
            let endFrom8 = ProtobufWireDecoder.parseTimestamp(from: lastMeta.getData(8))
            let endFrom7 = ProtobufWireDecoder.parseTimestamp(from: lastMeta.getData(7))
            let fallbackStart = ProtobufWireDecoder.parseTimestamp(from: lastMeta.getData(1))
            let refSec = endFrom8 > 0 ? endFrom8 : (endFrom7 > 0 ? endFrom7 : fallbackStart)
            return NextTurnTransitionSpec(
                referenceSec: refSec,
                normalThinkingWindowSec: 60.0,
                thinkingTitle: L10n.tr("工具执行完成，模型正在处理返回结果...", en: "Tool finished, processing output...")
            )
        }
        if lastRow.stepType == 101 && lastRow.status == 3 {
            return NextTurnTransitionSpec(
                referenceSec: ProtobufWireDecoder.parseTimestamp(from: lastMeta.getData(1)),
                normalThinkingWindowSec: 30.0,
                thinkingTitle: L10n.tr("检查点已确认，模型正在继续处理...", en: "Checkpoint confirmed, continuing...")
            )
        }
        return nil
    }

    static func isSummaryConfirmedIdle(
        summary: ConversationSummaryRunStatus?,
        lastRow: RawRecentStatusRow
    ) -> Bool {
        guard let summary else { return false }
        if summary.killed {
            return true
        }
        guard summary.status == "CASCADE_RUN_STATUS_IDLE", !summary.notFullyIdle else {
            return false
        }
        if summary.stepCount >= lastRow.idx + 1 {
            return true
        }
        let stepRefSec = latestStepTimestampSec(from: lastRow.metadata)
        return stepRefSec > 0 && summary.lastModifiedSec >= stepRefSec + 0.1
    }

    static func latestStepTimestampSec(from metadata: Data?) -> Double {
        guard let metadata, !metadata.isEmpty else { return 0 }
        let meta = ProtobufWireDecoder.decode(metadata)
        let candidates = [
            ProtobufWireDecoder.parseTimestamp(from: meta.getData(8)),
            ProtobufWireDecoder.parseTimestamp(from: meta.getData(7)),
            ProtobufWireDecoder.parseTimestamp(from: meta.getData(6)),
            ProtobufWireDecoder.parseTimestamp(from: meta.getData(1)),
        ]
        return candidates.filter { $0 > 0 }.max() ?? 0
    }

    static func idleActivity(stepIdx: Int) -> LiveActivity {
        LiveActivity(
            state: .idle,
            stepIdx: stepIdx,
            title: L10n.tr("空闲 · 当前轮次已完成", en: "Idle · Turn complete"),
            detail: "",
            elapsedSec: 0
        )
    }
}
