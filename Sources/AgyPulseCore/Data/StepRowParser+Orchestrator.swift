import Foundation

/// 单条步骤中解析出的编排双相状态变更事件类型
enum OrchestratorPhaseEventKind: Equatable, Sendable {
    case userTurn(planExecute: Bool?, isManualCompact: Bool)
    case handoffToExecute
    case handbackToPlan
}

/// 编排事件条目（仅保留轻量步骤序号与状态变更枚举，不持有原始 BLOB）
struct OrchestratorPhaseEvent: Equatable, Sendable {
    let idx: Int
    let kind: OrchestratorPhaseEventKind
}

/// StepRowParser 的 Antigravity 新版 Plan-Execute 双相综合编排模型推导扩展
extension StepRowParser {
    /// 从 step_type = 14 / 101 的 step_payload 中提取编排模式开关与规划/执行阶段切换事件
    static func parseOrchestratorEvent(
        idx: Int,
        stepType: Int,
        payload: Data?
    ) -> OrchestratorPhaseEvent? {
        if stepType == 14 {
            let isManualCompact = isManualCompactUserInput(payload: payload)
            let planExecute = extractUserTurnPlanExecuteFlag(from: payload)
            return OrchestratorPhaseEvent(
                idx: idx,
                kind: .userTurn(planExecute: planExecute, isManualCompact: isManualCompact)
            )
        }
        if stepType == 101 {
            guard let kind = extractCheckpointTransitionKind(from: payload) else {
                return nil
            }
            return OrchestratorPhaseEvent(idx: idx, kind: kind)
        }
        return nil
    }

    /// 解析单条 `step_type = 14` 的用户输入摘要、限长原文、附件计数与发送时间戳
    static func parseUserInputRow(
        idx: Int,
        metadata: Data?,
        payload: Data?
    ) -> UserInputEntry? {
        guard let payload, !payload.isEmpty,
              let userInputMsg = ProtobufWireDecoder.decode(payload).getSubmessage(19) else {
            return nil
        }
        let rawText = userInputMsg.getString(2).trimmingCharacters(in: .whitespacesAndNewlines)
        let attachmentCount = userInputMsg.getDataList(9).count
        guard !rawText.isEmpty || attachmentCount > 0 else {
            return nil
        }

        let isManualCompact = isManualCompactText(rawText)
        let previewText = ToolActionFormatter.collapseSingleLine(rawText, maxLen: 120)
        let fullText = ToolAction.clampCopyPayload(rawText) ?? ""
        let timestampSec: Double
        if let metadata, !metadata.isEmpty {
            let parsed = ProtobufWireDecoder.parseTimestamp(from: ProtobufWireDecoder.decode(metadata).getData(1))
            timestampSec = parsed > 0 ? parsed : 0
        } else {
            timestampSec = 0
        }

        return UserInputEntry(
            idx: idx,
            timestampSec: timestampSec,
            previewText: previewText,
            fullText: fullText,
            attachmentCount: attachmentCount,
            isManualCompact: isManualCompact
        )
    }

    /// 线性归并用户轮次、阶段交接事件与全量步骤，为每步回填编排阶段并推导主/执行模型
    static func resolveOrchestratorSession(
        allSteps: inout [StepMetrics],
        events: [OrchestratorPhaseEvent],
        annotationPlanExecute: Bool
    ) -> OrchestratorSessionInfo? {
        guard isOrchestratorModeActive(
            events: events,
            annotationPlanExecute: annotationPlanExecute
        ) else {
            for index in allSteps.indices where allSteps[index].orchestratorPhase != nil {
                allSteps[index].orchestratorPhase = nil
            }
            return nil
        }

        let hasAnyExplicitFlag = events.contains { event in
            if case let .userTurn(flag, _) = event.kind {
                return flag != nil
            }
            return false
        }

        var cursor = OrchestratorMergeCursor(inPlanExecuteTurn: !hasAnyExplicitFlag)
        var eventIndex = 0
        var stepIndex = 0

        while eventIndex < events.count || stepIndex < allSteps.count {
            let consumeEvent = eventIndex < events.count
                && (stepIndex >= allSteps.count || events[eventIndex].idx <= allSteps[stepIndex].idx)
            if consumeEvent {
                cursor.apply(events[eventIndex].kind)
                eventIndex += 1
            } else {
                if cursor.inPlanExecuteTurn {
                    allSteps[stepIndex].orchestratorPhase = cursor.phase
                    if cursor.phase == .planning {
                        cursor.latestPlanningModelLabel = allSteps[stepIndex].modelLabel
                    }
                } else {
                    allSteps[stepIndex].orchestratorPhase = nil
                }
                stepIndex += 1
            }
        }

        let latestStepModel = allSteps.last?.modelLabel ?? ""
        let primaryModel = cursor.latestPlanningModelLabel ?? latestStepModel
        return OrchestratorSessionInfo(
            phase: cursor.phase,
            primaryModelLabel: primaryModel,
            currentStepModelLabel: latestStepModel
        )
    }
}

// MARK: - 编排协议解码与归并辅助扩展

private extension StepRowParser {
    struct OrchestratorMergeCursor {
        var inPlanExecuteTurn: Bool
        var phase: OrchestratorPhase = .planning
        var latestPlanningModelLabel: String?

        mutating func apply(_ kind: OrchestratorPhaseEventKind) {
            switch kind {
            case let .userTurn(flag, isManualCompact):
                if let flag {
                    inPlanExecuteTurn = flag
                }
                // 手动 /compact 属于 step_type = 14，不能把当前轮次的执行阶段错误重置回规划阶段
                if inPlanExecuteTurn && !isManualCompact {
                    phase = .planning
                }
            case .handoffToExecute:
                phase = .executing
            case .handbackToPlan:
                phase = .planning
            }
        }
    }

    static func extractUserTurnPlanExecuteFlag(from payload: Data?) -> Bool? {
        guard let payload, !payload.isEmpty else { return nil }
        guard let config = ProtobufWireDecoder.decode(payload)
            .getSubmessage(19)?
            .getSubmessage(18)?
            .getSubmessage(3)?
            .getSubmessage(1) else {
            return nil
        }
        return config.getVarint(6) == 1
    }

    static func extractCheckpointTransitionKind(from payload: Data?) -> OrchestratorPhaseEventKind? {
        guard let payload, !payload.isEmpty else { return nil }
        let tag = ProtobufWireDecoder.decode(payload)
            .getSubmessage(114)?
            .getString(3)
        switch tag {
        case "plan_mode_handoff":
            return .handoffToExecute
        case "plan_mode_review", "plan_mode_handback":
            return .handbackToPlan
        default:
            return nil
        }
    }

    static func isOrchestratorModeActive(
        events: [OrchestratorPhaseEvent],
        annotationPlanExecute: Bool
    ) -> Bool {
        for event in events.reversed() {
            if case let .userTurn(flag, _) = event.kind, let flag {
                return flag
            }
        }
        if annotationPlanExecute {
            return true
        }
        return events.contains { event in
            event.kind == .handoffToExecute || event.kind == .handbackToPlan
        }
    }
}
