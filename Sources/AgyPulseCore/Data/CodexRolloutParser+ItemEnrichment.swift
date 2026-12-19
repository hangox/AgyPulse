import Foundation

/// CodexRolloutParser `item_completed` 时序提取与泛化 `exec` 动作回填扩展
extension CodexRolloutParser {
    func handleItemCompleted(_ payload: [String: Any], ts: Double, into acc: inout ParsedSessionAccumulator) {
        guard let item = payload["item"] as? [String: Any],
              let itemType = item["type"] as? String else {
            return
        }
        enrichStepActionsIfNeeded(from: item, into: &acc)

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

    func enrichStepActionsIfNeeded(from item: [String: Any], into acc: inout ParsedSessionAccumulator) {
        guard let enriched = CodexToolActionFormatter.formatCompletedItem(item) else { return }

        if acc.lastStepCanEnrichFromCompletedItem, !acc.recentSteps.isEmpty {
            let lastIdx = acc.recentSteps.count - 1
            var actions = acc.recentSteps[lastIdx].actions
            if !acc.lastStepAlreadyEnrichedFromCompletedItem {
                if actions.isEmpty {
                    actions = [enriched]
                } else {
                    actions[0] = enriched
                }
                acc.lastStepAlreadyEnrichedFromCompletedItem = true
            } else if var tail = actions.last, tail.kind == enriched.kind, tail.text == enriched.text {
                tail.count += 1
                if tail.copyPayload == nil {
                    tail.copyPayload = enriched.copyPayload
                }
                actions[actions.count - 1] = tail
            } else {
                actions.append(enriched)
                if actions.count > 6 {
                    actions.removeFirst()
                }
            }
            acc.recentSteps[lastIdx].actions = actions
            acc.actionRevision += 1
            return
        }

        if acc.pendingActionsHadExecWrapper, !acc.pendingActionsForNextStep.isEmpty {
            acc.pendingActionsForNextStep[0] = enriched
            acc.currentToolName = enriched.badge
            acc.currentActionKind = enriched.kind
            acc.currentToolTarget = enriched.text
            acc.actionRevision += 1
        }
    }

    func readTimestampSeconds(from dict: [String: Any], msKey: String) -> Double? {
        guard let ms = (dict[msKey] as? NSNumber)?.doubleValue, ms > 0 else { return nil }
        return ms / 1000.0
    }
}
