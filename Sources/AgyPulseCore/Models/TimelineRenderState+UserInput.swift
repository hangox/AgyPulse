import Foundation

/// 时间轴渲染模型的用户输入轮次构造与倒序归并扩展
extension TimelineRenderItem {
    /// 根据用户输入条目构建单条轮次锚点渲染模型
    public static func build(
        userInput: UserInputEntry,
        isPrefetchTrigger: Bool = false
    ) -> TimelineRenderItem {
        let count = max(1, userInput.attachmentCount)
        let fallbackAttachment = L10n.tr(
            "发送了 \(count) 个附件",
            en: count == 1 ? "Sent 1 attachment" : "Sent \(count) attachments"
        )
        let displayText = userInput.previewText.isEmpty ? fallbackAttachment : userInput.previewText
        let copyPayload = userInput.fullText.isEmpty ? nil : userInput.fullText
        let copyButtonLabel = copyPayload == nil
            ? nil
            : (userInput.isManualCompact
                ? L10n.tr("复制指令", en: "Copy Command")
                : L10n.tr("复制提问", en: "Copy Prompt"))

        return TimelineRenderItem(
            stepIdx: userInput.idx,
            kind: .userInput,
            primaryKind: .reply,
            primaryBadge: userInput.isManualCompact
                ? L10n.tr("指令", en: "Cmd")
                : L10n.tr("用户", en: "User"),
            primaryText: displayText,
            extraActionCount: 0,
            copyPayload: copyPayload,
            copyButtonLabel: copyButtonLabel,
            rateText: "",
            isStreamRate: false,
            outputTokens: 0,
            contextText: "",
            compactTimeText: "",
            fullTimeText: "",
            timestampText: TelemetryCopyFormatter.formatStepClockTime(timestampSec: userInput.timestampSec),
            attachmentCount: userInput.attachmentCount,
            isManualCompact: userInput.isManualCompact,
            orchestratorPhase: nil,
            modelBadgeText: nil,
            modelTooltip: "",
            transitionAfter: nil,
            isPrefetchTrigger: isPrefetchTrigger
        )
    }
}

extension TimelineRenderState {
    /// 双指针归并两个按 `stepIdx` 降序排列的渲染条目数组（同序号优先模型步）
    static func mergeDescendingItems(
        modelItems: [TimelineRenderItem],
        userItems: [TimelineRenderItem]
    ) -> [TimelineRenderItem] {
        guard !userItems.isEmpty else { return modelItems }
        guard !modelItems.isEmpty else { return userItems }
        var merged: [TimelineRenderItem] = []
        merged.reserveCapacity(modelItems.count + userItems.count)
        var modelIndex = 0
        var userIndex = 0
        while modelIndex < modelItems.count && userIndex < userItems.count {
            if modelItems[modelIndex].stepIdx >= userItems[userIndex].stepIdx {
                merged.append(modelItems[modelIndex])
                modelIndex += 1
            } else {
                merged.append(userItems[userIndex])
                userIndex += 1
            }
        }
        if modelIndex < modelItems.count {
            merged.append(contentsOf: modelItems[modelIndex...])
        }
        if userIndex < userItems.count {
            merged.append(contentsOf: userItems[userIndex...])
        }
        return merged
    }
}
