import Foundation

/// 会话增量读取器用户输入缓存合并与兜底模型名补全扩展
extension ConversationSQLiteReader {
    /// 将新扫描到的终态与瞬态用户输入合并入缓存槽位，并返回按 `idx` 升序排列的全量用户输入数组
    func mergeUserInputs(
        into working: inout CachedConversationEntry,
        eventBatch: OrchestratorEventBatch
    ) -> [UserInputEntry] {
        for entry in eventBatch.terminalUserInputs {
            working.doneUserInputs[entry.idx] = entry
        }
        guard !eventBatch.transientUserInputs.isEmpty else {
            return working.doneUserInputs.values.sorted { $0.idx < $1.idx }
        }
        var merged = working.doneUserInputs
        for entry in eventBatch.transientUserInputs {
            merged[entry.idx] = entry
        }
        return merged.values.sorted { $0.idx < $1.idx }
    }

    /// 当存在未知模型 ID 时从 `gen_metadata` 学习服务端可读名称并回填已缓存步骤
    func enrichUnknownModelLabels(
        db: OpaquePointer,
        working: inout CachedConversationEntry,
        transientSteps: inout [StepMetrics]
    ) {
        let hasUnknown = working.doneSteps.values.contains {
            $0.modelId > 0 && !modelCatalog.hasKnownLabel(for: $0.modelId)
        } || transientSteps.contains {
            $0.modelId > 0 && !modelCatalog.hasKnownLabel(for: $0.modelId)
        } || working.doneCompactSteps.values.contains {
            $0.modelId > 0 && !modelCatalog.hasKnownLabel(for: $0.modelId)
        }
        guard hasUnknown else { return }

        let learned = SQLiteDatabaseHelper.queryGenMetadataModelLabels(db: db)
        guard !learned.isEmpty else { return }
        for (modelId, label) in learned {
            modelCatalog.register(modelId: modelId, label: label)
        }
        for key in working.doneSteps.keys {
            if let step = working.doneSteps[key], learned[step.modelId] != nil {
                var updated = step
                updated.modelLabel = modelCatalog.label(for: step.modelId)
                working.doneSteps[key] = updated
            }
        }
        for key in working.doneCompactSteps.keys {
            if let compact = working.doneCompactSteps[key], learned[compact.modelId] != nil {
                var updated = compact
                updated.modelLabel = modelCatalog.label(for: compact.modelId)
                working.doneCompactSteps[key] = updated
            }
        }
        for idx in transientSteps.indices where learned[transientSteps[idx].modelId] != nil {
            transientSteps[idx].modelLabel = modelCatalog.label(for: transientSteps[idx].modelId)
        }
    }
}
